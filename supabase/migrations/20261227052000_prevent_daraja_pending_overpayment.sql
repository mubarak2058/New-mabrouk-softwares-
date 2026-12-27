CREATE OR REPLACE FUNCTION public.complete_daraja_payment(
  p_checkout_request_id text,
  p_result_code integer,
  p_result_desc text,
  p_amount numeric DEFAULT NULL::numeric,
  p_receipt text DEFAULT NULL::text,
  p_phone text DEFAULT NULL::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare
  v_payment_hint public.payments%rowtype;
  v_payment public.payments%rowtype;
  v_sale public.sales%rowtype;
  v_other_pending numeric(14,2):=0;
  v_digits text;
  v_callback_digits text;
begin
  if coalesce(trim(p_checkout_request_id),'')='' then
    raise exception 'Checkout request ID is required';
  end if;

  -- Resolve the parent without locking, then lock sale before payment.
  select * into v_payment_hint
  from public.payments
  where daraja_checkout_request_id=trim(p_checkout_request_id)
    and method='mpesa';
  if not found then
    raise exception 'Daraja payment request was not found';
  end if;
  if v_payment_hint.sale_id is null then
    raise exception 'Daraja payment is not linked to a sale';
  end if;

  select * into v_sale
  from public.sales
  where id=v_payment_hint.sale_id
    and company_id=v_payment_hint.company_id
  for update;
  if not found or v_sale.sale_status<>'completed' then
    raise exception 'Linked sale was not found';
  end if;

  select * into v_payment
  from public.payments
  where id=v_payment_hint.id
    and daraja_checkout_request_id=trim(p_checkout_request_id)
    and company_id=v_payment_hint.company_id
    and sale_id=v_sale.id
    and method='mpesa'
  for update;
  if not found then
    raise exception 'Daraja payment request was not found';
  end if;

  if v_payment.status='completed' then
    if upper(coalesce(v_payment.reference,''))=upper(coalesce(trim(p_receipt),'')) then
      return jsonb_build_object('ok',true,'already_processed',true,'sale_id',v_payment.sale_id);
    end if;
    raise exception 'This Daraja request has already been completed';
  end if;

  if v_payment.status<>'pending' then
    return jsonb_build_object('ok',false,'status',v_payment.status,'message','Payment is no longer pending');
  end if;

  if coalesce(p_result_code,-1)<>0 then
    update public.payments
      set status='failed',daraja_result_code=p_result_code,
          daraja_result_desc=left(coalesce(p_result_desc,'Daraja payment failed'),500),
          daraja_callback_at=now()
    where id=v_payment.id;
    return jsonb_build_object('ok',false,'status','failed','message',coalesce(p_result_desc,'Daraja payment failed'));
  end if;

  if p_amount is null or round(p_amount,2)<>round(v_payment.amount,2) then
    raise exception 'Daraja callback amount does not match the requested payment';
  end if;
  if coalesce(trim(p_receipt),'')='' then
    raise exception 'Daraja receipt number is missing';
  end if;

  v_digits:=regexp_replace(coalesce(v_payment.daraja_phone,''),'[^0-9]','','g');
  v_callback_digits:=regexp_replace(coalesce(p_phone,''),'[^0-9]','','g');
  if v_digits<>'' and v_callback_digits<>'' and v_digits<>v_callback_digits then
    raise exception 'Daraja callback phone number does not match the requested phone';
  end if;

  if exists(select 1 from public.payments
    where method='mpesa' and upper(btrim(coalesce(reference,'')))=upper(trim(p_receipt))
      and id<>v_payment.id) then
    raise exception 'This M-Pesa receipt number has already been used';
  end if;

  -- Include every other pending M-Pesa request before confirming this callback.
  -- The sale row lock serializes callbacks and manual payments for this invoice.
  select coalesce(sum(amount),0) into v_other_pending
  from public.payments
  where sale_id=v_sale.id
    and company_id=v_sale.company_id
    and status='pending'
    and id<>v_payment.id;

  if v_sale.amount_paid+v_other_pending+v_payment.amount>v_sale.total then
    raise exception 'Payment would exceed the remaining sale balance after other pending M-Pesa requests';
  end if;

  update public.payments set
    reference=upper(trim(p_receipt)),
    status='completed',
    paid_at=now(),
    daraja_result_code=0,
    daraja_result_desc=left(coalesce(p_result_desc,'Success'),500),
    daraja_callback_at=now()
  where id=v_payment.id;

  update public.sales set
    amount_paid=amount_paid+v_payment.amount,
    payment_status=case
      when amount_paid+v_payment.amount>=total then 'paid'
      when amount_paid+v_payment.amount>0 then 'partial'
      else 'unpaid' end
  where id=v_sale.id;

  insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
  values(v_payment.company_id,v_payment.received_by,'payment.mpesa.daraja.confirmed','sale',v_sale.id,
    jsonb_build_object('payment_id',v_payment.id,'receipt',upper(trim(p_receipt)),
      'amount',v_payment.amount,'phone',v_payment.daraja_phone,
      'checkout_request_id',v_payment.daraja_checkout_request_id));

  return jsonb_build_object('ok',true,'already_processed',false,'sale_id',v_sale.id,
    'company_id',v_sale.company_id,'invoice_number',v_sale.invoice_number,
    'amount_paid',v_sale.amount_paid+v_payment.amount,'sale_total',v_sale.total,
    'payment_amount',v_payment.amount);
end;
$function$;

REVOKE ALL ON FUNCTION public.complete_daraja_payment(text,integer,text,numeric,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.complete_daraja_payment(text,integer,text,numeric,text,text) TO service_role;