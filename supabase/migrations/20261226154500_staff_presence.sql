-- Staff presence: short-lived session heartbeats used by the owner-facing Users monitor.
create table if not exists public.staff_presence (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  session_key uuid not null,
  session_started_at timestamptz not null default now(),
  last_seen timestamptz not null default now(),
  active_page text not null default 'Other',
  device_label text not null default 'Unknown device',
  created_at timestamptz not null default now(),
  constraint staff_presence_session_unique unique (company_id, user_id, session_key),
  constraint staff_presence_page_length check (char_length(active_page) between 1 and 80),
  constraint staff_presence_device_length check (char_length(device_label) between 1 and 40)
);

create index if not exists staff_presence_company_last_seen_idx
  on public.staff_presence (company_id, last_seen desc);

create index if not exists staff_presence_user_last_seen_idx
  on public.staff_presence (user_id, last_seen desc);

alter table public.staff_presence enable row level security;

revoke all on table public.staff_presence from anon, public;
grant select, insert, update, delete on table public.staff_presence to authenticated;

drop policy if exists staff_presence_read_team on public.staff_presence;
create policy staff_presence_read_team
  on public.staff_presence for select
  to authenticated
  using (public.has_company_permission(company_id, 'users.read'));

drop policy if exists staff_presence_insert_self on public.staff_presence;
create policy staff_presence_insert_self
  on public.staff_presence for insert
  to authenticated
  with check (
    user_id = (select auth.uid())
    and public.is_company_member(company_id)
  );

drop policy if exists staff_presence_update_self on public.staff_presence;
create policy staff_presence_update_self
  on public.staff_presence for update
  to authenticated
  using (
    user_id = (select auth.uid())
    and public.is_company_member(company_id)
  )
  with check (
    user_id = (select auth.uid())
    and public.is_company_member(company_id)
  );

drop policy if exists staff_presence_delete_self on public.staff_presence;
create policy staff_presence_delete_self
  on public.staff_presence for delete
  to authenticated
  using (
    user_id = (select auth.uid())
    and public.is_company_member(company_id)
  );

comment on table public.staff_presence is
  'Short-lived staff session heartbeats. A session is considered online when last_seen is within 75 seconds.';
