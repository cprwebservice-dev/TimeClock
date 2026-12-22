-- Production migration 20261222022817: timeclock_r179_auto_holiday_night_runner
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
DO $guard$ BEGIN IF md5(pg_get_functiondef('ta_uta_prod_private.run_night_r177(date,uuid,boolean)'::regprocedure))<>'b2b20f021541b4c6bf4de8b8d285053a' OR md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r177()'::regprocedure))<>'c01240558aee85915330a66e5adf74de' THEN RAISE EXCEPTION 'R179_RUNNER_BASELINE';END IF;END $guard$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.run_night_r177(p_day date, p_batch uuid, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE t timestamptz:=clock_timestamp();today date:=(t at time zone 'Asia/Bangkok')::date; k record; r jsonb; gate jsonb; routes jsonb:='{}'; n int:=0; ok int:=0; pending int; actionable int;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR p_day IS NULL OR p_batch IS NULL OR p_day<greatest(date'2026-12-01',today-62) OR p_day>today-1 THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_weekly_off_night_r175(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'dc2e671a991dbba07fc65e3a40d03975' OR md5(pg_get_functiondef('ta_uta_prod_private.apply_workday_night_r179(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '4bbac93fb0677e0964e37d67a5048df4' OR md5(pg_get_functiondef('ta_uta_prod_private.default_night_context_r30k(text,date)'::regprocedure)) IS DISTINCT FROM 'bcc61f499dd870f220ba6ae042542349' OR md5(pg_get_functiondef('ta_uta_prod_private.default_weekly_off_night_context_r175(text,date)'::regprocedure)) IS DISTINCT FROM '021e3d92d921c88b5cd4bcb2192cde1d' OR md5(pg_get_functiondef('ta_uta_prod_private.apply_holiday_night_r179(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '06549623d1ab72a7cc2f59ff17ad1033' OR md5(pg_get_functiondef('ta_uta_prod_private.default_holiday_night_context_r179(text,date)'::regprocedure)) IS DISTINCT FROM '3336104032a3ee7314864f7ae822a255' THEN RETURN jsonb_build_object('status','STOP_R177_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r93_verified_exports(p_day+1,p_day+1) z WHERE z.batch=p_batch) OR NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',p_day)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today) THEN RETURN jsonb_build_object('status','HOLD_SOURCE_OR_PERIOD');END IF;
 IF (t at time zone 'Asia/Bangkok')::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED')) OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN jsonb_build_object('status','YIELD_IMPORT_PRIORITY');END IF;
 gate:=ta_uta_prod_private.shared_postcheck_r70();IF gate->>'status' IS DISTINCT FROM 'POSTCHECK_OK' THEN RETURN gate||jsonb_build_object('r175_yield',true);END IF;
 FOR k IN SELECT s.emp_code,public._ta_expected_workday_v61448(s.emp_code,p_day) expected FROM ta_uta_prod_private.night_scope_r140(p_day) s LEFT JOIN ta_uta_prod_private.r140_night_audit a ON a.batch_id=p_batch AND a.emp_code=s.emp_code AND a.work_date=p_day
 WHERE s.route='NIGHT_PAIR_PENDING' AND public._ta_expected_workday_v61448(s.emp_code,p_day) IN(0,1) AND (a.emp_code IS NULL OR (a.status='HOLD' AND (a.detail->>'r179_night' IS DISTINCT FROM 'true' OR a.attempted_at<clock_timestamp()-interval'2 hours'))) ORDER BY s.emp_code LIMIT 12 LOOP
 EXIT WHEN n>0 AND clock_timestamp()-t>interval'18 seconds';
 r:=CASE WHEN k.expected=0 AND EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date=p_day) THEN ta_uta_prod_private.apply_holiday_night_r179(k.emp_code,p_day,p_batch,p_preview) WHEN k.expected=0 THEN ta_uta_prod_private.apply_weekly_off_night_r175(k.emp_code,p_day,p_batch,p_preview) ELSE ta_uta_prod_private.apply_workday_night_r179(k.emp_code,p_day,p_batch,p_preview) END;n:=n+1;
 routes:=jsonb_set(routes,array[r->>'status'],to_jsonb(coalesce((routes->>(r->>'status'))::int,0)+1),true);
 IF r->>'status' IN('BUSY_NO_CHANGES','YIELD_GATE','STOP_R140_BASELINE') THEN EXIT;END IF;
 IF r->>'status' IN('COMMITTED','PREVIEW_ROLLED_BACK') THEN ok:=ok+1;
 ELSIF NOT p_preview AND r->>'status' LIKE 'HOLD%' THEN INSERT INTO ta_uta_prod_private.r140_night_audit(batch_id,emp_code,work_date,status,detail) VALUES(p_batch,k.emp_code,p_day,'HOLD',r||jsonb_build_object('r179_night',true)) ON CONFLICT(batch_id,emp_code,work_date) DO UPDATE SET detail=excluded.detail,attempted_at=clock_timestamp() WHERE r140_night_audit.status='HOLD';
 END IF;
 END LOOP;
 SELECT count(*),count(*) filter(where a.emp_code is null OR (a.status='HOLD' AND (a.detail->>'r179_night' IS DISTINCT FROM 'true' OR a.attempted_at<clock_timestamp()-interval'2 hours'))) INTO pending,actionable FROM ta_uta_prod_private.night_scope_r140(p_day) s LEFT JOIN ta_uta_prod_private.r140_night_audit a ON a.batch_id=p_batch AND a.emp_code=s.emp_code AND a.work_date=p_day WHERE s.route='NIGHT_PAIR_PENDING' AND public._ta_expected_workday_v61448(s.emp_code,p_day) IN(0,1);
 RETURN jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ONLY' WHEN actionable>0 THEN 'R177_PROCESSING' WHEN pending>0 THEN 'R177_REVIEW_REQUIRED' ELSE 'R177_SCOPE_CHECKED' END,'work_date',p_day,'batch_id',p_batch,'pending',pending,'actionable',actionable,'last_tick_attempted',n,'last_tick_verified',ok,'routes',routes,'full_attendance_completion_verified',false);
END $function$
;
DO $cascade$ DECLARE d text:=pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r177()'::regprocedure);BEGIN IF position('b2b20f021541b4c6bf4de8b8d285053a' in d)=0 THEN RAISE EXCEPTION 'R179_CRON_BASELINE';END IF;EXECUTE replace(d,'b2b20f021541b4c6bf4de8b8d285053a',md5(pg_get_functiondef('ta_uta_prod_private.run_night_r177(date,uuid,boolean)'::regprocedure)));END $cascade$;
