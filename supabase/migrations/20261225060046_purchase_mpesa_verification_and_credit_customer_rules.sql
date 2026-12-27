
create or replace function public.complete_purchase(
 p_company_id uuid,p_supplier_id uuid,p_invoice_number text,p_items jsonb,
 p_amount_paid numeric default 0,p_payment_method text default 'cash',
 p_notes text default null,p_purchased_at timestamptz default now()
) returns uuid language plpgsql security definer set search_path = ''
as $function$
declare
 v_user uuid:=auth.uid();v_purchase_id uuid;v_item jsonb;v_product public.products%rowtype;
 v_qty numeric(14,3);v_cost numeric(14,2);v_line numeric(14,2);v_subtotal numeric(14,2):=0;
 v_paid numeric(14,2);v_recorded_paid numeric(14,2);v_method text:=lower(trim(coalesce(p_payment_method,'cash')));
begin
 if v_user is null then raise exception 'Sign in required'; end if;
 if not public.has_company_permission(p_company_id,'purchases.write') then raise exception 'You do not have permission to record purchases'; end if;
 if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items)=0 then raise exception 'Purchase has no items'; end if;
 if v_method not in ('cash','card','bank','credit','other','mpesa') then raise exception 'Invalid supplier payment method'; end if;
 if p_supplier_id is not null and not exists(select 1 from public.suppliers s where s.id=p_supplier_id and s.company_id=p_company_id) then raise exception 'Supplier does not belong to this company'; end if;
 if exists(select 1 from jsonb_array_elements(p_items) e group by (e->>'product_id') having count(*)>1) then raise exception 'Purchase contains duplicate product lines'; end if;
 if coalesce(trim(p_invoice_number),'')<>'' then
  perform pg_advisory_xact_lock(hashtextextended(p_company_id::text||':purchase:'||trim(p_invoice_number),0));
  if exists(select 1 from public.purchases where company_id=p_company_id and invoice_number=trim(p_invoice_number)) then raise exception 'Purchase invoice already exists'; end if;
 end if;
 for v_item in
  select e.value from jsonb_array_elements(p_items) e
  join public.products p on p.id=(e.value->>'product_id')::uuid and p.company_id=p_company_id
  order by p.id
 loop
  select * into v_product from public.products where id=(v_item->>'product_id')::uuid and company_id=p_company_id and is_active=true for update;
  if not found then raise exception 'A purchased product is unavailable'; end if;
  v_qty:=(v_item->>'quantity')::numeric;v_cost:=(v_item->>'unit_cost')::numeric;
  if v_qty is null or v_qty<=0 or v_cost is null or v_cost<0 then raise exception 'Invalid quantity or purchase cost'; end if;
  v_subtotal:=v_subtotal+round(v_qty*v_cost,2);
 end loop;
 if (select count(*) from jsonb_array_elements(p_items)) <>
    (select count(*) from jsonb_array_elements(p_items) e join public.products p
      on p.id=(e.value->>'product_id')::uuid and p.company_id=p_company_id and p.is_active=true)
 then raise exception 'One or more purchased products are no longer available'; end if;
 v_subtotal:=round(v_subtotal,2);
 v_paid:=least(greatest(coalesce(p_amount_paid,0),0),v_subtotal);
 v_recorded_paid:=case when v_method in ('credit','mpesa') then 0 else v_paid end;
 insert into public.purchases(company_id,supplier_id,invoice_number,status,subtotal,discount,total,amount_paid,purchased_at,notes,created_by)
 values(p_company_id,p_supplier_id,nullif(trim(p_invoice_number),''),'received',v_subtotal,0,v_subtotal,v_recorded_paid,coalesce(p_purchased_at,now()),p_notes,v_user)
 returning id into v_purchase_id;
 for v_item in select value from jsonb_array_elements(p_items) order by (value->>'product_id')
 loop
  select * into v_product from public.products where id=(v_item->>'product_id')::uuid and company_id=p_company_id for update;
  v_qty:=(v_item->>'quantity')::numeric;v_cost:=(v_item->>'unit_cost')::numeric;v_line:=round(v_qty*v_cost,2);
  update public.products set cost_price=case when stock_qty+v_qty>0 then round(((stock_qty*cost_price)+(v_qty*v_cost))/(stock_qty+v_qty),2) else v_cost end,
    stock_qty=stock_qty+v_qty,updated_at=now() where id=v_product.id;
  insert into public.purchase_items(company_id,purchase_id,product_id,product_name,quantity,unit_cost,line_total)
  values(p_company_id,v_purchase_id,v_product.id,v_product.name,v_qty,v_cost,v_line);
  insert into public.stock_movements(company_id,product_id,movement_type,quantity_change,unit_cost,reference_type,reference_id,created_by)
  values(p_company_id,v_product.id,'purchase',v_qty,v_cost,'purchase',v_purchase_id,v_user);
 end loop;
 if v_paid>0 then
  insert into public.payments(company_id,purchase_id,method,amount,status,paid_at,received_by)
  values(p_company_id,v_purchase_id,v_method,v_paid,case when v_method='mpesa' then 'pending' else 'completed' end,now(),v_user);
 end if;
 insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
 values(p_company_id,v_user,'purchase.received','purchase',v_purchase_id,jsonb_build_object('invoice_number',p_invoice_number,'total',v_subtotal,'amount_paid',v_recorded_paid,'mpesa_pending',v_method='mpesa'));
 return v_purchase_id;
end;
$function$;

create or replace function public.verify_mpesa_payment(
 p_company_id uuid,p_payment_id uuid,p_transaction_code text
) returns numeric language plpgsql security definer set search_path = ''
as $function$
declare
 v_user uuid:=auth.uid();v_payment public.payments%rowtype;
 v_sale public.sales%rowtype;v_purchase public.purchases%rowtype;v_new_paid numeric(14,2);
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
  if v_payment.amount>v_sale.total-v_sale.amount_paid then raise exception 'Pending amount exceeds the outstanding sale balance'; end if;
  v_new_paid:=v_sale.amount_paid+v_payment.amount;
  update public.sales set amount_paid=v_new_paid,
    payment_status=case when v_new_paid>=total then 'paid' when v_new_paid>0 then 'partial' else 'unpaid' end
  where id=v_sale.id;
  insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
  values(p_company_id,v_user,'payment.mpesa.verified','sale',v_sale.id,
   jsonb_build_object('payment_id',p_payment_id,'transaction_code',upper(trim(p_transaction_code)),'amount',v_payment.amount));
  update public.payments set reference=upper(trim(p_transaction_code)),status='completed',paid_at=now(),received_by=v_user where id=p_payment_id;
  return greatest(v_sale.total-v_new_paid,0);
 elsif v_payment.purchase_id is not null then
  select * into v_purchase from public.purchases where id=v_payment.purchase_id and company_id=p_company_id for update;
  if not found then raise exception 'Linked purchase not found'; end if;
  if v_payment.amount>v_purchase.total-v_purchase.amount_paid then raise exception 'Pending amount exceeds the outstanding purchase balance'; end if;
  v_new_paid:=v_purchase.amount_paid+v_payment.amount;
  update public.purchases set amount_paid=v_new_paid where id=v_purchase.id;
  insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
  values(p_company_id,v_user,'payment.mpesa.verified','purchase',v_purchase.id,
   jsonb_build_object('payment_id',p_payment_id,'transaction_code',upper(trim(p_transaction_code)),'amount',v_payment.amount));
  update public.payments set reference=upper(trim(p_transaction_code)),status='completed',paid_at=now(),received_by=v_user where id=p_payment_id;
  return greatest(v_purchase.total-v_new_paid,0);
 else
  raise exception 'Payment is not linked to a sale or purchase';
 end if;
end;
$function$;

revoke all on function public.complete_purchase(uuid,uuid,text,jsonb,numeric,text,text,timestamptz) from public,anon;
revoke all on function public.verify_mpesa_payment(uuid,uuid,text) from public,anon;
grant execute on function public.complete_purchase(uuid,uuid,text,jsonb,numeric,text,text,timestamptz) to authenticated;
grant execute on function public.verify_mpesa_payment(uuid,uuid,text) to authenticated;

create or replace function public.complete_pos_sale(
 p_company_id uuid,p_invoice_number text,p_customer_id uuid,p_customer_name text,p_items jsonb,p_payment_method text,
 p_amount_paid numeric,p_notes text default null,p_payment_reference text default null,p_discount numeric default 0,p_split_payments jsonb default null
) returns uuid language plpgsql security definer set search_path = ''
as $function$
declare
 v_user uuid:=auth.uid();v_sale_id uuid;v_product public.products%rowtype;v_item jsonb;v_tender jsonb;
 v_subtotal numeric(14,2):=0;v_discount numeric(14,2):=0;v_total numeric(14,2):=0;
 v_completed_paid numeric(14,2):=0;v_pending_paid numeric(14,2):=0;v_paid numeric(14,2):=0;
 v_change numeric(14,2):=0;v_qty numeric(14,3);v_price numeric(14,2);v_line numeric(14,2);
 v_tender_amount numeric(14,2);v_tender_method text;v_method text:=lower(trim(p_payment_method));
begin
 if v_user is null then raise exception 'Sign in required'; end if;
 if not public.has_company_permission(p_company_id,'sales.write') then raise exception 'You do not have permission to make sales'; end if;
 if coalesce(trim(p_invoice_number),'')='' then raise exception 'Invoice number is required'; end if;
 if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items)=0 then raise exception 'Cart is empty'; end if;
 if v_method not in ('cash','mpesa','card','bank','credit','other','split') then raise exception 'Invalid payment method'; end if;
 if v_method='credit' and p_customer_id is null then raise exception 'Select a customer before recording customer credit'; end if;
 if p_customer_id is not null and not exists(select 1 from public.customers c where c.id=p_customer_id and c.company_id=p_company_id) then raise exception 'Customer does not belong to this company'; end if;
 if exists(select 1 from jsonb_array_elements(p_items) e group by (e->>'product_id') having count(*)>1) then raise exception 'Cart contains duplicate product lines. Combine quantities before checkout'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_company_id::text||':'||trim(p_invoice_number),0));
 if exists(select 1 from public.sales where company_id=p_company_id and invoice_number=trim(p_invoice_number)) then raise exception 'Invoice number already exists'; end if;
 for v_item in select e.value from jsonb_array_elements(p_items) e join public.products p on p.id=(e.value->>'product_id')::uuid and p.company_id=p_company_id order by p.id
 loop
  select * into v_product from public.products where id=(v_item->>'product_id')::uuid and company_id=p_company_id and is_active=true for update;
  if not found then raise exception 'A product is unavailable'; end if;
  v_qty:=(v_item->>'quantity')::numeric; if v_qty is null or v_qty<=0 then raise exception 'Invalid quantity for %',v_product.name; end if;
  if v_product.stock_qty<v_qty then raise exception 'Insufficient stock for %. Available: %',v_product.name,v_product.stock_qty; end if;
  v_price:=coalesce(nullif(v_item->>'unit_price','')::numeric,v_product.selling_price);
  if v_price<0 then raise exception 'Invalid selling price'; end if;
  v_line:=round(v_qty*v_price,2);v_subtotal:=v_subtotal+v_line;
 end loop;
 if (select count(*) from jsonb_array_elements(p_items)) <>
   (select count(*) from jsonb_array_elements(p_items) e join public.products p on p.id=(e.value->>'product_id')::uuid and p.company_id=p_company_id and p.is_active=true)
 then raise exception 'One or more products are no longer available'; end if;
 v_subtotal:=round(v_subtotal,2);v_discount:=round(coalesce(p_discount,0),2);
 if v_discount<0 or v_discount>v_subtotal then raise exception 'Discount cannot exceed the sale subtotal'; end if;
 v_total:=round(v_subtotal-v_discount,2);if v_total<=0 then raise exception 'Sale total must be greater than zero'; end if;
 if v_method='split' then
  if jsonb_typeof(p_split_payments) is distinct from 'array' or jsonb_array_length(p_split_payments)<2 then raise exception 'Add at least two payment lines for split tender'; end if;
  for v_tender in select value from jsonb_array_elements(p_split_payments)
  loop
   v_tender_method:=lower(trim(coalesce(v_tender->>'method','')));v_tender_amount:=(v_tender->>'amount')::numeric;
   if v_tender_method not in ('cash','mpesa','card','bank','other') then raise exception 'Invalid split payment method'; end if;
   if v_tender_amount is null or v_tender_amount<=0 then raise exception 'Each split payment amount must be greater than zero'; end if;
   v_paid:=v_paid+round(v_tender_amount,2);
   if v_tender_method='mpesa' then v_pending_paid:=v_pending_paid+round(v_tender_amount,2);else v_completed_paid:=v_completed_paid+round(v_tender_amount,2);end if;
  end loop;
  if round(v_paid,2)<>v_total then raise exception 'Split payment lines must add up exactly to the sale total'; end if;
 elsif v_method='credit' then v_completed_paid:=0;
 elsif v_method='mpesa' then
  v_paid:=coalesce(p_amount_paid,0);if v_paid<=0 or v_paid>v_total then raise exception 'Enter a valid M-Pesa payment amount up to the sale total'; end if;v_pending_paid:=v_paid;
 else
  v_paid:=coalesce(p_amount_paid,0);if v_paid<=0 then raise exception 'Enter the amount received or choose customer credit'; end if;
  if v_paid>v_total and v_method<>'cash' then raise exception 'Only cash payments can include change'; end if;
  v_completed_paid:=least(v_paid,v_total);if v_method='cash' then v_change:=greatest(v_paid-v_total,0);end if;
 end if;
 insert into public.sales(company_id,invoice_number,customer_id,customer_name,salesperson_id,subtotal,discount,total,amount_paid,change_amount,payment_status,sale_status,sold_at,notes)
 values(p_company_id,trim(p_invoice_number),p_customer_id,nullif(trim(p_customer_name),''),v_user,v_subtotal,v_discount,v_total,v_completed_paid,v_change,
  case when v_completed_paid=0 then 'unpaid' when v_completed_paid<v_total then 'partial' else 'paid' end,'completed',now(),p_notes)
 returning id into v_sale_id;
 for v_item in select e.value from jsonb_array_elements(p_items) e order by (e.value->>'product_id')
 loop
  select * into v_product from public.products where id=(v_item->>'product_id')::uuid and company_id=p_company_id for update;
  v_qty:=(v_item->>'quantity')::numeric;v_price:=coalesce(nullif(v_item->>'unit_price','')::numeric,v_product.selling_price);v_line:=round(v_qty*v_price,2);
  insert into public.sale_items(company_id,sale_id,product_id,product_name,sku,quantity,unit_price,unit_cost,discount,line_total)
  values(p_company_id,v_sale_id,v_product.id,v_product.name,v_product.sku,v_qty,v_price,v_product.cost_price,0,v_line);
  update public.products set stock_qty=stock_qty-v_qty,updated_at=now() where id=v_product.id;
  insert into public.stock_movements(company_id,product_id,movement_type,quantity_change,unit_cost,reference_type,reference_id,created_by)
  values(p_company_id,v_product.id,'sale',-v_qty,v_product.cost_price,'sale',v_sale_id,v_user);
 end loop;
 if v_method='split' then
  for v_tender in select value from jsonb_array_elements(p_split_payments)
  loop
   v_tender_method:=lower(trim(v_tender->>'method'));v_tender_amount:=round((v_tender->>'amount')::numeric,2);
   insert into public.payments(company_id,sale_id,method,amount,reference,status,paid_at,received_by)
   values(p_company_id,v_sale_id,v_tender_method,v_tender_amount,case when v_tender_method='mpesa' then nullif(upper(trim(coalesce(v_tender->>'reference',''))),'') else null end,
    case when v_tender_method='mpesa' then 'pending' else 'completed' end,now(),v_user);
  end loop;
 elsif v_method='mpesa' then
  insert into public.payments(company_id,sale_id,method,amount,reference,status,paid_at,received_by)
  values(p_company_id,v_sale_id,'mpesa',v_pending_paid,nullif(upper(trim(p_payment_reference)),''),'pending',now(),v_user);
 elsif v_method<>'credit' and v_completed_paid>0 then
  insert into public.payments(company_id,sale_id,method,amount,status,paid_at,received_by)
  values(p_company_id,v_sale_id,v_method,v_completed_paid,'completed',now(),v_user);
 end if;
 insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
 values(p_company_id,v_user,'pos.sale.completed','sale',v_sale_id,jsonb_build_object('invoice_number',p_invoice_number,'subtotal',v_subtotal,'discount',v_discount,'total',v_total,'completed_paid',v_completed_paid,'pending_mpesa',v_pending_paid,'payment_method',v_method));
 return v_sale_id;
end;
$function$;

revoke all on function public.complete_pos_sale(uuid,text,uuid,text,jsonb,text,numeric,text,text,numeric,jsonb) from public,anon;
grant execute on function public.complete_pos_sale(uuid,text,uuid,text,jsonb,text,numeric,text,text,numeric,jsonb) to authenticated;
