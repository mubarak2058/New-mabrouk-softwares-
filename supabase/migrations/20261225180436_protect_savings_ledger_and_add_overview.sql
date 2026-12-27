
-- Keep account numbers unique within each company (blank values remain optional).
create unique index if not exists savings_accounts_company_account_number_unique
on public.savings_accounts(company_id, lower(btrim(account_number)))
where nullif(btrim(account_number),'') is not null;

-- A savings account may only link to a customer from the same company.
create or replace function public.validate_savings_customer_company()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
 if new.customer_id is not null and not exists (
  select 1 from public.customers c
  where c.id=new.customer_id and c.company_id=new.company_id
 ) then
  raise exception 'The selected customer does not belong to this company';
 end if;
 return new;
end;
$function$;
revoke all on function public.validate_savings_customer_company() from public, anon, authenticated;
drop trigger if exists validate_savings_customer_company on public.savings_accounts;
create trigger validate_savings_customer_company
before insert or update of company_id,customer_id on public.savings_accounts
for each row execute function public.validate_savings_customer_company();

-- New accounts must start at zero. Only the trusted savings posting function may change balances.
create or replace function public.guard_savings_account_balance()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
 if tg_op='INSERT' and coalesce(new.balance,0)<>0 then
  raise exception 'New savings accounts must start with a zero balance. Record an opening deposit instead.';
 end if;
 if tg_op='UPDATE' and new.balance is distinct from old.balance and current_user<>'postgres' then
  raise exception 'Savings balances can only be changed through a recorded savings transaction';
 end if;
 return new;
end;
$function$;
revoke all on function public.guard_savings_account_balance() from public, anon, authenticated;
drop trigger if exists guard_savings_account_balance on public.savings_accounts;
create trigger guard_savings_account_balance
before insert or update of balance on public.savings_accounts
for each row execute function public.guard_savings_account_balance();

-- Keep account creation, but prevent direct edits/deletes that could bypass the transaction ledger.
drop policy if exists savings_accounts_update on public.savings_accounts;
drop policy if exists savings_accounts_delete on public.savings_accounts;
drop policy if exists savings_transactions_insert on public.savings_transactions;
drop policy if exists savings_transactions_update on public.savings_transactions;
drop policy if exists savings_transactions_delete on public.savings_transactions;

drop policy if exists savings_accounts_insert on public.savings_accounts;
create policy savings_accounts_insert
on public.savings_accounts
for insert to authenticated
with check (
 public.has_company_permission(company_id,'savings.write')
 and status='active'
 and balance=0
);

-- Full-company lifetime totals, protected by the caller's normal RLS policies.
create or replace function public.savings_overview(p_company_id uuid)
returns table(
 active_accounts bigint,
 total_balance numeric,
 total_deposits numeric,
 total_withdrawals numeric
)
language sql
stable
security invoker
set search_path = ''
as $function$
 select
  coalesce(a.account_count,0)::bigint,
  coalesce(a.balance_total,0)::numeric,
  coalesce(t.deposit_total,0)::numeric,
  coalesce(t.withdrawal_total,0)::numeric
 from (
  select count(*) as account_count,coalesce(sum(balance),0) as balance_total
  from public.savings_accounts
  where company_id=p_company_id and status='active'
 ) a
 cross join (
  select
   coalesce(sum(amount) filter(where transaction_type='deposit'),0) as deposit_total,
   coalesce(sum(amount) filter(where transaction_type='withdrawal'),0) as withdrawal_total
  from public.savings_transactions
  where company_id=p_company_id
 ) t;
$function$;
revoke all on function public.savings_overview(uuid) from public,anon;
grant execute on function public.savings_overview(uuid) to authenticated;
