-- Add indexes for the new company-scoped foreign keys.
-- These support joins and parent-row updates/deletes without changing data.
CREATE INDEX IF NOT EXISTS customer_message_outbox_company_sale_idx
  ON public.customer_message_outbox (company_id, sale_id);
CREATE INDEX IF NOT EXISTS payments_company_purchase_idx
  ON public.payments (company_id, purchase_id);
CREATE INDEX IF NOT EXISTS payments_company_sale_idx
  ON public.payments (company_id, sale_id);
CREATE INDEX IF NOT EXISTS purchase_items_company_product_idx
  ON public.purchase_items (company_id, product_id);
CREATE INDEX IF NOT EXISTS purchase_items_company_purchase_idx
  ON public.purchase_items (company_id, purchase_id);
CREATE INDEX IF NOT EXISTS purchases_company_supplier_idx
  ON public.purchases (company_id, supplier_id);
CREATE INDEX IF NOT EXISTS refunds_company_sale_idx
  ON public.refunds (company_id, sale_id);
CREATE INDEX IF NOT EXISTS sale_items_company_product_idx
  ON public.sale_items (company_id, product_id);
CREATE INDEX IF NOT EXISTS sale_items_company_sale_idx
  ON public.sale_items (company_id, sale_id);
CREATE INDEX IF NOT EXISTS sales_company_customer_idx
  ON public.sales (company_id, customer_id);
CREATE INDEX IF NOT EXISTS savings_accounts_company_customer_idx
  ON public.savings_accounts (company_id, customer_id);
CREATE INDEX IF NOT EXISTS savings_transactions_company_account_idx
  ON public.savings_transactions (company_id, savings_account_id);
CREATE INDEX IF NOT EXISTS stock_movements_company_product_idx
  ON public.stock_movements (company_id, product_id);
