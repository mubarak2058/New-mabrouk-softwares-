
create or replace function public.has_company_permission(p_company_id uuid, p_permission text)
returns boolean language sql stable security definer set search_path = public
as $$
  select exists (
    select 1 from public.company_memberships m
    join public.companies c on c.id = m.company_id
    where m.company_id = p_company_id
      and m.user_id = (select auth.uid())
      and m.status = 'active' and c.status = 'active'
      and (
        m.role in ('owner','admin')
        or coalesce((m.permissions ->> p_permission)::boolean,
          case m.role
            when 'manager' then p_permission in (
              'products.read','products.write','customers.read','customers.write',
              'suppliers.read','suppliers.write','purchases.read','purchases.write',
              'sales.read','sales.write','payments.read','payments.write',
              'stock.read','stock.write','savings.read','savings.write',
              'expenses.read','expenses.write','refunds.read','refunds.write',
              'discounts.read','discounts.write','reports.read'
            )
            when 'cashier' then p_permission in (
              'products.read','customers.read','customers.write',
              'sales.read','sales.write','payments.read','payments.write'
            )
            when 'stock_controller' then p_permission in (
              'products.read','products.write','suppliers.read','suppliers.write',
              'purchases.read','purchases.write','stock.read','stock.write'
            )
            when 'accountant' then p_permission in (
              'products.read','customers.read','suppliers.read','purchases.read',
              'sales.read','payments.read','savings.read','expenses.read',
              'refunds.read','discounts.read','reports.read'
            )
            else false
          end
        )
      )
  );
$$;

do $$
declare item record;
begin
  for item in
    select * from (values
      ('products','products'),
      ('customers','customers'),
      ('suppliers','suppliers'),
      ('purchases','purchases'),
      ('purchase_items','purchases'),
      ('sales','sales'),
      ('sale_items','sales'),
      ('payments','payments'),
      ('stock_movements','stock'),
      ('savings_accounts','savings'),
      ('savings_transactions','savings'),
      ('expenses','expenses'),
      ('refunds','refunds'),
      ('discounts','discounts'),
      ('audit_logs','reports'),
      ('company_settings','settings')
    ) as mapping(table_name,module_name)
  loop
    execute format('drop policy if exists company_member_all on public.%I',item.table_name);
    execute format('create policy %I on public.%I for select to authenticated using (public.has_company_permission(company_id,%L))',
      item.table_name||'_read',item.table_name,item.module_name||'.read');
    execute format('create policy %I on public.%I for insert to authenticated with check (public.has_company_permission(company_id,%L))',
      item.table_name||'_insert',item.table_name,item.module_name||'.write');
    execute format('create policy %I on public.%I for update to authenticated using (public.has_company_permission(company_id,%L)) with check (public.has_company_permission(company_id,%L))',
      item.table_name||'_update',item.table_name,item.module_name||'.write',item.module_name||'.write');
    execute format('create policy %I on public.%I for delete to authenticated using (public.has_company_permission(company_id,%L))',
      item.table_name||'_delete',item.table_name,item.module_name||'.write');
  end loop;
end $$;
