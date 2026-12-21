DO $guard$ BEGIN IF md5(pg_get_functiondef('ta_uta_prod_private.apply_intake_pair_r138(uuid,text,date,boolean)'::regprocedure)) IS DISTINCT FROM '8805e76f0d8bb61e3bd07980522296ef' THEN RAISE EXCEPTION 'R148_BASELINE_CHANGED';END IF;END $guard$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.apply_extended_day_pair_r148(p_batch uuid, p_emp text, p_day date, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE e text:=public.normalize_emp_code(p_emp); d date:=p_day; t timestamp:=clock_timestamp() AT TIME ZONE 'Asia/Bangkok';
 src jsonb; z record; prevz record; k record; ci timestamp; co timestamp; ps timestamp; pe timestamp; expected int; n int;
 pre text; prevhash text; nexthash text; schedule_hash text; log_hash text; credit_hash text; srcat timestamptz; qn int;
 aw public.attendance_workday%rowtype; c public.ta_attendance_calculations%rowtype; v jsonb; report jsonb; err text;
 paid numeric; break_mins numeric; ot numeric; regular numeric; late numeric; early numeric; expected_status text; expected_credit int;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR p_batch IS NULL OR nullif(e,'') IS NULL OR d IS NULL OR d<GREATEST(date'2026-12-02',t::date-62) OR d>t::date OR t<d+time'21:00' THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF md5(pg_get_functiondef('public._ta_pattern_gf_punch_step_v616gf()'::regprocedure)) IS DISTINCT FROM '793d5d33af12bfa769ce2c942f855719'
 OR md5(pg_get_functiondef('public._ta_pattern_gf_punch_enqueue_v616gf(text,date)'::regprocedure)) IS DISTINCT FROM 'b43ea1719ba8908e0a69c3ce327a8927'
 OR md5(pg_get_functiondef('public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])'::regprocedure)) IS DISTINCT FROM '632a1a818928284ef31c0ee36d8bb4a7'
 OR md5(pg_get_functiondef('public._ta_pattern_ge_neighbor_hash_v616ge(text,date)'::regprocedure)) IS DISTINCT FROM '6feed5eb5bde25e6f67b065ed8cd37c4'
 OR md5(pg_get_functiondef('public._ta_resolve_effective_normal_shift_v61476(text,date)'::regprocedure)) IS DISTINCT FROM '11736f48874be26f99317aea947ed7ba'
 OR md5(pg_get_functiondef('public._ta_expected_workday_v61448(text,date)'::regprocedure)) IS DISTINCT FROM '5d718ffd213d85d70927a5eeb011ab2a'
 OR md5(pg_get_functiondef('public._ta_missing_punch_hold_r28b(text,date)'::regprocedure)) IS DISTINCT FROM '101beae960cca0340bbe00c03a2b4e18'
 OR md5(pg_get_functiondef('public._ta_previous_cross_midnight_context_v61450(text,date)'::regprocedure)) IS DISTINCT FROM '94fa25e4a31283a20129c79f0555efb5'
 OR md5(pg_get_functiondef('ta_uta_prod_private.export_evidence_r1(date)'::regprocedure)) IS DISTINCT FROM '1f698b01751ce6231093b8fa147970b9'
 THEN RETURN jsonb_build_object('status','STOP_R138_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM public.ta_texttime_auto_control_v616gm06b WHERE id=1 AND is_enabled AND arm_mode='LIVE')
 OR NOT EXISTS(SELECT 1 FROM public.ta_texttime_settings_v616gm02 WHERE singleton AND auto_apply_enabled)
 OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND enabled)
 OR NOT EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE batch_id=p_batch AND status='COMPLETED')
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND daily_limit-day_handled>=100)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND max_total_steps-handled_steps>=100)
 OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING')
 OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 THEN RETURN jsonb_build_object('status','YIELD_GATE');END IF;
 LOCK TABLE public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.r138_intake_pair_audit IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 LOCK TABLE public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,ta_uta_prod_private.r90_csv_endpoint_receipts,public.ta_time_csv_import_batches,public.ta_time_correction_requests IN SHARE MODE NOWAIT;
 IF NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',d)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=t::date AND p.attendance_certify_deadline>=t::date) THEN RETURN jsonb_build_object('status','HOLD_PERIOD');END IF;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.intake_receipts_r1 WHERE batch_id=p_batch AND source_kind='TEXTTIME' AND export_date=d)
 OR NOT EXISTS(SELECT 1 FROM public.ta_texttime_import_batches_v616gm02 WHERE id=p_batch AND source='EMAIL' AND status='SHADOW_READY')
 THEN RETURN jsonb_build_object('status','HOLD_SOURCE_SCOPE');END IF;
 src:=ta_uta_prod_private.export_evidence_r1(d);
 IF src->>'exact_copy_match' IS DISTINCT FROM 'true' OR src->>'batch_id' IS DISTINCT FROM p_batch::text
 OR src->>'metadata_match' IS DISTINCT FROM 'true' OR (src->>'raw_mismatches')::int IS DISTINCT FROM 0 OR (src->>'normalized_mismatches')::int IS DISTINCT FROM 0 THEN RETURN jsonb_build_object('status','HOLD_EXPORT');END IF;
 SELECT * INTO z FROM public._ta_resolve_effective_normal_shift_v61476(e,d);
 IF NOT FOUND OR z.is_night_shift IS DISTINCT FROM false OR z.effective_shift_code NOT IN('S043','STD')
 OR z.shift_start_time IS DISTINCT FROM time'08:30' OR z.shift_end_time IS DISTINCT FROM (CASE WHEN z.effective_shift_code='S043' THEN time'17:30' ELSE time'18:00' END)
 THEN RETURN jsonb_build_object('status','HOLD_SHIFT');END IF;
 ps:=d+z.shift_start_time;pe:=d+z.shift_end_time;
 IF t<pe+interval'3 hours' THEN RETURN jsonb_build_object('status','HOLD_WINDOW_OPEN');END IF;
 expected:=public._ta_expected_workday_v61448(e,d);
 IF expected IS NULL OR expected NOT IN(0,1) OR (expected=1 AND z.is_workday IS DISTINCT FROM true) THEN RETURN jsonb_build_object('status','HOLD_EXPECTED');END IF;
 IF expected=0 AND (NOT EXISTS(SELECT 1 FROM public.ta_resolve_employee_work_pattern_v651(e,d) p WHERE extract(dow FROM d)::int=any(p.weekly_off_dows))
 OR EXISTS(SELECT 1 FROM public.shift_calendar WHERE emp_code=e AND work_date=d) OR z.schedule_source NOT IN('WORK_PATTERN_DEFAULT_SHIFT','EMPLOYEE_DEFAULT_SHIFT'))
 THEN RETURN jsonb_build_object('status','HOLD_OFFDAY_CONTEXT');END IF;
 SELECT * INTO prevz FROM public._ta_resolve_effective_normal_shift_v61476(e,d-1);
 IF NOT FOUND OR prevz.is_night_shift IS DISTINCT FROM false OR prevz.shift_start_time IS NULL OR prevz.shift_end_time<=prevz.shift_start_time
 OR EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(e,d) p WHERE p.previous_cross_midnight)
 THEN RETURN jsonb_build_object('status','HOLD_PREVIOUS_NIGHT');END IF;
 IF EXISTS(SELECT 1 FROM generate_series(-1,0) g(x) WHERE public._ta_missing_punch_hold_r28b(e,d+x) IS DISTINCT FROM true OR public._ta_is_employee_suspended_v616az(e,d+x) IS DISTINCT FROM false
 OR NOT coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d+x)->>'configured')::boolean,false)
 OR NOT coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d+x)->>'allowed')::boolean,false))
 OR (SELECT count(*) FROM public.employees x WHERE public.normalize_emp_code(x."EmployeeId")=e AND x.start_date<=d-1 AND coalesce(x.resign_date,'infinity')>=d)<>1
 OR (SELECT count(*) FROM public.ta_resolve_employee_work_pattern_v651(e,d) p WHERE p.break_minutes=60 AND p.standard_work_minutes IN(480,510))<>1
 OR EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_attendance_certifications WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_time_correction_requests WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_portal_partial_leave_overlays_v61511 WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1 AND is_active)
 OR EXISTS(SELECT 1 FROM public.ta_leave_requests l JOIN public.ta_leave_request_days ld ON ld.request_id=l.id WHERE l.emp_code=e AND ld.leave_date BETWEEN d-1 AND d)
 OR EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1 AND (locked_at IS NOT NULL OR confirmed_at IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 AND (certificate_id IS NOT NULL OR time_correction_request_id IS NOT NULL OR leave_request_id IS NOT NULL OR coalesce(leave_units,0)>0))
 OR EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 AND dispatched_at IS NULL)

 OR EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE emp_code=e AND earned_from_date=d)
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts WHERE emp_code=e AND punch_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM ta_uta_private.raw_rows_v1 x WHERE x.source_kind<>'TEXTTIME' AND x.rejection_reason IS NULL AND x.normalized_punch->>'emp'=e AND (x.normalized_punch->>'stamp')::timestamp::date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d AND (status<>'PROCESSED' OR processed_source_at IS NULL OR processed_source_at<last_source_at))
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r138_intake_pair_audit WHERE batch_id=p_batch AND emp_code=e AND work_date=d AND status='VERIFIED')
 THEN RETURN jsonb_build_object('status','HOLD_PROTECTED_CONTEXT');END IF;
 -- Permit only the absent target or a neutral workday blank, never a previous decision or partial result.
 IF EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date=d) THEN
 IF expected<>1 OR (SELECT count(*) FROM public.attendance_workday a JOIN public.ta_attendance_calculations pc USING(emp_code,work_date) WHERE a.emp_code=e AND a.work_date=d AND a.first_in IS NULL AND a.last_out IS NULL AND a.actual_in_at IS NULL AND a.actual_out_at IS NULL AND a.source_in_date IS NULL AND a.source_out_date IS NULL AND pc.expected_day=1 AND pc.day_type='WORKDAY' AND pc.calculation_status='COVERAGE_UNKNOWN' AND pc.paid_work_minutes=0 AND pc.payable_minutes=0 AND pc.actual_elapsed_minutes=0 AND pc.absence_minutes=0 AND pc.absence_reason IS NULL AND pc.segment_count=1 AND pc.planned_start_at=ps AND pc.planned_end_at=pe)<>1
 OR (SELECT count(*) FROM public.ta_attendance_segment_results a WHERE a.emp_code=e AND a.work_date=d AND a.segment_type='WORK' AND a.actual_start_at IS NULL AND a.actual_end_at IS NULL AND a.actual_overlap_minutes=0)<>1
 OR (SELECT count(*) FROM public.ta_attendance_segment_results WHERE emp_code=e AND work_date=d)<>1 THEN RETURN jsonb_build_object('status','HOLD_TARGET_NOT_NEUTRAL');END IF;
 ELSIF EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d) OR EXISTS(SELECT 1 FROM public.ta_attendance_segment_results WHERE emp_code=e AND work_date=d) THEN RETURN jsonb_build_object('status','HOLD_ORPHAN_TARGET');END IF;
 -- Do not reject generated ordinary plans as a class. Evaluate the actual plan and the previous-day ownership.
 IF EXISTS(SELECT 1 FROM public.ta_daily_work_plans p WHERE p.emp_code=e AND p.work_date=d AND p.status<>'CANCELLED'
 AND (p.status IS DISTINCT FROM 'CONFIRMED' OR p.template_code NOT IN('ST5','ST6','SINGLE_0830_1730','SINGLE_0830_1800','SINGLE_0830')
 OR p.calculation_note IS DISTINCT FROM 'V6.14.4 NORMAL' OR p.day_override_type IS NOT NULL OR p.custom_segments IS NOT NULL OR p.customer_window_start IS NOT NULL OR p.customer_window_end IS NOT NULL OR p.source_leave_request_id IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_daily_work_plans p WHERE p.emp_code=e AND p.work_date=d-1 AND p.status<>'CANCELLED' AND (p.customer_window_start IS NOT NULL OR p.customer_window_end IS NOT NULL OR p.custom_segments IS NOT NULL OR p.source_leave_request_id IS NOT NULL OR (p.template_code NOT IN('ST5','ST6','SINGLE_0830_1730','SINGLE_0830_1800','SINGLE_0830') AND p.day_override_type IS NULL)))
 OR EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments p WHERE p.emp_code=e AND p.work_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments p WHERE p.emp_code=e AND p.work_date=d-1 AND (p.work_mode_code IS DISTINCT FROM 'DYNAMIC_OFF' OR p.generated_shift_code IS NOT NULL OR p.first_segment_end IS NOT NULL OR p.second_segment_start IS NOT NULL OR p.second_segment_planned_end IS NOT NULL OR p.custom_start_time IS NOT NULL OR p.custom_end_time IS NOT NULL OR p.planned_minutes IS DISTINCT FROM 0))
 OR (SELECT count(*) FROM public.shift_calendar WHERE emp_code=e AND work_date=d)>1
 THEN RETURN jsonb_build_object('status','HOLD_SPECIAL_PLAN');END IF;
 SELECT count(*) n,min(r.punch_date+r.punch_time) ci,max(r.punch_date+r.punch_time) co,(array_agg(r.id ORDER BY r.punch_time,r.id))[1] i,(array_agg(r.id ORDER BY r.punch_time,r.id))[2] o INTO k
 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.batch_id=p_batch AND public.normalize_emp_code(r.emp_code)=e AND r.punch_date=d AND r.parse_status='VALID' AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=r.punch_date+r.punch_time;
 ci:=k.ci;co:=k.co;
 IF k.n<>2 OR ci IS NULL OR co IS NULL OR ci NOT BETWEEN ps-interval'3 hours' AND ps+interval'3 hours' OR co NOT BETWEEN pe-interval'3 hours' AND pe+interval'3 hours'
 OR co<=greatest(ci,ps) OR expected IS DISTINCT FROM 1
 THEN RETURN jsonb_build_object('status','HOLD_WINDOW');END IF;
 IF (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date+r.punch_time BETWEEN ps-interval'6 hours' AND pe+interval'8 hours')<>2
 OR (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date=d)<>2
 OR EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND (l.inout_date=d OR l.inout_date+l.inout_time BETWEEN ps-interval'6 hours' AND pe+interval'8 hours'))
 OR EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date IN(d-2,d-1,d+1) AND (a.source_in_date+a.first_in IN(ci,co) OR a.source_out_date+a.last_out IN(ci,co) OR a.actual_in_at IN(ci,co) OR a.actual_out_at IN(ci,co)))
 THEN RETURN jsonb_build_object('status','HOLD_PUNCH_OWNERSHIP');END IF;
 pre:=public._ta_pattern_ge_neighbor_hash_v616ge(e,d);
 prevhash:=md5(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text);nexthash:=md5(ta_uta_prod_private.business_snapshot_r46(e,d+2)::text);
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO credit_hash FROM public.ta_comp_off_credits x WHERE NOT(x.emp_code=e AND x.earned_from_date=d);
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO log_hash FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date BETWEEN d-2 AND d+2 AND x.inout_date<>d;
 SELECT md5(
 coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||
 coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||
 coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')) INTO schedule_hash;
 break_mins:=CASE WHEN co-greatest(ci,ps)>=interval'5 hours' THEN 60 ELSE 0 END;
 paid:=round(extract(epoch FROM(co-greatest(ci,ps)))/60-break_mins,2);
 ot:=CASE WHEN expected=1 THEN round(greatest(0,extract(epoch FROM(co-pe))/60),2) ELSE 0 END;
 regular:=CASE WHEN expected=1 THEN round(paid-ot,2) ELSE 0 END;
 late:=CASE WHEN expected=1 THEN round(greatest(0,extract(epoch FROM(ci-ps))/60),2) ELSE 0 END;
 early:=CASE WHEN expected=1 THEN round(greatest(0,extract(epoch FROM(pe-co))/60),2) ELSE 0 END;
 expected_status:=CASE WHEN expected=0 THEN 'WORKED_ON_WEEKLY_OFF' WHEN late>=30 THEN 'ABSENT' WHEN late>=1 AND early>=1 THEN 'LATE_AND_EARLY_LEAVE' WHEN late>=1 THEN 'LATE' WHEN early>=1 THEN 'EARLY_LEAVE' WHEN ot>0 THEN 'OVERTIME' ELSE 'NORMAL' END;
 BEGIN
  INSERT INTO public.time_logs(emp_code,inout_date,inout_time,inout_mode,verify_mode,reader_name,remarks,source_sheet,source_file,source_row_no,raw_data,source_hash)
  SELECT e,x.ts::date,x.ts::time,x.mode,'TEXTTIME_R138','TEXTTIME_EMAIL','Main TextTime exact normal pair','TEXTTIME','TEXTTIME_R138_MAIN_PAIR',r.line_no,
   jsonb_build_object('batch_id',p_batch,'raw_punch_id',r.id,'work_date',d,'source_coverage_verified',false,'intake_version','R148_EXTENDED_DAY_PAIR'),
   'TEXTTIME_R138:'||md5(e||'|'||d||'|'||x.mode||'|'||r.id)
  FROM (VALUES(k.i,ci,'IN'),(k.o,co,'OUT')) x(id,ts,mode) JOIN public.ta_texttime_raw_punches_v616gm02 r ON r.id=x.id AND r.batch_id=p_batch;
  GET DIAGNOSTICS n=ROW_COUNT;IF n<>2 THEN RAISE EXCEPTION 'R138_INSERT_SCOPE';END IF;
  SELECT count(*) INTO qn FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date IN(d-1,d) AND status='PENDING' AND last_source_at>=statement_timestamp();
  IF qn<>2 THEN RAISE EXCEPTION 'R138_QUEUE_SCOPE';END IF;
  SELECT last_source_at INTO STRICT srcat FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d AND status='PENDING';
  v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,ARRAY[e]);
  SELECT * INTO STRICT aw FROM public.attendance_workday WHERE emp_code=e AND work_date=d;
  SELECT * INTO STRICT c FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d;
  IF v->>'recalculated' IS DISTINCT FROM 'true' OR v->>'attendance_workday_rebuilt' IS DISTINCT FROM 'true'
  OR aw.first_in IS DISTINCT FROM ci::time OR aw.last_out IS DISTINCT FROM co::time OR aw.source_in_date IS DISTINCT FROM d OR aw.source_out_date IS DISTINCT FROM d
  OR aw.is_night_shift IS DISTINCT FROM false OR aw.expected_day IS DISTINCT FROM expected OR aw.locked_at IS NOT NULL OR aw.confirmed_at IS NOT NULL
  OR c.expected_day IS DISTINCT FROM expected OR c.day_type IS DISTINCT FROM (CASE WHEN expected=0 THEN 'WEEKLY_OFF' ELSE 'WORKDAY' END)
  OR c.calculation_status IS DISTINCT FROM expected_status OR c.planned_start_at IS DISTINCT FROM ps OR c.planned_end_at IS DISTINCT FROM pe
  OR c.break_deducted_minutes IS DISTINCT FROM break_mins OR c.paid_work_minutes IS DISTINCT FROM paid OR c.regular_minutes IS NULL OR abs(c.regular_minutes-regular)>0.01 OR c.overtime_minutes IS NULL OR abs(c.overtime_minutes-ot)>0.01
  OR c.offday_work_minutes IS DISTINCT FROM (CASE WHEN expected=0 THEN paid ELSE 0 END) OR c.absence_minutes IS DISTINCT FROM (CASE WHEN late>=30 THEN late ELSE 0 END) OR c.absence_reason IS NOT NULL
  OR (expected=1 AND (c.late_minutes IS DISTINCT FROM late OR c.early_leave_minutes IS DISTINCT FROM early OR c.comp_off_earned IS DISTINCT FROM false))
  OR (expected=0 AND c.comp_off_earned IS DISTINCT FROM c.allow_comp_off)
  OR c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL OR c.leave_request_id IS NOT NULL
  OR public._ta_pattern_ge_neighbor_hash_v616ge(e,d) IS DISTINCT FROM pre
  OR md5(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text) IS DISTINCT FROM prevhash OR md5(ta_uta_prod_private.business_snapshot_r46(e,d+2)::text) IS DISTINCT FROM nexthash
  OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x WHERE NOT(x.emp_code=e AND x.earned_from_date=d)) IS DISTINCT FROM credit_hash
  OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date BETWEEN d-2 AND d+2 AND x.inout_date<>d) IS DISTINCT FROM log_hash
  OR md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')) IS DISTINCT FROM schedule_hash
  THEN RAISE EXCEPTION 'R138_CANONICAL_PARITY expected:% actual:% paid:%/% regular:%/% ot:%/% late:%/% early:%/% neighbor:%',expected_status,c.calculation_status,paid,c.paid_work_minutes,regular,c.regular_minutes,ot,c.overtime_minutes,late,c.late_minutes,early,c.early_leave_minutes,public._ta_pattern_ge_neighbor_hash_v616ge(e,d)=pre;END IF;
  expected_credit:=CASE WHEN c.comp_off_earned THEN 1 ELSE 0 END;
  IF (SELECT count(*) FROM public.ta_comp_off_credits WHERE emp_code=e AND earned_from_date=d)<>expected_credit OR (expected_credit=1 AND NOT EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE emp_code=e AND earned_from_date=d AND earned_units=1 AND used_units=0 AND status='AVAILABLE' AND source_type='AUTO_WEEKLY_OFF_WORK'))
  THEN RAISE EXCEPTION 'R138_CREDIT_PARITY';END IF;
  UPDATE public.ta_pattern_gf_punch_days_v616gf SET status='PROCESSED',processed_source_at=srcat,updated_at=clock_timestamp()
   WHERE emp_code=e AND work_date=d AND status='PENDING' AND last_source_at=srcat;
  IF NOT FOUND THEN RAISE EXCEPTION 'R138_QUEUE_CHANGED';END IF;
  -- Previous day remains on the existing canonical GF worker. Do not mark it processed without rebuilding it.
  report:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ROLLED_BACK' ELSE 'COMMITTED' END,'batch_id',p_batch,'work_date',d,'in',ci,'out',co,'raw_in_id',k.i,'raw_out_id',k.o,'expected_day',expected,'r148_expanded_day_pair',true,'break_minutes',break_mins,'calculation_status',c.calculation_status,'paid',paid,'regular',regular,'ot',ot,'comp_off_earned',c.comp_off_earned,'target_verified',true,'neighbor_unchanged',true,'schedule_unchanged',true,'other_credits_unchanged',true,'previous_worker_pending',true,'finalization_authorized',false,'source_coverage_verified',false);
  INSERT INTO ta_uta_prod_private.r138_intake_pair_audit(batch_id,emp_code,work_date,raw_in_id,raw_out_id,status,detail)
  VALUES(p_batch,e,d,k.i,k.o,'VERIFIED',report) ON CONFLICT(batch_id,emp_code,work_date) DO UPDATE SET raw_in_id=excluded.raw_in_id,raw_out_id=excluded.raw_out_id,status=excluded.status,detail=excluded.detail,attempted_at=clock_timestamp() WHERE r138_intake_pair_audit.status='HOLD';
  IF NOT FOUND THEN RAISE EXCEPTION 'R138_AUDIT_CONFLICT';END IF;
  IF p_preview THEN RAISE EXCEPTION USING ERRCODE='ZX138',MESSAGE='PREVIEW';END IF;
  RETURN report;
 EXCEPTION WHEN SQLSTATE 'ZX138' THEN RETURN report;
 WHEN OTHERS THEN GET STACKED DIAGNOSTICS err=MESSAGE_TEXT;RETURN jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,250),'sqlstate',SQLSTATE);
 END;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.apply_extended_day_pair_r148(uuid,text,date,boolean) FROM PUBLIC,anon,authenticated,service_role;

CREATE TABLE ta_uta_prod_private.r148_day_pair_state(batch_id uuid PRIMARY KEY,work_date date NOT NULL,detail jsonb NOT NULL,last_scan_at timestamptz NOT NULL DEFAULT clock_timestamp(),next_scan_at timestamptz NOT NULL DEFAULT clock_timestamp());
ALTER TABLE ta_uta_prod_private.r148_day_pair_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ta_uta_prod_private.r148_day_pair_state FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.extended_day_scope_r148(p_batch uuid,p_day date)
RETURNS TABLE(emp_code text,raw_in_id bigint,raw_out_id bigint,ci timestamp without time zone,co timestamp without time zone,target text,actionable boolean) LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $fn$
WITH raw AS MATERIALIZED (
 SELECT public.normalize_emp_code(p.emp_code) e,min(p.punch_time) ci,max(p.punch_time) co,(array_agg(p.id ORDER BY p.punch_time,p.id))[1] i,(array_agg(p.id ORDER BY p.punch_time,p.id))[2] o
 FROM public.ta_texttime_raw_punches_v616gm02 p WHERE p.batch_id=p_batch AND p.punch_date=p_day AND p.parse_status='VALID' GROUP BY 1 HAVING count(*)=2 AND min(p.punch_time) BETWEEN time'05:30' AND time'11:30' AND max(p.punch_time) BETWEEN time'14:30' AND time'21:00'
), missing AS MATERIALIZED (
 SELECT r.*,CASE WHEN a.emp_code IS NULL THEN 'ABSENT_ROW' ELSE 'BLANK_ROW' END target
 FROM raw r LEFT JOIN public.attendance_workday a ON a.emp_code=r.e AND a.work_date=p_day LEFT JOIN public.ta_attendance_calculations c ON c.emp_code=r.e AND c.work_date=p_day
 WHERE (a.emp_code IS NULL OR (a.first_in IS NULL AND a.last_out IS NULL AND a.confirmed_at IS NULL AND a.locked_at IS NULL AND c.calculation_status='COVERAGE_UNKNOWN'))
 AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=r.e AND l.inout_date=p_day)
), scope AS MATERIALIZED(
 SELECT m.* FROM missing m CROSS JOIN LATERAL public._ta_resolve_effective_normal_shift_v61476(m.e,p_day) z
 WHERE current_user='postgres' AND z.is_night_shift=false AND z.is_workday AND z.effective_shift_code IN('STD','S043') AND z.shift_start_time=time'08:30' AND z.shift_end_time IN(time'17:30',time'18:00')
 AND m.co BETWEEN z.shift_end_time-interval'3 hours' AND z.shift_end_time+interval'3 hours' AND public._ta_expected_workday_v61448(m.e,p_day)=1
 AND (m.target='BLANK_ROW' OR m.ci>=z.shift_start_time+interval'30 minutes' OR (m.ci>=z.shift_start_time+interval'1 minute' AND m.co<z.shift_end_time) OR m.co-greatest(m.ci,z.shift_start_time)<interval'5 hours')
)
SELECT s.e,s.i,s.o,p_day+s.ci,p_day+s.co,s.target,NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r138_intake_pair_audit a WHERE a.batch_id=p_batch AND a.emp_code=s.e AND a.work_date=p_day AND (a.status='VERIFIED' OR a.attempted_at>statement_timestamp()-interval'2 hours')) FROM scope s;
$fn$;
CREATE FUNCTION ta_uta_prod_private.run_extended_day_r148(p_day date,p_batch uuid,p_preview boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE t timestamptz:=clock_timestamp();today date:=(t AT TIME ZONE 'Asia/Bangkok')::date;k record;v jsonb;routes jsonb:='{}';route text;n int:=0;ok int:=0;pending int;actionable int;report jsonb;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR p_day IS NULL OR p_batch IS NULL OR p_day<greatest(date'2026-12-02',today-62) OR p_day>today OR (t AT TIME ZONE 'Asia/Bangkok')<p_day+time'21:00' THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_extended_day_pair_r148(uuid,text,date,boolean)'::regprocedure)) IS DISTINCT FROM '736d41a0aa71bd2175a5cc2c1c74d4c8' THEN RETURN jsonb_build_object('status','STOP_R148_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r93_verified_exports(p_day,p_day) v WHERE v.batch=p_batch)
 OR NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',p_day)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today) THEN RETURN jsonb_build_object('status','HOLD_EXPORT_OR_PERIOD');END IF;
 IF (t AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED')) OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN jsonb_build_object('status','YIELD_IMPORT_PRIORITY');END IF;
 FOR k IN SELECT * FROM ta_uta_prod_private.extended_day_scope_r148(p_batch,p_day) s WHERE s.actionable ORDER BY s.target DESC,s.emp_code LIMIT 6 LOOP
 EXIT WHEN n>0 AND clock_timestamp()-t>interval'14 seconds';
 v:=ta_uta_prod_private.apply_extended_day_pair_r148(p_batch,k.emp_code,p_day,p_preview);route:=v->>'status';n:=n+1;
 routes:=jsonb_set(routes,array[route],to_jsonb(coalesce((routes->>route)::int,0)+1),true);
 IF route IN('COMMITTED','PREVIEW_ROLLED_BACK') THEN ok:=ok+1;ELSIF route IN('BUSY_NO_CHANGES','YIELD_GATE','STOP_R138_BASELINE') THEN EXIT;
 ELSIF NOT p_preview AND route LIKE 'HOLD%' THEN
 INSERT INTO ta_uta_prod_private.r138_intake_pair_audit(batch_id,emp_code,work_date,raw_in_id,raw_out_id,status,detail) VALUES(p_batch,k.emp_code,p_day,k.raw_in_id,k.raw_out_id,'HOLD',v||jsonb_build_object('r148_expanded_day_pair',true))
 ON CONFLICT(batch_id,emp_code,work_date) DO UPDATE SET detail=excluded.detail,attempted_at=clock_timestamp() WHERE r138_intake_pair_audit.status='HOLD';
 END IF;
 END LOOP;
 SELECT count(*),count(*) FILTER(WHERE s.actionable) INTO pending,actionable FROM ta_uta_prod_private.extended_day_scope_r148(p_batch,p_day) s;
 report:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ONLY' WHEN actionable>0 THEN 'PROCESSING_EXTENDED_DAY_PAIRS' WHEN pending>0 THEN 'EXTENDED_DAY_REVIEW_REQUIRED' ELSE 'EXTENDED_DAY_SCOPE_CHECKED' END,'batch_id',p_batch,'work_date',p_day,'pending',pending,'actionable',actionable,'last_tick_attempted',n,'last_tick_verified',ok,'routes',routes,'full_attendance_completion_verified',false);
 IF NOT p_preview THEN
 INSERT INTO ta_uta_prod_private.r148_day_pair_state(batch_id,work_date,detail,last_scan_at,next_scan_at) VALUES(p_batch,p_day,report,clock_timestamp(),clock_timestamp()+CASE WHEN actionable>0 THEN interval'0 seconds' ELSE interval'30 minutes' END)
 ON CONFLICT(batch_id) DO UPDATE SET detail=excluded.detail,last_scan_at=excluded.last_scan_at,next_scan_at=excluded.next_scan_at;
 END IF;
 RETURN report;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$fn$;
CREATE FUNCTION ta_uta_prod_private.tick_texttime_r148() RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' SET statement_timeout TO '240s' AS $fn$
DECLARE r jsonb;s jsonb;k record;t timestamptz:=clock_timestamp();today date:=(t AT TIME ZONE 'Asia/Bangkok')::date;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R148_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_r147()'::regprocedure)) IS DISTINCT FROM '92a6793a4f9bfb5370ae54906db63c47' THEN RETURN jsonb_build_object('status','STOP_R148_BASELINE');END IF;
 IF extract(minute FROM t AT TIME ZONE 'Asia/Bangkok')::int%10=1 THEN RETURN ta_uta_prod_private.tick_texttime_r147();END IF;
 r:=ta_uta_prod_private.tick_texttime_r138();
 IF r->>'status' IS DISTINCT FROM 'IDLE' OR clock_timestamp()-t>interval'7 seconds' OR (t AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time'20:45' AND time'21:40' OR coalesce((r->'r138_intake'->>'normal_pairs_actionable')::int,0)>0 THEN RETURN r;END IF;
 SELECT v.batch,v.export_day INTO k FROM ta_uta_prod_private.r93_verified_exports(greatest(date'2026-12-02',today-62),today) v JOIN public.ta_system_periods p ON p.period_month=date_trunc('month',v.export_day)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today
 LEFT JOIN ta_uta_prod_private.r148_day_pair_state s ON s.batch_id=v.batch WHERE s.batch_id IS NULL OR s.next_scan_at<=clock_timestamp()
 ORDER BY CASE WHEN v.export_day>=today-2 AND (s.last_scan_at IS NULL OR s.last_scan_at<clock_timestamp()-interval'90 minutes') AND (s.batch_id IS NULL OR coalesce((s.detail->>'actionable')::int,0)>0) THEN 0 ELSE 1 END,coalesce(s.last_scan_at,'-infinity'::timestamptz),v.export_day DESC LIMIT 1;
 IF NOT FOUND THEN RETURN r;END IF;
 s:=ta_uta_prod_private.run_extended_day_r148(k.export_day,k.batch,false);
 RETURN r||jsonb_build_object('r148_extended_day',s);
END $fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.extended_day_scope_r148(uuid,date),ta_uta_prod_private.run_extended_day_r148(date,uuid,boolean),ta_uta_prod_private.tick_texttime_r148() FROM PUBLIC,anon,authenticated,service_role;

DO $guard$ DECLARE j record;BEGIN
 SELECT * INTO STRICT j FROM cron.job WHERE jobid=7;
 IF NOT j.active OR j.command<>'select ta_uta_prod_private.tick_texttime_r147();' OR j.schedule<>'1,7,11,17,21,27,31,37,41,47,51,57 * * * *' THEN RAISE EXCEPTION 'R148_CRON_BASELINE';END IF;
 IF (SELECT count(*) FROM ta_uta_prod_private.r138_intake_pair_audit WHERE status='VERIFIED' AND detail->>'r148_expanded_day_pair'='true')<8 OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r148_day_pair_state WHERE (detail->>'last_tick_verified')::int>0) THEN RAISE EXCEPTION 'R148_TEST_REQUIRED';END IF;
 PERFORM cron.alter_job(7,command:='select ta_uta_prod_private.tick_texttime_r148();');
END $guard$;