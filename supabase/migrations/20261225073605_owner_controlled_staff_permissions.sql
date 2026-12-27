create or replace function public.has_company_permission(p_company_id uuid, p_permission text)
returns boolean
language sql
stable
security definer
set search_path to ''
as $function$
  select exists (
    select 1
    from public.company_memberships m
    join public.companies c on c.id = m.company_id
    where m.company_id = p_company_id
      and m.user_id = (select auth.uid())
      and m.status = 'active'
      and c.status = 'active'
      and (
        m.role = 'owner'
        or coalesce((m.permissions ->> p_permission)::boolean, false)
      )
  );
$function$;

create or replace function public.update_company_member(
  p_company_id uuid,
  p_member_id uuid,
  p_role text,
  p_status text default 'active',
  p_permissions jsonb default '{}'::jsonb
)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_user uuid := auth.uid();
  v_actor_role text;
  v_target public.company_memberships%rowtype;
begin
  if v_user is null then
    raise exception 'Sign in required';
  end if;

  select role into v_actor_role
  from public.company_memberships
  where company_id = p_company_id
    and user_id = v_user
    and status = 'active';

  if coalesce(v_actor_role, '') <> 'owner' then
    raise exception 'Only the company Owner can grant, remove, or change staff access';
  end if;

  select * into v_target
  from public.company_memberships
  where id = p_member_id and company_id = p_company_id
  for update;

  if not found then
    raise exception 'Staff member not found';
  end if;

  if v_target.role = 'owner' then
    raise exception 'The company Owner account is protected';
  end if;

  if p_role not in ('admin','manager','cashier','stock_controller','accountant') then
    raise exception 'Invalid staff role';
  end if;

  if p_status not in ('active','suspended') then
    raise exception 'Invalid staff status';
  end if;

  if p_permissions is null or jsonb_typeof(p_permissions) <> 'object' then
    raise exception 'Permissions must be a JSON object';
  end if;

  update public.company_memberships
  set role = p_role,
      status = p_status,
      permissions = p_permissions
  where id = p_member_id
    and company_id = p_company_id;

  insert into public.audit_logs(company_id, actor_id, action, entity_type, entity_id, details)
  values (
    p_company_id,
    v_user,
    'staff.membership.updated',
    'company_membership',
    p_member_id,
    jsonb_build_object(
      'role', p_role,
      'status', p_status,
      'permissions', p_permissions
    )
  );
end;
$function$;

drop policy if exists sales_insert_owner_permission_gate on public.sales;
create policy sales_insert_owner_permission_gate
on public.sales
as restrictive
for insert
to authenticated
with check (
  public.has_company_permission(company_id, 'pos.sales.create')
  and (
    coalesce(discount, 0) <= 0
    or public.has_company_permission(company_id, 'pos.discount.apply')
  )
);

drop policy if exists payments_insert_pos_method_gate on public.payments;
create policy payments_insert_pos_method_gate
on public.payments
as restrictive
for insert
to authenticated
with check (
  sale_id is null
  or public.has_company_permission(
    company_id,
    'pos.payment.' || case lower(coalesce(method, ''))
      when 'cash' then 'cash'
      when 'mpesa' then 'mpesa'
      when 'card' then 'card'
      when 'bank' then 'bank'
      when 'split' then 'split'
      when 'credit' then 'credit'
      when 'other' then 'other'
      else 'other'
    end
  )
);
