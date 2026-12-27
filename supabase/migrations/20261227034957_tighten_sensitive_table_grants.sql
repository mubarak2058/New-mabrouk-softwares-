-- Tighten direct table grants without changing any rows, policies, or application data.
-- The messaging Edge Function uses service_role for queue processing.
REVOKE ALL ON TABLE public.customer_message_outbox FROM anon;
REVOKE UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
  ON TABLE public.customer_message_outbox FROM authenticated;
GRANT SELECT, INSERT ON TABLE public.customer_message_outbox TO authenticated;

-- Platform-admin membership is managed only by trusted database triggers/admin workflows.
REVOKE ALL ON TABLE public.platform_admins FROM anon, authenticated;
GRANT SELECT ON TABLE public.platform_admins TO authenticated;

-- Staff heartbeat requires only ordinary row operations, never table-level DDL privileges.
REVOKE ALL ON TABLE public.staff_presence FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE
  ON TABLE public.staff_presence TO authenticated;
