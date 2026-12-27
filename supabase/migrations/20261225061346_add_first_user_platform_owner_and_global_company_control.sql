CREATE TABLE IF NOT EXISTS public.platform_admins (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.platform_admins ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.platform_admins FROM anon;
GRANT SELECT ON TABLE public.platform_admins TO authenticated;

CREATE OR REPLACE FUNCTION public.is_platform_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.platform_admins pa
    WHERE pa.user_id = (SELECT auth.uid())
  );
$function$;

REVOKE ALL ON FUNCTION public.is_platform_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_platform_admin() TO authenticated;

DROP POLICY IF EXISTS platform_admin_read_self ON public.platform_admins;
CREATE POLICY platform_admin_read_self
ON public.platform_admins
FOR SELECT
TO authenticated
USING (public.is_platform_admin());

CREATE OR REPLACE FUNCTION public.assign_first_platform_admin()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('mabrouk-platform-first-admin', 0));
  IF NOT EXISTS (SELECT 1 FROM public.platform_admins) THEN
    INSERT INTO public.platform_admins(user_id) VALUES (NEW.id)
    ON CONFLICT (user_id) DO NOTHING;
  END IF;
  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.assign_first_platform_admin() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS on_auth_user_platform_owner ON auth.users;
CREATE TRIGGER on_auth_user_platform_owner
AFTER INSERT ON auth.users
FOR EACH ROW
EXECUTE FUNCTION public.assign_first_platform_admin();

DROP POLICY IF EXISTS platform_admin_read_all_companies ON public.companies;
CREATE POLICY platform_admin_read_all_companies
ON public.companies
FOR SELECT
TO authenticated
USING (public.is_platform_admin());

CREATE OR REPLACE FUNCTION public.platform_company_overview()
RETURNS TABLE (
  company_id uuid,
  company_name text,
  company_status text,
  country text,
  currency character,
  created_at timestamptz,
  member_count bigint,
  product_count bigint,
  sales_count bigint
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF NOT public.is_platform_admin() THEN
    RAISE EXCEPTION 'Platform owner access required';
  END IF;

  RETURN QUERY
  SELECT
    c.id,
    c.name,
    c.status,
    c.country,
    c.currency,
    c.created_at,
    (SELECT count(*) FROM public.company_memberships m WHERE m.company_id = c.id),
    (SELECT count(*) FROM public.products p WHERE p.company_id = c.id),
    (SELECT count(*) FROM public.sales s WHERE s.company_id = c.id)
  FROM public.companies c
  ORDER BY c.created_at DESC;
END;
$function$;

REVOKE ALL ON FUNCTION public.platform_company_overview() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.platform_company_overview() TO authenticated;

CREATE OR REPLACE FUNCTION public.set_company_status(
  p_company_id uuid,
  p_status text
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_name text;
  v_user uuid := auth.uid();
BEGIN
  IF v_user IS NULL OR NOT public.is_platform_admin() THEN
    RAISE EXCEPTION 'Platform owner access required';
  END IF;
  IF p_status NOT IN ('active', 'pending', 'suspended') THEN
    RAISE EXCEPTION 'Invalid company status';
  END IF;

  UPDATE public.companies
  SET status = p_status, updated_at = now()
  WHERE id = p_company_id
  RETURNING name INTO v_name;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Company not found';
  END IF;

  INSERT INTO public.audit_logs(
    company_id, actor_id, action, entity_type, entity_id, details
  )
  VALUES (
    p_company_id, v_user, 'platform.company.status_changed',
    'company', p_company_id,
    jsonb_build_object('company_name', v_name, 'status', p_status)
  );

  RETURN p_status;
END;
$function$;

REVOKE ALL ON FUNCTION public.set_company_status(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_company_status(uuid, text) TO authenticated;