-- One-time incident reconciliation, executed in Production on 2026-12-19.
-- Do not replay after resolution; exact stop state, worker completion, hashes and source-log parity required.
DO $fix$
DECLARE k record; g jsonb;n int;
BEGIN
IF current_user<>'postgres' OR NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RAISE EXCEPTION 'R129_TIMEOUT_BUSY'; END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.postcheck_night_r75b()'::regprocedure)) IS DISTINCT FROM '4969d6e821a354ef15f32c615744faa9' OR md5(pg_get_functiondef('ta_uta_prod_private.shared_postcheck_r70()'::regprocedure)) IS DISTINCT FROM 'e9cf61bb910c38bd8fbe2f4d371fdf93' OR ta_uta_prod_private.assert_baseline_r1()<>14 THEN RAISE EXCEPTION 'R129_TIMEOUT_BASELINE';END IF;
LOCK TABLE ta_uta_prod_private.r75b_night_audit,ta_uta_prod_private.r44b4_control IN SHARE ROW EXCLUSIVE MODE NOWAIT;
IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND NOT enabled AND last_status='R75B_NIGHT_STOP_POSTCHECK_FAILED') THEN RAISE EXCEPTION 'R129_NOT_TIMEOUT_STOP';END IF;
IF (SELECT count(*) FROM ta_uta_prod_private.r75b_night_audit WHERE status='POSTCHECK_FAILED')<>1 THEN RAISE EXCEPTION 'R129_TIMEOUT_COUNT';END IF;
SELECT * INTO STRICT k FROM ta_uta_prod_private.r75b_night_audit WHERE status='POSTCHECK_FAILED' AND detail->>'postcheck'='WORKER_TIMEOUT' AND detail->>'recovery_lane'='R91E_HOUR_BASED' AND detail->>'finalization_authorized'='false';
IF (SELECT count(*) FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=k.emp_code AND g.work_date BETWEEN k.work_date-1 AND k.work_date+1 AND g.status='PROCESSED' AND g.processed_source_at>=g.last_source_at)<>3 THEN RAISE EXCEPTION 'R129_TIMEOUT_WORKER_PENDING';END IF;
IF NOT EXISTS(SELECT 1 FROM public.attendance_workday a JOIN public.ta_attendance_calculations c USING(emp_code,work_date) WHERE a.emp_code=k.emp_code AND a.work_date=k.work_date AND a.source_in_date+a.first_in=(k.detail->>'in')::timestamp AND a.source_out_date+a.last_out=(k.detail->>'out')::timestamp AND a.is_night_shift AND c.expected_day=1 AND c.regular_minutes=(k.detail->'writer'->>'regular_minutes')::numeric AND c.overtime_minutes=(k.detail->'writer'->>'overtime_minutes')::numeric AND c.absence_minutes=0)
OR jsonb_hash_extended(ta_uta_prod_private.business_snapshot_r46(k.emp_code,k.work_date-1)-'logs',0)::text IS DISTINCT FROM k.detail->>'previous_hash'
OR jsonb_hash_extended(ta_uta_prod_private.business_snapshot_r46(k.emp_code,k.work_date+1)-'logs',0)::text IS DISTINCT FROM k.detail->>'next_hash'
OR jsonb_hash_extended(ta_uta_prod_private.business_snapshot_r46(k.emp_code,k.work_date)-'logs',0)::text IS DISTINCT FROM k.detail->>'target_hash'
OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(c) ORDER BY c.id)::text,'[]')) FROM public.ta_comp_off_credits c WHERE c.emp_code=k.emp_code) IS DISTINCT FROM k.detail->>'credit_hash'
OR (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=k.emp_code AND l.raw_data->>'work_date'=k.work_date::text AND l.source_file='TEXTTIME_R30F_RECOVERY' AND ((l.normalized_mode='IN' AND l.inout_date+l.inout_time=(k.detail->>'in')::timestamp) OR (l.normalized_mode='OUT' AND l.inout_date+l.inout_time=(k.detail->>'out')::timestamp)))<>2 THEN RAISE EXCEPTION 'R129_TIMEOUT_PARITY';END IF;
UPDATE ta_uta_prod_private.r75b_night_audit SET status='PENDING_POSTCHECK',detail=detail||jsonb_build_object('previous_postcheck','WORKER_TIMEOUT','timeout_recheck_at',clock_timestamp()) WHERE emp_code=k.emp_code AND work_date=k.work_date AND status='POSTCHECK_FAILED';
g:=ta_uta_prod_private.shared_postcheck_r70();
IF g->>'status' IS DISTINCT FROM 'POSTCHECK_OK' OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r75b_night_audit a WHERE a.emp_code=k.emp_code AND a.work_date=k.work_date AND a.status='VERIFIED') THEN RAISE EXCEPTION 'R129_TIMEOUT_RECHECK_FAILED %',g;END IF;
UPDATE ta_uta_prod_private.r75b_night_audit SET detail=detail||jsonb_build_object('postcheck','R129_TIMEOUT_RECONCILED','timeout_recheck_verified',true) WHERE emp_code=k.emp_code AND work_date=k.work_date AND status='VERIFIED';
UPDATE ta_uta_prod_private.r44b4_control SET enabled=true,last_status='R129_TIMEOUT_RECONCILED',updated_at=clock_timestamp() WHERE singleton AND NOT enabled AND last_status='R75B_NIGHT_STOP_POSTCHECK_FAILED';
IF NOT FOUND THEN RAISE EXCEPTION 'R129_TIMEOUT_CONTROL_CHANGED';END IF;
END $fix$;