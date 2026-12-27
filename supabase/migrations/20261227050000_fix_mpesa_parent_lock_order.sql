create or replace function public.verify_mpesa_payment(
 p_company_id uuid,
 p_payment_id uuid,
 p_transaction_code text
)
returns numeric
language plpgsql
security definer
set search_path to ''
as $function$
declare
 v_user uuid:=auth.uid();
 v_payment_hint public.payments%rowtype;
 v_payment public.payments%rowtype;
 v_sale public.sales%rowtype;
 v_purchase public.purchases%rowtype;
 v_new_paid numeric(14,2);
 v_other_pending numeric(14,2);
begin
 if v_user is null then raise exception 'Sign in required'; end if;
 if not public.has_company_permission(p_company_id,'payments.write') then
  raise exception 'You do not have permission to verify payments';
 end if;
 if coalesce(trim(p_transaction_code),'')='' then
  raise exception 'Enter the M-Pesa transaction code';
 end if;

 -- Read the payment link first without locking it. Lock its parent record before
 -- locking the payment, matching the order used by manual payments and refunds.
 select * into v_payment_hint
 from public.payments
 where id=p_payment_id and company_id=p_company_id and method='mpesa';
 if not found then raise exception 'M-Pesa payment not found'; end if;

 if v_payment_hint.sale_id is not null then
  select * into v_sale
  from public.sales
  where id=v_payment_hint.sale_id and company_id=p_company_id
  for update;
  if not found or v_sale.sale_status<>'completed' then
   raise exception 'Linked sale not found';
  end if;
 elsif v_payment_hint.purchase_id is not null then
  select * into v_purchase
  from public.purchases
  where id=v_payment_hint.purchase_id and company_id=p_company_id
  for update;
  if not found then raise exception 'Linked purchase not found'; end if;
 else
  raise exception 'Payment is not linked to a sale or purchase';
 end if;

 select * into v_payment
 from public.payments
 where id=p_payment_id
   and company_id=p_company_id
   and method='mpesa'
   and status='pending'
   and sale_id is not distinct from v_payment_hint.sale_id
   and purchase_id is not distinct from v_payment_hint.purchase_id
 for update;
 if not found then raise exception 'Pending M-Pesa payment not found'; end if;

 -- Transaction codes are globally unique in the payments table.
 if exists(
  select 1 from public.payments
  where method='mpesa'
    and upper(btrim(reference))=upper(btrim(p_transaction_code))
    and id<>p_payment_id
 ) then
  raise exception 'This M-Pesa code has already been used';
 end if;

 if v_payment.sale_id is not null then
  select coalesce(sum(amount),0) into v_other_pending
  from public.payments
  where sale_id=v_sale.id and company_id=p_company_id
    and status='pending' and id<>p_payment_id;
  if v_payment.amount>v_sale.total-v_sale.amount_paid-v_other_pending then
   raise exception 'Pending payment exceeds the remaining balance';
  end if;
  v_new_paid:=v_sale.amount_paid+v_payment.amount;
  update public.payments
  set reference=upper(btrim(p_transaction_code)),status='completed',
      paid_at=now(),received_by=v_user
  where id=p_payment_id;
  update public.sales
  set amount_paid=v_new_paid,
      payment_status=case
       when v_new_paid>=total then 'paid'
       when v_new_paid>0 then 'partial'
       else 'unpaid'
      end
  where id=v_sale.id;
  insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
  values(p_company_id,v_user,'payment.mpesa.verified','sale',v_sale.id,
   jsonb_build_object('payment_id',p_payment_id,
    'transaction_code',upper(btrim(p_transaction_code)),
    'amount',v_payment.amount));
  return greatest(v_sale.total-v_new_paid-v_other_pending,0);
 else
  select coalesce(sum(amount),0) into v_other_pending
  from public.payments
  where purchase_id=v_purchase.id and company_id=p_company_id
    and status='pending' and id<>p_payment_id;
  if v_payment.amount>v_purchase.total-v_purchase.amount_paid-v_other_pending then
   raise exception 'Pending amount exceeds outstanding purchase balance';
  end if;
  v_new_paid:=v_purchase.amount_paid+v_payment.amount;
  update public.payments
  set reference=upper(btrim(p_transaction_code)),status='completed',
      paid_at=now(),received_by=v_user
  where id=p_payment_id;
  update public.purchases
  set amount_paid=v_new_paid
  where id=v_purchase.id;
  insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
  values(p_company_id,v_user,'payment.mpesa.verified','purchase',v_purchase.id,
   jsonb_build_object('payment_id',p_payment_id,
    'transaction_code',upper(btrim(p_transaction_code)),
    'amount',v_payment.amount));
  return greatest(v_purchase.total-v_new_paid-v_other_pending,0);
 end if;
end;
$function$;
