-- TimeClock R121: recover 2026-12-08 S135 workdays after the R120 worked holiday.
-- Production installed 2026-12-17, 3/3 verified, 6 new punches, 1611.65 paid minutes,
-- 1439.17 regular, 172.48 overtime; no absence, credit or neighbor changes.
-- R120 is a point-in-time audit: its next-day snapshot intentionally changes through R121,
-- while the actual December 7 holiday target remains unchanged (R121 previous_hash).
-- Owner-only, no existing function/cron changes. No source coverage or finalization authorization.
-- Default preview rolls back; actual executes atomic normal GI and independent postcheck.
-- Only exact linked R120 VERIFIED + R75b HOLD_REVIEW candidates, no new automated dispatch.
-- Apply as tracked migration once; do not replay DDL on installed Production.

CREATE FUNCTION ta_uta_prod_private.verify_after_holiday_night_r121(e text, d date, j jsonb)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
 SELECT coalesce(current_user='postgres' AND d=date '2026-12-08'
 AND (j->>'recovery_lane')='R121_AFTER_HOLIDAY_NIGHT'
 AND (SELECT count(*) FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date=d AND a.is_night_shift IS TRUE AND a.locked_at IS NULL AND a.confirmed_at IS NULL AND a.source_in_date+a.first_in=(j->>'in')::timestamp AND a.source_out_date+a.last_out=(j->>'out')::timestamp)=1
 AND (SELECT count(*) FROM public.ta_attendance_calculations c WHERE c.emp_code=e AND c.work_date=d AND c.expected_day=1 AND c.day_type='WORKDAY' AND c.calculation_status=j->>'calculation_status' AND c.calculation_status IN ('OVERTIME','NORMAL') AND c.planned_start_at=d+time '19:30' AND c.planned_end_at=d+1+time '04:30' AND c.paid_work_minutes=(j->>'paid_expected')::numeric AND c.offday_work_minutes=0 AND abs(c.regular_minutes-(j->>'regular_expected')::numeric)<=0.01 AND abs(c.overtime_minutes-(j->>'ot_expected')::numeric)<=0.01 AND c.late_minutes=(j->>'late_expected')::numeric AND c.early_leave_minutes=0 AND c.absence_minutes=0 AND c.break_deducted_minutes=60 AND c.comp_off_earned IS FALSE AND c.certificate_id IS NULL AND c.time_correction_request_id IS NULL AND c.leave_request_id IS NULL)=1
 AND md5((ta_uta_prod_private.business_snapshot_r46(e,d)-'logs')::text)=j->>'target_hash'
 AND md5((ta_uta_prod_private.business_snapshot_r46(e,d-1)-'logs')::text)=j->>'previous_hash'
 AND md5((ta_uta_prod_private.business_snapshot_r46(e,d+1)-'logs')::text)=j->>'next_hash'
 AND md5((ta_uta_prod_private.business_snapshot_r46(e,d+2)-'logs')::text)=j->>'next2_hash'
 AND (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x WHERE x.emp_code=e)=j->>'employee_credit_hash'
 AND NOT EXISTS(SELECT 1 FROM public.ta_comp_off_credits x WHERE x.emp_code=e AND x.earned_from_date BETWEEN d-1 AND d+2)
 AND (SELECT count(*) FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=e AND g.work_date BETWEEN d-1 AND d+1 AND g.status='PROCESSED' AND g.processed_source_at>=g.last_source_at)=3
 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date+l.inout_time BETWEEN d+time '13:30' AND d+1+time '12:30')=2
 AND (SELECT count(*) FROM public.time_logs l JOIN public.ta_texttime_raw_punches_v616gm02 r ON r.id=(l.raw_data->>'raw_punch_id')::bigint WHERE l.emp_code=e AND public.normalize_emp_code(r.emp_code)=e AND l.source_file='TEXTTIME_R121_AFTER_HOLIDAY_NIGHT' AND l.raw_data->>'work_date'=d::text AND l.raw_data->>'batch_id'=r.batch_id::text AND r.parse_status='VALID' AND r.punch_date+r.punch_time=l.inout_date+l.inout_time AND ((l.inout_mode='IN' AND r.id=(j->>'raw_in_id')::bigint AND l.inout_date+l.inout_time=(j->>'in')::timestamp) OR (l.inout_mode='OUT' AND r.id=(j->>'raw_out_id')::bigint AND l.inout_date+l.inout_time=(j->>'out')::timestamp)))=2,false)
$function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.verify_after_holiday_night_r121(text,date,jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.recover_after_holiday_night_r121(p_emp text, p_day date, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE e text:=public.normalize_emp_code(p_emp); d date:=p_day; ci timestamp; co timestamp; i bigint; o bigint; n int; pre jsonb; nxt jsonb; nxt2 jsonb; ch text; v jsonb; v_aw public.attendance_workday%rowtype; v_calc public.ta_attendance_calculations%rowtype; prev_result jsonb; g jsonb; next_result jsonb; result jsonb;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR d IS DISTINCT FROM date '2026-12-08' THEN RETURN jsonb_build_object('status','HOLD_SCOPE'); END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY'); END IF;
 IF md5(pg_get_functiondef('public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])'::regprocedure)) IS DISTINCT FROM '632a1a818928284ef31c0ee36d8bb4a7' OR md5(pg_get_functiondef('public._ta_missing_punch_hold_r28b(text,date)'::regprocedure)) IS DISTINCT FROM '101beae960cca0340bbe00c03a2b4e18' OR md5(pg_get_functiondef('public._ta_pattern_gi_tick_v616gi()'::regprocedure)) IS DISTINCT FROM '25473708c26daac1f2c8b2a67c0a9f01' OR md5(pg_get_functiondef('ta_uta_prod_private.shared_postcheck_r70()'::regprocedure)) IS DISTINCT FROM 'e9cf61bb910c38bd8fbe2f4d371fdf93' OR md5(pg_get_functiondef('ta_uta_prod_private.business_snapshot_r46(text,date)'::regprocedure)) IS DISTINCT FROM 'bfa6280fb1cad12863dd6fe5a7e32610' OR md5(pg_get_functiondef('ta_uta_prod_private.postcheck_holiday_r79()'::regprocedure)) IS DISTINCT FROM '4eb14773d81c674c0dde3ec33a37fca2' OR md5(pg_get_functiondef('ta_uta_prod_private.r93_verified_exports(date,date)'::regprocedure)) IS DISTINCT FROM 'e54b4e49eb020a414164c0d99dcbb37a' OR md5(pg_get_functiondef('public._ta_resolve_work_context_v630(text,date)'::regprocedure)) IS DISTINCT FROM '9bbd6dce9526a45b8531835f8d77f133' OR md5(pg_get_functiondef('public._ta_resolve_effective_normal_shift_v61476(text,date)'::regprocedure)) IS DISTINCT FROM '11736f48874be26f99317aea947ed7ba' OR md5(pg_get_functiondef('public.ta_resolve_employee_work_pattern_v651(text,date)'::regprocedure)) IS DISTINCT FROM 'a7444d4e55e1384ef5040bd05229e96f' OR md5(pg_get_functiondef('ta_uta_prod_private.verify_holiday_night_r120(text,date,jsonb)'::regprocedure)) IS DISTINCT FROM 'cbd609e934e2d532edad35c004b138c9' OR md5(pg_get_functiondef('ta_uta_prod_private.postcheck_night_r75b()'::regprocedure)) IS DISTINCT FROM '4969d6e821a354ef15f32c615744faa9' THEN RETURN jsonb_build_object('status','STOP_BASELINE'); END IF;
 IF (clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time '20:50' AND time '21:35' THEN RETURN jsonb_build_object('status','HOLD_IMPORT_WINDOW'); END IF;
 g:=ta_uta_prod_private.shared_postcheck_r70();
 IF g->>'status' IS DISTINCT FROM 'POSTCHECK_OK' THEN RETURN jsonb_build_object('status','HOLD_SHARED_POSTCHECK','gate',g); END IF;
 LOCK TABLE public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.r75b_night_audit IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 LOCK TABLE public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,public.ta_time_csv_import_batches,ta_uta_prod_private.r90_csv_endpoint_receipts,public.ta_time_correction_requests,ta_uta_prod_private.r79_holiday_audit IN SHARE MODE NOWAIT;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r75b_night_audit a WHERE a.emp_code=e AND a.work_date=d AND a.status='HOLD' AND a.detail->>'status'='HOLD_REVIEW')
 OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r79_holiday_audit a WHERE a.emp_code=e AND a.work_date=d-1 AND a.status='VERIFIED' AND a.detail->>'recovery_lane'='R120_HOLIDAY_NIGHT' AND ta_uta_prod_private.verify_holiday_night_r120(e,d-1,a.detail))
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r79_holiday_audit WHERE emp_code=e AND work_date=d)
 OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE enabled)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND daily_limit-day_handled>=100)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND max_total_steps-handled_steps>=100)
 OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IS DISTINCT FROM 'COMPLETED')
 OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING')
 OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 OR EXISTS(SELECT 1 FROM generate_series(-1,2) x(j) WHERE public._ta_missing_punch_hold_r28b(e,d+x.j) IS DISTINCT FROM true OR public._ta_is_employee_suspended_v616az(e,d+x.j) IS DISTINCT FROM false)
 OR EXISTS(SELECT 1 FROM public.ta_attendance_certifications WHERE emp_code=e AND work_date BETWEEN d-2 AND d+2)
 OR EXISTS(SELECT 1 FROM public.ta_time_correction_requests WHERE emp_code=e AND work_date BETWEEN d-2 AND d+2)
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts WHERE emp_code=e AND punch_date BETWEEN d-1 AND d+2)
 OR EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date BETWEEN d-1 AND d+2 AND (locked_at IS NOT NULL OR confirmed_at IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date BETWEEN d-1 AND d+2 AND (certificate_id IS NOT NULL OR time_correction_request_id IS NOT NULL OR leave_request_id IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_leave_requests l JOIN public.ta_leave_request_days ld ON ld.request_id=l.id WHERE l.emp_code=e AND ld.leave_date BETWEEN d-1 AND d+2)
 OR EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j m WHERE m.emp_code=e AND m.work_date BETWEEN d-1 AND d+2 AND m.dispatched_at IS NULL)
 OR EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=e AND g.work_date BETWEEN d-1 AND d+2 AND (g.status IS DISTINCT FROM 'PROCESSED' OR g.processed_source_at IS NULL OR g.processed_source_at<g.last_source_at))
 OR EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE emp_code=e AND earned_from_date BETWEEN d-1 AND d+2)
 OR (SELECT count(*) FROM public.attendance_workday a JOIN public.ta_attendance_calculations c USING(emp_code,work_date) WHERE a.emp_code=e AND a.work_date=d AND a.first_in IS NULL AND a.last_out IS NULL AND a.actual_in_at IS NULL AND a.actual_out_at IS NULL AND a.source_in_date IS NULL AND a.source_out_date IS NULL AND a.is_night_shift AND c.expected_day=1 AND c.day_type='WORKDAY' AND c.calculation_status='COVERAGE_UNKNOWN' AND c.paid_work_minutes=0 AND c.payable_minutes=0 AND c.actual_elapsed_minutes=0 AND c.absence_minutes=0 AND c.absence_reason IS NULL AND c.segment_count=1 AND c.planned_start_at=d+time '19:30' AND c.planned_end_at=d+1+time '04:30')<>1
 OR (SELECT count(*) FROM public.ta_attendance_segment_results s WHERE s.emp_code=e AND s.work_date=d AND s.segment_type='WORK' AND s.actual_start_at IS NULL AND s.actual_end_at IS NULL AND s.actual_overlap_minutes=0)<>1
 OR EXISTS(SELECT 1 FROM public.shift_calendar WHERE emp_code=e AND work_date BETWEEN d-1 AND d+2)
 OR EXISTS(SELECT 1 FROM public.ta_daily_work_plans WHERE emp_code=e AND work_date BETWEEN d-1 AND d+2 AND status<>'CANCELLED')
 OR EXISTS(SELECT 1 FROM generate_series(-1,2) x(j) WHERE NOT EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(e,d+x.j) z WHERE z.is_night_shift AND z.effective_shift_code='S135' AND z.shift_start_time=time '19:30' AND z.shift_end_time=time '04:30' AND z.pattern_code='TECH_6D' AND z.schedule_source='EMPLOYEE_DEFAULT_SHIFT') OR NOT EXISTS(SELECT 1 FROM public.ta_resolve_employee_work_pattern_v651(e,d+x.j) z WHERE z.pattern_code='TECH_6D' AND z.break_minutes=60 AND z.weekly_off_dows=array[0]))
 OR public._ta_expected_workday_v61448(e,d) IS DISTINCT FROM 1 OR public._ta_expected_workday_v61448(e,d-1) IS DISTINCT FROM 0 OR public._ta_expected_workday_v61448(e,d+1) IS DISTINCT FROM 1 OR public._ta_expected_workday_v61448(e,d+2) IS DISTINCT FROM 1
 OR NOT EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date=d-1)
 OR EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date IN(d,d+1,d+2))
 OR (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(d-1,d+2))<>4
 THEN RETURN jsonb_build_object('status','HOLD_GUARD'); END IF;
 SELECT count(*),min(r.id),min(r.punch_date+r.punch_time) INTO n,i,ci FROM public.ta_texttime_raw_punches_v616gm02 r JOIN ta_uta_prod_private.r93_verified_exports(d-1,d+2) v ON v.batch=r.batch_id WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date=d AND r.punch_time BETWEEN time '16:30' AND time '22:30' AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=r.punch_date+r.punch_time; IF n<>1 THEN RETURN jsonb_build_object('status','HOLD_IN'); END IF;
 SELECT count(*),min(r.id),min(r.punch_date+r.punch_time) INTO n,o,co FROM public.ta_texttime_raw_punches_v616gm02 r JOIN ta_uta_prod_private.r93_verified_exports(d-1,d+2) v ON v.batch=r.batch_id WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date=d+1 AND r.punch_time BETWEEN time '01:30' AND time '07:30' AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=r.punch_date+r.punch_time; IF n<>1 THEN RETURN jsonb_build_object('status','HOLD_OUT'); END IF;
 IF i=o OR ci>=d+time '19:31' OR co<d+1+time '04:30' OR co-greatest(ci,d+time '19:30')<interval '5 hours'
 OR (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date+r.punch_time BETWEEN d+time '13:30' AND d+1+time '12:30')<>2
 OR EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date+l.inout_time BETWEEN d+time '13:30' AND d+1+time '12:30')
 OR EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date BETWEEN d-2 AND d+2 AND (a.source_in_date+a.first_in IN(ci,co) OR a.source_out_date+a.last_out IN(ci,co)))
 OR (SELECT count(*) FROM ta_uta_private.raw_rows_v1 r WHERE r.normalized_punch->>'emp'=e AND r.rejection_reason IS NULL AND r.source_kind='TEXTTIME' AND (r.normalized_punch->>'stamp')::timestamp BETWEEN d+time '13:30' AND d+1+time '12:30')<>2
 OR EXISTS(SELECT 1 FROM ta_uta_private.raw_rows_v1 r WHERE r.normalized_punch->>'emp'=e AND r.rejection_reason IS NULL AND (r.normalized_punch->>'stamp')::timestamp BETWEEN d+time '13:30' AND d+1+time '12:30' AND (r.source_kind IS DISTINCT FROM 'TEXTTIME' OR (r.normalized_punch->>'stamp')::timestamp NOT IN(ci,co)))
 THEN RETURN jsonb_build_object('status','HOLD_SOURCE_AMBIGUITY'); END IF;
 pre:=ta_uta_prod_private.business_snapshot_r46(e,d-1)-'logs'; nxt:=ta_uta_prod_private.business_snapshot_r46(e,d+1)-'logs'; nxt2:=ta_uta_prod_private.business_snapshot_r46(e,d+2)-'logs';
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO ch FROM public.ta_comp_off_credits x;
 BEGIN
 INSERT INTO public.time_logs(emp_code,inout_date,inout_time,inout_mode,verify_mode,reader_name,remarks,source_sheet,source_file,source_row_no,raw_data,source_hash)
 SELECT e,k.ts::date,k.ts::time,k.mode,'TEXTTIME_R46','TEXTTIME_EMAIL','R121 guarded night recovery after worked holiday','TEXTTIME','TEXTTIME_R121_AFTER_HOLIDAY_NIGHT',r.line_no,jsonb_build_object('batch_id',r.batch_id,'raw_punch_id',r.id,'work_date',d,'source_coverage_verified',false,'recovery_version','R121'),'TEXTTIME_R121:'||md5(e||'|'||d||'|'||k.mode||'|'||r.id) FROM (VALUES(i,ci,'IN'),(o,co,'OUT')) k(id,ts,mode) JOIN public.ta_texttime_raw_punches_v616gm02 r ON r.id=k.id;
 GET DIAGNOSTICS n=ROW_COUNT; IF n<>2 THEN RAISE EXCEPTION 'R121_INSERT'; END IF;
 v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,array[e]);
 SELECT * INTO v_aw FROM public.attendance_workday WHERE emp_code=e AND work_date=d;
 SELECT * INTO v_calc FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d;
 prev_result:=public._ta_rebuild_recalculate_schedule_v616ba(d-1,d-1,array[e]);
 next_result:=public._ta_rebuild_recalculate_schedule_v616ba(d+1,d+1,array[e]);
 result:=jsonb_build_object('status','PREVIEW_ROLLED_BACK','in',ci,'out',co,'recalculated',v->>'recalculated','endpoint_parity',coalesce(v_aw.source_in_date+v_aw.first_in=ci AND v_aw.source_out_date+v_aw.last_out=co,false),'night',v_aw.is_night_shift,'expected_day',v_calc.expected_day,'day_type',v_calc.day_type,'calculation_status',v_calc.calculation_status,'planned_start',v_calc.planned_start_at,'planned_end',v_calc.planned_end_at,'paid',v_calc.paid_work_minutes,'offday',v_calc.offday_work_minutes,'regular',v_calc.regular_minutes,'ot',v_calc.overtime_minutes,'absence',v_calc.absence_minutes,'break',v_calc.break_deducted_minutes,'credit_earned',v_calc.comp_off_earned,'credit_unchanged',(SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x)=ch,'previous_parity',ta_uta_prod_private.business_snapshot_r46(e,d-1)-'logs'=pre,'next_parity',ta_uta_prod_private.business_snapshot_r46(e,d+1)-'logs'=nxt,'next2_parity',ta_uta_prod_private.business_snapshot_r46(e,d+2)-'logs'=nxt2,'prev_recalculated',prev_result->>'recalculated','next_recalculated',next_result->>'recalculated','late',v_calc.late_minutes,'early',v_calc.early_leave_minutes,'paid_expected',round(extract(epoch FROM(co-greatest(ci,d+time '19:30')))/60-60,2),'regular_expected',round(round(extract(epoch FROM(co-greatest(ci,d+time '19:30')))/60-60,2)-greatest(0,extract(epoch FROM(co-(d+1+time '04:30')))/60),2),'ot_expected',round(greatest(0,extract(epoch FROM(co-(d+1+time '04:30')))/60),2),'late_expected',round(greatest(0,extract(epoch FROM(ci-(d+time '19:30')))/60),2));
 IF NOT coalesce((result->>'endpoint_parity')::boolean AND (result->>'night')::boolean AND (result->>'expected_day')::integer=1 AND result->>'day_type'='WORKDAY' AND result->>'calculation_status'=CASE WHEN co>d+1+time '04:30' THEN 'OVERTIME' ELSE 'NORMAL' END AND (result->>'planned_start')::timestamp=d+time '19:30' AND (result->>'planned_end')::timestamp=d+1+time '04:30' AND (result->>'paid')::numeric=(result->>'paid_expected')::numeric AND (result->>'offday')::numeric=0 AND abs((result->>'regular')::numeric-(result->>'regular_expected')::numeric)<=0.01 AND abs((result->>'ot')::numeric-(result->>'ot_expected')::numeric)<=0.01 AND (result->>'late')::numeric=(result->>'late_expected')::numeric AND (result->>'early')::numeric=0 AND (result->>'absence')::numeric=0 AND (result->>'break')::numeric=60 AND NOT (result->>'credit_earned')::boolean AND (result->>'credit_unchanged')::boolean AND (result->>'previous_parity')::boolean AND (result->>'next_parity')::boolean AND (result->>'next2_parity')::boolean AND (result->>'recalculated')::boolean AND (result->>'prev_recalculated')::boolean AND (result->>'next_recalculated')::boolean,false) THEN RAISE EXCEPTION 'R121_CANONICAL_PARITY'; END IF;
 result:=result||jsonb_build_object('recovery_lane','R121_AFTER_HOLIDAY_NIGHT','raw_in_id',i,'raw_out_id',o,'source_coverage_verified',false,'finalization_authorized',false,'comp_off_earned',false,'previous_hash',md5(pre::text),'next_hash',md5(nxt::text),'next2_hash',md5(nxt2::text),'target_hash',md5((ta_uta_prod_private.business_snapshot_r46(e,d)-'logs')::text),'employee_credit_hash',(SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x WHERE x.emp_code=e));
 g:=public._ta_pattern_gi_tick_v616gi();
 IF g->>'status' IS DISTINCT FROM 'PROCESSED_BATCH' OR (g->>'processed_in_tick')::int IS DISTINCT FROM 3 OR (g->'schedule_dispatch'->>'dispatched')::int IS DISTINCT FROM 0 OR (g->'schedule_dispatch'->>'pattern_dispatched')::int IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'R121_WORKER_SCOPE: %/%/%',g->>'status',g->>'processed_in_tick',g->'schedule_dispatch'->>'status'; END IF;
 IF NOT ta_uta_prod_private.verify_after_holiday_night_r121(e,d,result) OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x) IS DISTINCT FROM ch THEN RAISE EXCEPTION 'R121_INDEPENDENT_POSTCHECK'; END IF;
 result:=result||jsonb_build_object('independent_postcheck',true,'worker_keys',3,'punches',case when p_preview then 0 else 2 end,'status',case when p_preview then 'PREVIEW_ROLLED_BACK' else 'COMMITTED' end);
 IF p_preview THEN RAISE EXCEPTION USING ERRCODE='ZX121',MESSAGE='ROLLBACK'; END IF;
 UPDATE ta_uta_prod_private.r75b_night_audit SET status='VERIFIED',detail=result,attempted_at=clock_timestamp(),verified_at=clock_timestamp() WHERE emp_code=e AND work_date=d AND status='HOLD' AND detail->>'status'='HOLD_REVIEW';
 IF NOT FOUND THEN RAISE EXCEPTION 'R121_AUDIT_CONFLICT'; END IF;
 RETURN result;
 EXCEPTION WHEN SQLSTATE 'ZX121' THEN RETURN result; WHEN OTHERS THEN RETURN jsonb_build_object('status','HOLD_ROLLED_BACK','sqlstate',SQLSTATE,'reason',left(SQLERRM,160)); END;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY'); END
$function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.recover_after_holiday_night_r121(text,date,boolean) FROM PUBLIC,anon,authenticated,service_role;