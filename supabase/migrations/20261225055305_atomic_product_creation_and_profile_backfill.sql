
insert into public.profiles(id,email,full_name)
select u.id,u.email,coalesce(nullif(trim(u.raw_user_meta_data->>'full_name'),''),'')
from auth.users u
on conflict(id) do update set email=excluded.email,
 full_name=case when excluded.full_name<>'' then excluded.full_name else public.profiles.full_name end,
 updated_at=now();

create or replace function public.create_inventory_product(
 p_company_id uuid,p_name text,p_sku text default null,p_barcode text default null,p_category text default null,
 p_unit text default 'pcs',p_cost_price numeric default 0,p_selling_price numeric default 0,
 p_opening_stock numeric default 0,p_reorder_level numeric default 5
) returns uuid language plpgsql security definer set search_path = ''
as $function$
declare v_user uuid:=auth.uid();v_id uuid;v_name text:=trim(coalesce(p_name,''));
begin
 if v_user is null then raise exception 'Sign in required'; end if;
 if not public.has_company_permission(p_company_id,'products.write') then raise exception 'You do not have permission to add products'; end if;
 if p_opening_stock>0 and not public.has_company_permission(p_company_id,'stock.write') then raise exception 'You do not have permission to set opening stock'; end if;
 if v_name='' then raise exception 'Product name is required'; end if;
 if coalesce(p_cost_price,0)<0 or coalesce(p_selling_price,0)<0 or coalesce(p_opening_stock,0)<0 or coalesce(p_reorder_level,0)<0 then
   raise exception 'Prices and quantities cannot be negative';
 end if;
 insert into public.products(company_id,name,sku,barcode,category,unit,cost_price,selling_price,stock_qty,reorder_level,is_active)
 values(p_company_id,v_name,nullif(trim(p_sku),''),nullif(trim(p_barcode),''),nullif(trim(p_category),''),
   coalesce(nullif(trim(p_unit),''),'pcs'),coalesce(p_cost_price,0),coalesce(p_selling_price,0),0,coalesce(p_reorder_level,5),true)
 returning id into v_id;
 if coalesce(p_opening_stock,0)>0 then
   update public.products set stock_qty=p_opening_stock,updated_at=now() where id=v_id;
   insert into public.stock_movements(company_id,product_id,movement_type,quantity_change,unit_cost,reference_type,created_by,notes)
   values(p_company_id,v_id,'opening',p_opening_stock,coalesce(p_cost_price,0),'opening_stock',v_user,'Opening stock at product creation');
 end if;
 insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
 values(p_company_id,v_user,'inventory.product.created','product',v_id,
 jsonb_build_object('name',v_name,'opening_stock',coalesce(p_opening_stock,0)));
 return v_id;
end;
$function$;
revoke all on function public.create_inventory_product(uuid,text,text,text,text,text,numeric,numeric,numeric,numeric) from public,anon;
grant execute on function public.create_inventory_product(uuid,text,text,text,text,text,numeric,numeric,numeric,numeric) to authenticated;
