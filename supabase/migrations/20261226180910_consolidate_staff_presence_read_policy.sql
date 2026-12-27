drop policy if exists staff_presence_read_self on public.staff_presence;
drop policy if exists staff_presence_read_team on public.staff_presence;

create policy staff_presence_read_self_or_team
  on public.staff_presence
  for select
  to authenticated
  using (
    user_id = (select auth.uid())
    or public.has_company_permission(company_id, 'users.read')
  );