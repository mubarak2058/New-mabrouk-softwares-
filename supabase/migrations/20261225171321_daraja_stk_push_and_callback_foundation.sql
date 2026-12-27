
alter table public.payments
  add column if not exists daraja_checkout_request_id text,
  add column if not exists daraja_merchant_request_id text,
  add column if not exists daraja_phone text,
  add column if not exists daraja_result_code integer,
  add column if not exists daraja_result_desc text,
  add column if not exists daraja_callback_at timestamptz;

create unique index if not exists payments_daraja_checkout_request_unique
  on public.payments(daraja_checkout_request_id)
  where daraja_checkout_request_id is not null;

create index if not exists payments_daraja_pending_idx
  on public.payments(company_id, status, daraja_checkout_request_id)
  where method='mpesa';

create or replace function public.complete_daraja_payment(
  p_checkout_request_id text,
  p_result_code integer,
  p_result_desc text,
  p_amount numeric default null,
  p_receipt text default null,
  p_phone text default null
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_payment public.payments%rowtype;
  v_sale public.sales%rowtype;
  v_digits text;
  v_callback_digits text;
begin
  if coalesce(trim(p_checkout_request_id),'')='' then
    raise exception 'Checkout request ID is required';
  end if;

  select * into v_payment
  from public.payments
  where daraja_checkout_request_id=trim(p_checkout_request_id)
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

  if v_payment.sale_id is null then
    raise exception 'Daraja payment is not linked to a sale';
  end if;

  select * into v_sale from public.sales
    where id=v_payment.sale_id and company_id=v_payment.company_id
    for update;
  if not found or v_sale.sale_status<>'completed' then
    raise exception 'Linked sale was not found';
  end if;
  if v_sale.amount_paid+v_payment.amount>v_sale.total then
    raise exception 'Payment would exceed the remaining sale balance';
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
$$;

revoke all on function public.complete_daraja_payment(text,integer,text,numeric,text,text) from public, anon, authenticated;
grant execute on function public.complete_daraja_payment(text,integer,text,numeric,text,text) to service_role;
