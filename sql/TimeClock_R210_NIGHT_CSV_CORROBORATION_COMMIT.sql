-- R210: accept only completed CSV same-minute, same-direction evidence as corroboration
-- of a unique verified TextTime night pair. Do not insert CSV duplicates, extend capture
-- windows, alter ownership, or bypass period/certification/postcheck guards.
BEGIN;
SET LOCAL lock_timeout='2s';
DO $migration$
DECLARE def text; changed text; runner text; rootdef text; x record; new_hash text;
BEGIN
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_workday_night_before_off_r184(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '0e0c144c6a70da129b6604fd667e677b' THEN RAISE EXCEPTION 'R210_BASELINE_apply_workday_night_before_off_r184'; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_workday_night_r179(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '4bbac93fb0677e0964e37d67a5048df4' THEN RAISE EXCEPTION 'R210_BASELINE_apply_workday_night_r179'; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_workday_night_r181(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'f462a9f80092673c403dafcd37e57f36' THEN RAISE EXCEPTION 'R210_BASELINE_apply_workday_night_r181'; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.run_night_r177(date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'c51dd8df270cbb7c5dbbb8e4efddd469' THEN RAISE EXCEPTION 'R210_BASELINE_run_night_r177'; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r177()'::regprocedure)) IS DISTINCT FROM '1112f6b8758b2b103befb50c505bc167' THEN RAISE EXCEPTION 'R210_BASELINE_tick_texttime_scheduled_r177'; END IF;
 runner:=pg_get_functiondef('ta_uta_prod_private.run_night_r177(date,uuid,boolean)'::regprocedure);
 rootdef:=pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r177()'::regprocedure);
 FOR x IN SELECT * FROM (VALUES ('ta_uta_prod_private.apply_workday_night_before_off_r184(text,date,uuid,boolean)'::regprocedure,'0e0c144c6a70da129b6604fd667e677b'),('ta_uta_prod_private.apply_workday_night_r179(text,date,uuid,boolean)'::regprocedure,'4bbac93fb0677e0964e37d67a5048df4'),('ta_uta_prod_private.apply_workday_night_r181(text,date,uuid,boolean)'::regprocedure,'f462a9f80092673c403dafcd37e57f36')) v(fn,old_hash) LOOP
  def:=pg_get_functiondef(x.fn);
  changed:=replace(def,$old$r.status='HOLD_PROTECTED' AND ((upper(r.mode)$old$,$new$(r.status='HOLD_PROTECTED' OR (r.status='HOLD_CROSS_SOURCE_MINUTE' AND EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_finish_receipts fr JOIN public.ta_time_csv_import_batches cb ON cb.id=fr.batch_id AND cb.status='COMPLETED' WHERE fr.batch_id=r.batch_id))) AND ((upper(r.mode)$new$);
  IF changed=def THEN RAISE EXCEPTION 'R210_CSV_GUARD_NOT_FOUND';END IF;
  EXECUTE changed;
  new_hash:=md5(pg_get_functiondef(x.fn));
  IF position(x.old_hash in runner)=0 THEN RAISE EXCEPTION 'R210_PIN_NOT_FOUND';END IF;
  runner:=replace(runner,x.old_hash,new_hash);
 END LOOP;
 -- Recheck pre-R210 CSV holds once immediately under the new policy; unchanged
 -- conflicts still respect the existing two-hour cooldown, without deleting audit.
 changed:=replace(runner,$old$a.detail->>'r181_night' IS DISTINCT FROM 'true' OR a.attempted_at<clock_timestamp()-interval'2 hours'$old$,$new$a.detail->>'r181_night' IS DISTINCT FROM 'true' OR (a.detail->>'status'='HOLD_CSV_CONFLICT' AND a.detail->>'r210_csv_policy' IS DISTINCT FROM 'true') OR a.attempted_at<clock_timestamp()-interval'2 hours'$new$);
 IF changed=runner THEN RAISE EXCEPTION 'R210_RETRY_GUARD_NOT_FOUND';END IF;
 runner:=replace(changed,$old$'r184_night',true)$old$,$new$'r184_night',true,'r210_csv_policy',true)$new$);
 IF runner=changed THEN RAISE EXCEPTION 'R210_AUDIT_MARKER_NOT_FOUND';END IF;
 EXECUTE runner;
 changed:=replace(rootdef,'c51dd8df270cbb7c5dbbb8e4efddd469',md5(pg_get_functiondef('ta_uta_prod_private.run_night_r177(date,uuid,boolean)'::regprocedure)));
 IF changed=rootdef THEN RAISE EXCEPTION 'R210_ROOT_PIN_NOT_FOUND';END IF;
 EXECUTE changed;
 FOR x IN SELECT * FROM (VALUES ('ta_uta_prod_private.apply_workday_night_before_off_r184(text,date,uuid,boolean)'::regprocedure),('ta_uta_prod_private.apply_workday_night_r179(text,date,uuid,boolean)'::regprocedure),('ta_uta_prod_private.apply_workday_night_r181(text,date,uuid,boolean)'::regprocedure),('ta_uta_prod_private.run_night_r177(date,uuid,boolean)'::regprocedure),('ta_uta_prod_private.tick_texttime_scheduled_r177()'::regprocedure)) v(fn) LOOP
  IF has_function_privilege('anon',x.fn,'EXECUTE') OR has_function_privilege('authenticated',x.fn,'EXECUTE') THEN RAISE EXCEPTION 'R210_ACL_CHANGED';END IF;
 END LOOP;
END $migration$;
COMMIT;