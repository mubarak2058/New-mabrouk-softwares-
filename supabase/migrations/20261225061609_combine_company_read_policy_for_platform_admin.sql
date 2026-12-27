DROP POLICY IF EXISTS platform_admin_read_all_companies ON public.companies;
DROP POLICY IF EXISTS company_member_read ON public.companies;
CREATE POLICY company_member_read
ON public.companies
FOR SELECT
TO authenticated
USING (public.is_company_member(id) OR public.is_platform_admin());