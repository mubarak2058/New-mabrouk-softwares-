-- Reject access to cash sessions whose original cashier account has been removed.
-- IS DISTINCT FROM treats NULL as a different owner instead of accidentally allowing access.

CREATE OR REPLACE FUNCTION public.record_cash_movement(
 p_company_id uuid,p_session_id uuid,p_direction text,p_category text,p_amount numeric,p_description text DEFAULT NULL
)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE u uuid:=auth.uid(); s public.cash_sessions%rowtype; n text; mid uuid;
 d text:=lower(trim(coalesce(p_direction,''))); c text:=lower(trim(coalesce(p_category,'')));
BEGIN
 IF u IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 IF NOT public.has_company_permission(p_company_id,'cash.read') OR NOT public.has_company_permission(p_company_id,'pos.till.open') THEN
  RAISE EXCEPTION 'You do not have permission to record cash movements'; END IF;
 IF p_amount IS NULL OR p_amount<=0 OR p_amount>999999999 THEN RAISE EXCEPTION 'Enter a valid amount greater than zero'; END IF;
 IF d NOT IN('in','out') THEN RAISE EXCEPTION 'Choose cash in or cash out'; END IF;
 IF c NOT IN('cash_top_up','cash_drop','refund','other') THEN RAISE EXCEPTION 'Choose a valid cash movement category'; END IF;
 IF d='in' AND c NOT IN('cash_top_up','other') THEN RAISE EXCEPTION 'Choose a cash-in category'; END IF;
 IF d='out' AND c NOT IN('cash_drop','refund','other') THEN RAISE EXCEPTION 'Choose a cash-out category'; END IF;
 SELECT * INTO s FROM public.cash_sessions WHERE company_id=p_company_id AND id=p_session_id FOR UPDATE;
 IF NOT FOUND OR s.status<>'open' THEN RAISE EXCEPTION 'This cash till is already closed'; END IF;
 IF s.opened_by IS DISTINCT FROM u THEN RAISE EXCEPTION 'Only the cashier who opened this till can record its cash movements'; END IF;
 SELECT coalesce(nullif(trim(full_name),''),nullif(trim(username),''),'Staff') INTO n FROM public.profiles WHERE id=u;
 INSERT INTO public.cash_movements(company_id,session_id,direction,category,amount,description,created_by,created_by_name)
 VALUES(p_company_id,p_session_id,d,c,round(p_amount,2),nullif(left(trim(coalesce(p_description,'')),250),''),u,coalesce(n,'Staff'))
 RETURNING id INTO mid;
 INSERT INTO public.audit_logs(company_id,actor_id,actor_name,action,entity_type,entity_id,details)
 VALUES(p_company_id,u,coalesce(n,'Staff'),'cash_till.movement_recorded','cash_movement',mid,
 jsonb_build_object('session_id',p_session_id,'direction',d,'category',c,'amount',round(p_amount,2)));
 RETURN mid;
END;$function$;

CREATE OR REPLACE FUNCTION public.get_cash_session_summary(p_company_id uuid,p_session_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE s public.cash_sessions%rowtype;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 IF NOT public.has_company_permission(p_company_id,'cash.read') THEN RAISE EXCEPTION 'You do not have permission to view cash sessions'; END IF;
 SELECT * INTO s FROM public.cash_sessions WHERE company_id=p_company_id AND id=p_session_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Cash till session was not found'; END IF;
 IF s.opened_by IS DISTINCT FROM (SELECT auth.uid()) AND NOT public.has_company_permission(p_company_id,'pos.till.view_totals') THEN
  RAISE EXCEPTION 'You can only view your own cash till totals'; END IF;
 RETURN private.cash_session_totals(p_company_id,p_session_id,now());
END;$function$;

CREATE OR REPLACE FUNCTION public.close_cash_session(p_company_id uuid,p_session_id uuid,p_counted_cash numeric,p_notes text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE u uuid:=auth.uid(); s public.cash_sessions%rowtype; n text; ts timestamptz:=clock_timestamp(); summary jsonb; expected numeric(14,2); variance numeric(14,2);
BEGIN
 IF u IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 IF NOT public.has_company_permission(p_company_id,'cash.read') OR NOT public.has_company_permission(p_company_id,'pos.till.close') THEN
  RAISE EXCEPTION 'You do not have permission to close a cash till'; END IF;
 IF p_counted_cash IS NULL OR p_counted_cash<0 OR p_counted_cash>999999999 THEN RAISE EXCEPTION 'Enter a valid closing cash count'; END IF;
 SELECT * INTO s FROM public.cash_sessions WHERE company_id=p_company_id AND id=p_session_id FOR UPDATE;
 IF NOT FOUND OR s.status<>'open' THEN RAISE EXCEPTION 'This cash till is already closed'; END IF;
 IF s.opened_by IS DISTINCT FROM u AND NOT public.has_company_permission(p_company_id,'pos.till.view_totals') THEN
  RAISE EXCEPTION 'You can only close your own cash till'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_company_id::text||':'||s.opened_by::text||':cash-till',0));
 summary:=private.cash_session_totals(p_company_id,p_session_id,ts);
 expected:=coalesce((summary->>'expected_cash')::numeric,0); variance:=round(p_counted_cash-expected,2);
 SELECT coalesce(nullif(trim(full_name),''),nullif(trim(username),''),'Staff') INTO n FROM public.profiles WHERE id=u;
 UPDATE public.cash_sessions SET status='closed',closed_at=ts,closed_by=u,closed_by_name=coalesce(n,'Staff'),
 counted_cash=round(p_counted_cash,2),expected_cash=expected,variance=variance,
 closing_note=nullif(left(trim(coalesce(p_notes,'')),250),'')
 WHERE company_id=p_company_id AND id=p_session_id AND status='open';
 IF NOT FOUND THEN RAISE EXCEPTION 'Cash till was closed by another user'; END IF;
 INSERT INTO public.audit_logs(company_id,actor_id,actor_name,action,entity_type,entity_id,details)
 VALUES(p_company_id,u,coalesce(n,'Staff'),'cash_till.closed','cash_session',p_session_id,
 jsonb_build_object('expected_cash',expected,'counted_cash',round(p_counted_cash,2),'variance',variance));
 RETURN summary||jsonb_build_object('status','closed','closed_at',ts,'closed_by',u,'closed_by_name',coalesce(n,'Staff'),
 'expected_cash',expected,'counted_cash',round(p_counted_cash,2),'variance',variance);
END;$function$;
