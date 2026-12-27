create or replace function public.enforce_pos_sale_permissions()
returns trigger
language plpgsql
security invoker
set search_path to ''
as $function$
begin
  if not public.has_company_permission(new.company_id, 'pos.sales.create') then
    raise exception 'Owner has not allowed this staff account to complete POS sales';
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

drop trigger if exists enforce_pos_sale_permissions on public.sales;
create trigger enforce_pos_sale_permissions
before insert on public.sales
for each row execute function public.enforce_pos_sale_permissions();

create or replace function public.enforce_pos_price_permissions()
returns trigger
language plpgsql
security invoker
set search_path to ''
as $function$
declare
  v_price numeric;
begin
  select p.selling_price into v_price
  from public.products p
  where p.id = new.product_id and p.company_id = new.company_id;

  if v_price is not null and new.unit_price is distinct from v_price
     and not public.has_company_permission(new.company_id, 'pos.prices.change') then
    raise exception 'Owner has not allowed this staff account to change selling prices';
  end if;
  return new;
end;
$function$;

drop trigger if exists enforce_pos_price_permissions on public.sale_items;
create trigger enforce_pos_price_permissions
before insert on public.sale_items
for each row execute function public.enforce_pos_price_permissions();

create or replace function public.enforce_pos_payment_method_permissions()
returns trigger
language plpgsql
security invoker
set search_path to ''
as $function$
declare
  v_permission text;
begin
  if new.sale_id is null then
    return new;
  end if;

  v_permission := 'pos.payment.' || case lower(coalesce(new.method, ''))
    when 'cash' then 'cash'
    when 'mpesa' then 'mpesa'
    when 'card' then 'card'
    when 'bank' then 'bank'
    when 'credit' then 'credit'
    when 'other' then 'other'
    else 'other'
  end;

  if not public.has_company_permission(new.company_id, v_permission) then
    raise exception 'Owner has not allowed this staff account to accept this payment method';
  end if;
  return new;
end;
$function$;

drop trigger if exists enforce_pos_payment_method_permissions on public.payments;
create trigger enforce_pos_payment_method_permissions
before insert on public.payments
for each row execute function public.enforce_pos_payment_method_permissions();
