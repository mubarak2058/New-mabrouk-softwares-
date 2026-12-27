DROP POLICY IF EXISTS "Authenticated staff can report verified duplicate M-Pesa attemp"
ON public.mpesa_duplicate_alerts;

CREATE POLICY "Authenticated staff can report verified duplicate M-Pesa attemp"
ON public.mpesa_duplicate_alerts
FOR INSERT
TO authenticated
WITH CHECK (
  attempted_by = (SELECT auth.uid())
  AND EXISTS (
    SELECT 1
    FROM public.company_memberships m
    WHERE m.company_id = mpesa_duplicate_alerts.company_id
      AND m.user_id = (SELECT auth.uid())
      AND m.status = 'active'
  )
  AND EXISTS (
    SELECT 1
    FROM public.payments p
    WHERE p.company_id = mpesa_duplicate_alerts.company_id
      AND p.method = 'mpesa'
      AND p.reference IS NOT NULL
      AND btrim(p.reference) <> ''
      AND upper(btrim(p.reference)) = upper(btrim(mpesa_duplicate_alerts.transaction_code))
  )
);
