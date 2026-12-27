
create unique index if not exists payments_company_mpesa_reference_unique
on public.payments(company_id,reference)
where method='mpesa' and reference is not null and btrim(reference)<>'';

create or replace function public.complete_pos_sale(
 p_company_id uuid,p_invoice_number text,p_customer_id uuid,p_customer_name text,
 p_items jsonb,p_payment_method text,p_amount_paid numeric,p_notes text,p_payment_reference text default null
) returns uuid language plpgsql security definer set search_path = ''
as $function$
declare
 v_user uuid:=auth.uid();v_sale_id uuid;v_subtotal numeric(14,2):=0;v_total numeric(14,2):=0;
 v_change numeric(14,2):=0;v_item jsonb;v_product public.products%rowtype;
 v_qty numeric(14,3);v_price numeric(14,2);v_line numeric(14,2);v_paid numeric(14,2);
 v_recorded_paid numeric(14,2);v_method text:=lower(trim(p_payment_method));
begin
 if v_user is null then raise exception 'Sign in required'; end if;
 if not public.has_company_permission(p_company_id,'sales.write') then raise exception 'You do not have permission to make sales'; end if;
 if coalesce(trim(p_invoice_number),'')='' then raise exception 'Invoice number is required'; end if;
 if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items)=0 then raise exception 'Cart is empty'; end if;
 if v_method not in ('cash','mpesa','card','bank','credit','other') then raise exception 'Invalid payment method'; end if;
 if p_customer_id is not null and not exists(select 1 from public.customers c where c.id=p_customer_id and c.company_id=p_company_id) then
   raise exception 'Customer does not belong to this company';
 end if;
 if exists(select 1 from jsonb_array_elements(p_items) e group by (e->>'product_id') having count(*)>1) then
   raise exception 'Cart contains duplicate product lines. Combine quantities before checkout';
 end if;
 perform pg_advisory_xact_lock(hashtextextended(p_company_id::text||':'||trim(p_invoice_number),0));
 if exists(select 1 from public.sales where company_id=p_company_id and invoice_number=trim(p_invoice_number)) then raise exception 'Invoice number already exists'; end if;

 for v_item in
   select e.value from jsonb_array_elements(p_items) e
   join public.products p on p.id=(e.value->>'product_id')::uuid and p.company_id=p_company_id
   order by p.id
 loop
   select * into v_product from public.products where id=(v_item->>'product_id')::uuid and company_id=p_company_id and is_active=true for update;
   if not found then raise exception 'A product is unavailable'; end if;
   v_qty:=(v_item->>'quantity')::numeric;
   if v_qty is null or v_qty<=0 then raise exception 'Invalid quantity for %',v_product.name; end if;
   if v_product.stock_qty<v_qty then raise exception 'Insufficient stock for %. Available: %',v_product.name,v_product.stock_qty; end if;
   v_price:=coalesce(nullif(v_item->>'unit_price','')::numeric,v_product.selling_price);
   if v_price<0 then raise exception 'Invalid selling price'; end if;
   v_subtotal:=v_subtotal+round(v_qty*v_price,2);
 end loop;
 if (select count(*) from jsonb_array_elements(p_items)) <>
    (select count(*) from jsonb_array_elements(p_items) e join public.products p on p.id=(e.value->>'product_id')::uuid and p.company_id=p_company_id and p.is_active=true)
 then raise exception 'One or more products are no longer available'; end if;

 v_total:=round(v_subtotal,2);
 v_paid:=least(greatest(coalesce(p_amount_paid,0),0),v_total);
 v_recorded_paid:=case when v_method='mpesa' or v_method='credit' then 0 else v_paid end;
 v_change:=case when v_method='cash' then greatest(coalesce(p_amount_paid,0)-v_total,0) else 0 end;

 insert into public.sales(company_id,invoice_number,customer_id,customer_name,salesperson_id,
   subtotal,total,amount_paid,change_amount,payment_status,sale_status,sold_at,notes)
 values(p_company_id,trim(p_invoice_number),p_customer_id,nullif(trim(p_customer_name),''),
   v_user,v_subtotal,v_total,v_recorded_paid,v_change,
   case when v_recorded_paid=0 then 'unpaid' when v_recorded_paid<v_total then 'partial' else 'paid' end,
   'completed',now(),p_notes)
 returning id into v_sale_id;

 for v_item in select e.value from jsonb_array_elements(p_items) e order by (e.value->>'product_id')
 loop
   select * into v_product from public.products where id=(v_item->>'product_id')::uuid and company_id=p_company_id for update;
   v_qty:=(v_item->>'quantity')::numeric;
   v_price:=coalesce(nullif(v_item->>'unit_price','')::numeric,v_product.selling_price);
   v_line:=round(v_qty*v_price,2);
   insert into public.sale_items(company_id,sale_id,product_id,product_name,sku,quantity,unit_price,unit_cost,line_total)
   values(p_company_id,v_sale_id,v_product.id,v_product.name,v_product.sku,v_qty,v_price,v_product.cost_price,v_line);
   update public.products set stock_qty=stock_qty-v_qty,updated_at=now() where id=v_product.id;
   insert into public.stock_movements(company_id,product_id,movement_type,quantity_change,unit_cost,reference_type,reference_id,created_by)
   values(p_company_id,v_product.id,'sale',-v_qty,v_product.cost_price,'sale',v_sale_id,v_user);
 end loop;
 if v_method='mpesa' and v_paid>0 then
   insert into public.payments(company_id,sale_id,method,amount,reference,status,paid_at,received_by)
   values(p_company_id,v_sale_id,'mpesa',v_paid,nullif(trim(p_payment_reference),''),'pending',now(),v_user);
 elsif v_method<>'credit' and v_recorded_paid>0 then
   insert into public.payments(company_id,sale_id,method,amount,status,paid_at,received_by)
   values(p_company_id,v_sale_id,v_method,v_recorded_paid,'completed',now(),v_user);
 end if;
 insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
 values(p_company_id,v_user,'pos.sale.completed','sale',v_sale_id,
 jsonb_build_object('invoice_number',p_invoice_number,'total',v_total,'method',v_method,'mpesa_pending',v_method='mpesa'));
 return v_sale_id;
end;
$function$;

revoke all on function public.complete_pos_sale(uuid,text,uuid,text,jsonb,text,numeric,text) from public,anon,authenticated;
revoke all on function public.complete_pos_sale(uuid,text,uuid,text,jsonb,text,numeric,text,text) from public,anon;
grant execute on function public.complete_pos_sale(uuid,text,uuid,text,jsonb,text,numeric,text,text) to authenticated;

create or replace function public.verify_mpesa_payment(
 p_company_id uuid,p_payment_id uuid,p_transaction_code text
) returns numeric language plpgsql security definer set search_path = ''
as $function$
declare v_user uuid:=auth.uid();v_payment public.payments%rowtype;v_sale public.sales%rowtype;v_new_paid numeric(14,2);
begin
 if v_user is null then raise exception 'Sign in required'; end if;
 if not public.has_company_permission(p_company_id,'payments.write') then raise exception 'You do not have permission to verify payments'; end if;
 if coalesce(trim(p_transaction_code),'')='' then raise exception 'Enter the M-Pesa transaction code'; end if;
 select * into v_payment from public.payments where id=p_payment_id and company_id=p_company_id and method='mpesa' and status='pending' for update;
 if not found then raise exception 'Pending M-Pesa payment not found'; end if;
 if exists(select 1 from public.payments where company_id=p_company_id and method='mpesa' and reference=upper(trim(p_transaction_code)) and id<>p_payment_id) then
   raise exception 'This M-Pesa code has already been used';
 end if;
 if v_payment.sale_id is null then raise exception 'This M-Pesa payment is not linked to a sale'; end if;
 select * into v_sale from public.sales where id=v_payment.sale_id and company_id=p_company_id for update;
 if not found then raise exception 'Linked sale not found'; end if;
 if v_payment.amount>v_sale.total-v_sale.amount_paid then raise exception 'Pending amount exceeds the outstanding sale balance'; end if;
 v_new_paid:=v_sale.amount_paid+v_payment.amount;
 update public.payments set reference=upper(trim(p_transaction_code)),status='completed',paid_at=now(),received_by=v_user where id=p_payment_id;
 update public.sales set amount_paid=v_new_paid,
   payment_status=case when v_new_paid>=total then 'paid' when v_new_paid>0 then 'partial' else 'unpaid' end
 where id=v_sale.id;
 insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
 values(p_company_id,v_user,'payment.mpesa.verified','payment',p_payment_id,
 jsonb_build_object('sale_id',v_sale.id,'transaction_code',upper(trim(p_transaction_code)),'amount',v_payment.amount));
 return greatest(v_sale.total-v_new_paid,0);
end;
$function$;
revoke all on function public.verify_mpesa_payment(uuid,uuid,text) from public,anon;
grant execute on function public.verify_mpesa_payment(uuid,uuid,text) to authenticated;

create or replace function public.process_full_refund(p_company_id uuid,p_sale_id uuid,p_reason text default null)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare v_user uuid:=auth.uid();v_sale public.sales%rowtype;v_refund_id uuid;v_item record;v_refunded numeric(14,2);
begin
 if v_user is null then raise exception 'Sign in required'; end if;
 if not public.has_company_permission(p_company_id,'refunds.write') then raise exception 'You do not have permission to process refunds'; end if;
 select * into v_sale from public.sales where id=p_sale_id and company_id=p_company_id for update;
 if not found or v_sale.sale_status<>'completed' then raise exception 'Completed sale not found'; end if;
 select coalesce(sum(amount),0) into v_refunded from public.refunds where sale_id=p_sale_id and company_id=p_company_id;
 if v_refunded>0 or v_sale.payment_status='refunded' then raise exception 'This sale has already been refunded'; end if;
 insert into public.refunds(company_id,sale_id,amount,reason,refunded_by,refunded_at)
 values(p_company_id,p_sale_id,v_sale.total,p_reason,v_user,now()) returning id into v_refund_id;
 for v_item in select product_id,quantity,unit_cost from public.sale_items
   where sale_id=p_sale_id and company_id=p_company_id and product_id is not null order by product_id
 loop
   update public.products set stock_qty=stock_qty+v_item.quantity,updated_at=now()
   where id=v_item.product_id and company_id=p_company_id;
   insert into public.stock_movements(company_id,product_id,movement_type,quantity_change,unit_cost,reference_type,reference_id,created_by,notes)
   values(p_company_id,v_item.product_id,'return',v_item.quantity,v_item.unit_cost,'refund',v_refund_id,v_user,'Restocked from full refund');
 end loop;
 update public.sales set sale_status='refunded',payment_status='refunded' where id=p_sale_id;
 update public.payments set status='reversed' where sale_id=p_sale_id and company_id=p_company_id and status in ('completed','pending');
 insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
 values(p_company_id,v_user,'sale.refunded','sale',p_sale_id,jsonb_build_object('refund_id',v_refund_id,'amount',v_sale.total,'reason',p_reason));
 return v_refund_id;
end;
$function$;
