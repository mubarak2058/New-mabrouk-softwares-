
create or replace function public.update_company_member(
 p_company_id uuid,p_member_id uuid,p_role text,p_status text default 'active',p_permissions jsonb default '{}'::jsonb
) returns void language plpgsql security definer set search_path = ''
as $function$
declare v_user uuid:=auth.uid(); v_actor_role text; v_target public.company_memberships%rowtype;
begin
 if v_user is null then raise exception 'Sign in required'; end if;
 select role into v_actor_role from public.company_memberships
 where company_id=p_company_id and user_id=v_user and status='active';
 if v_actor_role not in ('owner','admin') then raise exception 'Only company owners or administrators can manage staff'; end if;
 select * into v_target from public.company_memberships
 where id=p_member_id and company_id=p_company_id for update;
 if not found then raise exception 'Staff member not found'; end if;
 if v_target.role='owner' then raise exception 'The company owner cannot be changed here'; end if;
 if p_role not in ('admin','manager','cashier','stock_controller','accountant') then raise exception 'Invalid staff role'; end if;
 if p_status not in ('active','suspended') then raise exception 'Invalid staff status'; end if;
 if v_actor_role='admin' and (p_role='admin' or p_permissions is distinct from v_target.permissions) then
   raise exception 'Only the company owner can grant administrator access or custom permissions';
 end if;
 if p_permissions is null or jsonb_typeof(p_permissions)<>'object' then raise exception 'Permissions must be an object'; end if;
 update public.company_memberships set role=p_role,status=p_status,permissions=p_permissions
 where id=p_member_id;
 insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
 values(p_company_id,v_user,'staff.membership.updated','company_membership',p_member_id,
 jsonb_build_object('role',p_role,'status',p_status));
end;
$function$;
revoke all on function public.update_company_member(uuid,uuid,text,text,jsonb) from public,anon;
grant execute on function public.update_company_member(uuid,uuid,text,text,jsonb) to authenticated;
