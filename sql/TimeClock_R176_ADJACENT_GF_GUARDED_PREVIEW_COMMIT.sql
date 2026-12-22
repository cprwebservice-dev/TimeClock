-- Production migration 20261222015916: timeclock_r176_adjacent_gf_guarded_preview
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
CREATE OR REPLACE FUNCTION ta_uta_prod_private.apply_adjacent_gf_r176(p_emp text,p_day date,p_preview boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s'
AS $f$
DECLARE e text:=public.normalize_emp_code(p_emp);d date:=p_day;t timestamp:=clock_timestamp() at time zone 'Asia/Bangkok';g public.ta_pattern_gf_punch_days_v616gf%rowtype;z record;prevz record;v jsonb;b uuid;expected int;ps timestamp;pe timestamp;pre text;extra text;target text;credits text;queues text;plans text;result text;n int;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR d IS NULL OR nullif(e,'') IS NULL OR d<greatest(date'2026-12-01',t::date-62) OR d>=t::date THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF md5(pg_get_functiondef('public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])'::regprocedure))<>'632a1a818928284ef31c0ee36d8bb4a7' OR md5(pg_get_functiondef('public._ta_pattern_ge_neighbor_hash_v616ge(text,date)'::regprocedure))<>'6feed5eb5bde25e6f67b065ed8cd37c4' OR md5(pg_get_functiondef('ta_uta_prod_private.apply_day_pair_r176(uuid,text,date,boolean)'::regprocedure))<>'bd006f8783e59a777882ebb2946ca079' THEN RETURN jsonb_build_object('status','STOP_R176_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM public.ta_texttime_auto_control_v616gm06b WHERE id=1 AND is_enabled AND arm_mode='LIVE') OR NOT EXISTS(SELECT 1 FROM public.ta_texttime_settings_v616gm02 WHERE singleton AND auto_apply_enabled) OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND enabled)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND bangkok_day=t::date AND daily_limit-day_handled>=100)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND expires_at>clock_timestamp() AND max_total_steps-handled_steps>=100)
 OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED')) OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 THEN RETURN jsonb_build_object('status','YIELD_GATE');END IF;
 LOCK TABLE public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 LOCK TABLE public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,ta_uta_prod_private.r90_csv_endpoint_receipts,public.ta_time_csv_import_batches,public.ta_time_correction_requests IN SHARE MODE NOWAIT;
 SELECT * INTO g FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d AND status='PENDING' FOR UPDATE NOWAIT;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','HOLD_NOT_PENDING');END IF;
 IF NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',d)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=t::date AND p.attendance_certify_deadline>=t::date)
 OR NOT EXISTS(SELECT 1 FROM public.ta_attendance_certifications WHERE emp_code=e AND work_date IN(d-1,d+1) AND upper(btrim(status))='CERTIFIED') THEN RETURN jsonb_build_object('status','HOLD_NOT_ADJACENT_OR_PERIOD');END IF;
 IF EXISTS(SELECT 1 FROM public.ta_attendance_certifications WHERE emp_code=e AND work_date=d AND upper(btrim(status))='CERTIFIED') THEN
 IF NOT p_preview THEN UPDATE public.ta_pattern_gf_punch_days_v616gf SET status='SKIPPED_CERTIFIED',processed_source_at=g.last_source_at,updated_at=now() WHERE emp_code=e AND work_date=d AND status='PENDING';END IF;
 RETURN jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_SKIP_CERTIFIED' ELSE 'SKIPPED_CERTIFIED' END,'changed',false);END IF;
 SELECT batch INTO b FROM ta_uta_prod_private.r93_verified_exports(d,d);
 IF b IS NULL OR (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(d,d+1))<>2 THEN RETURN jsonb_build_object('status','HOLD_EXPORT');END IF;
 SELECT * INTO z FROM public._ta_resolve_effective_normal_shift_v61476(e,d);
 IF NOT FOUND OR z.is_night_shift IS DISTINCT FROM false OR z.effective_shift_code NOT IN('STD','S043','OSTD','OS043') OR z.shift_start_time<>time'08:30' OR z.shift_end_time NOT IN(time'17:30',time'18:00') THEN RETURN jsonb_build_object('status','HOLD_SHIFT');END IF;
 ps:=d+z.shift_start_time;pe:=d+z.shift_end_time;
 -- A source-bearing target must go through exact ownership and canonical calculation, never the empty-day path.
 IF EXISTS(SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date=d) THEN
 RETURN ta_uta_prod_private.apply_day_pair_r176(b,e,d,p_preview);END IF;
 IF EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND (l.inout_date=d OR l.inout_date+l.inout_time BETWEEN ps-interval'3 hours' AND pe+interval'3 hours'))
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts r WHERE r.emp_code=e AND r.punch_date=d)
 OR EXISTS(SELECT 1 FROM ta_uta_private.raw_rows_v1 x WHERE x.source_kind<>'TEXTTIME' AND x.rejection_reason IS NULL AND x.normalized_punch->>'emp'=e AND (x.normalized_punch->>'stamp')::timestamp::date=d)
 THEN RETURN jsonb_build_object('status','HOLD_SOURCE_PRESENT');END IF;
 SELECT * INTO prevz FROM public._ta_resolve_effective_normal_shift_v61476(e,d-1);
 IF NOT FOUND OR prevz.is_night_shift IS DISTINCT FROM false OR EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(e,d) p WHERE p.previous_cross_midnight) THEN RETURN jsonb_build_object('status','HOLD_PREVIOUS_NIGHT');END IF;
 expected:=public._ta_expected_workday_v61448(e,d);
 IF expected NOT IN(0,1) OR expected IS NULL OR (expected=1 AND z.is_workday IS DISTINCT FROM true) OR public._ta_is_employee_suspended_v616az(e,d) IS DISTINCT FROM false
 OR (SELECT count(*) FROM public.employees x WHERE public.normalize_emp_code(x."EmployeeId")=e AND x.start_date<=d AND coalesce(x.resign_date,'infinity')>=d)<>1
 OR EXISTS(SELECT 1 FROM public.ta_attendance_certifications WHERE emp_code=e AND work_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_time_correction_requests WHERE emp_code=e AND work_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_portal_partial_leave_overlays_v61511 WHERE emp_code=e AND work_date=d AND is_active)
 OR EXISTS(SELECT 1 FROM public.ta_leave_requests l JOIN public.ta_leave_request_days ld ON ld.request_id=l.id WHERE l.emp_code=e AND ld.leave_date=d)
 OR EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date=d AND (locked_at IS NOT NULL OR confirmed_at IS NOT NULL OR first_in IS NOT NULL OR last_out IS NOT NULL OR actual_in_at IS NOT NULL OR actual_out_at IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d AND (certificate_id IS NOT NULL OR time_correction_request_id IS NOT NULL OR leave_request_id IS NOT NULL OR coalesce(leave_units,0)>0 OR coalesce(paid_work_minutes,0)>0))
 OR EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j WHERE emp_code=e AND work_date=d AND dispatched_at IS NULL)
 OR EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments WHERE emp_code=e AND work_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_daily_work_plans p WHERE p.emp_code=e AND p.work_date=d AND p.status<>'CANCELLED' AND (p.custom_segments IS NOT NULL OR p.customer_window_start IS NOT NULL OR p.customer_window_end IS NOT NULL OR p.source_leave_request_id IS NOT NULL OR p.day_override_type IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE emp_code=e AND earned_from_date=d)
 THEN RETURN jsonb_build_object('status','HOLD_PROTECTED_CONTEXT');END IF;
 -- Require a normal shift or a natural weekly off; no new absence decision for unknown/default-invalid context.
 IF expected=0 AND (z.schedule_source NOT IN('WORK_PATTERN_DEFAULT_SHIFT','EMPLOYEE_DEFAULT_SHIFT') OR EXISTS(SELECT 1 FROM public.shift_calendar WHERE emp_code=e AND work_date=d) OR NOT EXISTS(SELECT 1 FROM public.ta_resolve_employee_work_pattern_v651(e,d) p WHERE extract(dow FROM d)::int=any(p.weekly_off_dows))) THEN RETURN jsonb_build_object('status','HOLD_OFFDAY_CONTEXT');END IF;
 pre:=public._ta_pattern_ge_neighbor_hash_v616ge(e,d);
 extra:=md5(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text||ta_uta_prod_private.business_snapshot_r46(e,d+2)::text);
 SELECT md5(coalesce(jsonb_agg(to_jsonb(c) ORDER BY c.id)::text,'[]')) INTO credits FROM public.ta_comp_off_credits c WHERE emp_code=e;
 SELECT md5(coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.work_date)::text,'[]')) INTO queues FROM public.ta_pattern_gf_punch_days_v616gf q WHERE emp_code=e AND work_date<>d;
 SELECT md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')) INTO plans;
 BEGIN
 v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,ARRAY[e]);
 IF v->>'recalculated' IS DISTINCT FROM 'true' OR v->>'attendance_workday_rebuilt' IS DISTINCT FROM 'true' OR pre IS DISTINCT FROM public._ta_pattern_ge_neighbor_hash_v616ge(e,d)
 OR extra IS DISTINCT FROM md5(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text||ta_uta_prod_private.business_snapshot_r46(e,d+2)::text)
 OR credits IS DISTINCT FROM (SELECT md5(coalesce(jsonb_agg(to_jsonb(c) ORDER BY c.id)::text,'[]')) FROM public.ta_comp_off_credits c WHERE emp_code=e)
 OR queues IS DISTINCT FROM (SELECT md5(coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.work_date)::text,'[]')) FROM public.ta_pattern_gf_punch_days_v616gf q WHERE emp_code=e AND work_date<>d)
 OR plans IS DISTINCT FROM (SELECT md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')))
 OR EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date=d AND (expected_day IS DISTINCT FROM expected OR first_in IS NOT NULL OR last_out IS NOT NULL OR actual_in_at IS NOT NULL OR actual_out_at IS NOT NULL OR locked_at IS NOT NULL OR confirmed_at IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d AND (expected_day IS DISTINCT FROM expected OR coalesce(paid_work_minutes,0)<>0 OR coalesce(actual_elapsed_minutes,0)<>0 OR certificate_id IS NOT NULL OR time_correction_request_id IS NOT NULL OR leave_request_id IS NOT NULL))
 OR (SELECT count(*) FROM public.attendance_workday WHERE emp_code=e AND work_date=d)<>(SELECT count(*) FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d)
 OR (expected=1 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d AND planned_start_at=ps AND planned_end_at=pe AND calculation_status IN('COVERAGE_UNKNOWN','ABSENT')))
 THEN RAISE EXCEPTION 'R176_EMPTY_POSTCHECK';END IF;
 SELECT coalesce(max(calculation_status),'NO_ROW') INTO result FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d;
 IF p_preview THEN RAISE EXCEPTION 'R176_PREVIEW';END IF;
 UPDATE public.ta_pattern_gf_punch_days_v616gf SET status='PROCESSED',processed_source_at=g.last_source_at,last_error=NULL,updated_at=now() WHERE emp_code=e AND work_date=d AND status='PENDING' AND last_source_at=g.last_source_at;
 GET DIAGNOSTICS n=ROW_COUNT;IF n<>1 THEN RAISE EXCEPTION 'R176_QUEUE_CHANGED';END IF;
 RETURN jsonb_build_object('status','PROCESSED_EMPTY_VERIFIED','calculation_status',result,'expected',expected);
 EXCEPTION WHEN OTHERS THEN IF SQLERRM='R176_PREVIEW' THEN RETURN jsonb_build_object('status','PREVIEW_EMPTY_ROLLED_BACK','calculation_status',result,'expected',expected);END IF;RETURN jsonb_build_object('status','HOLD_EMPTY_POSTCHECK','sqlstate',SQLSTATE,'reason',left(SQLERRM,200));END;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END
$f$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.apply_adjacent_gf_r176(text,date,boolean) FROM PUBLIC,anon,authenticated;

