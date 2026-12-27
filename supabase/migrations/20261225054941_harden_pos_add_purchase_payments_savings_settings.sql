
create unique index if not exists sales_company_invoice_unique
on public.sales(company_id, invoice_number);

create unique index if not exists purchases_company_invoice_unique
on public.purchases(company_id, invoice_number)
where invoice_number is not null and btrim(invoice_number) <> '';

create index if not exists sales_company_sold_at_idx on public.sales(company_id, sold_at desc);
create index if not exists products_company_name_idx on public.products(company_id, name);
create index if not exists purchases_company_purchased_at_idx on public.purchases(company_id, purchased_at desc);
create index if not exists stock_movements_company_created_at_idx on public.stock_movements(company_id, created_at desc);
create index if not exists payments_company_paid_at_idx on public.payments(company_id, paid_at desc);
create index if not exists company_memberships_user_status_idx on public.company_memberships(user_id, status, company_id);

create or replace function public.complete_pos_sale(
 p_company_id uuid, p_invoice_number text, p_customer_id uuid, p_customer_name text,
 p_items jsonb, p_payment_method text, p_amount_paid numeric, p_notes text default null
) returns uuid language plpgsql security definer set search_path = ''
as $function$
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
 if coalesce(trim(p_invoice_number),'')='' then raise exception 'Invoice number is required'; end if;
 if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items)=0 then raise exception 'Cart is empty'; end if;
 if v_method not in ('cash','mpesa','card','bank','split','credit','other') then raise exception 'Invalid payment method'; end if;
 if p_customer_id is not null and not exists(select 1 from public.customers c where c.id=p_customer_id and c.company_id=p_company_id) then
   raise exception 'Customer does not belong to this company';
 end if;
 if exists(
   select 1 from jsonb_array_elements(p_items) e
   group by (e->>'product_id')
   having count(*)>1
 ) then raise exception 'Cart contains duplicate product lines. Combine quantities before checkout'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_company_id::text||':'||trim(p_invoice_number),0));
 if exists(select 1 from public.sales where company_id=p_company_id and invoice_number=trim(p_invoice_number)) then
   raise exception 'Invoice number already exists';
 end if;

 for v_item in select value from jsonb_array_elements(p_items)
 loop
   if coalesce(v_item->>'product_id','')='' then raise exception 'Invalid cart product'; end if;
   select * into v_product from public.products
   where id=(v_item->>'product_id')::uuid and company_id=p_company_id and is_active=true
   for update;
   if not found then raise exception 'A product is unavailable'; end if;
   v_qty := (v_item->>'quantity')::numeric;
   if v_qty is null or v_qty <= 0 then raise exception 'Invalid quantity for %',v_product.name; end if;
   if v_product.stock_qty < v_qty then raise exception 'Insufficient stock for %. Available: %',v_product.name,v_product.stock_qty; end if;
   v_price := coalesce(nullif(v_item->>'unit_price','')::numeric,v_product.selling_price);
   if v_price < 0 then raise exception 'Invalid selling price'; end if;
   v_line := round(v_qty*v_price,2);
   v_subtotal := v_subtotal+v_line;
 end loop;

 v_total := round(v_subtotal,2);
 v_paid := greatest(coalesce(p_amount_paid,0),0);
 if v_method='credit' and p_amount_paid is null then v_paid:=0; end if;
 v_change := greatest(v_paid-v_total,0);
 insert into public.sales(company_id,invoice_number,customer_id,customer_name,salesperson_id,
   subtotal,total,amount_paid,change_amount,payment_status,sale_status,sold_at,notes)
 values(p_company_id,trim(p_invoice_number),p_customer_id,nullif(trim(p_customer_name), ''),
   v_user,v_subtotal,v_total,least(v_paid,v_total),v_change,
   case when least(v_paid,v_total)=0 then 'unpaid' when least(v_paid,v_total)<v_total then 'partial' else 'paid' end,
   'completed',now(),p_notes)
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

 if least(v_paid,v_total)>0 then
   insert into public.payments(company_id,sale_id,method,amount,status,paid_at,received_by)
   values(p_company_id,v_sale_id,case when v_method='split' then 'other' else v_method end,
     least(v_paid,v_total),'completed',now(),v_user);
 end if;
 insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
 values(p_company_id,v_user,'pos.sale.completed','sale',v_sale_id,
   jsonb_build_object('invoice_number',p_invoice_number,'total',v_total,'amount_paid',least(v_paid,v_total),'payment_method',v_method));
 return v_sale_id;
end;
$function$;

create or replace function public.complete_purchase(
 p_company_id uuid, p_supplier_id uuid, p_invoice_number text,
 p_items jsonb, p_amount_paid numeric default 0, p_payment_method text default 'cash',
 p_notes text default null, p_purchased_at timestamptz default now()
) returns uuid language plpgsql security definer set search_path = ''
as $function$
declare
 v_user uuid := auth.uid();
 v_purchase_id uuid;
 v_item jsonb;
 v_product public.products%rowtype;
 v_qty numeric(14,3);
 v_cost numeric(14,2);
 v_line numeric(14,2);
 v_subtotal numeric(14,2):=0;
 v_paid numeric(14,2);
 v_method text:=lower(trim(coalesce(p_payment_method,'cash')));
begin
 if v_user is null then raise exception 'Sign in required'; end if;
 if not public.has_company_permission(p_company_id,'purchases.write') then raise exception 'You do not have permission to record purchases'; end if;
 if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items)=0 then raise exception 'Purchase has no items'; end if;
 if v_method not in ('cash','mpesa','card','bank','split','credit','other') then raise exception 'Invalid payment method'; end if;
 if p_supplier_id is not null and not exists(select 1 from public.suppliers s where s.id=p_supplier_id and s.company_id=p_company_id) then
   raise exception 'Supplier does not belong to this company';
 end if;
 if exists(select 1 from jsonb_array_elements(p_items) e group by (e->>'product_id') having count(*)>1) then
   raise exception 'Purchase has duplicate product lines. Combine quantities first';
 end if;
 if coalesce(trim(p_invoice_number),'')<>'' then
   perform pg_advisory_xact_lock(hashtextextended(p_company_id::text||':purchase:'||trim(p_invoice_number),0));
   if exists(select 1 from public.purchases where company_id=p_company_id and invoice_number=trim(p_invoice_number)) then
     raise exception 'Purchase invoice already exists';
   end if;
 end if;

 for v_item in select value from jsonb_array_elements(p_items)
 loop
   select * into v_product from public.products
   where id=(v_item->>'product_id')::uuid and company_id=p_company_id and is_active=true
   for update;
   if not found then raise exception 'A purchased product is unavailable'; end if;
   v_qty:=(v_item->>'quantity')::numeric;
   v_cost:=(v_item->>'unit_cost')::numeric;
   if v_qty is null or v_qty<=0 or v_cost is null or v_cost<0 then raise exception 'Invalid quantity or purchase cost'; end if;
   v_subtotal:=v_subtotal+round(v_qty*v_cost,2);
 end loop;

 v_subtotal:=round(v_subtotal,2);
 v_paid:=least(greatest(coalesce(p_amount_paid,0),0),v_subtotal);
 insert into public.purchases(company_id,supplier_id,invoice_number,status,subtotal,discount,total,amount_paid,purchased_at,notes,created_by)
 values(p_company_id,p_supplier_id,nullif(trim(p_invoice_number),''),'received',v_subtotal,0,v_subtotal,v_paid,coalesce(p_purchased_at,now()),p_notes,v_user)
 returning id into v_purchase_id;

 for v_item in select value from jsonb_array_elements(p_items)
 loop
   select * into v_product from public.products
   where id=(v_item->>'product_id')::uuid and company_id=p_company_id
   for update;
   v_qty:=(v_item->>'quantity')::numeric;
   v_cost:=(v_item->>'unit_cost')::numeric;
   v_line:=round(v_qty*v_cost,2);
   update public.products
   set cost_price=case when stock_qty+v_qty>0 then round(((stock_qty*cost_price)+(v_qty*v_cost))/(stock_qty+v_qty),2) else v_cost end,
       stock_qty=stock_qty+v_qty,updated_at=now()
   where id=v_product.id;
   insert into public.purchase_items(company_id,purchase_id,product_id,product_name,quantity,unit_cost,line_total)
   values(p_company_id,v_purchase_id,v_product.id,v_product.name,v_qty,v_cost,v_line);
   insert into public.stock_movements(company_id,product_id,movement_type,quantity_change,unit_cost,reference_type,reference_id,created_by)
   values(p_company_id,v_product.id,'purchase',v_qty,v_cost,'purchase',v_purchase_id,v_user);
 end loop;
 if v_paid>0 then
   insert into public.payments(company_id,purchase_id,method,amount,status,paid_at,received_by)
   values(p_company_id,v_purchase_id,case when v_method='split' then 'other' else v_method end,v_paid,'completed',now(),v_user);
 end if;
 insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
 values(p_company_id,v_user,'purchase.received','purchase',v_purchase_id,
   jsonb_build_object('invoice_number',p_invoice_number,'total',v_subtotal,'amount_paid',v_paid));
 return v_purchase_id;
end;
$function$;

create or replace function public.record_sale_payment(
 p_company_id uuid, p_sale_id uuid, p_method text, p_amount numeric, p_reference text default null
) returns numeric language plpgsql security definer set search_path = ''
as $function$
declare
 v_user uuid:=auth.uid();
 v_sale public.sales%rowtype;
 v_new_paid numeric(14,2);
 v_method text:=lower(trim(p_method));
begin
 if v_user is null then raise exception 'Sign in required'; end if;
 if not public.has_company_permission(p_company_id,'payments.write') then raise exception 'You do not have permission to record payments'; end if;
 if v_method not in ('cash','mpesa','card','bank','other') then raise exception 'Invalid payment method'; end if;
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

create or replace function public.post_savings_transaction(
 p_company_id uuid, p_savings_account_id uuid, p_transaction_type text, p_amount numeric,
 p_reference text default null, p_notes text default null
) returns numeric language plpgsql security definer set search_path = ''
as $function$
declare
 v_user uuid:=auth.uid();
 v_account public.savings_accounts%rowtype;
 v_new_balance numeric(14,2);
 v_type text:=lower(trim(p_transaction_type));
begin
 if v_user is null then raise exception 'Sign in required'; end if;
 if not public.has_company_permission(p_company_id,'savings.write') then raise exception 'You do not have permission to manage savings'; end if;
 if p_amount is null or p_amount<=0 then raise exception 'Amount must be greater than zero'; end if;
 if v_type not in ('deposit','withdrawal','adjustment') then raise exception 'Invalid savings transaction type'; end if;
 select * into v_account from public.savings_accounts
 where id=p_savings_account_id and company_id=p_company_id and status='active' for update;
 if not found then raise exception 'Savings account is unavailable'; end if;
 if v_type='withdrawal' and p_amount>v_account.balance then raise exception 'Withdrawal exceeds account balance'; end if;
 v_new_balance:=case when v_type='deposit' then v_account.balance+p_amount
  when v_type='withdrawal' then v_account.balance-p_amount else p_amount end;
 insert into public.savings_transactions(company_id,savings_account_id,transaction_type,amount,reference,notes,created_by)
 values(p_company_id,p_savings_account_id,v_type,p_amount,p_reference,p_notes,v_user);
 update public.savings_accounts set balance=v_new_balance where id=p_savings_account_id;
 insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
 values(p_company_id,v_user,'savings.'||v_type,'savings_account',p_savings_account_id,
   jsonb_build_object('amount',p_amount,'balance',v_new_balance));
 return v_new_balance;
end;
$function$;

create or replace function public.update_company_profile(
 p_company_id uuid, p_name text, p_phone text default null, p_email text default null, p_receipt_header text default null, p_receipt_footer text default null
) returns void language plpgsql security definer set search_path = ''
as $function$
declare v_user uuid:=auth.uid();
begin
 if v_user is null then raise exception 'Sign in required'; end if;
 if not public.has_company_permission(p_company_id,'settings.write') then raise exception 'You do not have permission to update settings'; end if;
 if trim(coalesce(p_name,''))='' then raise exception 'Company name is required'; end if;
 update public.companies set name=trim(p_name),phone=nullif(trim(p_phone),''),email=nullif(lower(trim(p_email)),''),updated_at=now()
 where id=p_company_id;
 if not found then raise exception 'Company not found'; end if;
 insert into public.company_settings(company_id,receipt_header,receipt_footer,updated_at)
 values(p_company_id,nullif(trim(p_receipt_header),''),nullif(trim(p_receipt_footer),''),now())
 on conflict(company_id) do update set receipt_header=excluded.receipt_header,receipt_footer=excluded.receipt_footer,updated_at=now();
 insert into public.audit_logs(company_id,actor_id,action,entity_type,details)
 values(p_company_id,v_user,'company.settings.updated','company',jsonb_build_object('name',trim(p_name)));
end;
$function$;

revoke all on function public.complete_pos_sale(uuid,text,uuid,text,jsonb,text,numeric,text) from public, anon;
revoke all on function public.complete_purchase(uuid,uuid,text,jsonb,numeric,text,text,timestamptz) from public, anon;
revoke all on function public.record_sale_payment(uuid,uuid,text,numeric,text) from public, anon;
revoke all on function public.post_savings_transaction(uuid,uuid,text,numeric,text,text) from public, anon;
revoke all on function public.update_company_profile(uuid,text,text,text,text,text) from public, anon;
grant execute on function public.complete_pos_sale(uuid,text,uuid,text,jsonb,text,numeric,text) to authenticated;
grant execute on function public.complete_purchase(uuid,uuid,text,jsonb,numeric,text,text,timestamptz) to authenticated;
grant execute on function public.record_sale_payment(uuid,uuid,text,numeric,text) to authenticated;
grant execute on function public.post_savings_transaction(uuid,uuid,text,numeric,text,text) to authenticated;
grant execute on function public.update_company_profile(uuid,text,text,text,text,text) to authenticated;

revoke all on function public.create_company(text,character,text,text) from public, anon;
revoke all on function public.has_company_permission(uuid,text) from public, anon;
revoke all on function public.is_company_member(uuid) from public, anon;
grant execute on function public.create_company(text,character,text,text) to authenticated;
grant execute on function public.has_company_permission(uuid,text) to authenticated;
grant execute on function public.is_company_member(uuid) to authenticated;
