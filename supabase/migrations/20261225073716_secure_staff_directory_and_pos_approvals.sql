create or replace function public.enforce_pos_split_and_refund_permissions()
returns trigger
language plpgsql
security invoker
set search_path to ''
as $function$
begin
  if new.sale_id is not null and (
    select count(*) from public.payments p
    where p.company_id = new.company_id and p.sale_id = new.sale_id
  ) > 1 then
    if not public.has_company_permission(new.company_id, 'pos.payment.split') then
      raise exception 'Owner has not allowed this staff account to use split payments';
    end if;
  end if;
  return new;
end;
$function$;

drop trigger if exists enforce_pos_split_permission on public.payments;
create trigger enforce_pos_split_permission
after insert on public.payments
for each row execute function public.enforce_pos_split_and_refund_permissions();

create or replace function public.enforce_pos_refund_request_permission()
returns trigger
language plpgsql
security invoker
set search_path to ''
as $function$
begin
  if not public.has_company_permission(new.company_id, 'pos.refund.request') then
    raise exception 'Owner has not allowed this staff account to request or process refunds';
  end if;
  return new;
end;
$function$;

drop trigger if exists enforce_pos_refund_request_permission on public.refunds;
create trigger enforce_pos_refund_request_permission
before insert on public.refunds
for each row execute function public.enforce_pos_refund_request_permission();

drop policy if exists membership_read_owner_permissions on public.company_memberships;
create policy membership_read_owner_permissions
on public.company_memberships
as restrictive
for select
to authenticated
using (
  user_id = (select auth.uid())
  or public.has_company_permission(company_id, 'users.read')
);
