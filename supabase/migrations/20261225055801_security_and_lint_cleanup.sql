
create or replace function public.has_company_permission(p_company_id uuid,p_permission text)
returns boolean language sql stable security definer set search_path = ''
as $function$
 select exists(
  select 1 from public.company_memberships m
  join public.companies c on c.id=m.company_id
  where m.company_id=p_company_id and m.user_id=(select auth.uid())
    and m.status='active' and c.status='active'
    and (
      m.role in ('owner','admin')
      or coalesce((m.permissions->>p_permission)::boolean,
        case m.role
          when 'manager' then p_permission in ('products.read','products.write','customers.read','customers.write','suppliers.read','suppliers.write','purchases.read','purchases.write','sales.read','sales.write','payments.read','payments.write','stock.read','stock.write','savings.read','savings.write','expenses.read','expenses.write','refunds.read','refunds.write','discounts.read','discounts.write','reports.read')
          when 'cashier' then p_permission in ('products.read','customers.read','customers.write','sales.read','sales.write','payments.read','payments.write')
          when 'stock_controller' then p_permission in ('products.read','products.write','suppliers.read','suppliers.write','purchases.read','purchases.write','stock.read','stock.write')
          when 'accountant' then p_permission in ('products.read','customers.read','suppliers.read','purchases.read','sales.read','payments.read','savings.read','expenses.read','refunds.read','discounts.read','reports.read')
          else false
        end
      )
    )
 );
$function$;

create or replace function public.is_company_member(p_company_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $function$
 select exists(select 1 from public.company_memberships m join public.companies c on c.id=m.company_id
  where m.company_id=p_company_id and m.user_id=(select auth.uid()) and m.status='active' and c.status='active');
$function$;

create or replace function public.create_company(
 p_name text,p_currency character default 'KES',p_phone text default null,p_email text default null
) returns uuid language plpgsql security definer set search_path = ''
as $function$
declare v_company_id uuid; v_user uuid:=auth.uid();
begin
 if v_user is null then raise exception 'You must sign in first'; end if;
 if p_name is null or char_length(trim(p_name))<2 then raise exception 'Company name is required'; end if;
 insert into public.companies(name,currency,phone,email,created_by)
 values(trim(p_name),upper(coalesce(p_currency,'KES')),nullif(trim(p_phone),''),nullif(lower(trim(p_email)),''),v_user)
 returning id into v_company_id;
 insert into public.company_memberships(company_id,user_id,role,status) values(v_company_id,v_user,'owner','active');
 insert into public.company_settings(company_id,receipt_footer) values(v_company_id,'Thank you for shopping with us.');
 insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
 values(v_company_id,v_user,'company.created','company',v_company_id,jsonb_build_object('name',trim(p_name)));
 return v_company_id;
end;
$function$;

create or replace function public.update_company_member(
 p_company_id uuid,p_member_id uuid,p_role text,p_status text default 'active',p_permissions jsonb default '{}'::jsonb
) returns void language plpgsql security definer set search_path = ''
as $function$
declare v_user uuid:=auth.uid(); v_actor_role text; v_target public.company_memberships%rowtype;
begin
 if v_user is null then raise exception 'Sign in required'; end if;
 select role into v_actor_role from public.company_memberships where company_id=p_company_id and user_id=v_user and status='active';
 if coalesce(v_actor_role,'') not in ('owner','admin') then raise exception 'Only company owners or administrators can manage staff'; end if;
 select * into v_target from public.company_memberships where id=p_member_id and company_id=p_company_id for update;
 if not found then raise exception 'Staff member not found'; end if;
 if v_target.role='owner' then raise exception 'The company owner cannot be changed here'; end if;
 if p_role not in ('admin','manager','cashier','stock_controller','accountant') then raise exception 'Invalid staff role'; end if;
 if p_status not in ('active','suspended') then raise exception 'Invalid staff status'; end if;
 if v_actor_role='admin' and (p_role='admin' or p_permissions is distinct from v_target.permissions) then
   raise exception 'Only the company owner can grant administrator access or custom permissions';
 end if;
 if p_permissions is null or jsonb_typeof(p_permissions)<>'object' then raise exception 'Permissions must be an object'; end if;
 update public.company_memberships set role=p_role,status=p_status,permissions=p_permissions where id=p_member_id;
 insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
 values(p_company_id,v_user,'staff.membership.updated','company_membership',p_member_id,jsonb_build_object('role',p_role,'status',p_status));
end;
$function$;

create or replace function public.adjust_stock(
 p_company_id uuid,p_product_id uuid,p_quantity_change numeric,p_unit_cost numeric default null,p_notes text default null
) returns numeric language plpgsql security definer set search_path = ''
as $function$
declare v_user uuid:=auth.uid(); v_product public.products%rowtype; v_next numeric(14,3);
begin
 if v_user is null then raise exception 'Sign in required'; end if;
 if not public.has_company_permission(p_company_id,'stock.write') then raise exception 'You do not have permission to adjust stock'; end if;
 if p_quantity_change is null or p_quantity_change=0 then raise exception 'Enter a non-zero stock adjustment'; end if;
 if p_unit_cost is not null and p_unit_cost<0 then raise exception 'Unit cost cannot be negative'; end if;
 select * into v_product from public.products where id=p_product_id and company_id=p_company_id and is_active=true for update;
 if not found then raise exception 'Product not found'; end if;
 v_next:=v_product.stock_qty+p_quantity_change;
 if v_next<0 then raise exception 'Stock adjustment cannot make inventory negative'; end if;
 update public.products set stock_qty=v_next,cost_price=coalesce(p_unit_cost,cost_price),updated_at=now() where id=p_product_id;
 insert into public.stock_movements(company_id,product_id,movement_type,quantity_change,unit_cost,reference_type,created_by,notes)
 values(p_company_id,p_product_id,'adjustment',p_quantity_change,coalesce(p_unit_cost,v_product.cost_price),'manual_adjustment',v_user,p_notes);
 insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
 values(p_company_id,v_user,'inventory.stock.adjusted','product',p_product_id,jsonb_build_object('change',p_quantity_change,'new_stock',v_next,'notes',p_notes));
 return v_next;
end;
$function$;

drop index if exists public.company_memberships_company_user_unique;
drop index if exists public.sales_company_invoice_unique;
drop policy if exists profile_self_read on public.profiles;
drop policy if exists profiles_company_member_read on public.profiles;
create policy profiles_company_member_read on public.profiles
for select to authenticated
using (
 id=(select auth.uid()) or exists(
  select 1 from public.company_memberships m
  where m.user_id=profiles.id and m.status in ('active','invited')
   and public.has_company_permission(m.company_id,'users.read')
 )
);

revoke all on function public.has_company_permission(uuid,text) from public,anon;
revoke all on function public.is_company_member(uuid) from public,anon;
revoke all on function public.create_company(text,character,text,text) from public,anon;
revoke all on function public.update_company_member(uuid,uuid,text,text,jsonb) from public,anon;
revoke all on function public.adjust_stock(uuid,uuid,numeric,numeric,text) from public,anon;
grant execute on function public.has_company_permission(uuid,text) to authenticated;
grant execute on function public.is_company_member(uuid) to authenticated;
grant execute on function public.create_company(text,character,text,text) to authenticated;
grant execute on function public.update_company_member(uuid,uuid,text,text,jsonb) to authenticated;
grant execute on function public.adjust_stock(uuid,uuid,numeric,numeric,text) to authenticated;
