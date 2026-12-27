
create or replace function public.adjust_stock(
 p_company_id uuid,p_product_id uuid,p_quantity_change numeric,p_unit_cost numeric default null,p_notes text default null
) returns numeric language plpgsql security definer set search_path = ''
as $function$
declare v_user uuid:=auth.uid(); v_product public.products%rowtype; v_next numeric(14,3);
begin
 if v_user is null then raise exception 'Sign in required'; end if;
 if not public.has_company_permission(p_company_id,'stock.write') then raise exception 'You do not have permission to adjust stock'; end if;
 if p_quantity_change is null or p_quantity_change=0 then raise exception 'Enter a non-zero stock adjustment'; end if;
 select * into v_product from public.products where id=p_product_id and company_id=p_company_id and is_active=true for update;
 if not found then raise exception 'Product not found'; end if;
 v_next:=v_product.stock_qty+p_quantity_change;
 if v_next<0 then raise exception 'Stock adjustment cannot make inventory negative'; end if;
 update public.products set stock_qty=v_next,
   cost_price=case when p_unit_cost is not null and p_unit_cost>=0 then p_unit_cost else cost_price end,
   updated_at=now() where id=p_product_id;
 insert into public.stock_movements(company_id,product_id,movement_type,quantity_change,unit_cost,reference_type,created_by,notes)
 values(p_company_id,p_product_id,'adjustment',p_quantity_change,
   coalesce(p_unit_cost,v_product.cost_price),'manual_adjustment',v_user,p_notes);
 insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
 values(p_company_id,v_user,'inventory.stock.adjusted','product',p_product_id,
   jsonb_build_object('change',p_quantity_change,'new_stock',v_next,'notes',p_notes));
 return v_next;
end;
$function$;

create or replace function public.process_full_refund(
 p_company_id uuid,p_sale_id uuid,p_reason text default null
) returns uuid language plpgsql security definer set search_path = ''
as $function$
declare
 v_user uuid:=auth.uid(); v_sale public.sales%rowtype; v_refund_id uuid; v_item record;
 v_refunded numeric(14,2);
begin
 if v_user is null then raise exception 'Sign in required'; end if;
 if not public.has_company_permission(p_company_id,'refunds.write') then raise exception 'You do not have permission to process refunds'; end if;
 select * into v_sale from public.sales where id=p_sale_id and company_id=p_company_id for update;
 if not found or v_sale.sale_status<>'completed' then raise exception 'Completed sale not found'; end if;
 select coalesce(sum(amount),0) into v_refunded from public.refunds where sale_id=p_sale_id and company_id=p_company_id;
 if v_refunded>0 or v_sale.payment_status='refunded' then raise exception 'This sale has already been refunded'; end if;
 insert into public.refunds(company_id,sale_id,amount,reason,refunded_by,refunded_at)
 values(p_company_id,p_sale_id,v_sale.total,p_reason,v_user,now()) returning id into v_refund_id;
 for v_item in select product_id,product_name,quantity,unit_cost from public.sale_items
   where sale_id=p_sale_id and company_id=p_company_id and product_id is not null
 loop
   update public.products set stock_qty=stock_qty+v_item.quantity,updated_at=now()
   where id=v_item.product_id and company_id=p_company_id;
   insert into public.stock_movements(company_id,product_id,movement_type,quantity_change,unit_cost,reference_type,reference_id,created_by,notes)
   values(p_company_id,v_item.product_id,'return',v_item.quantity,v_item.unit_cost,'refund',v_refund_id,v_user,'Restocked from full refund');
 end loop;
 update public.sales set sale_status='refunded',payment_status='refunded' where id=p_sale_id;
 update public.payments set status='reversed' where sale_id=p_sale_id and company_id=p_company_id and status='completed';
 insert into public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
 values(p_company_id,v_user,'sale.refunded','sale',p_sale_id,jsonb_build_object('refund_id',v_refund_id,'amount',v_sale.total,'reason',p_reason));
 return v_refund_id;
end;
$function$;

revoke all on function public.adjust_stock(uuid,uuid,numeric,numeric,text) from public,anon;
revoke all on function public.process_full_refund(uuid,uuid,text) from public,anon;
grant execute on function public.adjust_stock(uuid,uuid,numeric,numeric,text) to authenticated;
grant execute on function public.process_full_refund(uuid,uuid,text) to authenticated;
