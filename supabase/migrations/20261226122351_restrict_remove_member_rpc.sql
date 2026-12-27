-- This RPC already checks auth.uid() and requires the active company owner.
-- Remove anonymous/public execution while preserving signed-in owner use from the app.
revoke execute on function public.remove_company_member(uuid, uuid) from public, anon;
grant execute on function public.remove_company_member(uuid, uuid) to authenticated;
