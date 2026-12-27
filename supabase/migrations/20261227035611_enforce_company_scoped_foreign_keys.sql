-- Enforce that linked rows always belong to the same company.
-- Existing data was checked first; all 13 relationships had zero company mismatches.
-- Preserve the previous ON DELETE behaviour, including nulling only the linked ID.

CREATE UNIQUE INDEX IF NOT EXISTS products_company_id_id_uidx
  ON public.products (company_id, id);
CREATE UNIQUE INDEX IF NOT EXISTS sales_company_id_id_uidx
  ON public.sales (company_id, id);
CREATE UNIQUE INDEX IF NOT EXISTS purchases_company_id_id_uidx
  ON public.purchases (company_id, id);
CREATE UNIQUE INDEX IF NOT EXISTS customers_company_id_id_uidx
  ON public.customers (company_id, id);
CREATE UNIQUE INDEX IF NOT EXISTS suppliers_company_id_id_uidx
  ON public.suppliers (company_id, id);
CREATE UNIQUE INDEX IF NOT EXISTS savings_accounts_company_id_id_uidx
  ON public.savings_accounts (company_id, id);

ALTER TABLE public.customer_message_outbox
  ADD CONSTRAINT customer_message_outbox_company_sale_fk
  FOREIGN KEY (company_id, sale_id)
  REFERENCES public.sales (company_id, id)
  ON DELETE CASCADE NOT VALID;

ALTER TABLE public.payments
  ADD CONSTRAINT payments_company_purchase_fk
  FOREIGN KEY (company_id, purchase_id)
  REFERENCES public.purchases (company_id, id)
  ON DELETE SET NULL (purchase_id) NOT VALID;

ALTER TABLE public.payments
  ADD CONSTRAINT payments_company_sale_fk
  FOREIGN KEY (company_id, sale_id)
  REFERENCES public.sales (company_id, id)
  ON DELETE SET NULL (sale_id) NOT VALID;

ALTER TABLE public.purchase_items
  ADD CONSTRAINT purchase_items_company_product_fk
  FOREIGN KEY (company_id, product_id)
  REFERENCES public.products (company_id, id)
  ON DELETE SET NULL (product_id) NOT VALID;

ALTER TABLE public.purchase_items
  ADD CONSTRAINT purchase_items_company_purchase_fk
  FOREIGN KEY (company_id, purchase_id)
  REFERENCES public.purchases (company_id, id)
  ON DELETE CASCADE NOT VALID;

ALTER TABLE public.purchases
  ADD CONSTRAINT purchases_company_supplier_fk
  FOREIGN KEY (company_id, supplier_id)
  REFERENCES public.suppliers (company_id, id)
  ON DELETE SET NULL (supplier_id) NOT VALID;

ALTER TABLE public.refunds
  ADD CONSTRAINT refunds_company_sale_fk
  FOREIGN KEY (company_id, sale_id)
  REFERENCES public.sales (company_id, id)
  ON DELETE RESTRICT NOT VALID;

ALTER TABLE public.sale_items
  ADD CONSTRAINT sale_items_company_product_fk
  FOREIGN KEY (company_id, product_id)
  REFERENCES public.products (company_id, id)
  ON DELETE SET NULL (product_id) NOT VALID;

ALTER TABLE public.sale_items
  ADD CONSTRAINT sale_items_company_sale_fk
  FOREIGN KEY (company_id, sale_id)
  REFERENCES public.sales (company_id, id)
  ON DELETE CASCADE NOT VALID;

ALTER TABLE public.sales
  ADD CONSTRAINT sales_company_customer_fk
  FOREIGN KEY (company_id, customer_id)
  REFERENCES public.customers (company_id, id)
  ON DELETE SET NULL (customer_id) NOT VALID;

ALTER TABLE public.savings_accounts
  ADD CONSTRAINT savings_accounts_company_customer_fk
  FOREIGN KEY (company_id, customer_id)
  REFERENCES public.customers (company_id, id)
  ON DELETE SET NULL (customer_id) NOT VALID;

ALTER TABLE public.savings_transactions
  ADD CONSTRAINT savings_transactions_company_account_fk
  FOREIGN KEY (company_id, savings_account_id)
  REFERENCES public.savings_accounts (company_id, id)
  ON DELETE RESTRICT NOT VALID;

ALTER TABLE public.stock_movements
  ADD CONSTRAINT stock_movements_company_product_fk
  FOREIGN KEY (company_id, product_id)
  REFERENCES public.products (company_id, id)
  ON DELETE RESTRICT NOT VALID;

ALTER TABLE public.customer_message_outbox
  VALIDATE CONSTRAINT customer_message_outbox_company_sale_fk;
ALTER TABLE public.payments
  VALIDATE CONSTRAINT payments_company_purchase_fk;
ALTER TABLE public.payments
  VALIDATE CONSTRAINT payments_company_sale_fk;
ALTER TABLE public.purchase_items
  VALIDATE CONSTRAINT purchase_items_company_product_fk;
ALTER TABLE public.purchase_items
  VALIDATE CONSTRAINT purchase_items_company_purchase_fk;
ALTER TABLE public.purchases
  VALIDATE CONSTRAINT purchases_company_supplier_fk;
ALTER TABLE public.refunds
  VALIDATE CONSTRAINT refunds_company_sale_fk;
ALTER TABLE public.sale_items
  VALIDATE CONSTRAINT sale_items_company_product_fk;
ALTER TABLE public.sale_items
  VALIDATE CONSTRAINT sale_items_company_sale_fk;
ALTER TABLE public.sales
  VALIDATE CONSTRAINT sales_company_customer_fk;
ALTER TABLE public.savings_accounts
  VALIDATE CONSTRAINT savings_accounts_company_customer_fk;
ALTER TABLE public.savings_transactions
  VALIDATE CONSTRAINT savings_transactions_company_account_fk;
ALTER TABLE public.stock_movements
  VALIDATE CONSTRAINT stock_movements_company_product_fk;

ALTER TABLE public.customer_message_outbox
  DROP CONSTRAINT customer_message_outbox_sale_id_fkey;
ALTER TABLE public.payments
  DROP CONSTRAINT payments_purchase_id_fkey,
  DROP CONSTRAINT payments_sale_id_fkey;
ALTER TABLE public.purchase_items
  DROP CONSTRAINT purchase_items_product_id_fkey,
  DROP CONSTRAINT purchase_items_purchase_id_fkey;
ALTER TABLE public.purchases
  DROP CONSTRAINT purchases_supplier_id_fkey;
ALTER TABLE public.refunds
  DROP CONSTRAINT refunds_sale_id_fkey;
ALTER TABLE public.sale_items
  DROP CONSTRAINT sale_items_product_id_fkey,
  DROP CONSTRAINT sale_items_sale_id_fkey;
ALTER TABLE public.sales
  DROP CONSTRAINT sales_customer_id_fkey;
ALTER TABLE public.savings_accounts
  DROP CONSTRAINT savings_accounts_customer_id_fkey;
ALTER TABLE public.savings_transactions
  DROP CONSTRAINT savings_transactions_savings_account_id_fkey;
ALTER TABLE public.stock_movements
  DROP CONSTRAINT stock_movements_product_id_fkey;
