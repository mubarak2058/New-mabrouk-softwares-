-- Keep audit history append-only for normal application users.
-- Business RPCs run with their own guarded SECURITY DEFINER permissions
-- and remain responsible for writing audit events.

drop policy if exists audit_logs_insert on public.audit_logs;
drop policy if exists audit_logs_update on public.audit_logs;
drop policy if exists audit_logs_delete on public.audit_logs;

revoke insert, update, delete on table public.audit_logs from anon, authenticated;
grant select on table public.audit_logs to authenticated;
