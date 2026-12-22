-- R203 off-day disposition: no accepted punch is a valid no-work result, not a fabricated punch.
CREATE TABLE IF NOT EXISTS ta_uta_prod_private.r203_off_window_audit(
 emp_code text NOT NULL,work_date date NOT NULL,source_at timestamptz NOT NULL,
 verified_at timestamptz NOT NULL DEFAULT clock_timestamp(),detail jsonb NOT NULL,
 PRIMARY KEY(emp_code,work_date,source_at));
ALTER TABLE ta_uta_prod_private.r203_off_window_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ta_uta_prod_private.r203_off_window_audit FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.apply_off_window_r203(p_emp text,p_day date,p_preview boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $function$
DECLARE e text:=public.normalize_emp_code(p_emp);d date:=p_day;t timestamp:=clock_timestamp() AT TIME ZONE 'Asia/Bangkok';today date:=t::date;
 z record;prevz record;nextz record;g public.ta_pattern_gf_punch_days_v616gf%rowtype;ps timestamp;pe timestamp;
 cert_hash text;neighbor_hash text;prev2_hash text;next2_hash text;target_hash text;outbox_hash text;plan_hash text;credits_hash text;n int;oc int;raw_count int;v jsonb;report jsonb;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR e IS NULL OR d NOT BETWEEN greatest(date'2026-12-02',today-62) AND today-2 THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF ta_uta_prod_private.assert_baseline_r1()<>14 OR md5(pg_get_functiondef('public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])'::regprocedure))<>'632a1a818928284ef31c0ee36d8bb4a7' OR md5(pg_get_functiondef('public._ta_pattern_ge_neighbor_hash_v616ge(text,date)'::regprocedure))<>'6feed5eb5bde25e6f67b065ed8cd37c4' THEN RETURN jsonb_build_object('status','STOP_R203_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF t::time BETWEEN time'20:45' AND time'21:40'
 OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND enabled)
 OR NOT EXISTS(SELECT 1 FROM public.ta_texttime_auto_control_v616gm06b WHERE id=1 AND is_enabled AND arm_mode='LIVE')
 OR NOT EXISTS(SELECT 1 FROM public.ta_texttime_settings_v616gm02 WHERE singleton AND auto_apply_enabled)
 OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING')
 OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','FAILED') OR (status='WAITING_ATTENDANCE' AND (explicit_candidates_remaining IS DISTINCT FROM 0 OR pattern_candidates_remaining IS DISTINCT FROM 0 OR last_error IS NOT NULL)))
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND bangkok_day=today AND daily_limit-day_handled>=100)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND expires_at>clock_timestamp() AND max_total_steps-handled_steps>=100)
 THEN RETURN jsonb_build_object('status','YIELD_GATE');END IF;
 LOCK TABLE public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,public.ta_master_schedule_outbox_m02j,ta_uta_prod_private.r203_off_window_audit IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 LOCK TABLE public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,ta_uta_prod_private.r90_csv_endpoint_receipts,public.ta_time_csv_import_batches,public.ta_time_correction_requests IN SHARE MODE NOWAIT;
 SELECT * INTO g FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d AND status='PENDING' FOR UPDATE NOWAIT;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','HOLD_NOT_PENDING');END IF;
 IF NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',d)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today)
 OR (SELECT count(*) FROM public.employees x WHERE public.normalize_emp_code(x."EmployeeId")=e AND x.start_date<=d-1 AND coalesce(x.resign_date,'infinity')>=d+1)<>1
 OR public._ta_is_employee_suspended_v616az(e,d) IS DISTINCT FROM false
 OR public._ta_expected_workday_v61448(e,d) IS DISTINCT FROM 0 OR (SELECT count(*) FROM public.shift_calendar WHERE emp_code=e AND work_date=d AND shift_code IN('OS043','OSTD'))<>1
 OR NOT coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d)->>'configured')::boolean,false) OR NOT coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d)->>'allowed')::boolean,false)
 THEN RETURN jsonb_build_object('status','HOLD_PERIOD_OR_EXPECTED');END IF;
 SELECT * INTO z FROM public._ta_resolve_effective_normal_shift_v61476(e,d);
 SELECT * INTO prevz FROM public._ta_resolve_effective_normal_shift_v61476(e,d-1);
 SELECT * INTO nextz FROM public._ta_resolve_effective_normal_shift_v61476(e,d+1);
 IF z.is_workday IS DISTINCT FROM false OR z.is_night_shift IS DISTINCT FROM false OR z.effective_shift_code NOT IN('OS043','OSTD') OR z.shift_start_time IS DISTINCT FROM time'08:30' OR z.shift_end_time NOT IN(time'17:30',time'18:00')
 OR prevz.is_night_shift IS DISTINCT FROM false OR nextz.is_night_shift IS DISTINCT FROM false OR prevz.shift_start_time IS DISTINCT FROM time'08:30' OR nextz.shift_start_time IS DISTINCT FROM time'08:30' OR prevz.shift_end_time NOT IN(time'17:30',time'18:00') OR nextz.shift_end_time NOT IN(time'17:30',time'18:00')
 OR EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(e,d) x WHERE x.previous_cross_midnight) THEN RETURN jsonb_build_object('status','HOLD_SHIFT');END IF;
 ps:=d+z.shift_start_time;pe:=d+z.shift_end_time;
 IF (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(d,d+1))<>2 THEN RETURN jsonb_build_object('status','HOLD_EXPORT');END IF;
 SELECT count(*) INTO raw_count FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.punch_date=d AND r.parse_status='VALID';
 IF raw_count NOT BETWEEN 1 AND 4 OR EXISTS(SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.punch_date=d AND r.parse_status='VALID' AND (r.punch_date+r.punch_time BETWEEN ps-interval'3 hours' AND pe+interval'3 hours' OR r.punch_at AT TIME ZONE 'Asia/Bangkok' IS DISTINCT FROM r.punch_date+r.punch_time OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r93_verified_exports(d,d+1) v WHERE v.batch=r.batch_id) OR (SELECT count(*) FROM ta_uta_private.raw_rows_v1 s WHERE s.batch_id=r.batch_id AND s.source_kind='TEXTTIME' AND s.rejection_reason IS NULL AND s.normalized_punch->>'emp'=e AND s.normalized_punch->>'direction'='UNKNOWN' AND (s.normalized_punch->>'stamp')::timestamp=r.punch_date+r.punch_time)<>1))
 OR (SELECT count(*) FROM ta_uta_private.raw_rows_v1 s WHERE s.normalized_punch->>'emp'=e AND s.rejection_reason IS NULL AND (s.normalized_punch->>'stamp')::date=d)<>raw_count
 OR EXISTS(SELECT 1 FROM public.time_logs WHERE emp_code=e AND inout_date=d)
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts WHERE emp_code=e AND punch_date BETWEEN d-1 AND d+1)
 THEN RETURN jsonb_build_object('status','HOLD_RAW_WINDOW');END IF;
 IF EXISTS(SELECT 1 FROM public.ta_attendance_certifications WHERE emp_code=e AND work_date=d)
 OR NOT EXISTS(SELECT 1 FROM public.ta_attendance_certifications WHERE emp_code=e AND work_date IN(d-1,d+1) AND status='CERTIFIED')
 OR EXISTS(SELECT 1 FROM public.ta_time_correction_requests WHERE emp_code=e AND work_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_portal_partial_leave_overlays_v61511 WHERE emp_code=e AND work_date=d AND is_active)
 OR EXISTS(SELECT 1 FROM public.ta_leave_requests l JOIN public.ta_leave_request_days ld ON ld.request_id=l.id WHERE l.emp_code=e AND ld.leave_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE emp_code=e AND earned_from_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_daily_work_plans p WHERE p.emp_code=e AND p.work_date=d AND p.status<>'CANCELLED' AND (p.status IS DISTINCT FROM 'CONFIRMED' OR p.custom_segments IS NOT NULL OR p.day_override_type IS NOT NULL OR p.customer_window_start IS NOT NULL OR p.customer_window_end IS NOT NULL OR p.source_leave_request_id IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments p WHERE p.emp_code=e AND p.work_date=d AND (p.work_mode_code IS DISTINCT FROM 'DYNAMIC_OFF' OR p.generated_shift_code IS NOT NULL OR p.first_segment_end IS NOT NULL OR p.second_segment_start IS NOT NULL OR p.second_segment_planned_end IS NOT NULL OR p.custom_start_time IS NOT NULL OR p.custom_end_time IS NOT NULL OR p.planned_minutes IS DISTINCT FROM 0))
 OR EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j WHERE emp_code=e AND work_date IN(d-1,d+1) AND dispatched_at IS NULL)
 OR EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j WHERE emp_code=e AND work_date=d AND dispatched_at IS NULL AND (source_table NOT IN('shift_calendar','ta_daily_work_plans','ta_schedule_rule_assignments') OR operation NOT IN('INSERT','UPDATE','DELETE')))
 THEN RETURN jsonb_build_object('status','HOLD_PROTECTED_CONTEXT');END IF;
 IF (SELECT count(*) FROM public.attendance_workday a JOIN public.ta_attendance_calculations c USING(emp_code,work_date) WHERE a.emp_code=e AND a.work_date=d AND a.first_in IS NULL AND a.last_out IS NULL AND a.actual_in_at IS NULL AND a.actual_out_at IS NULL AND a.source_in_date IS NULL AND a.source_out_date IS NULL AND a.expected_day=0 AND a.locked_at IS NULL AND a.confirmed_at IS NULL AND c.expected_day=0 AND c.day_type='WEEKLY_OFF' AND c.calculation_status='NORMAL' AND c.paid_work_minutes=0 AND c.payable_minutes=0 AND c.actual_elapsed_minutes=0 AND c.absence_minutes=0 AND c.certificate_id IS NULL AND c.time_correction_request_id IS NULL AND c.leave_request_id IS NULL AND c.comp_off_earned IS FALSE AND c.planned_start_at=ps AND c.planned_end_at=pe)<>1 THEN RETURN jsonb_build_object('status','HOLD_TARGET_NOT_NEUTRAL');END IF;
 SELECT md5(coalesce(jsonb_agg(to_jsonb(a) ORDER BY a.work_date,a.id)::text,'[]')) INTO cert_hash FROM public.ta_attendance_certifications a WHERE a.emp_code=e AND a.work_date BETWEEN d-2 AND d+2;
 neighbor_hash:=public._ta_pattern_ge_neighbor_hash_v616ge(e,d);prev2_hash:=md5(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text); next2_hash:=md5(ta_uta_prod_private.business_snapshot_r46(e,d+2)::text);
 target_hash:=md5(ta_uta_prod_private.business_snapshot_r46(e,d)::text);
 SELECT count(*) INTO oc FROM public.ta_master_schedule_outbox_m02j WHERE emp_code=e AND work_date=d AND dispatched_at IS NULL;
 SELECT md5(coalesce(jsonb_agg(to_jsonb(o) ORDER BY o.id)::text,'[]')) INTO outbox_hash FROM public.ta_master_schedule_outbox_m02j o WHERE NOT(o.emp_code=e AND o.work_date=d AND o.dispatched_at IS NULL);
 SELECT md5(coalesce(jsonb_agg(to_jsonb(c) ORDER BY c.id)::text,'[]')) INTO credits_hash FROM public.ta_comp_off_credits c;
 SELECT md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')) INTO plan_hash;
 BEGIN
 v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,ARRAY[e]);
 IF v->>'recalculated' IS DISTINCT FROM 'true' OR v->>'attendance_workday_rebuilt' IS DISTINCT FROM 'true'
 OR md5(ta_uta_prod_private.business_snapshot_r46(e,d)::text) IS DISTINCT FROM target_hash
 OR public._ta_pattern_ge_neighbor_hash_v616ge(e,d) IS DISTINCT FROM neighbor_hash
 OR md5(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text) IS DISTINCT FROM prev2_hash OR md5(ta_uta_prod_private.business_snapshot_r46(e,d+2)::text) IS DISTINCT FROM next2_hash
 OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(a) ORDER BY a.work_date,a.id)::text,'[]')) FROM public.ta_attendance_certifications a WHERE a.emp_code=e AND a.work_date BETWEEN d-2 AND d+2) IS DISTINCT FROM cert_hash
 OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(c) ORDER BY c.id)::text,'[]')) FROM public.ta_comp_off_credits c) IS DISTINCT FROM credits_hash
 OR md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')) IS DISTINCT FROM plan_hash
 OR NOT EXISTS(SELECT 1 FROM public.ta_attendance_detail_view a WHERE a.emp_code=e AND a.work_date=d AND a.first_in IS NULL AND a.last_out IS NULL)
 OR (SELECT to_jsonb(x) FROM public.ta_pattern_gf_punch_days_v616gf x WHERE x.emp_code=e AND x.work_date=d) IS DISTINCT FROM to_jsonb(g)
 OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(o) ORDER BY o.id)::text,'[]')) FROM public.ta_master_schedule_outbox_m02j o WHERE NOT(o.emp_code=e AND o.work_date=d AND o.dispatched_at IS NULL)) IS DISTINCT FROM outbox_hash
 OR (SELECT count(*) FROM public.ta_master_schedule_outbox_m02j WHERE emp_code=e AND work_date=d AND dispatched_at IS NULL)<>oc
 THEN RAISE EXCEPTION 'R203_CANONICAL_NEUTRAL_PARITY target:% neighbor:%',md5(ta_uta_prod_private.business_snapshot_r46(e,d)::text)=target_hash,public._ta_pattern_ge_neighbor_hash_v616ge(e,d)=neighbor_hash;END IF;
 UPDATE public.ta_master_schedule_outbox_m02j SET dispatched_at=clock_timestamp() WHERE emp_code=e AND work_date=d AND dispatched_at IS NULL;
 GET DIAGNOSTICS n=ROW_COUNT;IF n<>oc THEN RAISE EXCEPTION 'R203_OUTBOX_COUNT';END IF;
 UPDATE public.ta_pattern_gf_punch_days_v616gf SET status='PROCESSED',processed_source_at=g.last_source_at,last_error=NULL,updated_at=clock_timestamp() WHERE emp_code=e AND work_date=d AND status='PENDING' AND last_source_at=g.last_source_at;
 IF NOT FOUND THEN RAISE EXCEPTION 'R203_QUEUE_CHANGED';END IF;
 report:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ROLLED_BACK' ELSE 'COMMITTED_NO_ELIGIBLE_PUNCH' END,'work_date',d,'raw_outside_window',raw_count,'schedule_events_completed',oc,'calculation_status','NORMAL','day_type','WEEKLY_OFF','target_unchanged',true,'neighbor_unchanged',true,'certifications_unchanged',true,'no_time_inserted',true,'target_verified',true);
 INSERT INTO ta_uta_prod_private.r203_off_window_audit(emp_code,work_date,source_at,detail) VALUES(e,d,g.last_source_at,report);
 IF p_preview THEN RAISE EXCEPTION USING ERRCODE='ZX203',MESSAGE='PREVIEW';END IF; RETURN report;
 EXCEPTION WHEN SQLSTATE 'ZX203' THEN RETURN report; WHEN OTHERS THEN RETURN jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(SQLERRM,200),'sqlstate',SQLSTATE);END;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.apply_off_window_r203(text,date,boolean) FROM PUBLIC,anon,authenticated,service_role;