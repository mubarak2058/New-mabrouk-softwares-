begin;
alter table public.audit_logs add column if not exists actor_name text;
update public.audit_logs a set actor_name=coalesce(nullif(p.full_name,''),nullif(p.email,''),'Former staff member') from public.profiles p where a.actor_id=p.id and a.actor_name is null;
alter table public.audit_logs drop constraint if exists audit_logs_actor_id_fkey;
alter table public.audit_logs add constraint audit_logs_actor_id_fkey foreign key (actor_id) references auth.users(id) on delete set null;
commit;