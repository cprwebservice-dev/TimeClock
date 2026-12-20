-- R130A: preserve GF night-neighbor eligibility to 12:30 Bangkok; never resume until all three keys and canonical postcheck pass.
CREATE OR REPLACE FUNCTION ta_uta_prod_private.reconcile_night_timeout_r130a() RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE k record;g jsonb;n int;due_at timestamp;
BEGIN
IF current_user<>'postgres' THEN RAISE EXCEPTION 'R130_OWNER';END IF;
IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND NOT enabled AND last_status='R75B_NIGHT_STOP_POSTCHECK_FAILED') THEN RETURN jsonb_build_object('status','NOT_REQUIRED');END IF;
IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.postcheck_night_r75b()'::regprocedure)) IS DISTINCT FROM '4969d6e821a354ef15f32c615744faa9' OR md5(pg_get_functiondef('ta_uta_prod_private.shared_postcheck_r70()'::regprocedure)) IS DISTINCT FROM 'e9cf61bb910c38bd8fbe2f4d371fdf93' OR md5(pg_get_functiondef('public._ta_pattern_gf_punch_step_v616gf()'::regprocedure)) IS DISTINCT FROM '793d5d33af12bfa769ce2c942f855719' OR ta_uta_prod_private.assert_baseline_r1()<>14 THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
LOCK TABLE ta_uta_prod_private.r75b_night_audit,ta_uta_prod_private.r44b4_control IN SHARE ROW EXCLUSIVE MODE NOWAIT;
IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND NOT enabled AND last_status='R75B_NIGHT_STOP_POSTCHECK_FAILED') THEN RETURN jsonb_build_object('status','CONTROL_CHANGED_NO_WRITES');END IF;
IF (SELECT count(*) FROM ta_uta_prod_private.r75b_night_audit WHERE status='POSTCHECK_FAILED')<>1 THEN RETURN jsonb_build_object('status','HOLD_OTHER_FAILURE');END IF;
SELECT * INTO k FROM ta_uta_prod_private.r75b_night_audit WHERE status='POSTCHECK_FAILED' AND detail->>'postcheck'='WORKER_TIMEOUT' AND detail->>'recovery_lane'='R91E_HOUR_BASED' AND detail->>'finalization_authorized'='false' AND detail->>'source_coverage_verified'='false';
IF NOT FOUND THEN RETURN jsonb_build_object('status','HOLD_OTHER_FAILURE');END IF;
LOCK TABLE public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,public.ta_system_periods,public.ta_attendance_certifications IN SHARE MODE NOWAIT;
SELECT count(*) INTO n FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=k.emp_code AND g.work_date BETWEEN k.work_date-1 AND k.work_date+1 AND g.status='PROCESSED' AND g.processed_source_at>=g.last_source_at;
IF n<>3 THEN
 due_at:=k.work_date+2+time '12:30';
 RETURN jsonb_build_object('status',CASE WHEN (clock_timestamp() AT TIME ZONE 'Asia/Bangkok')<due_at THEN 'WAIT_NIGHT_NEIGHBOR_WINDOW' ELSE 'WAIT_WORKER_COMPLETION' END,'fresh_keys',n,'required_keys',3,'neighbor_window_end_bkk',due_at,'attendance_writes',0);
END IF;
IF public._ta_missing_punch_hold_r28b(k.emp_code,k.work_date) IS DISTINCT FROM true OR EXISTS(SELECT 1 FROM public.attendance_workday aw WHERE aw.emp_code=k.emp_code AND aw.work_date BETWEEN k.work_date-1 AND k.work_date+1 AND (aw.confirmed_at IS NOT NULL OR aw.locked_at IS NOT NULL)) THEN RETURN jsonb_build_object('status','HOLD_PROTECTED');END IF;
BEGIN
IF NOT EXISTS(SELECT 1 FROM public.attendance_workday a JOIN public.ta_attendance_calculations c USING(emp_code,work_date) WHERE a.emp_code=k.emp_code AND a.work_date=k.work_date AND a.source_in_date+a.first_in=(k.detail->>'in')::timestamp AND a.source_out_date+a.last_out=(k.detail->>'out')::timestamp AND a.is_night_shift AND c.expected_day=1 AND c.regular_minutes=(k.detail->'writer'->>'regular_minutes')::numeric AND c.overtime_minutes=(k.detail->'writer'->>'overtime_minutes')::numeric AND c.absence_minutes=0)
OR jsonb_hash_extended(ta_uta_prod_private.business_snapshot_r46(k.emp_code,k.work_date-1)-'logs',0)::text IS DISTINCT FROM k.detail->>'previous_hash'
OR jsonb_hash_extended(ta_uta_prod_private.business_snapshot_r46(k.emp_code,k.work_date+1)-'logs',0)::text IS DISTINCT FROM k.detail->>'next_hash'
OR jsonb_hash_extended(ta_uta_prod_private.business_snapshot_r46(k.emp_code,k.work_date)-'logs',0)::text IS DISTINCT FROM k.detail->>'target_hash'
OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(c) ORDER BY c.id)::text,'[]')) FROM public.ta_comp_off_credits c WHERE c.emp_code=k.emp_code) IS DISTINCT FROM k.detail->>'credit_hash'
OR (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=k.emp_code AND l.raw_data->>'work_date'=k.work_date::text AND l.source_file='TEXTTIME_R30F_RECOVERY' AND ((l.normalized_mode='IN' AND l.inout_date+l.inout_time=(k.detail->>'in')::timestamp) OR (l.normalized_mode='OUT' AND l.inout_date+l.inout_time=(k.detail->>'out')::timestamp)))<>2 THEN RAISE EXCEPTION 'R130_TIMEOUT_PARITY';END IF;

UPDATE ta_uta_prod_private.r75b_night_audit SET status='PENDING_POSTCHECK',detail=detail||jsonb_build_object('previous_postcheck','WORKER_TIMEOUT','timeout_recheck_at',clock_timestamp()) WHERE emp_code=k.emp_code AND work_date=k.work_date AND status='POSTCHECK_FAILED';
g:=ta_uta_prod_private.shared_postcheck_r70();
IF g->>'status' IS DISTINCT FROM 'POSTCHECK_OK' OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r75b_night_audit a WHERE a.emp_code=k.emp_code AND a.work_date=k.work_date AND a.status='VERIFIED') THEN RAISE EXCEPTION 'R130_TIMEOUT_RECHECK_FAILED';END IF;
UPDATE ta_uta_prod_private.r75b_night_audit SET detail=detail||jsonb_build_object('postcheck','R130_TIMEOUT_RECONCILED','timeout_recheck_verified',true) WHERE emp_code=k.emp_code AND work_date=k.work_date AND status='VERIFIED';
UPDATE ta_uta_prod_private.r44b4_control SET enabled=true,last_status='R130_TIMEOUT_RECONCILED',updated_at=clock_timestamp() WHERE singleton AND NOT enabled AND last_status='R75B_NIGHT_STOP_POSTCHECK_FAILED';
IF NOT FOUND THEN RAISE EXCEPTION 'R130_TIMEOUT_CONTROL_CHANGED';END IF;
RETURN jsonb_build_object('status','TIMEOUT_RECONCILED','verified',1,'fresh_keys',3,'attendance_writes',0);
EXCEPTION WHEN OTHERS THEN RETURN jsonb_build_object('status','HOLD_RECHECK_ROLLED_BACK','reason',left(SQLERRM,150),'sqlstate',SQLSTATE);END;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.reconcile_night_timeout_r130a() FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_recovery_r130a() RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $fn$
DECLARE r jsonb;lt timestamp:=clock_timestamp() AT TIME ZONE 'Asia/Bangkok';m int:=extract(minute FROM lt);h int:=extract(hour FROM lt);
BEGIN
IF current_user<>'postgres' THEN RAISE EXCEPTION 'R130_OWNER';END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.tick_recovery_r97()'::regprocedure)) IS DISTINCT FROM 'ae918f61f961322c81c783e29e84c139'
OR md5(pg_get_functiondef('ta_uta_prod_private.tick_recovery_r91d()'::regprocedure)) IS DISTINCT FROM 'a1ba2e88bca10d387a9a570354e4f2fc'
OR md5(pg_get_functiondef('ta_uta_prod_private.reconcile_night_timeout_r130a()'::regprocedure)) IS DISTINCT FROM '3be758933baa1c67b5e7dc6ee5830ecd'
OR md5(pg_get_functiondef('ta_uta_prod_private.run_holiday_r92b(integer)'::regprocedure)) IS DISTINCT FROM '4de13fa73e624076914825ad499ae9cc' THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
r:=ta_uta_prod_private.reconcile_night_timeout_r130a();
IF r->>'status' IS DISTINCT FROM 'NOT_REQUIRED' THEN RETURN r||jsonb_build_object('router','R130A');END IF;
-- R91E can enqueue d+1 night even though GF will not process it until 12:30.
-- Preserve lower recovery priorities, but defer that specific morning slot.
IF m=29 AND h%2=1 AND lt::time<time '12:35' THEN
r:=ta_uta_prod_private.tick_recovery_r91d();
IF r->>'status'='SCAN_COMPLETE' AND coalesce((r->>'attempted')::int,0)=0 AND exists(select 1 from ta_uta_prod_private.r79_holiday_audit where status='VERIFIED' and work_date=date '2026-12-07' and detail->>'recovery_lane'='R92B_HOLIDAY_AFTER_WORKED_OFF') THEN
return ta_uta_prod_private.run_holiday_r92b(3)||jsonb_build_object('router','R130A','deferred_lane','R91E_HOUR_BASED','prior_tick',r);
END IF;
RETURN r||jsonb_build_object('router','R130A','deferred_lane','R91E_HOUR_BASED');
END IF;
RETURN ta_uta_prod_private.tick_recovery_r97();
END
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_recovery_r130a() FROM PUBLIC,anon,authenticated,service_role;
DO $guard$
DECLARE j record;
BEGIN
SELECT * INTO STRICT j FROM cron.job WHERE jobname='timeclock_r44b4_guarded_missing_recovery';
IF NOT j.active OR j.schedule IS DISTINCT FROM '6,9,16,19,26,29,36,39,46,49,56,59 * * * *' OR j.command IS DISTINCT FROM 'SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(2); SELECT ta_uta_prod_private.tick_recovery_r97();' THEN RAISE EXCEPTION 'R130_CRON_BASELINE';END IF;
PERFORM cron.alter_job(j.jobid,command:='SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(2); SELECT ta_uta_prod_private.tick_recovery_r130a();');
END
$guard$;