
create or replace function public.record_sale_payment(
 p_company_id uuid,p_sale_id uuid,p_method text,p_amount numeric,p_reference text default null
) returns numeric language plpgsql security definer set search_path = ''
as $function$
declare
 v_user uuid:=auth.uid();v_sale public.sales%rowtype;v_new_paid numeric(14,2);
 v_pending numeric(14,2):=0;v_available numeric(14,2);v_method text:=lower(trim(p_method));
begin
 if v_user is null then raise exception 'Sign in required'; end if;
 if not public.has_company_permission(p_company_id,'payments.write') then raise exception 'You do not have permission to record payments'; end if;
 if v_method not in ('cash','card','bank','other') then raise exception 'Use the M-Pesa verification screen for M-Pesa payments'; end if;
 if p_amount is null or p_amount<=0 then raise exception 'Payment amount must be greater than zero'; end if;
 select * into v_sale from public.sales where id=p_sale_id and company_id=p_company_id and sale_status='completed' for update;
 if not found then raise exception 'Sale not found'; end if;
 select coalesce(sum(amount),0) into v_pending from public.payments
 where sale_id=p_sale_id and company_id=p_company_id and status='pending';
 v_available:=greatest(v_sale.total-v_sale.amount_paid-v_pending,0);
 if v_sale.payment_status in ('paid','refunded') or v_available<=0 then raise exception 'This sale has no collectible balance while pending payments are considered'; end if;
 if p_amount>v_available then raise exception 'Payment exceeds the available balance after pending M-Pesa payments'; end if;
 v_new_paid:=v_sale.amount_paid+p_amount;
 insert into public.payments(company_id,sale_id,method,amount,reference,status,paid_at,received_by)
 values(p_company_id,p_sale_id,v_method,p_amount,p_reference,'completed',now(),v_user);
 update public.sales set amount_paid=v_new_paid,
   payment_status=case when v_new_paid+v_pending>=total then 'paid' when v_new_paid>0 then 'partial' else 'unpaid' end
 where id=p_sale_id;
 insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
 values(p_company_id,v_user,'sale.payment.received','sale',p_sale_id,
   jsonb_build_object('amount',p_amount,'method',v_method,'reference',p_reference));
 return greatest(v_sale.total-v_new_paid-v_pending,0);
end;
$function$;

create or replace function public.record_purchase_payment(
 p_company_id uuid,p_purchase_id uuid,p_method text,p_amount numeric,p_reference text default null
) returns numeric language plpgsql security definer set search_path = ''
as $function$
declare
 v_user uuid:=auth.uid();v_purchase public.purchases%rowtype;v_pending numeric(14,2):=0;
 v_new_paid numeric(14,2);v_available numeric(14,2);v_method text:=lower(trim(p_method));
begin
 if v_user is null then raise exception 'Sign in required'; end if;
 if not public.has_company_permission(p_company_id,'payments.write') then raise exception 'You do not have permission to record supplier payments'; end if;
 if v_method not in ('cash','mpesa','card','bank','other') then raise exception 'Invalid supplier payment method'; end if;
 if p_amount is null or p_amount<=0 then raise exception 'Payment amount must be greater than zero'; end if;
 select * into v_purchase from public.purchases where id=p_purchase_id and company_id=p_company_id and status='received' for update;
 if not found then raise exception 'Received purchase not found'; end if;
 select coalesce(sum(amount),0) into v_pending from public.payments
 where purchase_id=p_purchase_id and company_id=p_company_id and status='pending';
 v_available:=greatest(v_purchase.total-v_purchase.amount_paid-v_pending,0);
 if v_available<=0 then raise exception 'This purchase has no outstanding supplier balance'; end if;
 if p_amount>v_available then raise exception 'Payment exceeds the supplier balance after pending M-Pesa payments'; end if;
 if v_method='mpesa' then
  insert into public.payments(company_id,purchase_id,method,amount,reference,status,paid_at,received_by)
  values(p_company_id,p_purchase_id,'mpesa',p_amount,nullif(upper(trim(p_reference)),''),'pending',now(),v_user);
  insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
  values(p_company_id,v_user,'purchase.payment.pending','purchase',p_purchase_id,jsonb_build_object('amount',p_amount,'method',v_method));
  return v_available-p_amount;
 end if;
 v_new_paid:=v_purchase.amount_paid+p_amount;
 insert into public.payments(company_id,purchase_id,method,amount,reference,status,paid_at,received_by)
 values(p_company_id,p_purchase_id,v_method,p_amount,p_reference,'completed',now(),v_user);
 update public.purchases set amount_paid=v_new_paid where id=p_purchase_id;
 insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
 values(p_company_id,v_user,'purchase.payment.received','purchase',p_purchase_id,jsonb_build_object('amount',p_amount,'method',v_method));
 return greatest(v_purchase.total-v_new_paid-v_pending,0);
end;
$function$;

create or replace function public.verify_mpesa_payment(
 p_company_id uuid,p_payment_id uuid,p_transaction_code text
) returns numeric language plpgsql security definer set search_path = ''
as $function$
declare
 v_user uuid:=auth.uid();v_payment public.payments%rowtype;
 v_sale public.sales%rowtype;v_purchase public.purchases%rowtype;
 v_new_paid numeric(14,2);v_other_pending numeric(14,2);
begin
 if v_user is null then raise exception 'Sign in required'; end if;
 if not public.has_company_permission(p_company_id,'payments.write') then raise exception 'You do not have permission to verify payments'; end if;
 if coalesce(trim(p_transaction_code),'')='' then raise exception 'Enter the M-Pesa transaction code'; end if;
 select * into v_payment from public.payments
 where id=p_payment_id and company_id=p_company_id and method='mpesa' and status='pending' for update;
 if not found then raise exception 'Pending M-Pesa payment not found'; end if;
 if exists(select 1 from public.payments where company_id=p_company_id and method='mpesa'
   and upper(reference)=upper(trim(p_transaction_code)) and id<>p_payment_id) then
   raise exception 'This M-Pesa code has already been used';
 end if;
 if v_payment.sale_id is not null then
  select * into v_sale from public.sales where id=v_payment.sale_id and company_id=p_company_id for update;
  if not found or v_sale.sale_status<>'completed' then raise exception 'Linked sale not found'; end if;
  select coalesce(sum(amount),0) into v_other_pending from public.payments
  where sale_id=v_sale.id and company_id=p_company_id and status='pending' and id<>p_payment_id;
  if v_payment.amount>v_sale.total-v_sale.amount_paid-v_other_pending then raise exception 'Pending payment exceeds the remaining balance'; end if;
  v_new_paid:=v_sale.amount_paid+v_payment.amount;
  update public.payments set reference=upper(trim(p_transaction_code)),status='completed',paid_at=now(),received_by=v_user where id=p_payment_id;
  update public.sales set amount_paid=v_new_paid,
    payment_status=case when v_new_paid+v_other_pending>=total then 'paid' when v_new_paid>0 then 'partial' else 'unpaid' end
  where id=v_sale.id;
  insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
  values(p_company_id,v_user,'payment.mpesa.verified','sale',v_sale.id,
    jsonb_build_object('payment_id',p_payment_id,'transaction_code',upper(trim(p_transaction_code)),'amount',v_payment.amount));
  return greatest(v_sale.total-v_new_paid-v_other_pending,0);
 elsif v_payment.purchase_id is not null then
  select * into v_purchase from public.purchases where id=v_payment.purchase_id and company_id=p_company_id for update;
  if not found then raise exception 'Linked purchase not found'; end if;
  select coalesce(sum(amount),0) into v_other_pending from public.payments
  where purchase_id=v_purchase.id and company_id=p_company_id and status='pending' and id<>p_payment_id;
  if v_payment.amount>v_purchase.total-v_purchase.amount_paid-v_other_pending then raise exception 'Pending amount exceeds outstanding purchase balance'; end if;
  v_new_paid:=v_purchase.amount_paid+v_payment.amount;
  update public.payments set reference=upper(trim(p_transaction_code)),status='completed',paid_at=now(),received_by=v_user where id=p_payment_id;
  update public.purchases set amount_paid=v_new_paid where id=v_purchase.id;
  insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
  values(p_company_id,v_user,'payment.mpesa.verified','purchase',v_purchase.id,
    jsonb_build_object('payment_id',p_payment_id,'transaction_code',upper(trim(p_transaction_code)),'amount',v_payment.amount));
  return greatest(v_purchase.total-v_new_paid-v_other_pending,0);
 else
  raise exception 'Payment is not linked to a sale or purchase';
 end if;
end;
$function$;

revoke all on function public.record_sale_payment(uuid,uuid,text,numeric,text) from public,anon;
revoke all on function public.record_purchase_payment(uuid,uuid,text,numeric,text) from public,anon;
revoke all on function public.verify_mpesa_payment(uuid,uuid,text) from public,anon;
grant execute on function public.record_sale_payment(uuid,uuid,text,numeric,text) to authenticated;
grant execute on function public.record_purchase_payment(uuid,uuid,text,numeric,text) to authenticated;
grant execute on function public.verify_mpesa_payment(uuid,uuid,text) to authenticated;
