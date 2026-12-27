
drop index if exists public.payments_company_mpesa_reference_unique;
create unique index payments_company_mpesa_reference_unique
on public.payments(company_id,upper(reference))
where method='mpesa' and reference is not null and btrim(reference)<>'';

create or replace function public.record_sale_payment(
 p_company_id uuid,p_sale_id uuid,p_method text,p_amount numeric,p_reference text default null
) returns numeric language plpgsql security definer set search_path = ''
as $function$
declare v_user uuid:=auth.uid();v_sale public.sales%rowtype;v_new_paid numeric(14,2);v_method text:=lower(trim(p_method));
begin
 if v_user is null then raise exception 'Sign in required'; end if;
 if not public.has_company_permission(p_company_id,'payments.write') then raise exception 'You do not have permission to record payments'; end if;
 if v_method not in ('cash','card','bank','other') then raise exception 'Use the M-Pesa verification screen for M-Pesa payments'; end if;
 if p_amount is null or p_amount<=0 then raise exception 'Payment amount must be greater than zero'; end if;
 select * into v_sale from public.sales where id=p_sale_id and company_id=p_company_id and sale_status='completed' for update;
 if not found then raise exception 'Sale not found'; end if;
 if v_sale.payment_status in ('paid','refunded') then raise exception 'This sale has no outstanding balance'; end if;
 if p_amount>v_sale.total-v_sale.amount_paid then raise exception 'Payment exceeds outstanding balance'; end if;
 v_new_paid:=v_sale.amount_paid+p_amount;
 insert into public.payments(company_id,sale_id,method,amount,reference,status,paid_at,received_by)
 values(p_company_id,p_sale_id,v_method,p_amount,p_reference,'completed',now(),v_user);
 update public.sales set amount_paid=v_new_paid,
   payment_status=case when v_new_paid>=total then 'paid' when v_new_paid>0 then 'partial' else 'unpaid' end
 where id=p_sale_id;
 insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
 values(p_company_id,v_user,'sale.payment.received','sale',p_sale_id,
   jsonb_build_object('amount',p_amount,'method',v_method,'reference',p_reference));
 return greatest(v_sale.total-v_new_paid,0);
end;
$function$;
revoke all on function public.record_sale_payment(uuid,uuid,text,numeric,text) from public,anon;
grant execute on function public.record_sale_payment(uuid,uuid,text,numeric,text) to authenticated;
