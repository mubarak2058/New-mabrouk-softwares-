
create or replace function public.customer_sales_summary(p_company_id uuid)
returns table(
 customer_id uuid,
 purchase_count bigint,
 total_spent numeric,
 amount_paid numeric,
 pending_amount numeric,
 outstanding_balance numeric,
 last_purchase timestamptz
)
language sql
stable
security invoker
set search_path = ''
as $function$
 with sale_rows as (
  select
   s.id,s.customer_id,s.total,s.amount_paid,s.sold_at,
   coalesce(sum(p.amount) filter(where lower(coalesce(p.status,''))='pending'),0)::numeric as pending_amount
  from public.sales s
  left join public.payments p on p.sale_id=s.id and p.company_id=s.company_id
  where s.company_id=p_company_id
   and s.customer_id is not null
   and lower(coalesce(s.sale_status,'completed')) not in ('void','refunded','cancelled')
  group by s.id,s.customer_id,s.total,s.amount_paid,s.sold_at
 )
 select
  c.id as customer_id,
  count(sr.id)::bigint as purchase_count,
  coalesce(sum(sr.total),0)::numeric as total_spent,
  coalesce(sum(sr.amount_paid),0)::numeric as amount_paid,
  coalesce(sum(sr.pending_amount),0)::numeric as pending_amount,
  coalesce(sum(greatest(sr.total-sr.amount_paid-sr.pending_amount,0)),0)::numeric as outstanding_balance,
  max(sr.sold_at) as last_purchase
 from public.customers c
 left join sale_rows sr on sr.customer_id=c.id
 where c.company_id=p_company_id
 group by c.id,c.name
 order by c.name,c.id;
$function$;
revoke all on function public.customer_sales_summary(uuid) from public, anon;
grant execute on function public.customer_sales_summary(uuid) to authenticated;
