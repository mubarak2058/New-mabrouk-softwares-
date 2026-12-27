CREATE OR REPLACE FUNCTION public.create_company(
  p_name text,
  p_currency character DEFAULT 'KES'::bpchar,
  p_phone text DEFAULT NULL::text,
  p_email text DEFAULT NULL::text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_company_id uuid;
  v_user uuid := auth.uid();
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'You must sign in first';
  END IF;
  IF NOT public.is_platform_admin() THEN
    RAISE EXCEPTION 'Only the platform owner can create company workspaces';
  END IF;
  IF p_name IS NULL OR char_length(trim(p_name)) < 2 THEN
    RAISE EXCEPTION 'Company name is required';
  END IF;

  INSERT INTO public.companies(name,currency,phone,email,created_by)
  VALUES(trim(p_name),upper(coalesce(p_currency,'KES')),nullif(trim(p_phone),''),nullif(lower(trim(p_email)),''),v_user)
  RETURNING id INTO v_company_id;

  INSERT INTO public.company_memberships(company_id,user_id,role,status)
  VALUES(v_company_id,v_user,'owner','active');

  INSERT INTO public.company_settings(company_id,receipt_footer)
  VALUES(v_company_id,'Thank you for shopping with us.');

  INSERT INTO public.audit_logs(company_id,actor_id,action,entity_type,entity_id,details)
  VALUES(v_company_id,v_user,'company.created','company',v_company_id,jsonb_build_object('name',trim(p_name)));

  RETURN v_company_id;
END;
$function$;