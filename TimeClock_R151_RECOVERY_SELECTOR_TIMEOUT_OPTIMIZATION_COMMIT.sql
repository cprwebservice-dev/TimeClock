DO $guard$ BEGIN IF md5(pg_get_functiondef('ta_uta_prod_private.tick_auto_recovery_r30l()'::regprocedure)) IS DISTINCT FROM '313635bf597bbb177c97f547185a762c' THEN RAISE EXCEPTION 'R151_BASELINE_CHANGED';END IF;END $guard$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_auto_recovery_r151()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
 SET "TimeZone" TO 'UTC'
AS $function$
DECLARE v_today date:=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date; v_date date; v_lane text; v_result jsonb; v_n int; v_wait interval; v_failed int; v_code text;
BEGIN
IF current_user<>'postgres' THEN RAISE EXCEPTION 'R30L_OWNER'; END IF;
IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES'); END IF;
IF (clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time '20:50' AND time '21:35' THEN RETURN jsonb_build_object('status','EMAIL_PRIORITY'); END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.run_day_bulk_r30i(date,integer)'::regprocedure))<>'71068f9bc87b805948facd9cd5aff9a9' OR md5(pg_get_functiondef('ta_uta_prod_private.run_night_bulk_r30i(date,integer)'::regprocedure))<>'a8d6af5b503f50133b3d089be4ed31c2' OR md5(pg_get_functiondef('public.rebuild_attendance_workday(date,date,text[])'::regprocedure))<>'e4044b9fa4ed2c983177ffed191831de' OR md5(pg_get_functiondef('ta_uta_prod_private.run_csv_missing_out_bulk_r30p(date,integer)'::regprocedure))<>'d80338bc5f2d71e6bf52b4e47d2dca1f'
 OR md5(pg_get_functiondef('ta_uta_prod_private.run_email_direction_bulk_r30q(date,integer)'::regprocedure))<>'25e2f4535fce5e4af7072c5c27b9ab5c'
 OR ta_uta_prod_private.assert_baseline_r1()<>14 THEN RAISE EXCEPTION 'R30L_BASELINE_CHANGED'; END IF;
IF NOT EXISTS(SELECT 1 FROM public.ta_master_reconcile_control_rc1 WHERE id=1 AND mode='SHADOW') OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.reprocessing_dispatch_tick_state_r1 WHERE singleton AND NOT enabled) OR EXISTS(SELECT 1 FROM public.ta_tt_full_loop_control_r1 WHERE enabled)
 OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED')) OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND daily_limit-day_handled>=100)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND max_total_steps-handled_steps>=100)
 OR (SELECT count(*) FROM public.ta_pattern_gf_punch_days_v616gf WHERE status='PENDING' AND work_date>=date '2026-11-01')>150
 THEN RETURN jsonb_build_object('status','YIELD_WORKER_CAPACITY'); END IF;
-- R43C: prioritize pending eligible GF handoffs; never yield for protected or current-day keys.
IF EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g
 WHERE g.status='PENDING' AND g.work_date>=date '2026-12-01' AND g.work_date<v_today
 AND public._ta_missing_punch_hold_r28b(g.emp_code,g.work_date)
 AND (g.work_date<v_today-1 OR (clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::time>=time '12:30'))
 THEN RETURN jsonb_build_object('status','YIELD_ELIGIBLE_ATTENDANCE_QUEUE'); END IF;
WITH candidates AS MATERIALIZED (
 SELECT r.emp_code,r.work_date,CASE WHEN r.evidence->'context'->1->>'shift_code' IN('STD','S043') THEN 'day' WHEN r.evidence->'context'->1->>'shift_code' IN('S134','S135') THEN 'night' END lane
 FROM ta_uta_prod_private.reprocessing_review_r1 r JOIN ta_uta_prod_private.reprocessing_worklist_r1 w USING(emp_code,work_date)
 JOIN public.ta_system_periods p ON p.period_month=date_trunc('month',r.work_date)::date
 WHERE r.review_route='REVIEW_PAIR_MISSING_LOGS' AND r.event_capture_token=w.event_capture_token AND r.work_date>=date '2026-11-01' AND r.work_date<v_today
 AND p.schedule_open AND p.certification_open AND v_today<=p.schedule_edit_deadline AND v_today<=p.attendance_certify_deadline
 AND r.evidence->'route_result'->'evaluation'->>'candidate_status' IN('NORMAL','LATE','EARLY_LEAVE','ABSENT')
 AND r.evidence->'matcher_target'->>'endpoint_shape'='PAIR'
 AND (r.evidence->'context'->1->>'shift_code' IN('STD','S043') OR r.work_date<v_today-1)
 AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.auto_recovery_state_r30l s WHERE s.work_date=r.work_date AND s.lane=CASE WHEN r.evidence->'context'->1->>'shift_code' IN('STD','S043') THEN 'day' WHEN r.evidence->'context'->1->>'shift_code' IN('S134','S135') THEN 'night' END AND s.next_attempt_at>statement_timestamp())
 AND jsonb_array_length(r.evidence->'matcher_target'->'in_source_ids')=1 AND jsonb_array_length(r.evidence->'matcher_target'->'out_source_ids')=1
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE public.normalize_emp_code(a.emp_code)=r.emp_code AND a.work_date=r.work_date AND (a.first_in IS NOT NULL OR a.last_out IS NOT NULL OR a.actual_in_at IS NOT NULL OR a.actual_out_at IS NOT NULL))
 AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=r.emp_code AND l.raw_data->>'work_date'=r.work_date::text AND l.source_file IN('TEXTTIME_R30F_PILOT','TEXTTIME_R30F_RECOVERY'))
 AND NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=r.emp_code AND g.work_date BETWEEN r.work_date-1 AND r.work_date+1 AND g.status IS DISTINCT FROM 'PROCESSED')
 -- R40A: selector must not offer batches rejected by the existing runner prefilter.
 AND public._ta_missing_punch_hold_r28b(r.emp_code,r.work_date)
 AND public._ta_missing_punch_hold_r28b(r.emp_code,r.work_date-1)
 AND public._ta_missing_punch_hold_r28b(r.emp_code,r.work_date+1)
 AND (
   (r.evidence->'context'->1->>'shift_code' IN('STD','S043')
    -- R52: scheduling prefilter only, mirrors existing day writer's required calculation context.
    AND (SELECT count(*) FROM public.ta_attendance_calculations c
      WHERE public.normalize_emp_code(c.emp_code)=r.emp_code AND c.work_date=r.work_date
      AND ((c.calculation_status='ABSENT' AND c.absence_reason='MISSING_BOTH' AND c.absence_minutes=c.planned_paid_minutes AND c.absence_minutes>0)
        OR (c.calculation_status='COVERAGE_UNKNOWN' AND c.absence_minutes=0 AND c.absence_reason IS NULL))
      AND c.expected_day=1 AND c.paid_work_minutes=0 AND c.actual_elapsed_minutes=0
      AND c.certificate_id IS NULL AND c.time_correction_request_id IS NULL
      AND c.planned_start_at=(r.evidence->'matcher_target'->>'starts')::timestamp
      AND c.planned_end_at=(r.evidence->'matcher_target'->>'ends')::timestamp)=1
    AND (r.evidence->'matcher_target'->>'actual_in')::timestamp::date=r.work_date
    AND (r.evidence->'matcher_target'->>'actual_out')::timestamp::date=r.work_date
    AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r.evidence->'context') c WHERE coalesce(c->>'shift_code','') NOT IN('STD','S043','OSTD','OS043','OFF') OR c->>'is_night'='true')
    AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=r.emp_code AND l.inout_date=r.work_date))
   OR
   (r.evidence->'context'->1->>'shift_code' IN('S134','S135')
    AND public._ta_missing_punch_hold_r28b(r.emp_code,r.work_date+2)
 AND (
 EXISTS(SELECT 1 FROM public.shift_calendar s WHERE public.normalize_emp_code(s.emp_code)=r.emp_code AND s.work_date=r.work_date)
 OR ta_uta_prod_private.default_night_plan_guard_r40c(r.emp_code,r.work_date,(r.evidence->'matcher_target'->>'actual_in')::timestamp,(r.evidence->'matcher_target'->>'actual_out')::timestamp)
 )

    AND (r.evidence->'matcher_target'->>'actual_in')::timestamp::date=r.work_date
    AND (r.evidence->'matcher_target'->>'actual_out')::timestamp::date=r.work_date+1
    AND (r.evidence->'matcher_target'->>'starts')::timestamp::time=time '19:30'
    AND (r.evidence->'matcher_target'->>'ends')::timestamp::time IN(time '04:30',time '05:00')
    AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r.evidence->'context') c WHERE coalesce(c->>'shift_code','') NOT IN('S134','S135','OS134','OS135','OFF') OR (c->>'is_workday'='true' AND c->>'is_night' IS DISTINCT FROM 'true'))
    AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=r.emp_code AND l.inout_date BETWEEN ((r.evidence->'matcher_target'->>'starts')::timestamp-interval '6 hours')::date AND ((r.evidence->'matcher_target'->>'ends')::timestamp+interval '8 hours')::date AND l.inout_date+l.inout_time BETWEEN (r.evidence->'matcher_target'->>'starts')::timestamp-interval '6 hours' AND (r.evidence->'matcher_target'->>'ends')::timestamp+interval '8 hours')
    AND NOT EXISTS(SELECT 1 FROM public.attendance_workday aw WHERE public.normalize_emp_code(aw.emp_code)=r.emp_code AND aw.work_date IN(r.work_date-1,r.work_date+1) AND (
       (aw.first_in IS NULL)<>(aw.last_out IS NULL) OR
       (aw.first_in IS NULL AND (aw.actual_in_at IS NOT NULL OR aw.actual_out_at IS NOT NULL)) OR
       (aw.first_in IS NOT NULL AND (aw.source_in_date IS DISTINCT FROM aw.work_date OR aw.source_out_date IS DISTINCT FROM aw.work_date+1 OR aw.source_in_date+aw.first_in>=aw.source_out_date+aw.last_out OR
       NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=r.emp_code AND l.normalized_mode='IN' AND l.inout_date=aw.source_in_date AND l.inout_time=aw.first_in) OR
       NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=r.emp_code AND l.normalized_mode='OUT' AND l.inout_date=aw.source_out_date AND l.inout_time=aw.last_out)))))
    AND NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=r.emp_code AND g.work_date BETWEEN r.work_date-1 AND r.work_date+2 AND (g.status IS DISTINCT FROM 'PROCESSED' OR g.processed_source_at IS NULL OR g.processed_source_at<g.last_source_at)))
 )
 UNION ALL
 SELECT r.emp_code,r.work_date,
 CASE WHEN l.verify_mode='CSV_EXPLICIT_MODE' THEN 'csv_missing_out' ELSE 'email_direction' END lane
 FROM ta_uta_prod_private.reprocessing_review_r1 r JOIN ta_uta_prod_private.reprocessing_worklist_r1 w USING(emp_code,work_date)
 JOIN public.ta_system_periods p ON p.period_month=date_trunc('month',r.work_date)::date
 CROSS JOIN LATERAL (
 SELECT (r.evidence->'matcher_target'->>'actual_in')::timestamp ci,(r.evidence->'matcher_target'->>'actual_out')::timestamp co,
 (r.evidence->'matcher_target'->>'starts')::timestamp ps,(r.evidence->'matcher_target'->>'ends')::timestamp pe
 ) x
 JOIN LATERAL (SELECT l.* FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=r.emp_code AND l.inout_date BETWEEN (x.ps-interval '6 hours')::date AND (x.pe+interval '8 hours')::date AND l.inout_date+l.inout_time BETWEEN x.ps-interval '6 hours' AND x.pe+interval '8 hours' OFFSET 0) l ON true
 WHERE r.review_route='HOLD_EXISTING_LOG_CONFLICT' AND r.event_capture_token=w.event_capture_token AND r.work_date>=date '2026-11-01' AND r.work_date<v_today-1
 AND p.schedule_open AND p.certification_open AND v_today<=p.schedule_edit_deadline AND v_today<=p.attendance_certify_deadline
 AND r.evidence->'context'->1->>'shift_code' IN('S134','S135') AND r.evidence->'matcher_target'->>'endpoint_shape'='PAIR' AND r.evidence->>'window_log_n'='1'
 AND r.evidence->'route_result'->'evaluation'->>'candidate_status' IN('NORMAL','LATE','EARLY_LEAVE','ABSENT')
 AND jsonb_array_length(r.evidence->'matcher_target'->'in_source_ids')=1 AND jsonb_array_length(r.evidence->'matcher_target'->'out_source_ids')=1
 AND x.ci::date=r.work_date AND x.co::date=r.work_date+1
 AND (SELECT count(*) FROM public.time_logs t WHERE public.normalize_emp_code(t.emp_code)=r.emp_code AND t.inout_date BETWEEN (x.ps-interval '6 hours')::date AND (x.pe+interval '8 hours')::date AND t.inout_date+t.inout_time BETWEEN x.ps-interval '6 hours' AND x.pe+interval '8 hours')=1
 AND ((l.verify_mode='CSV_EXPLICIT_MODE' AND l.normalized_mode='IN' AND l.raw_data->>'inout_mode'='IN' AND l.inout_date+l.inout_time=date_trunc('minute',x.ci)
 AND EXISTS(SELECT 1 FROM public.attendance_workday a WHERE public.normalize_emp_code(a.emp_code)=r.emp_code AND a.work_date=r.work_date AND a.source_in_date+a.first_in=date_trunc('minute',x.ci) AND a.last_out IS NULL AND a.actual_out_at IS NULL AND a.locked_at IS NULL))
 OR (l.verify_mode='TEXTTIME_V3_GM05B' AND l.source_file='TEXTTIME_V3_PATTERN_S043' AND l.raw_data->>'integration_stage'='GM05B_PATTERN_DEFAULT_S043'
 AND ((l.normalized_mode='IN' AND l.inout_date+l.inout_time=x.co) OR (l.normalized_mode='OUT' AND l.inout_date+l.inout_time=x.ci))
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE public.normalize_emp_code(a.emp_code)=r.emp_code AND a.work_date=r.work_date AND (a.first_in IS NOT NULL OR a.last_out IS NOT NULL OR a.actual_in_at IS NOT NULL OR a.actual_out_at IS NOT NULL))))
 AND NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=r.emp_code AND g.work_date BETWEEN r.work_date-1 AND r.work_date+2 AND (g.status IS DISTINCT FROM 'PROCESSED' OR g.processed_source_at IS NULL OR g.processed_source_at<g.last_source_at))
 AND public._ta_missing_punch_hold_r28b(r.emp_code,r.work_date-1) AND public._ta_missing_punch_hold_r28b(r.emp_code,r.work_date) AND public._ta_missing_punch_hold_r28b(r.emp_code,r.work_date+1) AND public._ta_missing_punch_hold_r28b(r.emp_code,r.work_date+2)
), grouped AS (
 SELECT c.work_date,c.lane,count(*) n FROM candidates c LEFT JOIN ta_uta_prod_private.auto_recovery_state_r30l s USING(work_date,lane)
 WHERE c.lane IS NOT NULL AND (s.next_attempt_at IS NULL OR s.next_attempt_at<=statement_timestamp())
 AND (c.lane='day' OR c.work_date<v_today-1)
 GROUP BY 1,2
)
SELECT work_date,lane INTO v_date,v_lane FROM grouped ORDER BY work_date,lane LIMIT 1;
IF v_date IS NULL THEN RETURN jsonb_build_object('status','NO_READY_BATCH'); END IF;
BEGIN
 CASE v_lane WHEN 'day' THEN v_result:=ta_uta_prod_private.run_day_bulk_r30i(v_date,6);
 WHEN 'night' THEN v_result:=ta_uta_prod_private.run_night_bulk_r30i(v_date,3);
 WHEN 'csv_missing_out' THEN v_result:=ta_uta_prod_private.run_csv_missing_out_bulk_r30p(v_date,20);
 WHEN 'email_direction' THEN v_result:=ta_uta_prod_private.run_email_direction_bulk_r30q(v_date,20);
 ELSE RAISE EXCEPTION 'R30R_UNKNOWN_LANE'; END CASE;
EXCEPTION WHEN lock_not_available THEN v_result:=jsonb_build_object('status','BUSY_NO_CHANGES');
END;
v_n:=coalesce((v_result->>'recovered')::int,0); v_failed:=coalesce((v_result->>'failed')::int,0);
v_wait:=CASE WHEN v_failed>0 THEN interval '6 hours' WHEN v_n>0 THEN interval '5 minutes' WHEN v_result->>'status'='BUSY_NO_CHANGES' THEN interval '5 minutes' ELSE interval '45 minutes' END;
INSERT INTO ta_uta_prod_private.auto_recovery_state_r30l(work_date,lane,last_attempt_at,last_result,next_attempt_at,recovered)
VALUES(v_date,v_lane,clock_timestamp(),v_result,clock_timestamp()+v_wait,v_n)
ON CONFLICT(work_date,lane) DO UPDATE SET last_attempt_at=excluded.last_attempt_at,last_result=excluded.last_result,next_attempt_at=excluded.next_attempt_at,attempts=auto_recovery_state_r30l.attempts+1,recovered=auto_recovery_state_r30l.recovered+excluded.recovered;
RETURN jsonb_build_object('status','AUTO_BATCH_CHECKED','lane',v_lane,'work_date',v_date,'result',v_result,'source_coverage_verified',false,'finalization_authorized',false);
END $function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_auto_recovery_r151() FROM PUBLIC,anon,authenticated,service_role;

DO $guard$ DECLARE j record;BEGIN
 SELECT * INTO STRICT j FROM cron.job WHERE jobid=13;
 IF NOT j.active OR j.command<>'SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT ta_uta_prod_private.tick_auto_recovery_r30l();' OR j.schedule<>'2,8,12,18,22,28,32,38,42,48,52,58 * * * *' THEN RAISE EXCEPTION 'R151_CRON_BASELINE';END IF;
 IF to_regprocedure('ta_uta_prod_private.tick_auto_recovery_r151()') IS NULL THEN RAISE EXCEPTION 'R151_WRITER_MISSING';END IF;
 PERFORM cron.alter_job(13,command:='SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT ta_uta_prod_private.tick_auto_recovery_r151();');
END $guard$;