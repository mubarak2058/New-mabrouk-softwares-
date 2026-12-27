DROP POLICY IF EXISTS "Company members can queue customer messages"
ON public.customer_message_outbox;

CREATE POLICY "Company members can queue customer messages"
ON public.customer_message_outbox
FOR INSERT
TO authenticated
WITH CHECK (
  EXISTS (
    SELECT 1
    FROM public.company_memberships m
    WHERE m.company_id = customer_message_outbox.company_id
      AND m.user_id = (SELECT auth.uid())
      AND m.status = 'active'
  )
  AND EXISTS (
    SELECT 1
    FROM public.sales s
    WHERE s.id = customer_message_outbox.sale_id
      AND s.company_id = customer_message_outbox.company_id
  )
);
