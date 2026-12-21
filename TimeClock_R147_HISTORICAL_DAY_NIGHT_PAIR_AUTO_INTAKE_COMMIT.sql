DO $guard$ BEGIN IF md5(pg_get_functiondef('ta_uta_prod_private.apply_intake_pair_r138(uuid,text,date,boolean)'::regprocedure)) IS DISTINCT FROM '8805e76f0d8bb61e3bd07980522296ef' OR md5(pg_get_functiondef('ta_uta_prod_private.apply_night_pair_r140(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '3d7d24287ad5b52c033dc517b099c6e1' THEN RAISE EXCEPTION 'R147_BASELINE_CHANGED'; END IF; END $guard$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.apply_historical_day_pair_r147(p_batch uuid, p_emp text, p_day date, p_preview boolean DEFAULT true)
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
 paid numeric; ot numeric; regular numeric; late numeric; early numeric; expected_status text; expected_credit int;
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
 OR EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_attendance_segment_results WHERE emp_code=e AND work_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE emp_code=e AND earned_from_date=d)
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts WHERE emp_code=e AND punch_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM ta_uta_private.raw_rows_v1 x WHERE x.source_kind<>'TEXTTIME' AND x.rejection_reason IS NULL AND x.normalized_punch->>'emp'=e AND (x.normalized_punch->>'stamp')::timestamp::date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d AND (status<>'PROCESSED' OR processed_source_at IS NULL OR processed_source_at<last_source_at))
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r138_intake_pair_audit WHERE batch_id=p_batch AND emp_code=e AND work_date=d AND status='VERIFIED')
 THEN RETURN jsonb_build_object('status','HOLD_PROTECTED_CONTEXT');END IF;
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
 OR co-greatest(ci,ps)<interval'5 hours'
 OR (expected=1 AND (ci>=ps+interval'30 minutes' OR (ci>=ps+interval'1 minute' AND co<pe)))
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
 paid:=round(extract(epoch FROM(co-greatest(ci,ps)))/60-60,2);
 ot:=CASE WHEN expected=1 THEN round(greatest(0,extract(epoch FROM(co-pe))/60),2) ELSE 0 END;
 regular:=CASE WHEN expected=1 THEN round(paid-ot,2) ELSE 0 END;
 late:=CASE WHEN expected=1 THEN round(greatest(0,extract(epoch FROM(ci-ps))/60),2) ELSE 0 END;
 early:=CASE WHEN expected=1 THEN round(greatest(0,extract(epoch FROM(pe-co))/60),2) ELSE 0 END;
 expected_status:=CASE WHEN expected=0 THEN 'WORKED_ON_WEEKLY_OFF' WHEN late>=1 THEN 'LATE' WHEN early>=1 THEN 'EARLY_LEAVE' WHEN ot>0 THEN 'OVERTIME' ELSE 'NORMAL' END;
 BEGIN
  INSERT INTO public.time_logs(emp_code,inout_date,inout_time,inout_mode,verify_mode,reader_name,remarks,source_sheet,source_file,source_row_no,raw_data,source_hash)
  SELECT e,x.ts::date,x.ts::time,x.mode,'TEXTTIME_R138','TEXTTIME_EMAIL','Main TextTime exact normal pair','TEXTTIME','TEXTTIME_R138_MAIN_PAIR',r.line_no,
   jsonb_build_object('batch_id',p_batch,'raw_punch_id',r.id,'work_date',d,'source_coverage_verified',false,'intake_version','R138_MAIN_PAIR'),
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
  OR c.break_deducted_minutes IS DISTINCT FROM 60 OR c.paid_work_minutes IS DISTINCT FROM paid OR c.regular_minutes IS NULL OR abs(c.regular_minutes-regular)>0.01 OR c.overtime_minutes IS NULL OR abs(c.overtime_minutes-ot)>0.01
  OR c.offday_work_minutes IS DISTINCT FROM (CASE WHEN expected=0 THEN paid ELSE 0 END) OR c.absence_minutes IS DISTINCT FROM 0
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
  report:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ROLLED_BACK' ELSE 'COMMITTED' END,'batch_id',p_batch,'work_date',d,'in',ci,'out',co,'raw_in_id',k.i,'raw_out_id',k.o,'expected_day',expected,'calculation_status',c.calculation_status,'paid',paid,'regular',regular,'ot',ot,'comp_off_earned',c.comp_off_earned,'target_verified',true,'neighbor_unchanged',true,'schedule_unchanged',true,'other_credits_unchanged',true,'previous_worker_pending',true,'finalization_authorized',false,'source_coverage_verified',false);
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
CREATE OR REPLACE FUNCTION ta_uta_prod_private.apply_historical_night_pair_r147(p_emp text, p_day date, p_batch uuid, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE e text:=public.normalize_emp_code(p_emp);d date:=p_day;t timestamp:=clock_timestamp() AT TIME ZONE 'Asia/Bangkok';today date:=t::date;
 z record;prevz record;nextz record;k record;src jsonb;src2 jsonb;ci timestamp;co timestamp;ps timestamp;pe timestamp;
 prior_g public.ta_pattern_gf_punch_days_v616gf%rowtype; prior_exists boolean; prior_json jsonb; next_g public.ta_pattern_gf_punch_days_v616gf%rowtype; next_exists boolean; next_json jsonb; next_hash text; source_at timestamptz; n int; qn int;
 h text; prev2_hash text; next2_hash text; prev_hash text; credit_hash text; log_hash text; plan_hash text;
 aw public.attendance_workday%rowtype;c public.ta_attendance_calculations%rowtype;
 paid numeric;reg numeric;ot numeric;late numeric;early numeric;expected_status text;v jsonb;report jsonb;err text;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR nullif(e,'') IS NULL OR d IS NULL OR p_batch IS NULL OR d<greatest(date'2026-12-02',today-62) OR t<d+1+time'21:00' OR d>today-1 THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF ta_uta_prod_private.assert_baseline_r1()<>14 OR EXISTS(SELECT 1 FROM (VALUES
 ('public._ta_pattern_ge_neighbor_hash_v616ge(text,date)','6feed5eb5bde25e6f67b065ed8cd37c4'),
 ('public._ta_pattern_gf_punch_capture_v616gf()','9cb005eb1433e35a60bd518eb47b7049'),
 ('public._ta_pattern_gf_punch_enqueue_v616gf(text,date)','b43ea1719ba8908e0a69c3ce327a8927'),
 ('public._ta_pattern_gf_punch_step_v616gf()','793d5d33af12bfa769ce2c942f855719'),
 ('public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])','632a1a818928284ef31c0ee36d8bb4a7'),
 ('public._ta_resolve_effective_normal_shift_v61476(text,date)','11736f48874be26f99317aea947ed7ba'),
 ('public._ta_missing_punch_hold_r28b(text,date)','101beae960cca0340bbe00c03a2b4e18'),
 ('public._ta_expected_workday_v61448(text,date)','5d718ffd213d85d70927a5eeb011ab2a'),
 ('public._ta_previous_cross_midnight_context_v61450(text,date)','94fa25e4a31283a20129c79f0555efb5'),
 ('ta_uta_prod_private.business_snapshot_r46(text,date)','bfa6280fb1cad12863dd6fe5a7e32610'),
 ('ta_uta_prod_private.export_evidence_r1(date)','1f698b01751ce6231093b8fa147970b9'),
 ('ta_uta_prod_private.csv_protected_r90(text,date)','7fbe747fcb4efd544cba721dbf99367e'),
 ('public.ta_import_time_csv_chunk_r90(uuid,jsonb)','305bebdbded12ef08c1a151f9513ea3f'),
 ('public.ta_finish_time_csv_import_r90(uuid)','b4f727b30532cfd4051f56aa11df82a0')
 ) x(sig,hash) WHERE md5(pg_get_functiondef(to_regprocedure(x.sig))) IS DISTINCT FROM x.hash) THEN RETURN jsonb_build_object('status','STOP_R140_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND enabled)
 OR NOT EXISTS(SELECT 1 FROM public.ta_texttime_auto_control_v616gm06b WHERE id=1 AND is_enabled AND arm_mode='LIVE') OR NOT EXISTS(SELECT 1 FROM public.ta_texttime_settings_v616gm02 WHERE singleton AND auto_apply_enabled)
 OR t::time BETWEEN time'20:45' AND time'21:40'
 OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING')
 OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED'))
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND daily_limit-day_handled>=100)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND max_total_steps-handled_steps>=100)
 THEN RETURN jsonb_build_object('status','YIELD_GATE');END IF;
 LOCK TABLE public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.r140_night_audit IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 LOCK TABLE public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,ta_uta_prod_private.r90_csv_endpoint_receipts,ta_uta_prod_private.r90_csv_finish_receipts,public.ta_time_csv_import_batches,public.ta_time_correction_requests IN SHARE MODE NOWAIT;
 IF NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',d)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today)
 OR EXISTS(SELECT 1 FROM generate_series(-1,1) g(i) WHERE public._ta_missing_punch_hold_r28b(e,d+i) IS DISTINCT FROM true)
 OR public._ta_expected_workday_v61448(e,d) IS DISTINCT FROM 1
 OR NOT coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d)->>'configured')::boolean,false) OR NOT coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d)->>'allowed')::boolean,false)
 THEN RETURN jsonb_build_object('status','HOLD_PERIOD_OR_EXPECTED');END IF;
 SELECT * INTO z FROM public._ta_resolve_effective_normal_shift_v61476(e,d);
 IF NOT FOUND OR z.is_workday IS DISTINCT FROM true OR z.is_night_shift IS DISTINCT FROM true OR z.effective_shift_code NOT IN('S134','S135') OR z.shift_start_time IS DISTINCT FROM time'19:30' OR z.shift_end_time IS DISTINCT FROM (CASE WHEN z.effective_shift_code='S135' THEN time'04:30' ELSE time'05:00' END) THEN RETURN jsonb_build_object('status','HOLD_SHIFT');END IF;
 ps:=d+z.shift_start_time;pe:=d+1+z.shift_end_time;
 SELECT * INTO prevz FROM public._ta_resolve_effective_normal_shift_v61476(e,d-1);
 IF NOT FOUND OR prevz.is_night_shift IS DISTINCT FROM true OR prevz.shift_start_time IS DISTINCT FROM time'19:30' OR prevz.shift_end_time IS NULL OR prevz.shift_end_time NOT IN(time'04:30',time'05:00') THEN RETURN jsonb_build_object('status','HOLD_PREVIOUS_OWNERSHIP');END IF;
 SELECT * INTO nextz FROM public._ta_resolve_effective_normal_shift_v61476(e,d+1);
 IF NOT FOUND OR nextz.is_night_shift IS DISTINCT FROM true OR nextz.shift_start_time IS DISTINCT FROM time'19:30' OR nextz.shift_end_time IS NULL OR nextz.shift_end_time NOT IN(time'04:30',time'05:00') THEN RETURN jsonb_build_object('status','HOLD_NEXT_OWNERSHIP');END IF;
 IF (SELECT count(*) FROM public.employees x WHERE public.normalize_emp_code(x."EmployeeId")=e AND x.start_date<=d-1 AND coalesce(x.resign_date,'infinity')>=d+1)<>1
 OR EXISTS(SELECT 1 FROM generate_series(-1,1) g(i) WHERE public._ta_is_employee_suspended_v616az(e,d+i) IS DISTINCT FROM false)
 OR (SELECT count(*) FROM public.ta_resolve_employee_work_pattern_v651(e,d) p WHERE p.break_minutes=60 AND p.standard_work_minutes IN(480,510))<>1
 OR EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_attendance_certifications WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_time_correction_requests WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_portal_partial_leave_overlays_v61511 WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1 AND is_active)
 OR EXISTS(SELECT 1 FROM public.ta_leave_requests l JOIN public.ta_leave_request_days ld ON ld.request_id=l.id WHERE l.emp_code=e AND ld.leave_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1 AND (locked_at IS NOT NULL OR confirmed_at IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1 AND (certificate_id IS NOT NULL OR time_correction_request_id IS NOT NULL OR leave_request_id IS NOT NULL OR coalesce(leave_units,0)>0))
 OR EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 AND dispatched_at IS NULL)
 OR EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE emp_code=e AND earned_from_date=d)
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts WHERE emp_code=e AND punch_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM ta_uta_private.raw_rows_v1 x WHERE x.source_kind<>'TEXTTIME' AND x.rejection_reason IS NULL AND x.normalized_punch->>'emp'=e AND (x.normalized_punch->>'stamp')::timestamp::date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 AND (status<>'PROCESSED' OR processed_source_at IS NULL OR processed_source_at<last_source_at))
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r140_night_audit WHERE batch_id=p_batch AND emp_code=e AND work_date=d AND status='VERIFIED')
 THEN RETURN jsonb_build_object('status','HOLD_PROTECTED_CONTEXT');END IF;
 IF EXISTS(SELECT 1 FROM public.ta_daily_work_plans p WHERE p.emp_code=e AND p.work_date BETWEEN d-1 AND d+1 AND p.status<>'CANCELLED' AND (p.status IS DISTINCT FROM 'CONFIRMED' OR p.template_code NOT IN('ST5','ST6') OR p.calculation_note IS DISTINCT FROM 'V6.14.4 NORMAL' OR p.day_override_type IS NOT NULL OR p.custom_segments IS NOT NULL OR p.customer_window_start IS NOT NULL OR p.customer_window_end IS NOT NULL OR p.source_leave_request_id IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.shift_calendar WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 GROUP BY work_date HAVING count(*)>1)
 THEN RETURN jsonb_build_object('status','HOLD_SPECIAL_PLAN');END IF;
 -- Allow an absent target or a precisely neutral blank target, not a certified/decided or partial result.
 IF EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date=d) THEN
  IF (SELECT count(*) FROM public.attendance_workday a JOIN public.ta_attendance_calculations pc USING(emp_code,work_date) WHERE a.emp_code=e AND a.work_date=d AND a.first_in IS NULL AND a.last_out IS NULL AND a.actual_in_at IS NULL AND a.actual_out_at IS NULL AND a.source_in_date IS NULL AND a.source_out_date IS NULL AND pc.expected_day=1 AND pc.day_type='WORKDAY' AND pc.calculation_status='COVERAGE_UNKNOWN' AND pc.paid_work_minutes=0 AND pc.payable_minutes=0 AND pc.actual_elapsed_minutes=0 AND pc.absence_minutes=0 AND pc.absence_reason IS NULL AND pc.segment_count=1 AND pc.planned_start_at=ps AND pc.planned_end_at=pe)<>1
  OR (SELECT count(*) FROM public.ta_attendance_segment_results s WHERE s.emp_code=e AND s.work_date=d AND s.segment_type='WORK' AND s.actual_start_at IS NULL AND s.actual_end_at IS NULL AND s.actual_overlap_minutes=0)<>1
  OR (SELECT count(*) FROM public.ta_attendance_segment_results WHERE emp_code=e AND work_date=d)<>1
  THEN RETURN jsonb_build_object('status','HOLD_TARGET_NOT_NEUTRAL');END IF;
 ELSIF EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d) OR EXISTS(SELECT 1 FROM public.ta_attendance_segment_results WHERE emp_code=e AND work_date=d) THEN RETURN jsonb_build_object('status','HOLD_ORPHAN_TARGET');END IF;
 SELECT count(*) n,min(r.punch_date+r.punch_time) ci,max(r.punch_date+r.punch_time) co,(array_agg(r.id ORDER BY r.punch_date,r.punch_time,r.id))[1] i,(array_agg(r.id ORDER BY r.punch_date,r.punch_time,r.id))[2] o,(array_agg(r.batch_id::text ORDER BY r.punch_date,r.punch_time,r.id))[1] ib,(array_agg(r.batch_id::text ORDER BY r.punch_date,r.punch_time,r.id))[2] ob INTO k
 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date+r.punch_time BETWEEN ps-interval'6 hours' AND pe+interval'8 hours';
 ci:=k.ci;co:=k.co;
 IF k.n<>2 OR ci IS NULL OR co IS NULL OR ci NOT BETWEEN ps-interval'3 hours' AND ps+interval'3 hours' OR co NOT BETWEEN pe-interval'3 hours' AND pe+interval'3 hours' OR ci::date<>d OR co::date<>d+1 OR co-greatest(ci,ps)<interval'5 hours' OR (ci>=ps+interval'1 minute' AND co<pe) THEN RETURN jsonb_build_object('status','HOLD_RAW_WINDOW');END IF;
 src:=ta_uta_prod_private.export_evidence_r1(d);src2:=ta_uta_prod_private.export_evidence_r1(d+1);
 IF src->>'exact_copy_match' IS DISTINCT FROM 'true' OR src->>'metadata_match' IS DISTINCT FROM 'true' OR (src->>'raw_mismatches')::int IS DISTINCT FROM 0 OR (src->>'normalized_mismatches')::int IS DISTINCT FROM 0
 OR src2->>'exact_copy_match' IS DISTINCT FROM 'true' OR src2->>'metadata_match' IS DISTINCT FROM 'true' OR (src2->>'raw_mismatches')::int IS DISTINCT FROM 0 OR (src2->>'normalized_mismatches')::int IS DISTINCT FROM 0
 OR src2->>'batch_id' IS DISTINCT FROM p_batch::text OR k.ib IS NULL OR k.ib NOT IN(src->>'batch_id',src2->>'batch_id') OR k.ob IS DISTINCT FROM p_batch::text
 OR (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(d,d+1))<>2
 OR (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.id IN(k.i,k.o) AND r.parse_status='VALID' AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=r.punch_date+r.punch_time)<>2 THEN RETURN jsonb_build_object('status','HOLD_SOURCE_EVIDENCE');END IF;
 IF EXISTS(SELECT 1 FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date+x.inout_time BETWEEN ps-interval'6 hours' AND pe+interval'8 hours')
 OR EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date IN(d-2,d-1,d+1,d+2) AND (a.source_in_date+a.first_in IN(ci,co) OR a.source_out_date+a.last_out IN(ci,co) OR a.actual_in_at IN(ci,co) OR (a.first_in IS NULL)<>(a.last_out IS NULL)))
 OR EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(e,d) x WHERE x.previous_owned_until_at>=ci)
 THEN RETURN jsonb_build_object('status','HOLD_OWNERSHIP');END IF;
 SELECT * INTO prior_g FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d-1 FOR UPDATE NOWAIT;
 prior_exists:=FOUND;prior_json:=CASE WHEN prior_exists THEN to_jsonb(prior_g) ELSE NULL END;
 SELECT * INTO next_g FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d+1 FOR UPDATE NOWAIT;
 next_exists:=FOUND;next_json:=CASE WHEN next_exists THEN to_jsonb(next_g) ELSE NULL END;
 h:=public._ta_pattern_ge_neighbor_hash_v616ge(e,d);
 prev_hash:=md5((ta_uta_prod_private.business_snapshot_r46(e,d-1)-'logs')::text);next_hash:=md5((ta_uta_prod_private.business_snapshot_r46(e,d+1)-'logs')::text);
 prev2_hash:=md5(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text);
 next2_hash:=md5(ta_uta_prod_private.business_snapshot_r46(e,d+2)::text);
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO credit_hash FROM public.ta_comp_off_credits x;
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO log_hash FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date BETWEEN d-2 AND d+2 AND (x.inout_date+x.inout_time) NOT IN(ci,co);
 SELECT md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')) INTO plan_hash;
 paid:=round(extract(epoch FROM(co-greatest(ci,ps)))/60-60,2);
 ot:=round(greatest(0,extract(epoch FROM(co-pe))/60),2);
 reg:=round(paid-greatest(0,extract(epoch FROM(co-pe))/60),2);
 late:=round(greatest(0,extract(epoch FROM(ci-ps))/60),2);early:=round(greatest(0,extract(epoch FROM(pe-co))/60),2);
 expected_status:=CASE WHEN late>=30 THEN 'ABSENT' WHEN late>=1 THEN 'LATE' WHEN early>=1 THEN 'EARLY_LEAVE' WHEN ot>0 THEN 'OVERTIME' ELSE 'NORMAL' END;
 BEGIN
  INSERT INTO public.time_logs(emp_code,inout_date,inout_time,inout_mode,verify_mode,reader_name,remarks,source_sheet,source_file,source_row_no,raw_data,source_hash)
  SELECT e,r.punch_date,r.punch_time,CASE WHEN r.id=k.i THEN 'IN' ELSE 'OUT' END,'TEXTTIME_R140','TEXTTIME_EMAIL','Verified overnight pair at intake','TEXTTIME','TEXTTIME_R140_NIGHT',r.line_no,jsonb_build_object('intake_version','R140_NIGHT','batch_id',r.batch_id,'raw_punch_id',r.id,'work_date',d,'source_coverage_verified',false),'TEXTTIME_R140:'||md5(e||'|'||d||'|'||r.id)
  FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.id IN(k.i,k.o) AND r.parse_status='VALID';
  GET DIAGNOSTICS n=ROW_COUNT;IF n<>2 THEN RAISE EXCEPTION 'R140_INSERT_SCOPE';END IF;
  SELECT count(*) INTO qn FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date IN(d-1,d,d+1) AND status='PENDING' AND last_source_at>=statement_timestamp();
  IF qn<>3 THEN RAISE EXCEPTION 'R140_QUEUE_SCOPE';END IF;
  SELECT last_source_at INTO STRICT source_at FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d AND status='PENDING';
  IF prior_exists THEN UPDATE public.ta_pattern_gf_punch_days_v616gf SET event_count=prior_g.event_count,last_source_at=prior_g.last_source_at,processed_source_at=prior_g.processed_source_at,status=prior_g.status,last_error=prior_g.last_error,updated_at=prior_g.updated_at WHERE emp_code=e AND work_date=d-1 AND status='PENDING' AND event_count=prior_g.event_count+1 AND last_source_at>=statement_timestamp();
  ELSE DELETE FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d-1 AND status='PENDING' AND event_count=1 AND processed_source_at IS NULL AND last_source_at>=statement_timestamp();END IF;
  GET DIAGNOSTICS n=ROW_COUNT;IF n<>1 THEN RAISE EXCEPTION 'R140_PREVIOUS_QUEUE';END IF;
  IF next_exists THEN UPDATE public.ta_pattern_gf_punch_days_v616gf SET event_count=next_g.event_count,last_source_at=next_g.last_source_at,processed_source_at=next_g.processed_source_at,status=next_g.status,last_error=next_g.last_error,updated_at=next_g.updated_at WHERE emp_code=e AND work_date=d+1 AND status='PENDING' AND event_count=next_g.event_count+1 AND last_source_at>=statement_timestamp();
  ELSE DELETE FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d+1 AND status='PENDING' AND event_count=1 AND processed_source_at IS NULL AND last_source_at>=statement_timestamp();END IF;
  GET DIAGNOSTICS n=ROW_COUNT;IF n<>1 THEN RAISE EXCEPTION 'R140_NEXT_QUEUE';END IF;
  v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,ARRAY[e]);
  SELECT * INTO STRICT aw FROM public.attendance_workday WHERE emp_code=e AND work_date=d;
  SELECT * INTO STRICT c FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d;
  IF v->>'recalculated' IS DISTINCT FROM 'true' OR v->>'attendance_workday_rebuilt' IS DISTINCT FROM 'true'
  OR aw.source_in_date+aw.first_in IS DISTINCT FROM ci OR aw.source_out_date+aw.last_out IS DISTINCT FROM co OR aw.is_night_shift IS DISTINCT FROM true OR aw.expected_day IS DISTINCT FROM 1 OR aw.locked_at IS NOT NULL OR aw.confirmed_at IS NOT NULL
  OR c.expected_day IS DISTINCT FROM 1 OR c.day_type IS DISTINCT FROM 'WORKDAY' OR c.planned_start_at IS DISTINCT FROM ps OR c.planned_end_at IS DISTINCT FROM pe OR c.calculation_status IS DISTINCT FROM expected_status OR c.paid_work_minutes IS DISTINCT FROM paid
  OR c.regular_minutes IS NULL OR abs(c.regular_minutes-reg)>0.01 OR c.overtime_minutes IS NULL OR abs(c.overtime_minutes-ot)>0.01 OR c.break_deducted_minutes IS DISTINCT FROM 60 OR c.late_minutes IS DISTINCT FROM late OR c.early_leave_minutes IS DISTINCT FROM early OR c.absence_minutes IS DISTINCT FROM (CASE WHEN late>=30 THEN late ELSE 0 END) OR c.absence_reason IS NOT NULL OR c.offday_work_minutes IS DISTINCT FROM 0 OR c.comp_off_earned IS DISTINCT FROM false
  OR c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL OR c.leave_request_id IS NOT NULL
  OR NOT EXISTS(SELECT 1 FROM public.ta_attendance_segment_results s WHERE s.emp_code=e AND s.work_date=d AND s.segment_type='WORK' AND s.actual_start_at IS NOT NULL AND s.actual_end_at IS NOT NULL)
  OR NOT EXISTS(SELECT 1 FROM public.ta_attendance_detail_view a WHERE a.emp_code=e AND a.work_date=d AND a.first_in=ci::time AND a.last_out=co::time)
  OR public._ta_pattern_ge_neighbor_hash_v616ge(e,d) IS DISTINCT FROM h
  OR md5((ta_uta_prod_private.business_snapshot_r46(e,d-1)-'logs')::text) IS DISTINCT FROM prev_hash OR md5((ta_uta_prod_private.business_snapshot_r46(e,d+1)-'logs')::text) IS DISTINCT FROM next_hash OR md5(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text) IS DISTINCT FROM prev2_hash OR md5(ta_uta_prod_private.business_snapshot_r46(e,d+2)::text) IS DISTINCT FROM next2_hash
  OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x) IS DISTINCT FROM credit_hash
  OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date BETWEEN d-2 AND d+2 AND (x.inout_date+x.inout_time) NOT IN(ci,co)) IS DISTINCT FROM log_hash
  OR md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')) IS DISTINCT FROM plan_hash
  OR (SELECT to_jsonb(x) FROM public.ta_pattern_gf_punch_days_v616gf x WHERE x.emp_code=e AND x.work_date=d-1) IS DISTINCT FROM prior_json OR (SELECT to_jsonb(x) FROM public.ta_pattern_gf_punch_days_v616gf x WHERE x.emp_code=e AND x.work_date=d+1) IS DISTINCT FROM next_json
  THEN RAISE EXCEPTION 'R140_CANONICAL_PARITY status:%/% paid:%/% regular:%/% ot:%/% neighbor:%',expected_status,c.calculation_status,paid,c.paid_work_minutes,reg,c.regular_minutes,ot,c.overtime_minutes,public._ta_pattern_ge_neighbor_hash_v616ge(e,d)=h;END IF;
  UPDATE public.ta_pattern_gf_punch_days_v616gf SET status='PROCESSED',processed_source_at=source_at,updated_at=clock_timestamp()
   WHERE emp_code=e AND work_date=d AND status='PENDING' AND last_source_at=source_at;
  IF NOT FOUND THEN RAISE EXCEPTION 'R140_TARGET_QUEUE_CHANGED';END IF;
  report:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ROLLED_BACK' ELSE 'COMMITTED' END,'batch_id',p_batch,'in_batch_id',k.ib,'out_batch_id',k.ob,'work_date',d,'in',ci,'out',co,'raw_in_id',k.i,'raw_out_id',k.o,'paid',paid,'regular',reg,'ot',ot,'calculation_status',c.calculation_status,'previous_queue_existed',prior_exists,'previous_queue_unchanged',true,'next_queue_unchanged',true,'next_snapshot_hash',next_hash,'previous_snapshot_hash',prev_hash,'neighbor_unchanged',true,'schedule_unchanged',true,'credits_unchanged',true,'source_exports_verified',true,'target_verified',true,'source_coverage_verified',false,'finalization_authorized',false);
  INSERT INTO ta_uta_prod_private.r140_night_audit(batch_id,emp_code,work_date,status,detail) VALUES(p_batch,e,d,'VERIFIED',report)
   ON CONFLICT(batch_id,emp_code,work_date) DO UPDATE SET status=excluded.status,detail=excluded.detail,attempted_at=clock_timestamp() WHERE r140_night_audit.status='HOLD';
  IF NOT FOUND THEN RAISE EXCEPTION 'R140_AUDIT_CONFLICT';END IF;
  IF p_preview THEN RAISE EXCEPTION USING ERRCODE='ZX140',MESSAGE='PREVIEW';END IF;
  RETURN report;
 EXCEPTION WHEN SQLSTATE 'ZX140' THEN RETURN report;
 WHEN OTHERS THEN GET STACKED DIAGNOSTICS err=MESSAGE_TEXT;RETURN jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,250),'sqlstate',SQLSTATE);
 END;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.apply_historical_day_pair_r147(uuid,text,date,boolean),ta_uta_prod_private.apply_historical_night_pair_r147(text,date,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION ta_uta_prod_private.run_historical_day_pair_r147(p_batch uuid, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE t timestamptz:=clock_timestamp(); today date:=(t AT TIME ZONE 'Asia/Bangkok')::date; d date; k record; v jsonb; gate jsonb; routes jsonb:='{}'; route text;
 attempted int:=0; recovered int:=0; passed int:=0; held int:=0; scope_n int; matched_n int; actionable_n int; remaining int; other_groups int; total_groups int; verified_n int; review_n int; summary jsonb; stage text;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR p_batch IS NULL THEN RAISE EXCEPTION 'R138_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_historical_day_pair_r147(uuid,text,date,boolean)'::regprocedure)) IS DISTINCT FROM '2960f775b17d0af0d1ace940f3900ef0' THEN RETURN jsonb_build_object('status','STOP_R138_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 SELECT i.export_date INTO d FROM ta_uta_prod_private.intake_receipts_r1 i JOIN public.ta_texttime_auto_queue_v616gm06b q ON q.batch_id=i.batch_id AND q.status='COMPLETED'
 WHERE i.batch_id=p_batch AND i.source_kind='TEXTTIME' AND i.export_date BETWEEN greatest(date'2026-12-02',today-62) AND today-2;
 IF NOT FOUND OR (t AT TIME ZONE 'Asia/Bangkok')<d+time'21:00' THEN RETURN jsonb_build_object('status','HOLD_BATCH_SCOPE');END IF;
 IF NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',d)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today) THEN RETURN jsonb_build_object('status','HOLD_PERIOD');END IF;
 IF EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED')) THEN RETURN jsonb_build_object('status','YIELD_GATE');END IF;
 gate:=ta_uta_prod_private.shared_postcheck_r70();
 IF gate->>'status' IS DISTINCT FROM 'POSTCHECK_OK' THEN RETURN gate;END IF;
 -- Prioritize ordinary workdays; every write has independent source, policy, canonical math and neighbor checks.
 FOR k IN SELECT * FROM ta_uta_prod_private.intake_pair_scope_r138(p_batch,d) x WHERE NOT x.matched AND x.actionable ORDER BY x.expected_day DESC,x.emp_code LIMIT 12 LOOP
  EXIT WHEN attempted>0 AND clock_timestamp()-t>interval'15 seconds';
  v:=ta_uta_prod_private.apply_historical_day_pair_r147(p_batch,k.emp_code,d,p_preview);
  route:=coalesce(v->>'status','UNKNOWN');attempted:=attempted+1;
  routes:=jsonb_set(routes,ARRAY[route],to_jsonb(coalesce((routes->>route)::int,0)+1),true);
  IF route='COMMITTED' THEN recovered:=recovered+1;
  ELSIF route='PREVIEW_ROLLED_BACK' THEN passed:=passed+1;
  ELSIF route IN('BUSY_NO_CHANGES','YIELD_GATE','STOP_R138_BASELINE') THEN EXIT;
  ELSE held:=held+1;
   IF NOT p_preview THEN
    INSERT INTO ta_uta_prod_private.r138_intake_pair_audit(batch_id,emp_code,work_date,raw_in_id,raw_out_id,status,detail)
    VALUES(p_batch,k.emp_code,d,k.raw_in_id,k.raw_out_id,'HOLD',v)
    ON CONFLICT(batch_id,emp_code,work_date) DO UPDATE SET raw_in_id=excluded.raw_in_id,raw_out_id=excluded.raw_out_id,detail=excluded.detail,attempted_at=clock_timestamp() WHERE r138_intake_pair_audit.status='HOLD';
   END IF;
  END IF;
 END LOOP;
 IF p_preview THEN RETURN jsonb_build_object('status','PREVIEW_COMPLETE','attempted',attempted,'preview_passed',passed,'held',held,'routes',routes);END IF;
 SELECT count(*),count(*) FILTER(WHERE matched),count(*) FILTER(WHERE NOT matched AND actionable) INTO scope_n,matched_n,actionable_n FROM ta_uta_prod_private.intake_pair_scope_r138(p_batch,d);
 SELECT count(*) INTO total_groups FROM (SELECT public.normalize_emp_code(emp_code),punch_date FROM public.ta_texttime_raw_punches_v616gm02 WHERE batch_id=p_batch AND parse_status='VALID' GROUP BY 1,2) r;
 SELECT count(*) FILTER(WHERE status='VERIFIED'),count(*) FILTER(WHERE status='HOLD') INTO verified_n,review_n FROM ta_uta_prod_private.r138_intake_pair_audit WHERE batch_id=p_batch;
 remaining:=scope_n-matched_n;other_groups:=greatest(0,total_groups-scope_n);
 stage:=CASE WHEN actionable_n>0 THEN 'PROCESSING_NORMAL_PAIRS' WHEN remaining>0 THEN 'REVIEW_REQUIRED_NORMAL_PAIRS' WHEN other_groups>0 THEN 'NORMAL_PAIRS_COMPLETE_OTHER_CONTEXT_REVIEW' ELSE 'NORMAL_PAIRS_SCOPE_COMPLETE' END;
 summary:=jsonb_build_object('status',stage,'export_date',d,'source_import_completed',true,'normal_pair_scope',scope_n,'normal_pairs_matched',matched_n,'normal_pairs_remaining',remaining,'normal_pairs_actionable',actionable_n,'source_employee_date_groups',total_groups,'other_context_groups_not_assessed',other_groups,'verified_r138',verified_n,'hold_r138',review_n,'last_tick_recovered',recovered,'last_tick_attempted',attempted,'routes',routes,'full_attendance_completion_verified',false);
 INSERT INTO ta_uta_prod_private.r138_intake_batch_state(batch_id,export_date,attendance_status,detail,next_scan_at)
 VALUES(p_batch,d,stage,summary,clock_timestamp()+CASE WHEN actionable_n>0 THEN interval'0' ELSE interval'10 minutes' END)
 ON CONFLICT(batch_id) DO UPDATE SET attendance_status=excluded.attendance_status,detail=excluded.detail,last_scan_at=clock_timestamp(),next_scan_at=excluded.next_scan_at;
 UPDATE public.ta_texttime_auto_queue_v616gm06b SET last_apply_result=coalesce(last_apply_result,'{}'::jsonb)||jsonb_build_object('r138_attendance',summary)
 WHERE batch_id=p_batch AND status='COMPLETED';
 RETURN summary;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$function$
;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.run_historical_night_pair_r147(p_day date, p_batch uuid, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE t timestamptz:=clock_timestamp(); today date:=(t AT TIME ZONE 'Asia/Bangkok')::date; k record;r jsonb; n integer:=0; applied integer:=0; routes jsonb:='{}'; classes jsonb; q integer; matched integer; pending integer; held integer; verified integer; report jsonb;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR p_day IS NULL OR p_batch IS NULL OR p_day<greatest(date'2026-12-02',today-62) OR p_day>today-1 THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_historical_night_pair_r147(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '0be61287dbe4dd8f5dd569c9a70bccbc' THEN RETURN jsonb_build_object('status','STOP_R147_BASELINE');END IF;
 IF NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',p_day)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today) THEN RETURN jsonb_build_object('status','HOLD_PERIOD');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r93_verified_exports(p_day+1,p_day+1) x WHERE x.batch=p_batch) THEN RETURN jsonb_build_object('status','HOLD_EXPORT');END IF;
 FOR k IN SELECT s.emp_code FROM ta_uta_prod_private.night_scope_r140(p_day) s LEFT JOIN ta_uta_prod_private.r140_night_audit a ON a.batch_id=p_batch AND a.emp_code=s.emp_code AND a.work_date=p_day
 WHERE s.route='NIGHT_PAIR_PENDING' AND (a.emp_code IS NULL OR (a.status='HOLD' AND a.attempted_at<clock_timestamp()-interval'2 hours')) ORDER BY s.emp_code LIMIT 6
 LOOP
   EXIT WHEN clock_timestamp()-t>interval'18 seconds';
   r:=ta_uta_prod_private.apply_historical_night_pair_r147(k.emp_code,p_day,p_batch,p_preview); n:=n+1;
   routes:=jsonb_set(routes,array[r->>'status'],to_jsonb(coalesce((routes->>(r->>'status'))::int,0)+1),true);
   IF r->>'status' IN('BUSY_NO_CHANGES','YIELD_GATE','STOP_R140_BASELINE') THEN EXIT;END IF;
   IF r->>'status' IN('COMMITTED','PREVIEW_ROLLED_BACK') THEN applied:=applied+1;
   ELSIF NOT p_preview AND r->>'status' LIKE 'HOLD%' THEN INSERT INTO ta_uta_prod_private.r140_night_audit(batch_id,emp_code,work_date,status,detail) VALUES(p_batch,k.emp_code,p_day,'HOLD',r) ON CONFLICT(batch_id,emp_code,work_date) DO UPDATE SET detail=excluded.detail,attempted_at=clock_timestamp() WHERE r140_night_audit.status='HOLD';END IF;
 END LOOP;
 SELECT coalesce(jsonb_object_agg(z.route,z.n),'{}'::jsonb),coalesce(sum(z.n),0),coalesce(sum(z.n) FILTER(WHERE z.route='MATCHED_NIGHT'),0),coalesce(sum(z.n) FILTER(WHERE z.route='NIGHT_PAIR_PENDING'),0) INTO classes,q,matched,pending FROM (SELECT s.route,count(*) n FROM ta_uta_prod_private.night_scope_r140(p_day) s GROUP BY s.route) z;
 SELECT count(*) FILTER(WHERE status='HOLD'),count(*) FILTER(WHERE status='VERIFIED') INTO held,verified FROM ta_uta_prod_private.r140_night_audit WHERE batch_id=p_batch AND work_date=p_day;
 report:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ONLY' WHEN pending>0 THEN 'NIGHT_PAIRS_PROCESSING_OR_REVIEW' WHEN q>matched THEN 'NIGHT_ENDPOINT_REVIEW' ELSE 'NIGHT_SCOPE_MATCHED' END,'work_date',p_day,'batch_id',p_batch,'night_scope',q,'matched',matched,'pending_pair',pending,'held',held,'verified_r140',verified,'routes',routes,'classes',classes,'last_tick_attempted',n,'last_tick_verified',applied,'full_attendance_completion_verified',false);
 IF NOT p_preview THEN
 INSERT INTO ta_uta_prod_private.r140_night_state(batch_id,work_date,detail,last_scan_at,next_scan_at) VALUES(p_batch,p_day,report,clock_timestamp(),clock_timestamp()+CASE WHEN n>0 OR pending>held THEN interval'0 seconds' ELSE interval'30 minutes' END)
 ON CONFLICT(batch_id,work_date) DO UPDATE SET detail=excluded.detail,last_scan_at=excluded.last_scan_at,next_scan_at=excluded.next_scan_at;
 END IF;
 RETURN report;
END $function$
;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_night_r147()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE t timestamp:=clock_timestamp() AT TIME ZONE 'Asia/Bangkok';k record;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R140_OWNER';END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF t::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED')) OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN jsonb_build_object('status','YIELD_IMPORT_PRIORITY');END IF;
 SELECT v.batch,v.export_day-1 AS work_date INTO k FROM ta_uta_prod_private.r93_verified_exports(greatest(date'2026-12-02',t::date-62),t::date) v JOIN public.ta_system_periods p ON p.period_month=date_trunc('month',v.export_day-1)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=t::date AND p.attendance_certify_deadline>=t::date LEFT JOIN ta_uta_prod_private.r140_night_state s ON s.batch_id=v.batch AND s.work_date=v.export_day-1
 WHERE v.export_day-1>=date'2026-12-02' AND (s.batch_id IS NULL OR s.next_scan_at<=clock_timestamp()) AND EXISTS(SELECT 1 FROM ta_uta_prod_private.r93_verified_exports(v.export_day-1,v.export_day-1)) ORDER BY CASE WHEN v.export_day>=t::date-2 AND (s.last_scan_at IS NULL OR s.last_scan_at<clock_timestamp()-interval'90 minutes') AND (s.batch_id IS NULL OR coalesce((s.detail->>'pending_pair')::int,0)>coalesce((s.detail->>'held')::int,0)) THEN 0 ELSE 1 END,coalesce(s.last_scan_at,'-infinity'::timestamptz),v.export_day DESC LIMIT 1;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','NO_PENDING_NIGHT_SCAN');END IF;
 RETURN ta_uta_prod_private.run_historical_night_pair_r147(k.work_date,k.batch,false);
END $function$
;
CREATE FUNCTION ta_uta_prod_private.tick_texttime_r147() RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' SET statement_timeout TO '240s' AS $fn$
DECLARE r jsonb;s jsonb;k record;t timestamptz:=clock_timestamp();today date:=(t AT TIME ZONE 'Asia/Bangkok')::date;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R147_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_r138()'::regprocedure)) IS DISTINCT FROM 'db95b79942ae6cd1f81f5945245eecb9' THEN RETURN jsonb_build_object('status','STOP_R147_BASELINE');END IF;
 r:=ta_uta_prod_private.tick_texttime_r138();
 IF r->>'status' IS DISTINCT FROM 'IDLE' OR clock_timestamp()-t>interval'7 seconds' OR (t AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time'20:45' AND time'21:40' OR coalesce((r->'r138_intake'->>'normal_pairs_actionable')::int,0)>0 THEN RETURN r;END IF;
 SELECT v.batch,v.export_day INTO k FROM ta_uta_prod_private.r93_verified_exports(greatest(date'2026-12-02',today-62),today-2) v JOIN public.ta_system_periods p ON p.period_month=date_trunc('month',v.export_day)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today
 LEFT JOIN ta_uta_prod_private.r138_intake_batch_state s ON s.batch_id=v.batch WHERE s.batch_id IS NULL OR s.next_scan_at<=clock_timestamp() ORDER BY coalesce(s.last_scan_at,'-infinity'::timestamptz),v.export_day DESC LIMIT 1;
 IF NOT FOUND THEN RETURN r;END IF;
 s:=ta_uta_prod_private.run_historical_day_pair_r147(k.batch,false);
 RETURN r||jsonb_build_object('r147_historical_day',s);
END $fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.run_historical_day_pair_r147(uuid,boolean),ta_uta_prod_private.run_historical_night_pair_r147(date,uuid,boolean),ta_uta_prod_private.tick_night_r147(),ta_uta_prod_private.tick_texttime_r147() FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_night_r147()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE t timestamp:=clock_timestamp() AT TIME ZONE 'Asia/Bangkok';k record;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R140_OWNER';END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF t::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED')) OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN jsonb_build_object('status','YIELD_IMPORT_PRIORITY');END IF;
 WITH v AS MATERIALIZED(SELECT * FROM ta_uta_prod_private.r93_verified_exports(greatest(date'2026-12-02',t::date-62),t::date)) SELECT v.batch,v.export_day-1 AS work_date INTO k FROM v JOIN v prev ON prev.export_day=v.export_day-1 JOIN public.ta_system_periods p ON p.period_month=date_trunc('month',v.export_day-1)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=t::date AND p.attendance_certify_deadline>=t::date LEFT JOIN ta_uta_prod_private.r140_night_state s ON s.batch_id=v.batch AND s.work_date=v.export_day-1
 WHERE v.export_day-1>=date'2026-12-02' AND (s.batch_id IS NULL OR s.next_scan_at<=clock_timestamp()) ORDER BY CASE WHEN v.export_day>=t::date-2 AND (s.last_scan_at IS NULL OR s.last_scan_at<clock_timestamp()-interval'90 minutes') AND (s.batch_id IS NULL OR coalesce((s.detail->>'pending_pair')::int,0)>coalesce((s.detail->>'held')::int,0)) THEN 0 ELSE 1 END,coalesce(s.last_scan_at,'-infinity'::timestamptz),v.export_day DESC LIMIT 1;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','NO_PENDING_NIGHT_SCAN');END IF;
 RETURN ta_uta_prod_private.run_historical_night_pair_r147(k.work_date,k.batch,false);
END $function$
;
DO $guard$ DECLARE j record;BEGIN
 SELECT * INTO STRICT j FROM cron.job WHERE jobid=7;
 IF NOT j.active OR j.command<>'select ta_uta_prod_private.tick_texttime_r138();' OR j.schedule<>'1,7,11,17,21,27,31,37,41,47,51,57 * * * *' THEN RAISE EXCEPTION 'R147_DAY_CRON_BASELINE';END IF;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r138_intake_batch_state WHERE export_date<((clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-1) AND (detail->>'last_tick_recovered')::int>0) THEN RAISE EXCEPTION 'R147_DAY_TEST_REQUIRED';END IF;
 SELECT * INTO STRICT j FROM cron.job WHERE jobid=21;
 IF NOT j.active OR j.command<>'SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT pg_sleep(12); SELECT ta_uta_prod_private.tick_night_r140();' OR j.schedule<>'0,10,20,30,40,50 * * * *' THEN RAISE EXCEPTION 'R147_NIGHT_CRON_BASELINE';END IF;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r140_night_state WHERE work_date<((clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-3) AND (detail->>'last_tick_verified')::int>0) THEN RAISE EXCEPTION 'R147_NIGHT_TEST_REQUIRED';END IF;
 PERFORM cron.alter_job(7,command:='select ta_uta_prod_private.tick_texttime_r147();');
 PERFORM cron.alter_job(21,command:='SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT pg_sleep(12); SELECT ta_uta_prod_private.tick_night_r147();');
END $guard$;