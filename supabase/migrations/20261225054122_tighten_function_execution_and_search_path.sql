
revoke execute on function public.create_company(text,char,text,text) from public, anon;
revoke execute on function public.is_company_member(uuid) from public, anon;
revoke execute on function public.has_company_permission(uuid,text) from public, anon;
revoke execute on function public.handle_new_user() from public, anon, authenticated;
grant execute on function public.create_company(text,char,text,text) to authenticated;
grant execute on function public.is_company_member(uuid) to authenticated;
grant execute on function public.has_company_permission(uuid,text) to authenticated;
alter function public.set_updated_at() set search_path = public;
