-- R212: previous LV/no-work shift does not own the current overnight pair if
-- no previous-day raw, CSV, time log, actual or protected calculation exists.
-- All existing leave, certification, period, source, ownership and neighbor Postchecks remain.
BEGIN;
SET LOCAL lock_timeout='2s';
DO $migration$
DECLARE def text; changed text; runner text; rootdef text; x record; new_hash text;
BEGIN
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_workday_night_before_off_r184(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'ddb9677c975192efaee6363812023478' THEN RAISE EXCEPTION 'R212_BASELINE_apply_workday_night_before_off_r184'; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_workday_night_r179(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '0bf796030339592f8539a0aac70d758f' THEN RAISE EXCEPTION 'R212_BASELINE_apply_workday_night_r179'; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_workday_night_r181(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '643595fa9bcb48caedc0655afd821bee' THEN RAISE EXCEPTION 'R212_BASELINE_apply_workday_night_r181'; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.run_night_r177(date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '6bd7c728f1b3b59fe9dea794ce42bf72' THEN RAISE EXCEPTION 'R212_BASELINE_run_night_r177'; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r177()'::regprocedure)) IS DISTINCT FROM '892c069c130ba61b6b9fe1dbaa194fd2' THEN RAISE EXCEPTION 'R212_BASELINE_tick_texttime_scheduled_r177'; END IF;
 runner:=pg_get_functiondef('ta_uta_prod_private.run_night_r177(date,uuid,boolean)'::regprocedure);
 rootdef:=pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r177()'::regprocedure);
 FOR x IN SELECT * FROM (VALUES ('ta_uta_prod_private.apply_workday_night_before_off_r184(text,date,uuid,boolean)'::regprocedure,'ddb9677c975192efaee6363812023478'),('ta_uta_prod_private.apply_workday_night_r179(text,date,uuid,boolean)'::regprocedure,'0bf796030339592f8539a0aac70d758f'),('ta_uta_prod_private.apply_workday_night_r181(text,date,uuid,boolean)'::regprocedure,'643595fa9bcb48caedc0655afd821bee')) v(fn,old_hash) LOOP
  def:=pg_get_functiondef(x.fn);
  changed:=replace(def,$old$d-1+prevz.shift_end_time+interval'3 hours'<ps-interval'6 hours'),false)$old$,$new$d-1+prevz.shift_end_time+interval'3 hours'<ps-interval'6 hours') OR (prevz.effective_shift_code='LV' AND prevz.is_workday IS FALSE AND prevz.is_night_shift IS FALSE AND prevz.shift_start_time IS NULL AND prevz.shift_end_time IS NULL AND public._ta_expected_workday_v61448(e,d-1)=0 AND NOT EXISTS(SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date=d-1) AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d-1) AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts r WHERE r.emp_code=e AND r.punch_date=d-1) AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date=d-1 AND (a.first_in IS NOT NULL OR a.last_out IS NOT NULL OR a.actual_in_at IS NOT NULL OR a.actual_out_at IS NOT NULL)) AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_calculations pc212 WHERE pc212.emp_code=e AND pc212.work_date=d-1 AND (coalesce(pc212.actual_elapsed_minutes,0)>0 OR coalesce(pc212.paid_work_minutes,0)>0 OR pc212.certificate_id IS NOT NULL OR pc212.leave_request_id IS NOT NULL)) AND NOT EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(e,d) x WHERE x.previous_owned_until_at>=ps-interval'3 hours')),false)$new$);
  IF changed=def THEN RAISE EXCEPTION 'R212_PREVIOUS_GUARD_NOT_FOUND';END IF;
  EXECUTE changed;
  new_hash:=md5(pg_get_functiondef(x.fn));
  IF position(x.old_hash in runner)=0 THEN RAISE EXCEPTION 'R212_PIN_NOT_FOUND';END IF;
  runner:=replace(runner,x.old_hash,new_hash);
 END LOOP;
 changed:=replace(runner,$old$(a.detail->>'status'='HOLD_RAW_WINDOW' AND a.detail->>'r211_window_policy' IS DISTINCT FROM 'true') OR a.attempted_at$old$,$new$(a.detail->>'status'='HOLD_RAW_WINDOW' AND a.detail->>'r211_window_policy' IS DISTINCT FROM 'true') OR (a.detail->>'status'='HOLD_PREVIOUS_OWNERSHIP' AND a.detail->>'r212_previous_policy' IS DISTINCT FROM 'true') OR a.attempted_at$new$);
 IF changed=runner THEN RAISE EXCEPTION 'R212_RETRY_GUARD_NOT_FOUND';END IF;
 runner:=replace(changed,$old$'r211_window_policy',true)$old$,$new$'r211_window_policy',true,'r212_previous_policy',true)$new$);
 IF runner=changed THEN RAISE EXCEPTION 'R212_AUDIT_MARKER_NOT_FOUND';END IF;
 EXECUTE runner;
 changed:=replace(rootdef,'6bd7c728f1b3b59fe9dea794ce42bf72',md5(pg_get_functiondef('ta_uta_prod_private.run_night_r177(date,uuid,boolean)'::regprocedure)));
 IF changed=rootdef THEN RAISE EXCEPTION 'R212_ROOT_PIN_NOT_FOUND';END IF;
 EXECUTE changed;
 FOR x IN SELECT * FROM (VALUES ('ta_uta_prod_private.apply_workday_night_before_off_r184(text,date,uuid,boolean)'::regprocedure),('ta_uta_prod_private.apply_workday_night_r179(text,date,uuid,boolean)'::regprocedure),('ta_uta_prod_private.apply_workday_night_r181(text,date,uuid,boolean)'::regprocedure),('ta_uta_prod_private.run_night_r177(date,uuid,boolean)'::regprocedure),('ta_uta_prod_private.tick_texttime_scheduled_r177()'::regprocedure)) v(fn) LOOP
  IF has_function_privilege('anon',x.fn,'EXECUTE') OR has_function_privilege('authenticated',x.fn,'EXECUTE') THEN RAISE EXCEPTION 'R212_ACL_CHANGED';END IF;
 END LOOP;
END $migration$;
COMMIT;