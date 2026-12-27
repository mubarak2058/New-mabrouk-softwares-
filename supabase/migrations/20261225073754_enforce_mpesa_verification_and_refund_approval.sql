create or replace function public.enforce_pos_mpesa_verification_permission()
returns trigger
language plpgsql
security invoker
set search_path to ''
as $function$
begin
  if old.method = 'mpesa'
     and old.status = 'pending'
     and new.status = 'completed'
     and not public.has_company_permission(new.company_id, 'pos.mpesa.verify') then
    raise exception 'Owner has not allowed this staff account to verify M-Pesa payments';
  end if;
  return new;
end;
$function$;

drop trigger if exists enforce_pos_mpesa_verification_permission on public.payments;
create trigger enforce_pos_mpesa_verification_permission
before update on public.payments
for each row execute function public.enforce_pos_mpesa_verification_permission();

create or replace function public.enforce_pos_refund_request_permission()
returns trigger
language plpgsql
security invoker
set search_path to ''
as $function$
begin
  if not public.has_company_permission(new.company_id, 'pos.refund.request')
     or not public.has_company_permission(new.company_id, 'pos.refund.approve') then
    raise exception 'Owner approval is required before a refund can be processed';
  end if;
  return new;
end;
$function$;
