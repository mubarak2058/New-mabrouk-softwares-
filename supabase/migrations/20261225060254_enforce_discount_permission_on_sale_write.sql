
create or replace function public.enforce_sale_discount_permission()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
 if coalesce(new.discount,0)>0 and not public.has_company_permission(new.company_id,'discounts.write') then
  raise exception 'You do not have permission to apply a sale discount';
 end if;
 return new;
end;
$function$;
revoke all on function public.enforce_sale_discount_permission() from public,anon,authenticated;
drop trigger if exists trg_enforce_sale_discount_permission on public.sales;
create trigger trg_enforce_sale_discount_permission
before insert or update of discount on public.sales
for each row execute function public.enforce_sale_discount_permission();
