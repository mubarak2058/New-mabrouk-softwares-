
create unique index if not exists company_memberships_company_user_unique
on public.company_memberships(company_id,user_id);
create unique index if not exists sales_company_invoice_unique
on public.sales(company_id,invoice_number);
create unique index if not exists purchases_company_invoice_unique
on public.purchases(company_id,invoice_number)
where invoice_number is not null and btrim(invoice_number)<>'';
