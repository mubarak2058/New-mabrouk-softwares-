-- New MABROUK cash till sessions and company-scoped duplicate M-Pesa alert check.
-- Additive only: existing business records are retained.
CREATE TABLE IF NOT EXISTS public.cash_sessions (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 company_id uuid NOT NULL REFERENCES public.companies(id) ON DELETE CASCADE,
 opened_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
 opened_by_name text NOT NULL DEFAULT 'Staff',
 till_label text NOT NULL DEFAULT 'TILL 1',
 opening_float numeric(14,2) NOT NULL DEFAULT 0 CHECK(opening_float>=0),
 opened_at timestamptz NOT NULL DEFAULT now(),
 status text NOT NULL DEFAULT 'open' CHECK(status IN('open','closed')),
 closed_at timestamptz,
 closed_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
 closed_by_name text,
 counted_cash numeric(14,2) CHECK(counted_cash IS NULL OR counted_cash>=0),
 expected_cash numeric(14,2),
 variance numeric(14,2),
 opening_note text,
 closing_note text,
 created_at timestamptz NOT NULL DEFAULT now(),
 CONSTRAINT cash_sessions_company_id_id_unique UNIQUE(company_id,id),
 CONSTRAINT cash_sessions_closed_state_check CHECK(
  (status='open' AND closed_at IS NULL AND counted_cash IS NULL AND expected_cash IS NULL AND variance IS NULL)
  OR (status='closed' AND closed_at IS NOT NULL AND counted_cash IS NOT NULL AND expected_cash IS NOT NULL AND variance IS NOT NULL)
 )
);
CREATE UNIQUE INDEX IF NOT EXISTS cash_sessions_one_open_per_cashier_idx
ON public.cash_sessions(company_id,opened_by) WHERE status='open' AND opened_by IS NOT NULL;
CREATE INDEX IF NOT EXISTS cash_sessions_company_opened_at_idx ON public.cash_sessions(company_id,opened_at DESC);

CREATE TABLE IF NOT EXISTS public.cash_movements (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 company_id uuid NOT NULL,
 session_id uuid NOT NULL,
 direction text NOT NULL CHECK(direction IN('in','out')),
 category text NOT NULL CHECK(category IN('cash_top_up','cash_drop','refund','other')),
 amount numeric(14,2) NOT NULL CHECK(amount>0),
 description text,
 created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
 created_by_name text NOT NULL DEFAULT 'Staff',
 created_at timestamptz NOT NULL DEFAULT now(),
 CONSTRAINT cash_movements_company_session_fk FOREIGN KEY(company_id,session_id)
   REFERENCES public.cash_sessions(company_id,id) ON DELETE RESTRICT
);
CREATE INDEX IF NOT EXISTS cash_movements_company_session_created_idx
ON public.cash_movements(company_id,session_id,created_at);

ALTER TABLE public.cash_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cash_movements ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.cash_sessions FROM PUBLIC,anon,authenticated;
REVOKE ALL ON TABLE public.cash_movements FROM PUBLIC,anon,authenticated;
GRANT SELECT ON TABLE public.cash_sessions TO authenticated;
GRANT SELECT ON TABLE public.cash_movements TO authenticated;

DROP POLICY IF EXISTS cash_sessions_read_scoped ON public.cash_sessions;
CREATE POLICY cash_sessions_read_scoped ON public.cash_sessions FOR SELECT TO authenticated
USING(public.has_company_permission(company_id,'cash.read') AND
 (opened_by=(SELECT auth.uid()) OR public.has_company_permission(company_id,'pos.till.view_totals')));
DROP POLICY IF EXISTS cash_movements_read_scoped ON public.cash_movements;
CREATE POLICY cash_movements_read_scoped ON public.cash_movements FOR SELECT TO authenticated
USING(public.has_company_permission(company_id,'cash.read') AND EXISTS(
 SELECT 1 FROM public.cash_sessions s WHERE s.company_id=cash_movements.company_id
 AND s.id=cash_movements.session_id
 AND (s.opened_by=(SELECT auth.uid()) OR public.has_company_permission(cash_movements.company_id,'pos.till.view_totals'))
));

CREATE OR REPLACE FUNCTION private.cash_session_totals(p_company_id uuid,p_session_id uuid,p_as_of timestamptz DEFAULT now())
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE
 s public.cash_sessions%rowtype; v_end timestamptz;
 v_sales numeric(14,2):=0; v_supplier numeric(14,2):=0; v_expenses numeric(14,2):=0;
 v_in numeric(14,2):=0; v_out numeric(14,2):=0; v_expected numeric(14,2):=0;
BEGIN
 SELECT * INTO s FROM public.cash_sessions WHERE company_id=p_company_id AND id=p_session_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Cash till session was not found'; END IF;
 v_end:=coalesce(s.closed_at,p_as_of,now());
 SELECT coalesce(sum(amount),0) INTO v_sales FROM public.payments
 WHERE company_id=s.company_id AND sale_id IS NOT NULL AND method='cash' AND status='completed'
 AND received_by=s.opened_by AND paid_at>=s.opened_at AND paid_at<=v_end;
 SELECT coalesce(sum(amount),0) INTO v_supplier FROM public.payments
 WHERE company_id=s.company_id AND purchase_id IS NOT NULL AND method='cash' AND status='completed'
 AND received_by=s.opened_by AND paid_at>=s.opened_at AND paid_at<=v_end;
 SELECT coalesce(sum(amount),0) INTO v_expenses FROM public.expenses
 WHERE company_id=s.company_id AND lower(coalesce(payment_method,''))='cash'
 AND created_by=s.opened_by AND created_at>=s.opened_at AND created_at<=v_end;
 SELECT coalesce(sum(amount) FILTER(WHERE direction='in'),0),
        coalesce(sum(amount) FILTER(WHERE direction='out'),0)
 INTO v_in,v_out FROM public.cash_movements
 WHERE company_id=s.company_id AND session_id=s.id AND created_at>=s.opened_at AND created_at<=v_end;
 v_expected:=round(s.opening_float+v_sales+v_in-v_supplier-v_expenses-v_out,2);
 RETURN jsonb_build_object(
  'session_id',s.id,'company_id',s.company_id,'status',s.status,'till_label',s.till_label,
  'opened_by',s.opened_by,'opened_by_name',s.opened_by_name,'opened_at',s.opened_at,'closed_at',s.closed_at,
  'opening_float',s.opening_float,'sales_cash_in',round(v_sales,2),'supplier_cash_out',round(v_supplier,2),
  'expenses_cash_out',round(v_expenses,2),'manual_cash_in',round(v_in,2),'manual_cash_out',round(v_out,2),
  'expected_cash',v_expected,'counted_cash',s.counted_cash,'variance',s.variance,'calculated_as_of',v_end
 );
END;$function$;
REVOKE ALL ON FUNCTION private.cash_session_totals(uuid,uuid,timestamptz) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION private.lock_cash_till_for_activity()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE r jsonb:=to_jsonb(NEW); c uuid; u uuid; m text; st text;
BEGIN
 c:=nullif(r->>'company_id','')::uuid;
 IF TG_TABLE_NAME='payments' THEN
  u:=nullif(r->>'received_by','')::uuid; m:=lower(coalesce(r->>'method','')); st:=lower(coalesce(r->>'status',''));
  IF m<>'cash' OR st<>'completed' THEN RETURN NEW; END IF;
 ELSIF TG_TABLE_NAME='expenses' THEN
  u:=nullif(r->>'created_by','')::uuid; m:=lower(coalesce(r->>'payment_method',''));
  IF m<>'cash' THEN RETURN NEW; END IF;
 ELSE RETURN NEW;
 END IF;
 IF c IS NULL OR u IS NULL THEN RETURN NEW; END IF;
 IF EXISTS(SELECT 1 FROM public.cash_sessions s WHERE s.company_id=c AND s.opened_by=u AND s.status='open') THEN
  PERFORM pg_advisory_xact_lock(hashtextextended(c::text||':'||u::text||':cash-till',0));
 END IF;
 RETURN NEW;
END;$function$;
REVOKE ALL ON FUNCTION private.lock_cash_till_for_activity() FROM PUBLIC,anon,authenticated;
DROP TRIGGER IF EXISTS lock_cash_till_before_payment_write ON public.payments;
CREATE TRIGGER lock_cash_till_before_payment_write BEFORE INSERT OR UPDATE OF method,status,received_by,paid_at
ON public.payments FOR EACH ROW EXECUTE FUNCTION private.lock_cash_till_for_activity();
DROP TRIGGER IF EXISTS lock_cash_till_before_expense_write ON public.expenses;
CREATE TRIGGER lock_cash_till_before_expense_write BEFORE INSERT OR UPDATE OF payment_method,created_by,created_at
ON public.expenses FOR EACH ROW EXECUTE FUNCTION private.lock_cash_till_for_activity();

CREATE OR REPLACE FUNCTION public.open_cash_session(p_company_id uuid,p_opening_float numeric,p_till_label text DEFAULT 'TILL 1',p_notes text DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE u uuid:=auth.uid(); n text; sid uuid; label text:=left(trim(coalesce(p_till_label,'TILL 1')),40);
BEGIN
 IF u IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 IF NOT public.has_company_permission(p_company_id,'cash.read') OR NOT public.has_company_permission(p_company_id,'pos.till.open') THEN
  RAISE EXCEPTION 'You do not have permission to open a cash till'; END IF;
 IF p_opening_float IS NULL OR p_opening_float<0 OR p_opening_float>999999999 THEN RAISE EXCEPTION 'Enter a valid opening float'; END IF;
 IF label='' THEN label:='TILL 1'; END IF;
 SELECT coalesce(nullif(trim(pr.full_name),''),nullif(trim(pr.username),''),nullif(split_part(au.email,'@',1),''),'Staff')
 INTO n FROM auth.users au LEFT JOIN public.profiles pr ON pr.id=au.id WHERE au.id=u;
 INSERT INTO public.cash_sessions(company_id,opened_by,opened_by_name,till_label,opening_float,opening_note)
 VALUES(p_company_id,u,coalesce(n,'Staff'),label,round(p_opening_float,2),nullif(left(trim(coalesce(p_notes,'')),250),''))
 RETURNING id INTO sid;
 INSERT INTO public.audit_logs(company_id,actor_id,actor_name,action,entity_type,entity_id,details)
 VALUES(p_company_id,u,coalesce(n,'Staff'),'cash_till.opened','cash_session',sid,jsonb_build_object('till_label',label,'opening_float',round(p_opening_float,2)));
 RETURN sid;
EXCEPTION WHEN unique_violation THEN
 RAISE EXCEPTION 'You already have an open cash till in this company. Close it before opening another.';
END;$function$;

CREATE OR REPLACE FUNCTION public.record_cash_movement(p_company_id uuid,p_session_id uuid,p_direction text,p_category text,p_amount numeric,p_description text DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE u uuid:=auth.uid(); s public.cash_sessions%rowtype; n text; mid uuid;
 d text:=lower(trim(coalesce(p_direction,''))); c text:=lower(trim(coalesce(p_category,'')));
BEGIN
 IF u IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 IF NOT public.has_company_permission(p_company_id,'cash.read') OR NOT public.has_company_permission(p_company_id,'pos.till.open') THEN RAISE EXCEPTION 'You do not have permission to record cash movements'; END IF;
 IF p_amount IS NULL OR p_amount<=0 OR p_amount>999999999 THEN RAISE EXCEPTION 'Enter a valid amount greater than zero'; END IF;
 IF d NOT IN('in','out') THEN RAISE EXCEPTION 'Choose cash in or cash out'; END IF;
 IF c NOT IN('cash_top_up','cash_drop','refund','other') THEN RAISE EXCEPTION 'Choose a valid cash movement category'; END IF;
 IF d='in' AND c NOT IN('cash_top_up','other') THEN RAISE EXCEPTION 'Choose a cash-in category'; END IF;
 IF d='out' AND c NOT IN('cash_drop','refund','other') THEN RAISE EXCEPTION 'Choose a cash-out category'; END IF;
 SELECT * INTO s FROM public.cash_sessions WHERE company_id=p_company_id AND id=p_session_id FOR UPDATE;
 IF NOT FOUND OR s.status<>'open' THEN RAISE EXCEPTION 'This cash till is already closed'; END IF;
 IF s.opened_by<>u THEN RAISE EXCEPTION 'Only the cashier who opened this till can record its cash movements'; END IF;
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
 IF s.opened_by<>(SELECT auth.uid()) AND NOT public.has_company_permission(p_company_id,'pos.till.view_totals') THEN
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
 IF s.opened_by<>u AND NOT public.has_company_permission(p_company_id,'pos.till.view_totals') THEN RAISE EXCEPTION 'You can only close your own cash till'; END IF;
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

REVOKE ALL ON FUNCTION public.open_cash_session(uuid,numeric,text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.record_cash_movement(uuid,uuid,text,text,numeric,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.get_cash_session_summary(uuid,uuid) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.close_cash_session(uuid,uuid,numeric,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.open_cash_session(uuid,numeric,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.record_cash_movement(uuid,uuid,text,text,numeric,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_cash_session_summary(uuid,uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.close_cash_session(uuid,uuid,numeric,text) TO authenticated;

CREATE OR REPLACE FUNCTION private.report_duplicate_mpesa_attempt(p_company_id uuid,p_transaction_code text,p_source text DEFAULT 'pos')
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE u uuid:=auth.uid(); alert_id uuid; code text:=upper(btrim(coalesce(p_transaction_code,'')));
BEGIN
 IF u IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
 IF code='' OR length(code)>80 THEN RAISE EXCEPTION 'Invalid M-Pesa code'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.company_memberships m WHERE m.company_id=p_company_id AND m.user_id=u AND m.status='active') THEN
  RAISE EXCEPTION 'Active company membership required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.payments p WHERE p.company_id=p_company_id AND p.method='mpesa'
 AND p.reference IS NOT NULL AND btrim(p.reference)<>'' AND upper(btrim(p.reference))=code) THEN
  RAISE EXCEPTION 'No duplicate M-Pesa code was found'; END IF;
 INSERT INTO public.mpesa_duplicate_alerts(company_id,attempted_by,transaction_code,source)
 VALUES(p_company_id,u,code,left(coalesce(p_source,'pos'),30)) RETURNING id INTO alert_id;
 RETURN alert_id;
END;$function$;
