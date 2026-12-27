create or replace function public.enforce_pos_sale_permissions()
returns trigger
language plpgsql
security invoker
set search_path to ''
as $function$
begin
  if not public.has_company_permission(new.company_id, 'pos.open')
     or not public.has_company_permission(new.company_id, 'pos.sales.create') then
    raise exception 'Owner has not allowed this staff account to use POS checkout';
  end if;
  if coalesce(new.discount, 0) > 0
     and not public.has_company_permission(new.company_id, 'pos.discount.apply') then
    raise exception 'Owner has not allowed this staff account to apply discounts';
  end if;
  if coalesce(new.payment_status, '') = 'unpaid'
     and not public.has_company_permission(new.company_id, 'pos.payment.credit') then
    raise exception 'Owner has not allowed this staff account to sell on customer credit';
  end if;
  return new;
end;
$function$;
