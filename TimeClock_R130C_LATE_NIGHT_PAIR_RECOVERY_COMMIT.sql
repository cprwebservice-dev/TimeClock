-- R130C: apply after R130A; uses existing canonical preview/commit writers. Future runs require recovery gate open.
-- Does not handle absence cases in this lane; postcheck remains mandatory.
CREATE OR REPLACE FUNCTION ta_uta_prod_private.discover_late_night_r130c(p_limit integer DEFAULT 1) RETURNS TABLE(emp_code text,work_date date,ci timestamp,co timestamp,has_blank boolean) LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $fn$
SELECT w.emp_code,w.work_date,(r.evidence->'matcher_target'->>'actual_in')::timestamp,(r.evidence->'matcher_target'->>'actual_out')::timestamp,a.emp_code IS NOT NULL
FROM ta_uta_prod_private.reprocessing_worklist_r1 w JOIN ta_uta_prod_private.reprocessing_review_r1 r USING(emp_code,work_date)
LEFT JOIN public.attendance_workday a USING(emp_code,work_date) LEFT JOIN public.ta_attendance_calculations c USING(emp_code,work_date)
WHERE w.work_date BETWEEN greatest(date '2026-12-02',(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-62) AND (statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-3
AND w.event_evidence->'texttime_reconcile_r30c'->>'refresh_version'='R76_LATE_RAW_REFRESH'
AND w.event_evidence->'texttime_reconcile_r30c'->>'effective_shift' IN('S134','S135')
AND w.event_capture_token=r.event_capture_token AND r.review_route='REVIEW_PAIR_MISSING_LOGS'
AND r.evidence->'route_result'->'evaluation'->>'candidate_status' IN('NORMAL','LATE')
AND r.evidence->'matcher_target'->>'endpoint_shape'='PAIR' AND r.evidence->'matcher_target'->'review_reasons'='[]'::jsonb
AND r.evidence->>'in_n'='1' AND r.evidence->>'out_n'='1' AND r.evidence->>'window_log_n'='0'
AND r.evidence->>'write_authorized'='false'
AND coalesce((r.evidence->'matcher_target'->>'actual_in')::timestamp,(w.work_date-1)::timestamp)>=w.work_date+time '16:30'
AND (r.evidence->'matcher_target'->>'actual_in')::timestamp <w.work_date+time '20:00'
AND (r.evidence->'matcher_target'->>'actual_out')::timestamp BETWEEN w.work_date+1+CASE WHEN w.event_evidence->'texttime_reconcile_r30c'->>'effective_shift'='S135' THEN time '04:30' ELSE time '05:00' END AND w.work_date+1+CASE WHEN w.event_evidence->'texttime_reconcile_r30c'->>'effective_shift'='S135' THEN time '07:30' ELSE time '08:00' END
AND ((a.emp_code IS NULL AND c.emp_code IS NULL) OR (a.shift_code IN('S134','S135') AND a.first_in IS NULL AND a.last_out IS NULL AND a.actual_in_at IS NULL AND a.actual_out_at IS NULL AND a.confirmed_at IS NULL AND a.locked_at IS NULL AND c.calculation_status='COVERAGE_UNKNOWN' AND c.paid_work_minutes=0 AND c.absence_minutes=0 AND c.segment_count=1))
AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r75b_night_audit x WHERE x.emp_code=w.emp_code AND x.work_date=w.work_date AND (x.status<>'HOLD' OR x.attempted_at>statement_timestamp()-interval '6 hours'))
AND NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=w.emp_code AND g.work_date BETWEEN w.work_date-1 AND w.work_date+2 AND (g.status<>'PROCESSED' OR g.processed_source_at IS NULL OR g.processed_source_at<g.last_source_at))
AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts x WHERE x.emp_code=w.emp_code AND x.punch_date BETWEEN w.work_date-1 AND w.work_date+2)
ORDER BY w.work_date DESC,w.emp_code LIMIT greatest(0,least(p_limit,20))
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.discover_late_night_r130c(integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION ta_uta_prod_private.run_late_night_r130c(p_preview boolean DEFAULT true) RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE k record;g jsonb;r jsonb;v jsonb;st text;
BEGIN
IF current_user<>'postgres' OR p_preview IS NULL THEN RAISE EXCEPTION 'R130C_OWNER';END IF;
IF (clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time '20:45' AND time '21:40' THEN RETURN jsonb_build_object('status','YIELD_IMPORT_WINDOW');END IF;
IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.discover_late_night_r130c(integer)'::regprocedure)) IS DISTINCT FROM '606de86564eacc429ef1fceca544e080'
OR md5(pg_get_functiondef('ta_uta_prod_private.recover_night_neighbors_r75b(text,date,boolean)'::regprocedure)) IS DISTINCT FROM 'ac8c75a6c5e7c7fb1d56fb12412aa2a9'
OR md5(pg_get_functiondef('ta_uta_prod_private.recover_blank_night_r91d(text,date,boolean)'::regprocedure)) IS DISTINCT FROM '2a9427ec570cb075d20a9095c4fc21bb'
OR md5(pg_get_functiondef('ta_uta_prod_private.shared_postcheck_r70()'::regprocedure)) IS DISTINCT FROM 'e9cf61bb910c38bd8fbe2f4d371fdf93' OR ta_uta_prod_private.assert_baseline_r1()<>14 THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND enabled) OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status<>'COMPLETED') OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN jsonb_build_object('status','YIELD_WORKER','attempted',0);END IF;
g:=ta_uta_prod_private.shared_postcheck_r70();IF g->>'status' IS DISTINCT FROM 'POSTCHECK_OK' THEN RETURN g;END IF;
SELECT * INTO k FROM ta_uta_prod_private.discover_late_night_r130c(1);
IF NOT FOUND THEN RETURN jsonb_build_object('status','SCAN_COMPLETE','attempted',0,'recovered',0);END IF;
BEGIN
r:=CASE WHEN k.has_blank THEN ta_uta_prod_private.recover_blank_night_r91d(k.emp_code,k.work_date,true) ELSE ta_uta_prod_private.recover_night_neighbors_r75b(k.emp_code,k.work_date,true) END;
v:=r;
IF r->>'status'='PREVIEW_ROLLED_BACK' THEN
 IF (r->>'in')::timestamp IS DISTINCT FROM k.ci OR (r->>'out')::timestamp IS DISTINCT FROM k.co OR r->>'neighbor_parity' IS DISTINCT FROM 'true' OR r->'writer'->>'endpoint_parity' IS DISTINCT FROM 'true' OR r->'writer'->>'new_punches' IS DISTINCT FROM '2' OR r->'writer'->>'finalization_authorized' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'R130C_PREVIEW_PARITY';END IF;
 IF NOT p_preview THEN
 v:=CASE WHEN k.has_blank THEN ta_uta_prod_private.recover_blank_night_r91d(k.emp_code,k.work_date,false) ELSE ta_uta_prod_private.recover_night_neighbors_r75b(k.emp_code,k.work_date,false) END;
 IF v->>'status'='COMMITTED' AND ((v-array['status','committed_changes']) IS DISTINCT FROM (r-array['status','committed_changes']) OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r75b_night_audit a WHERE a.emp_code=k.emp_code AND a.work_date=k.work_date AND a.status='PENDING_POSTCHECK' AND a.detail=v)) THEN RAISE EXCEPTION 'R130C_COMMIT_PARITY';END IF;
 END IF;
END IF;
EXCEPTION WHEN OTHERS THEN v:=jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(SQLERRM,140),'sqlstate',SQLSTATE);END;
st:=coalesce(v->>'status','UNKNOWN');
IF st='COMMITTED' THEN
 UPDATE ta_uta_prod_private.r75b_night_audit SET detail=detail||jsonb_build_object('r130_late_recovery',true) WHERE emp_code=k.emp_code AND work_date=k.work_date AND status='PENDING_POSTCHECK';
 RETURN jsonb_build_object('status','BATCH_COMMITTED','attempted',1,'recovered',1,'postcheck','PENDING');
ELSIF st='PREVIEW_ROLLED_BACK' OR st IN('BUSY','BUSY_NO_CHANGES','YIELD_WORKER','STOP_BASELINE_CHANGED','HOLD_SHARED_POSTCHECK') THEN RETURN v||jsonb_build_object('attempted',1);
END IF;
IF NOT p_preview THEN
 INSERT INTO ta_uta_prod_private.r75b_night_audit(emp_code,work_date,status,detail) VALUES(k.emp_code,k.work_date,'HOLD',jsonb_build_object('status',st,'recovery_lane','R130C_LATE_NIGHT_REVIEW','r130_attempt',jsonb_build_object('at',clock_timestamp(),'result',v)))
 ON CONFLICT(emp_code,work_date) DO UPDATE SET attempted_at=clock_timestamp(),detail=r75b_night_audit.detail||jsonb_build_object('r130_attempt',jsonb_build_object('at',clock_timestamp(),'result',v)) WHERE r75b_night_audit.status='HOLD';
END IF;
RETURN jsonb_build_object('status','SCAN_COMPLETE','attempted',1,'held',1,'recovered',0,'reason',st);
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.run_late_night_r130c(boolean) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_recovery_r130c() RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $fn$
DECLARE t timestamptz:=clock_timestamp();lt timestamp:=t AT TIME ZONE 'Asia/Bangkok';r jsonb;
BEGIN
IF current_user<>'postgres' THEN RAISE EXCEPTION 'R130C_OWNER';END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.tick_recovery_r130a()'::regprocedure)) IS DISTINCT FROM '6bd446cf2faafc6df2fbc7f3bf316224' OR md5(pg_get_functiondef('ta_uta_prod_private.run_late_night_r130c(boolean)'::regprocedure)) IS DISTINCT FROM '3e28ca85d469bdc6d0c1bace146f4d06' THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
IF extract(minute FROM lt)::int=36 AND lt::time NOT BETWEEN time '20:45' AND time '21:40' AND EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND enabled) THEN
 r:=ta_uta_prod_private.run_late_night_r130c(false);
 IF r->>'status' IS DISTINCT FROM 'SCAN_COMPLETE' OR r->>'attempted' IS DISTINCT FROM '0' OR clock_timestamp()-t>interval '5 seconds' THEN RETURN r||jsonb_build_object('router','R130C');END IF;
END IF;
RETURN ta_uta_prod_private.tick_recovery_r130a();
END
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_recovery_r130c() FROM PUBLIC,anon,authenticated,service_role;
DO $guard$
DECLARE j record;
BEGIN
SELECT * INTO STRICT j FROM cron.job WHERE jobname='timeclock_r44b4_guarded_missing_recovery';
IF NOT j.active OR j.schedule IS DISTINCT FROM '6,9,16,19,26,29,36,39,46,49,56,59 * * * *' OR j.command IS DISTINCT FROM 'SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(2); SELECT ta_uta_prod_private.tick_recovery_r130a();' THEN RAISE EXCEPTION 'R130C_CRON_BASELINE';END IF;
PERFORM cron.alter_job(j.jobid,command:='SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(2); SELECT ta_uta_prod_private.tick_recovery_r130c();');
END
$guard$;