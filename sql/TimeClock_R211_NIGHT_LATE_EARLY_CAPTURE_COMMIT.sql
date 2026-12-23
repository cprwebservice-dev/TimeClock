-- R211: do not discard verified overnight pairs merely because the employee is both late and early.
-- Existing capture windows, unique raw pair, ownership, protected periods and canonical
-- calculation/Postcheck remain unchanged; ABSENT/LATE_AND_EARLY_LEAVE are decided by the calculator.
BEGIN;
SET LOCAL lock_timeout='2s';
DO $migration$
DECLARE def text; changed text; runner text; rootdef text; x record; new_hash text;
BEGIN
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_workday_night_before_off_r184(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'eb874b2c18866674c2550da0e27e4231' THEN RAISE EXCEPTION 'R211_BASELINE_apply_workday_night_before_off_r184'; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_workday_night_r179(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'c27fcec1f763a22c362e723ab3163ff6' THEN RAISE EXCEPTION 'R211_BASELINE_apply_workday_night_r179'; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_workday_night_r181(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '959530bf3468c1e06b9ad0a8bbea73fe' THEN RAISE EXCEPTION 'R211_BASELINE_apply_workday_night_r181'; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.run_night_r177(date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '360df0a260350720a4edc3bd11866702' THEN RAISE EXCEPTION 'R211_BASELINE_run_night_r177'; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r177()'::regprocedure)) IS DISTINCT FROM '8e72fd8754f184375aac8ec6eab1a87f' THEN RAISE EXCEPTION 'R211_BASELINE_tick_texttime_scheduled_r177'; END IF;
 runner:=pg_get_functiondef('ta_uta_prod_private.run_night_r177(date,uuid,boolean)'::regprocedure);
 rootdef:=pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r177()'::regprocedure);
 FOR x IN SELECT * FROM (VALUES ('ta_uta_prod_private.apply_workday_night_before_off_r184(text,date,uuid,boolean)'::regprocedure,'eb874b2c18866674c2550da0e27e4231'),('ta_uta_prod_private.apply_workday_night_r179(text,date,uuid,boolean)'::regprocedure,'c27fcec1f763a22c362e723ab3163ff6'),('ta_uta_prod_private.apply_workday_night_r181(text,date,uuid,boolean)'::regprocedure,'959530bf3468c1e06b9ad0a8bbea73fe')) v(fn,old_hash) LOOP
  def:=pg_get_functiondef(x.fn);
  changed:=replace(def,$old$ OR (ci>=ps+interval'1 minute' AND co<pe) THEN RETURN jsonb_build_object('status','HOLD_RAW_WINDOW')$old$,$new$ THEN RETURN jsonb_build_object('status','HOLD_RAW_WINDOW')$new$);
  IF changed=def THEN RAISE EXCEPTION 'R211_WINDOW_GUARD_NOT_FOUND';END IF;
  EXECUTE changed;
  new_hash:=md5(pg_get_functiondef(x.fn));
  IF position(x.old_hash in runner)=0 THEN RAISE EXCEPTION 'R211_PIN_NOT_FOUND';END IF;
  runner:=replace(runner,x.old_hash,new_hash);
 END LOOP;
 changed:=replace(runner,$old$(a.detail->>'status'='HOLD_CSV_CONFLICT' AND a.detail->>'r210_csv_policy' IS DISTINCT FROM 'true') OR a.attempted_at$old$,$new$(a.detail->>'status'='HOLD_CSV_CONFLICT' AND a.detail->>'r210_csv_policy' IS DISTINCT FROM 'true') OR (a.detail->>'status'='HOLD_RAW_WINDOW' AND a.detail->>'r211_window_policy' IS DISTINCT FROM 'true') OR a.attempted_at$new$);
 IF changed=runner THEN RAISE EXCEPTION 'R211_RETRY_GUARD_NOT_FOUND';END IF;
 runner:=replace(changed,$old$'r210_csv_policy',true)$old$,$new$'r210_csv_policy',true,'r211_window_policy',true)$new$);
 IF runner=changed THEN RAISE EXCEPTION 'R211_AUDIT_MARKER_NOT_FOUND';END IF;
 EXECUTE runner;
 changed:=replace(rootdef,'360df0a260350720a4edc3bd11866702',md5(pg_get_functiondef('ta_uta_prod_private.run_night_r177(date,uuid,boolean)'::regprocedure)));
 IF changed=rootdef THEN RAISE EXCEPTION 'R211_ROOT_PIN_NOT_FOUND';END IF;
 EXECUTE changed;
 FOR x IN SELECT * FROM (VALUES ('ta_uta_prod_private.apply_workday_night_before_off_r184(text,date,uuid,boolean)'::regprocedure),('ta_uta_prod_private.apply_workday_night_r179(text,date,uuid,boolean)'::regprocedure),('ta_uta_prod_private.apply_workday_night_r181(text,date,uuid,boolean)'::regprocedure),('ta_uta_prod_private.run_night_r177(date,uuid,boolean)'::regprocedure),('ta_uta_prod_private.tick_texttime_scheduled_r177()'::regprocedure)) v(fn) LOOP
  IF has_function_privilege('anon',x.fn,'EXECUTE') OR has_function_privilege('authenticated',x.fn,'EXECUTE') THEN RAISE EXCEPTION 'R211_ACL_CHANGED';END IF;
 END LOOP;
END $migration$;
COMMIT;