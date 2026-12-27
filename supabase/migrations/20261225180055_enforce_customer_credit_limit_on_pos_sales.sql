
CREATE OR REPLACE FUNCTION public.complete_pos_sale(
 p_company_id uuid,
 p_invoice_number text,
 p_customer_id uuid,
 p_customer_name text,
 p_items jsonb,
 p_payment_method text,
 p_amount_paid numeric,
 p_notes text DEFAULT NULL::text,
 p_payment_reference text DEFAULT NULL::text,
 p_discount numeric DEFAULT 0,
 p_split_payments jsonb DEFAULT NULL::jsonb
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare
 v_user uuid:=auth.uid();v_sale_id uuid;v_product public.products%rowtype;v_item jsonb;v_tender jsonb;
 v_subtotal numeric(14,2):=0;v_discount numeric(14,2):=0;v_total numeric(14,2):=0;
 v_completed_paid numeric(14,2):=0;v_pending_paid numeric(14,2):=0;v_paid numeric(14,2):=0;
 v_change numeric(14,2):=0;v_qty numeric(14,3);v_price numeric(14,2);v_line numeric(14,2);
 v_tender_amount numeric(14,2);v_tender_method text;v_method text:=lower(trim(p_payment_method));
 v_credit_limit numeric(14,2):=0;v_existing_balance numeric(14,2):=0;v_new_balance numeric(14,2):=0;
begin
 if v_user is null then raise exception 'Sign in required'; end if;
 if not public.has_company_permission(p_company_id,'sales.write') then raise exception 'You do not have permission to make sales'; end if;
 if coalesce(trim(p_invoice_number),'')='' then raise exception 'Invoice number is required'; end if;
 if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items)=0 then raise exception 'Cart is empty'; end if;
 if v_method not in ('cash','mpesa','card','bank','credit','other','split') then raise exception 'Invalid payment method'; end if;
 if v_method='credit' and p_customer_id is null then raise exception 'Select a customer before recording customer credit'; end if;
 if p_customer_id is not null then
  select c.credit_limit into v_credit_limit
  from public.customers c
  where c.id=p_customer_id and c.company_id=p_company_id
  for update;
  if not found then raise exception 'Customer does not belong to this company'; end if;
 end if;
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

 -- A positive customer limit caps all unpaid exposure, not only sales labelled "credit".
 -- Pending M-Pesa is deliberately not treated as settled until its verification succeeds.
 if p_customer_id is not null and coalesce(v_credit_limit,0)>0 then
  select coalesce(sum(greatest(s.total-s.amount_paid,0)),0)
   into v_existing_balance
  from public.sales s
  where s.company_id=p_company_id
    and s.customer_id=p_customer_id
    and lower(coalesce(s.sale_status,'completed')) not in ('void','refunded','cancelled');
  v_existing_balance:=round(v_existing_balance,2);
  v_new_balance:=round(v_total-v_completed_paid,2);
  if v_existing_balance+v_new_balance>v_credit_limit then
   raise exception 'Customer credit limit exceeded. Limit: %, existing outstanding: %, new unpaid amount: %, available credit: %',
    v_credit_limit,v_existing_balance,v_new_balance,greatest(v_credit_limit-v_existing_balance,0);
  end if;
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
