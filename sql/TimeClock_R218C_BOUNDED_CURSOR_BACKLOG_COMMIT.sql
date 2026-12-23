-- R218C: resumable bounded candidate scan before expensive eligibility checks.
BEGIN;
DO $guard$ BEGIN IF md5(pg_get_functiondef('ta_uta_prod_private.tick_empty_weekly_off_r218b()'::regprocedure)) IS DISTINCT FROM '579959cfcbf68d41ec2aaea2aa8551fa' OR md5(pg_get_functiondef('ta_uta_prod_private.reconcile_empty_weekly_off_r218(date,integer,boolean,text[])'::regprocedure)) IS DISTINCT FROM '92c6a3a9df829989f2bccc46de8d6dbf' THEN RAISE EXCEPTION 'R218C_BASELINE';END IF;END $guard$;
ALTER TABLE ta_uta_prod_private.r218b_backlog_state ADD COLUMN IF NOT EXISTS scan_after text NOT NULL DEFAULT '';
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_empty_weekly_off_r218b() RETURNS jsonb
LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET lock_timeout TO '1s' AS $f$
DECLARE d date; cursor_emp text; batch_emps text[]; r jsonb; s text; n int;
BEGIN
 IF current_user<>'postgres' OR md5(pg_get_functiondef('ta_uta_prod_private.reconcile_empty_weekly_off_r218(date,integer,boolean,text[])'::regprocedure)) IS DISTINCT FROM '92c6a3a9df829989f2bccc46de8d6dbf' THEN RETURN jsonb_build_object('status','STOP_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(218,218) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 SELECT work_date,scan_after INTO d,cursor_emp FROM ta_uta_prod_private.r218b_backlog_state WHERE next_retry_at<=clock_timestamp() ORDER BY last_run_at NULLS FIRST,work_date FOR UPDATE SKIP LOCKED LIMIT 1;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','WAIT_BACKLOG_RETRY');END IF;
 WITH master AS MATERIALIZED (SELECT public.normalize_emp_code(m."EmployeeId") e FROM public.employees m WHERE m.start_date<=d AND coalesce(m.resign_date,'infinity')>=d AND public.normalize_emp_code(m."EmployeeId")>cursor_emp GROUP BY 1 HAVING count(*)=1),
 shortlist AS (SELECT e FROM master m WHERE NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=m.e AND a.work_date=d) AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_calculations a WHERE a.emp_code=m.e AND a.work_date=d) AND NOT EXISTS(SELECT 1 FROM public.shift_calendar a WHERE a.emp_code=m.e AND a.work_date=d) AND NOT EXISTS(SELECT 1 FROM public.ta_daily_work_plans a WHERE a.emp_code=m.e AND a.work_date=d AND a.status<>'CANCELLED') AND NOT EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments a WHERE a.emp_code=m.e AND a.work_date=d) ORDER BY e LIMIT 80)
 SELECT array_agg(e ORDER BY e) INTO batch_emps FROM shortlist;
 IF coalesce(cardinality(batch_emps),0)=0 THEN
 UPDATE ta_uta_prod_private.r218b_backlog_state SET scan_after='',last_run_at=clock_timestamp(),last_status='SCAN_PASS_COMPLETED',next_retry_at=clock_timestamp()+interval'2 hours' WHERE work_date=d;
 RETURN jsonb_build_object('status','SCAN_PASS_COMPLETED','work_date',d);END IF;
 r:=ta_uta_prod_private.reconcile_empty_weekly_off_r218(d,80,false,batch_emps);
 s:=r->>'status';n:=CASE WHEN s='COMMITTED' AND r->>'target_verified'='true' THEN (r->>'count')::int ELSE 0 END;
 UPDATE ta_uta_prod_private.r218b_backlog_state SET last_run_at=clock_timestamp(),last_status=s,committed_count=committed_count+n,
 scan_after=CASE WHEN s IN('COMMITTED','NO_ELIGIBLE_EMPTY_OFFDAY') THEN batch_emps[cardinality(batch_emps)] ELSE scan_after END,
 next_retry_at=clock_timestamp()+CASE WHEN s IN('COMMITTED','NO_ELIGIBLE_EMPTY_OFFDAY') THEN interval'0 seconds' WHEN s IN('BUSY_NO_CHANGES','YIELD_IMPORT') THEN interval'1 minute' ELSE interval'15 minutes' END WHERE work_date=d;
 RETURN r||jsonb_build_object('scanned_candidate_count',cardinality(batch_emps));
END $f$;
COMMIT;