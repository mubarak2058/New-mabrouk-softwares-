
alter table public.profiles add column if not exists email text;
create unique index if not exists company_memberships_company_user_unique
on public.company_memberships(company_id,user_id);

create or replace function public.sync_auth_profile()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
 insert into public.profiles(id,email,full_name)
 values(new.id,new.email,coalesce(nullif(trim(new.raw_user_meta_data->>'full_name'),''),''))
 on conflict(id) do update set email=excluded.email,
   full_name=case when excluded.full_name<>'' then excluded.full_name else public.profiles.full_name end,
   updated_at=now();
 return new;
end;
$function$;

drop trigger if exists on_auth_user_profile_sync on auth.users;
create trigger on_auth_user_profile_sync
after insert or update of email, raw_user_meta_data on auth.users
for each row execute function public.sync_auth_profile();

drop policy if exists profiles_company_member_read on public.profiles;
create policy profiles_company_member_read on public.profiles
for select to authenticated
using (
 id=(select auth.uid()) or exists(
   select 1 from public.company_memberships m
   where m.user_id=profiles.id and m.status in ('active','invited')
     and public.has_company_permission(m.company_id,'users.read')
 )
);

revoke all on function public.sync_auth_profile() from public,anon,authenticated;
