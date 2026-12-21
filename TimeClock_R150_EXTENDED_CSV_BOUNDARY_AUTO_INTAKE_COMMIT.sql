DO $guard$ BEGIN IF md5(pg_get_functiondef('ta_uta_prod_private.apply_csv_boundary_pair_r139(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '311450b3afc4b865ee7879a91730373f' THEN RAISE EXCEPTION 'R150_BASELINE_CHANGED';END IF;END $guard$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.apply_csv_extended_boundary_r150(p_emp text, p_day date, p_batch uuid, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE e text:=public.normalize_emp_code(p_emp);d date:=p_day;t timestamp:=clock_timestamp() AT TIME ZONE 'Asia/Bangkok';today date:=t::date;
 z record;prevz record;k record;src jsonb;ci timestamp;co timestamp;ps timestamp;pe timestamp;
 prior_g public.ta_pattern_gf_punch_days_v616gf%rowtype; prior_exists boolean; prior_json jsonb; source_at timestamptz; n int; qn int;
 h text; prev2_hash text; next2_hash text; prev_hash text; credit_hash text; log_hash text; plan_hash text;
 aw public.attendance_workday%rowtype;c public.ta_attendance_calculations%rowtype;
 paid numeric;break_mins numeric;reg numeric;ot numeric;late numeric;early numeric;expected_status text;v jsonb;report jsonb;err text;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR nullif(e,'') IS NULL OR d IS NULL OR p_batch IS NULL OR extract(day FROM d)<>1 OR d<date'2026-12-01' OR t<d+time'21:00' OR d>today THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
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
 ) x(sig,hash) WHERE md5(pg_get_functiondef(to_regprocedure(x.sig))) IS DISTINCT FROM x.hash) THEN RETURN jsonb_build_object('status','STOP_R139_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND enabled)
 OR t::time BETWEEN time'20:45' AND time'21:40'
 OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING')
 OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED'))
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND daily_limit-day_handled>=100)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND max_total_steps-handled_steps>=100)
 THEN RETURN jsonb_build_object('status','YIELD_GATE');END IF;
 LOCK TABLE public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.r139_csv_boundary_audit IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 LOCK TABLE public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,ta_uta_prod_private.r90_csv_endpoint_receipts,ta_uta_prod_private.r90_csv_finish_receipts,public.ta_time_csv_import_batches,public.ta_time_correction_requests IN SHARE MODE NOWAIT;
 -- The current month is writable; the previous month stays closed.
 IF NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=d AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today)
 OR NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',d-1)::date AND (NOT p.schedule_open OR p.schedule_edit_deadline<today) AND (NOT p.certification_open OR p.attendance_certify_deadline<today))
 OR ta_uta_prod_private.csv_protected_r90(e,d) IS DISTINCT FROM true OR public._ta_missing_punch_hold_r28b(e,d) IS DISTINCT FROM true OR public._ta_expected_workday_v61448(e,d) IS DISTINCT FROM 1
 OR NOT coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d)->>'configured')::boolean,false) OR NOT coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d)->>'allowed')::boolean,false)
 THEN RETURN jsonb_build_object('status','HOLD_PERIOD_OR_EXPECTED');END IF;
 SELECT * INTO z FROM public._ta_resolve_effective_normal_shift_v61476(e,d);
 IF NOT FOUND OR z.is_workday IS DISTINCT FROM true OR z.is_night_shift IS DISTINCT FROM false OR z.effective_shift_code NOT IN('STD','S043') OR z.shift_start_time IS DISTINCT FROM time'08:30' OR z.shift_end_time IS DISTINCT FROM (CASE WHEN z.effective_shift_code='S043' THEN time'17:30' ELSE time'18:00' END) THEN RETURN jsonb_build_object('status','HOLD_SHIFT');END IF;
 ps:=d+z.shift_start_time;pe:=d+z.shift_end_time;
 IF t<pe+interval'3 hours' THEN RETURN jsonb_build_object('status','HOLD_WINDOW_OPEN');END IF;
 SELECT * INTO prevz FROM public._ta_resolve_effective_normal_shift_v61476(e,d-1);
 IF NOT FOUND OR prevz.is_night_shift IS DISTINCT FROM false OR prevz.effective_shift_code NOT IN('STD','S043') OR prevz.shift_start_time IS DISTINCT FROM time'08:30' OR (prevz.shift_end_time IS NULL OR prevz.shift_end_time NOT IN(time'17:30',time'18:00'))
 OR EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(e,d) p WHERE p.previous_cross_midnight)
 THEN RETURN jsonb_build_object('status','HOLD_PREVIOUS_OWNERSHIP');END IF;
 IF (SELECT count(*) FROM public.employees x WHERE public.normalize_emp_code(x."EmployeeId")=e AND x.start_date<=d-1 AND coalesce(x.resign_date,'infinity')>=d)<>1
 OR EXISTS(SELECT 1 FROM generate_series(-1,0) g(i) WHERE public._ta_is_employee_suspended_v616az(e,d+i) IS DISTINCT FROM false)
 OR (SELECT count(*) FROM public.ta_resolve_employee_work_pattern_v651(e,d) p WHERE p.break_minutes=60 AND p.standard_work_minutes IN(480,510))<>1
 OR EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_attendance_certifications WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_time_correction_requests WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_portal_partial_leave_overlays_v61511 WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1 AND is_active)
 OR EXISTS(SELECT 1 FROM public.ta_leave_requests l JOIN public.ta_leave_request_days ld ON ld.request_id=l.id WHERE l.emp_code=e AND ld.leave_date BETWEEN d-1 AND d)
 OR EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1 AND (locked_at IS NOT NULL OR confirmed_at IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1 AND (certificate_id IS NOT NULL OR time_correction_request_id IS NOT NULL OR leave_request_id IS NOT NULL OR coalesce(leave_units,0)>0))
 OR EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 AND dispatched_at IS NULL)
 OR EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE emp_code=e AND earned_from_date=d)
 OR EXISTS(SELECT 1 FROM public.time_logs WHERE emp_code=e AND inout_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 AND (status<>'PROCESSED' OR processed_source_at IS NULL OR processed_source_at<last_source_at))
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r139_csv_boundary_audit WHERE csv_batch_id=p_batch AND emp_code=e AND work_date=d AND status='VERIFIED')
 THEN RETURN jsonb_build_object('status','HOLD_PROTECTED_CONTEXT');END IF;
 IF EXISTS(SELECT 1 FROM public.ta_daily_work_plans p WHERE p.emp_code=e AND p.work_date=d AND p.status<>'CANCELLED' AND (p.status IS DISTINCT FROM 'CONFIRMED' OR p.template_code NOT IN('ST5','ST6','SINGLE_0830','SINGLE_0830_1730','SINGLE_0830_1800') OR p.calculation_note IS DISTINCT FROM 'V6.14.4 NORMAL' OR p.day_override_type IS NOT NULL OR p.custom_segments IS NOT NULL OR p.customer_window_start IS NOT NULL OR p.customer_window_end IS NOT NULL OR p.source_leave_request_id IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_daily_work_plans p WHERE p.emp_code=e AND p.work_date=d-1 AND p.status<>'CANCELLED' AND (p.customer_window_start IS NOT NULL OR p.customer_window_end IS NOT NULL OR p.custom_segments IS NOT NULL OR p.source_leave_request_id IS NOT NULL OR (p.template_code NOT IN('ST5','ST6','SINGLE_0830','SINGLE_0830_1730','SINGLE_0830_1800') AND p.day_override_type IS NULL)))
 OR EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments WHERE emp_code=e AND work_date BETWEEN d-1 AND d)
 OR EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date=d-1 AND (coalesce(is_night_shift,false) OR (source_in_date IS NOT NULL AND source_in_date<>work_date) OR (source_out_date IS NOT NULL AND source_out_date<>work_date)))
 OR (SELECT count(*) FROM public.shift_calendar WHERE emp_code=e AND work_date=d)>1
 THEN RETURN jsonb_build_object('status','HOLD_SPECIAL_PLAN');END IF;
 -- Allow an absent target or a precisely neutral blank target, not a certified/decided or partial result.
 IF EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date=d) THEN
  IF (SELECT count(*) FROM public.attendance_workday a JOIN public.ta_attendance_calculations pc USING(emp_code,work_date) WHERE a.emp_code=e AND a.work_date=d AND a.first_in IS NULL AND a.last_out IS NULL AND a.actual_in_at IS NULL AND a.actual_out_at IS NULL AND a.source_in_date IS NULL AND a.source_out_date IS NULL AND pc.expected_day=1 AND pc.day_type='WORKDAY' AND pc.calculation_status='COVERAGE_UNKNOWN' AND pc.paid_work_minutes=0 AND pc.payable_minutes=0 AND pc.actual_elapsed_minutes=0 AND pc.absence_minutes=0 AND pc.absence_reason IS NULL AND pc.segment_count=1 AND pc.planned_start_at=ps AND pc.planned_end_at=pe)<>1
  OR (SELECT count(*) FROM public.ta_attendance_segment_results s WHERE s.emp_code=e AND s.work_date=d AND s.segment_type='WORK' AND s.actual_start_at IS NULL AND s.actual_end_at IS NULL AND s.actual_overlap_minutes=0)<>1
  OR (SELECT count(*) FROM public.ta_attendance_segment_results WHERE emp_code=e AND work_date=d)<>1
  THEN RETURN jsonb_build_object('status','HOLD_TARGET_NOT_NEUTRAL');END IF;
 ELSIF EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d) OR EXISTS(SELECT 1 FROM public.ta_attendance_segment_results WHERE emp_code=e AND work_date=d) THEN RETURN jsonb_build_object('status','HOLD_ORPHAN_TARGET');END IF;
 IF NOT EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches b JOIN ta_uta_prod_private.r90_csv_finish_receipts f ON f.batch_id=b.id WHERE b.id=p_batch AND b.status='COMPLETED' AND b.finished_at IS NOT NULL AND f.detail->>'r90_version'='R90A' AND (SELECT count(*) FROM ta_uta_prod_private.r90_csv_endpoint_receipts r WHERE r.batch_id=b.id)=b.valid_rows)
 OR (SELECT count(*) FROM ta_uta_prod_private.r90_csv_endpoint_receipts x WHERE x.batch_id=p_batch AND x.emp_code=e AND x.punch_date=d)<>2
 OR (SELECT count(*) FROM ta_uta_prod_private.r90_csv_endpoint_receipts x WHERE x.batch_id=p_batch AND x.emp_code=e AND x.punch_date=d AND x.status='HOLD_PROTECTED' AND x.mode='IN')<>1
 OR (SELECT count(*) FROM ta_uta_prod_private.r90_csv_endpoint_receipts x WHERE x.batch_id=p_batch AND x.emp_code=e AND x.punch_date=d AND x.status='HOLD_PROTECTED' AND x.mode='OUT')<>1
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts x WHERE x.batch_id=p_batch AND x.emp_code=e AND x.punch_date=d AND (public.normalize_emp_code(trim(x.raw_row->>'employee_id')) IS DISTINCT FROM e OR public._ta_try_iso_date(trim(x.raw_row->>'inout_date')) IS DISTINCT FROM d OR public._ta_try_hms_time(CASE WHEN length(trim(x.raw_row->>'inout_time'))=5 THEN trim(x.raw_row->>'inout_time')||':00' ELSE trim(x.raw_row->>'inout_time') END) IS DISTINCT FROM x.punch_time OR public._ta_csv_explicit_mode(x.raw_row->>'inout_mode') IS DISTINCT FROM x.mode OR (x.raw_row->>'source_row_no')::int IS DISTINCT FROM x.source_row_no))
 THEN RETURN jsonb_build_object('status','HOLD_CSV_RECEIPTS');END IF;
 SELECT count(*) n,count(DISTINCT r.batch_id) batches,min(r.punch_date+r.punch_time) ci,max(r.punch_date+r.punch_time) co,min(r.batch_id::text) batch,
 (array_agg(r.id ORDER BY r.punch_time,r.id))[1] i,(array_agg(r.id ORDER BY r.punch_time,r.id))[2] o INTO k
 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.punch_date=d AND r.parse_status='VALID';
 ci:=k.ci;co:=k.co;
 IF k.n<>2 OR k.batches<>1 OR ci IS NULL OR co IS NULL OR ci NOT BETWEEN ps-interval'3 hours' AND ps+interval'3 hours' OR co NOT BETWEEN pe-interval'3 hours' AND pe+interval'3 hours' OR co<=greatest(ci,ps) THEN RETURN jsonb_build_object('status','HOLD_RAW_WINDOW');END IF;
 IF EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts x WHERE x.emp_code=e AND x.punch_date=d AND NOT (x.punch_date+x.punch_time=CASE x.mode WHEN 'IN' THEN ci ELSE co END OR (extract(second FROM x.punch_time)=0 AND date_trunc('minute',x.punch_date+x.punch_time)=date_trunc('minute',CASE x.mode WHEN 'IN' THEN ci ELSE co END))))
 THEN RETURN jsonb_build_object('status','HOLD_CSV_EMAIL_CONFLICT');END IF;
 src:=ta_uta_prod_private.export_evidence_r1(d);
 IF src->>'exact_copy_match' IS DISTINCT FROM 'true' OR src->>'metadata_match' IS DISTINCT FROM 'true' OR src->>'batch_id' IS DISTINCT FROM k.batch OR (src->>'raw_mismatches')::int IS DISTINCT FROM 0 OR (src->>'normalized_mismatches')::int IS DISTINCT FROM 0
 OR (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r JOIN public.ta_texttime_import_batches_v616gm02 b ON b.id=r.batch_id AND b.source='EMAIL' JOIN public.ta_texttime_auto_queue_v616gm06b q ON q.batch_id=b.id AND q.status='COMPLETED' JOIN ta_uta_prod_private.intake_receipts_r1 i ON i.batch_id=b.id AND i.source_kind='TEXTTIME' AND i.export_date=d WHERE public.normalize_emp_code(r.emp_code)=e AND r.punch_date=d AND r.parse_status='VALID' AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=r.punch_date+r.punch_time AND r.id IN(k.i,k.o) AND b.received_at AT TIME ZONE 'Asia/Bangkok'>=pe+interval'3 hours')<>2
 THEN RETURN jsonb_build_object('status','HOLD_SOURCE_EVIDENCE');END IF;
 IF (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date+r.punch_time BETWEEN ps-interval'6 hours' AND pe+interval'8 hours')<>2
 OR EXISTS(SELECT 1 FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date+x.inout_time BETWEEN ps-interval'6 hours' AND pe+interval'8 hours')
 OR EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date IN(d-2,d-1,d+1) AND (a.source_in_date+a.first_in IN(ci,co) OR a.source_out_date+a.last_out IN(ci,co) OR a.actual_in_at IN(ci,co) OR a.actual_out_at IN(ci,co)))
 OR EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(e,d) x WHERE x.previous_cross_midnight OR x.previous_owned_until_at>=ci)
 THEN RETURN jsonb_build_object('status','HOLD_OWNERSHIP');END IF;
 -- Preserve the closed-month queue exactly, including a genuinely absent row.
 SELECT * INTO prior_g FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d-1 FOR UPDATE NOWAIT;
 prior_exists:=FOUND;prior_json:=CASE WHEN prior_exists THEN to_jsonb(prior_g) ELSE NULL END;
 IF prior_exists AND (prior_g.status IS DISTINCT FROM 'PROCESSED' OR prior_g.processed_source_at IS NULL OR prior_g.processed_source_at<prior_g.last_source_at) THEN RETURN jsonb_build_object('status','HOLD_PRIOR_QUEUE');END IF;
 h:=public._ta_pattern_ge_neighbor_hash_v616ge(e,d);
 prev_hash:=md5(ta_uta_prod_private.business_snapshot_r46(e,d-1)::text);
 prev2_hash:=md5(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text);
 next2_hash:=md5(ta_uta_prod_private.business_snapshot_r46(e,d+2)::text);
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO credit_hash FROM public.ta_comp_off_credits x;
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO log_hash FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date BETWEEN d-2 AND d+2 AND x.inout_date<>d;
 SELECT md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')) INTO plan_hash;
 break_mins:=CASE WHEN co-greatest(ci,ps)>=interval'5 hours' THEN 60 ELSE 0 END;
 paid:=round(extract(epoch FROM(co-greatest(ci,ps)))/60-break_mins,2);
 ot:=round(greatest(0,extract(epoch FROM(co-pe))/60),2);
 reg:=round(paid-ot,2);
 late:=round(greatest(0,extract(epoch FROM(ci-ps))/60),2);early:=round(greatest(0,extract(epoch FROM(pe-co))/60),2);
 expected_status:=CASE WHEN late>=30 THEN 'ABSENT' WHEN late>=1 AND early>=1 THEN 'LATE_AND_EARLY_LEAVE' WHEN late>=1 THEN 'LATE' WHEN early>=1 THEN 'EARLY_LEAVE' WHEN ot>0 THEN 'OVERTIME' ELSE 'NORMAL' END;
 BEGIN
  INSERT INTO public.time_logs(emp_code,inout_date,inout_time,inout_mode,verify_mode,reader_name,remarks,source_sheet,source_file,source_row_no,raw_data,source_hash)
  SELECT e,d,r.punch_time,CASE WHEN r.id=k.i THEN 'IN' ELSE 'OUT' END,'TEXTTIME_R139','TEXTTIME_EMAIL','Main CSV boundary pair corroborated by Email','TEXTTIME','TEXTTIME_R139_CSV_BOUNDARY',r.line_no,
   jsonb_build_object('intake_version','R150_EXTENDED_CSV_BOUNDARY','batch_id',r.batch_id,'raw_punch_id',r.id,'csv_batch_id',p_batch,'csv_source_row_no',x.source_row_no,'work_date',d,'source_coverage_verified',false),
   'TEXTTIME_R139:'||md5(e||'|'||d||'|'||x.mode||'|'||r.id)
  FROM public.ta_texttime_raw_punches_v616gm02 r JOIN ta_uta_prod_private.r90_csv_endpoint_receipts x ON x.batch_id=p_batch AND x.emp_code=e AND x.punch_date=d AND x.mode=CASE WHEN r.id=k.i THEN 'IN' ELSE 'OUT' END
  WHERE r.id IN(k.i,k.o) AND r.batch_id::text=k.batch AND r.parse_status='VALID';
  GET DIAGNOSTICS n=ROW_COUNT;IF n<>2 THEN RAISE EXCEPTION 'R139_INSERT_SCOPE';END IF;
  SELECT count(*) INTO qn FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date IN(d-1,d) AND status='PENDING' AND last_source_at>=statement_timestamp();
  IF qn<>2 THEN RAISE EXCEPTION 'R139_QUEUE_SCOPE';END IF;
  SELECT last_source_at INTO STRICT source_at FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d AND status='PENDING';
  IF prior_exists THEN
   UPDATE public.ta_pattern_gf_punch_days_v616gf SET event_count=prior_g.event_count,last_source_at=prior_g.last_source_at,processed_source_at=prior_g.processed_source_at,status=prior_g.status,last_error=prior_g.last_error,updated_at=prior_g.updated_at
   WHERE emp_code=e AND work_date=d-1 AND status='PENDING' AND event_count=prior_g.event_count+2 AND last_source_at>=statement_timestamp();
  ELSE
   -- Remove only the notification created by these two inserts; do not delete a pre-existing queue row.
   DELETE FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d-1 AND status='PENDING' AND event_count=2 AND processed_source_at IS NULL AND last_source_at>=statement_timestamp();
  END IF;
  GET DIAGNOSTICS n=ROW_COUNT;
  IF n<>1 OR (SELECT to_jsonb(x) FROM public.ta_pattern_gf_punch_days_v616gf x WHERE x.emp_code=e AND x.work_date=d-1) IS DISTINCT FROM prior_json THEN RAISE EXCEPTION 'R139_CLOSED_PRIOR_QUEUE_PARITY';END IF;
  v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,ARRAY[e]);
  SELECT * INTO STRICT aw FROM public.attendance_workday WHERE emp_code=e AND work_date=d;
  SELECT * INTO STRICT c FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d;
  IF v->>'recalculated' IS DISTINCT FROM 'true' OR v->>'attendance_workday_rebuilt' IS DISTINCT FROM 'true'
  OR aw.source_in_date+aw.first_in IS DISTINCT FROM ci OR aw.source_out_date+aw.last_out IS DISTINCT FROM co OR aw.is_night_shift IS DISTINCT FROM false OR aw.expected_day IS DISTINCT FROM 1 OR aw.locked_at IS NOT NULL OR aw.confirmed_at IS NOT NULL
  OR c.expected_day IS DISTINCT FROM 1 OR c.day_type IS DISTINCT FROM 'WORKDAY' OR c.planned_start_at IS DISTINCT FROM ps OR c.planned_end_at IS DISTINCT FROM pe OR c.calculation_status IS DISTINCT FROM expected_status OR c.paid_work_minutes IS DISTINCT FROM paid
  OR c.regular_minutes IS NULL OR abs(c.regular_minutes-reg)>0.01 OR c.overtime_minutes IS NULL OR abs(c.overtime_minutes-ot)>0.01 OR c.break_deducted_minutes IS DISTINCT FROM break_mins OR c.late_minutes IS DISTINCT FROM late OR c.early_leave_minutes IS DISTINCT FROM early OR c.absence_minutes IS DISTINCT FROM (CASE WHEN late>=30 THEN late ELSE 0 END) OR c.absence_reason IS NOT NULL OR c.offday_work_minutes IS DISTINCT FROM 0 OR c.comp_off_earned IS DISTINCT FROM false
  OR c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL OR c.leave_request_id IS NOT NULL
  OR NOT EXISTS(SELECT 1 FROM public.ta_attendance_segment_results s WHERE s.emp_code=e AND s.work_date=d AND s.segment_type='WORK' AND s.actual_start_at IS NOT NULL AND s.actual_end_at IS NOT NULL)
  OR NOT EXISTS(SELECT 1 FROM public.ta_attendance_detail_view a WHERE a.emp_code=e AND a.work_date=d AND a.first_in=ci::time AND a.last_out=co::time)
  OR public._ta_pattern_ge_neighbor_hash_v616ge(e,d) IS DISTINCT FROM h
  OR md5(ta_uta_prod_private.business_snapshot_r46(e,d-1)::text) IS DISTINCT FROM prev_hash OR md5(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text) IS DISTINCT FROM prev2_hash OR md5(ta_uta_prod_private.business_snapshot_r46(e,d+2)::text) IS DISTINCT FROM next2_hash
  OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x) IS DISTINCT FROM credit_hash
  OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date BETWEEN d-2 AND d+2 AND x.inout_date<>d) IS DISTINCT FROM log_hash
  OR md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')) IS DISTINCT FROM plan_hash
  OR (SELECT to_jsonb(x) FROM public.ta_pattern_gf_punch_days_v616gf x WHERE x.emp_code=e AND x.work_date=d-1) IS DISTINCT FROM prior_json
  THEN RAISE EXCEPTION 'R139_CANONICAL_PARITY status:%/% paid:%/% regular:%/% ot:%/% neighbor:%',expected_status,c.calculation_status,paid,c.paid_work_minutes,reg,c.regular_minutes,ot,c.overtime_minutes,public._ta_pattern_ge_neighbor_hash_v616ge(e,d)=h;END IF;
  UPDATE public.ta_pattern_gf_punch_days_v616gf SET status='PROCESSED',processed_source_at=source_at,updated_at=clock_timestamp()
   WHERE emp_code=e AND work_date=d AND status='PENDING' AND last_source_at=source_at;
  IF NOT FOUND THEN RAISE EXCEPTION 'R139_TARGET_QUEUE_CHANGED';END IF;
  report:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ROLLED_BACK' ELSE 'COMMITTED' END,'csv_batch_id',p_batch,'email_batch_id',k.batch,'work_date',d,'in',ci,'out',co,'raw_in_id',k.i,'raw_out_id',k.o,'paid',paid,'regular',reg,'ot',ot,'r150_extended_csv_boundary',true,'calculation_status',c.calculation_status,'previous_queue_existed',prior_exists,'previous_queue_unchanged',true,'closed_period_unchanged',true,'previous_snapshot_hash',prev_hash,'neighbor_unchanged',true,'schedule_unchanged',true,'credits_unchanged',true,'csv_email_corroborated',true,'target_verified',true,'source_coverage_verified',false,'finalization_authorized',false);
  INSERT INTO ta_uta_prod_private.r139_csv_boundary_audit(csv_batch_id,emp_code,work_date,status,detail) VALUES(p_batch,e,d,'VERIFIED',report)
   ON CONFLICT(csv_batch_id,emp_code,work_date) DO UPDATE SET status=excluded.status,detail=excluded.detail,attempted_at=clock_timestamp() WHERE r139_csv_boundary_audit.status='HOLD';
  IF NOT FOUND THEN RAISE EXCEPTION 'R139_AUDIT_CONFLICT';END IF;
  IF p_preview THEN RAISE EXCEPTION USING ERRCODE='ZX139',MESSAGE='PREVIEW';END IF;
  RETURN report;
 EXCEPTION WHEN SQLSTATE 'ZX139' THEN RETURN report;
 WHEN OTHERS THEN GET STACKED DIAGNOSTICS err=MESSAGE_TEXT;RETURN jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,250),'sqlstate',SQLSTATE);
 END;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.apply_csv_extended_boundary_r150(text,date,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;

CREATE TABLE ta_uta_prod_private.r150_csv_boundary_state(csv_batch_id uuid NOT NULL,work_date date NOT NULL,detail jsonb NOT NULL,last_scan_at timestamptz NOT NULL DEFAULT clock_timestamp(),next_scan_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(csv_batch_id,work_date));
ALTER TABLE ta_uta_prod_private.r150_csv_boundary_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE ta_uta_prod_private.r150_csv_boundary_state FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.csv_extended_scope_r150(p_batch uuid,p_day date) RETURNS TABLE(emp_code text,actionable boolean) LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $fn$
WITH csv AS MATERIALIZED(
 SELECT r.emp_code e,min(r.punch_time) FILTER(WHERE r.mode='IN') ci,max(r.punch_time) FILTER(WHERE r.mode='OUT') co FROM ta_uta_prod_private.r90_csv_endpoint_receipts r WHERE r.batch_id=p_batch AND r.punch_date=p_day GROUP BY 1 HAVING count(*)=2 AND count(*) FILTER(WHERE r.status='HOLD_PROTECTED' AND r.mode='IN')=1 AND count(*) FILTER(WHERE r.status='HOLD_PROTECTED' AND r.mode='OUT')=1
), missing AS MATERIALIZED(
 SELECT x.* FROM csv x LEFT JOIN public.attendance_workday a ON a.emp_code=x.e AND a.work_date=p_day WHERE (a.emp_code IS NULL OR a.first_in IS NULL AND a.last_out IS NULL AND a.actual_in_at IS NULL AND a.actual_out_at IS NULL AND a.locked_at IS NULL AND a.confirmed_at IS NULL) AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=x.e AND l.inout_date=p_day) AND x.ci BETWEEN time'05:30' AND time'11:30' AND x.co BETWEEN time'14:30' AND time'21:00'
), raw AS MATERIALIZED(
 SELECT public.normalize_emp_code(r.emp_code) e,min(r.punch_time) ci,max(r.punch_time) co FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.punch_date=p_day AND r.parse_status='VALID' AND public.normalize_emp_code(r.emp_code) IN(SELECT m.e FROM missing m) GROUP BY 1 HAVING count(*)=2 AND count(DISTINCT r.batch_id)=1
)
SELECT x.e,NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r139_csv_boundary_audit a WHERE a.csv_batch_id=p_batch AND a.emp_code=x.e AND a.work_date=p_day AND (a.status='VERIFIED' OR a.attempted_at>statement_timestamp()-interval'2 hours'))
FROM missing x JOIN raw r ON r.e=x.e CROSS JOIN LATERAL public._ta_resolve_effective_normal_shift_v61476(x.e,p_day) z
WHERE current_user='postgres' AND z.effective_shift_code IN('STD','S043') AND z.is_night_shift=false AND z.is_workday AND z.shift_start_time=time'08:30' AND z.shift_end_time IN(time'17:30',time'18:00') AND public._ta_expected_workday_v61448(x.e,p_day)=1
AND (r.ci=x.ci OR extract(second FROM x.ci)=0 AND date_trunc('minute',p_day+r.ci)=p_day+x.ci) AND (r.co=x.co OR extract(second FROM x.co)=0 AND date_trunc('minute',p_day+r.co)=p_day+x.co)
AND r.ci BETWEEN z.shift_start_time-interval'3 hours' AND z.shift_start_time+interval'3 hours' AND r.co BETWEEN z.shift_end_time-interval'3 hours' AND z.shift_end_time+interval'3 hours'
AND (r.ci>=z.shift_start_time+interval'30 minutes' OR r.ci>=z.shift_start_time+interval'1 minute' AND r.co<z.shift_end_time OR r.co-greatest(r.ci,z.shift_start_time)<interval'5 hours');
$fn$;
CREATE FUNCTION ta_uta_prod_private.run_csv_extended_boundary_r150(p_batch uuid,p_day date,p_preview boolean DEFAULT true) RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE t timestamptz:=clock_timestamp();today date:=(t AT TIME ZONE 'Asia/Bangkok')::date;k record;v jsonb;routes jsonb:='{}';route text;n int:=0;ok int:=0;pending int;actionable int;report jsonb;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR p_day IS NULL OR p_batch IS NULL OR p_day<date'2026-12-01' OR p_day>today OR extract(day FROM p_day)<>1 THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_csv_extended_boundary_r150(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'e47aa8269ffd8d7d760d75c43ed19849' THEN RETURN jsonb_build_object('status','STOP_R150_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches b JOIN ta_uta_prod_private.r90_csv_finish_receipts f ON f.batch_id=b.id WHERE b.id=p_batch AND b.status='COMPLETED' AND f.detail->>'r90_version'='R90A')
 OR NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=p_day AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today)
 OR NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',p_day-1)::date AND (NOT p.schedule_open OR p.schedule_edit_deadline<today) AND (NOT p.certification_open OR p.attendance_certify_deadline<today)) THEN RETURN jsonb_build_object('status','HOLD_BATCH_OR_PERIOD');END IF;
 IF (t AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED')) OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN jsonb_build_object('status','YIELD_IMPORT_PRIORITY');END IF;
 FOR k IN SELECT * FROM ta_uta_prod_private.csv_extended_scope_r150(p_batch,p_day) s WHERE s.actionable ORDER BY s.emp_code LIMIT 4 LOOP
 EXIT WHEN n>0 AND clock_timestamp()-t>interval'12 seconds';
 v:=ta_uta_prod_private.apply_csv_extended_boundary_r150(k.emp_code,p_day,p_batch,p_preview);route:=v->>'status';n:=n+1;routes:=jsonb_set(routes,array[route],to_jsonb(coalesce((routes->>route)::int,0)+1),true);
 IF route IN('COMMITTED','PREVIEW_ROLLED_BACK') THEN ok:=ok+1;ELSIF route IN('BUSY_NO_CHANGES','YIELD_GATE','STOP_R139_BASELINE') THEN EXIT;
 ELSIF NOT p_preview AND route LIKE 'HOLD%' THEN INSERT INTO ta_uta_prod_private.r139_csv_boundary_audit(csv_batch_id,emp_code,work_date,status,detail) VALUES(p_batch,k.emp_code,p_day,'HOLD',v||jsonb_build_object('r150_extended_csv_boundary',true)) ON CONFLICT(csv_batch_id,emp_code,work_date) DO UPDATE SET detail=excluded.detail,attempted_at=clock_timestamp() WHERE r139_csv_boundary_audit.status='HOLD';END IF;
 END LOOP;
 SELECT count(*),count(*) FILTER(WHERE s.actionable) INTO pending,actionable FROM ta_uta_prod_private.csv_extended_scope_r150(p_batch,p_day) s;
 report:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ONLY' WHEN actionable>0 THEN 'PROCESSING_EXTENDED_CSV_BOUNDARY' WHEN pending>0 THEN 'EXTENDED_CSV_BOUNDARY_REVIEW' ELSE 'EXTENDED_CSV_BOUNDARY_SCOPE_CHECKED' END,'csv_batch_id',p_batch,'work_date',p_day,'pending',pending,'actionable',actionable,'last_tick_attempted',n,'last_tick_verified',ok,'routes',routes,'closed_period_reopen',false,'full_attendance_completion_verified',false);
 IF NOT p_preview THEN INSERT INTO ta_uta_prod_private.r150_csv_boundary_state(csv_batch_id,work_date,detail,last_scan_at,next_scan_at) VALUES(p_batch,p_day,report,clock_timestamp(),clock_timestamp()+CASE WHEN actionable>0 THEN interval'0 seconds' ELSE interval'30 minutes' END) ON CONFLICT(csv_batch_id,work_date) DO UPDATE SET detail=excluded.detail,last_scan_at=excluded.last_scan_at,next_scan_at=excluded.next_scan_at;END IF;
 RETURN report;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$fn$;
CREATE FUNCTION ta_uta_prod_private.tick_post_import_r150() RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE r jsonb;s jsonb;k record;t timestamptz:=clock_timestamp();today date:=(t AT TIME ZONE 'Asia/Bangkok')::date;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R150_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_post_import_r139()'::regprocedure)) IS DISTINCT FROM 'c993ca544a5bee2deedd85306cb2856f' THEN RETURN jsonb_build_object('status','STOP_R150_BASELINE');END IF;
 r:=ta_uta_prod_private.tick_post_import_r139();
 IF r->>'status' IS DISTINCT FROM 'NO_PENDING_RECEIPT_AUDIT' OR clock_timestamp()-t>interval'5 seconds' OR coalesce((r->'r139_csv_intake'->>'normal_pairs_actionable')::int,0)>0 THEN RETURN r;END IF;
 SELECT a.csv_batch_id,a.work_date INTO k FROM ta_uta_prod_private.r139_csv_boundary_state a JOIN public.ta_system_periods p ON p.period_month=a.work_date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today
 LEFT JOIN ta_uta_prod_private.r150_csv_boundary_state b USING(csv_batch_id,work_date) WHERE (b.csv_batch_id IS NULL OR b.next_scan_at<=clock_timestamp()) AND coalesce((a.detail->>'normal_pairs_actionable')::int,0)=0 ORDER BY coalesce(b.last_scan_at,'-infinity'::timestamptz),a.work_date DESC LIMIT 1;
 IF NOT FOUND THEN RETURN r;END IF;
 s:=ta_uta_prod_private.run_csv_extended_boundary_r150(k.csv_batch_id,k.work_date,false);RETURN r||jsonb_build_object('r150_extended_csv',s);
END $fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.csv_extended_scope_r150(uuid,date),ta_uta_prod_private.run_csv_extended_boundary_r150(uuid,date,boolean),ta_uta_prod_private.tick_post_import_r150() FROM PUBLIC,anon,authenticated,service_role;

DO $guard$ DECLARE j record;BEGIN
 SELECT * INTO STRICT j FROM cron.job WHERE jobid=14;
 IF NOT j.active OR j.command<>'SET statement_timeout=''30s''; SET lock_timeout=''1s''; SELECT ta_uta_prod_private.tick_post_import_r139();' OR j.schedule<>'6,16,26,36,46,56 * * * *' THEN RAISE EXCEPTION 'R150_CRON_BASELINE';END IF;
 IF (SELECT count(*) FROM ta_uta_prod_private.r139_csv_boundary_audit WHERE status='VERIFIED' AND detail->>'r150_extended_csv_boundary'='true')<2 OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r150_csv_boundary_state WHERE (detail->>'last_tick_verified')::int>0) THEN RAISE EXCEPTION 'R150_TEST_REQUIRED';END IF;
 PERFORM cron.alter_job(14,command:='SET statement_timeout=''30s''; SET lock_timeout=''1s''; SELECT ta_uta_prod_private.tick_post_import_r150();');
END $guard$;