
create or replace function public.complete_pos_sale(
 p_company_id uuid,
 p_invoice_number text,
 p_customer_id uuid,
 p_customer_name text,
 p_items jsonb,
 p_payment_method text,
 p_amount_paid numeric,
 p_notes text default null
) returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
 v_user uuid := auth.uid();
 v_sale_id uuid;
 v_subtotal numeric(14,2) := 0;
 v_total numeric(14,2) := 0;
 v_change numeric(14,2) := 0;
 v_item jsonb;
 v_product public.products%rowtype;
 v_qty numeric(14,3);
 v_price numeric(14,2);
 v_line numeric(14,2);
 v_paid numeric(14,2);
 v_method text := lower(trim(p_payment_method));
begin
 if v_user is null then raise exception 'Sign in required'; end if;
 if not public.has_company_permission(p_company_id,'sales.write') then raise exception 'You do not have permission to make sales'; end if;
 if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items)=0 then raise exception 'Cart is empty'; end if;
 if v_method not in ('cash','mpesa','card','bank','split','credit','other') then raise exception 'Invalid payment method'; end if;
 if exists(select 1 from public.sales where company_id=p_company_id and invoice_number=trim(p_invoice_number)) then raise exception 'Invoice number already exists'; end if;

 for v_item in select value from jsonb_array_elements(p_items)
 loop
   select * into v_product from public.products
   where id=(v_item->>'product_id')::uuid and company_id=p_company_id and is_active=true
   for update;
   if not found then raise exception 'A product is unavailable'; end if;
   v_qty := (v_item->>'quantity')::numeric;
   if v_qty <= 0 then raise exception 'Invalid quantity for %',v_product.name; end if;
   if v_product.stock_qty < v_qty then raise exception 'Insufficient stock for %. Available: %',v_product.name,v_product.stock_qty; end if;
   v_price := coalesce(nullif(v_item->>'unit_price','')::numeric,v_product.selling_price);
   if v_price < 0 then raise exception 'Invalid selling price'; end if;
   v_line := round(v_qty*v_price,2);
   v_subtotal := v_subtotal+v_line;
 end loop;

 v_total := round(v_subtotal,2);
 v_paid := greatest(coalesce(p_amount_paid,0),0);
 if v_method='credit' then v_paid:=0; end if;
 if v_paid < v_total and v_method <> 'credit' then raise exception 'Payment is less than sale total. Use Credit or record full payment'; end if;
 v_change := greatest(v_paid-v_total,0);

 insert into public.sales(company_id,invoice_number,customer_id,customer_name,salesperson_id,
   subtotal,total,amount_paid,change_amount,payment_status,sale_status,sold_at,notes)
 values(p_company_id,trim(p_invoice_number),p_customer_id,nullif(trim(p_customer_name),''),
   v_user,v_subtotal,v_total,least(v_paid,v_total),v_change,
   case when v_method='credit' then 'unpaid' else 'paid' end,'completed',now(),p_notes)
 returning id into v_sale_id;

 for v_item in select value from jsonb_array_elements(p_items)
 loop
   select * into v_product from public.products
   where id=(v_item->>'product_id')::uuid and company_id=p_company_id
   for update;
   v_qty := (v_item->>'quantity')::numeric;
   v_price := coalesce(nullif(v_item->>'unit_price','')::numeric,v_product.selling_price);
   v_line := round(v_qty*v_price,2);
   insert into public.sale_items(company_id,sale_id,product_id,product_name,sku,quantity,unit_price,unit_cost,line_total)
   values(p_company_id,v_sale_id,v_product.id,v_product.name,v_product.sku,v_qty,v_price,v_product.cost_price,v_line);
   update public.products set stock_qty=stock_qty-v_qty,updated_at=now() where id=v_product.id;
   insert into public.stock_movements(company_id,product_id,movement_type,quantity_change,unit_cost,reference_type,reference_id,created_by)
   values(p_company_id,v_product.id,'sale',-v_qty,v_product.cost_price,'sale',v_sale_id,v_user);
 end loop;

 if v_paid>0 then
   insert into public.payments(company_id,sale_id,method,amount,status,paid_at,received_by)
   values(p_company_id,v_sale_id,case when v_method='split' then 'other' else v_method end,least(v_paid,v_total),'completed',now(),v_user);
 end if;
 insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
 values(p_company_id,v_user,'pos.sale.completed','sale',v_sale_id,
   jsonb_build_object('invoice_number',p_invoice_number,'total',v_total,'payment_method',v_method));
 return v_sale_id;
end;
$$;
revoke all on function public.complete_pos_sale(uuid,text,uuid,text,jsonb,text,numeric,text) from public,anon;
grant execute on function public.complete_pos_sale(uuid,text,uuid,text,jsonb,text,numeric,text) to authenticated;
