-- TimeClock R127 Night Shift Partial Attendance Recovery
-- Owner-only night IN from two verified same-side punches <= 60 seconds; no fabricated OUT.
-- Canonical COVERAGE_UNKNOWN, zero paid/OT/absence, provisional missing-out evaluation.
-- Existing audit constraint bounds automatic discovery to Dec 2-30, 2026.
-- Stage 1: evidence, verifier, writer, candidate discovery.
-- Stage 2: after an authorized rollback preview and successful guarded actual recovery
--          of an eligible candidate, verify audit with verify_night_in_r127.
--          No employee identifiers or raw personal data are included in this source.
-- Stage 3: deploy parallel evaluator, compare with current evaluator, promote and repin atomically.
--          Promotion intentionally fails if no verified R127 candidate can demonstrate missing-out.
-- Stage 4: bounded runner, existing cron routing. No extra cron job.
CREATE OR REPLACE FUNCTION ta_uta_prod_private.night_in_evidence_r127(e text, d date, ps timestamp without time zone, pe timestamp without time zone)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
 WITH x AS MATERIALIZED (
 SELECT r.id,r.batch_id,r.line_no,r.punch_date+r.punch_time ts,
 CASE WHEN r.punch_date+r.punch_time BETWEEN ps-interval '3 hours' AND ps+interval '3 hours' THEN 'IN'
 WHEN r.punch_date+r.punch_time BETWEEN pe-interval '3 hours' AND pe+interval '3 hours' THEN 'OUT' END side
 FROM public.ta_texttime_raw_punches_v616gm02 r JOIN ta_uta_prod_private.r93_verified_exports(d-1,d+2) v ON v.batch=r.batch_id
 WHERE public.normalize_emp_code(r.emp_code)=e AND r.punch_date=d AND r.parse_status='VALID' AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=r.punch_date+r.punch_time
 ), k AS (SELECT * FROM x WHERE side IS NOT NULL ORDER BY CASE WHEN side='IN' THEN ts END ASC NULLS LAST,CASE WHEN side='OUT' THEN ts END DESC NULLS LAST,id LIMIT 1), o AS (SELECT x.* FROM x CROSS JOIN k WHERE x.id<>k.id)
 SELECT jsonb_build_object('side',k.side,'raw_id',k.id,'batch_id',k.batch_id,'line_no',k.line_no,'stamp',k.ts,'excluded_raw_id',o.id,'excluded_batch_id',o.batch_id,'excluded_stamp',o.ts,'excluded_reason',CASE WHEN o.side=k.side THEN 'EXTRA_CANDIDATE_SAME_SIDE' WHEN k.side='IN' THEN 'OUTSIDE_3H_END_WINDOW' ELSE 'OUTSIDE_3H_START_WINDOW' END)
 FROM k CROSS JOIN o WHERE current_user='postgres' AND d BETWEEN greatest(date '2026-12-02',(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-62) AND (statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-2 AND ps=d+time '19:30' AND pe IN(d+1+time '04:30',d+1+time '05:00')
 AND (SELECT count(*) FROM x)=2 AND (SELECT count(*) FROM k)=1 AND (SELECT count(*) FROM o)=1 AND k.id<>o.id
 AND k.side='IN' AND o.side='IN' AND k.ts<o.ts AND o.ts-k.ts<=interval '60 seconds'
 AND (SELECT count(*) FROM ta_uta_private.raw_rows_v1 r WHERE r.source_kind='TEXTTIME' AND r.normalized_punch->>'emp'=e AND r.rejection_reason IS NULL AND r.normalized_punch->>'direction'='UNKNOWN' AND ((r.batch_id=k.batch_id AND (r.normalized_punch->>'stamp')::timestamp=k.ts) OR (r.batch_id=o.batch_id AND (r.normalized_punch->>'stamp')::timestamp=o.ts)))=2
 AND (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date+r.punch_time BETWEEN ps-interval '6 hours' AND pe+interval '8 hours')=2
 AND (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date=d)=2
 AND (SELECT count(*) FROM ta_uta_private.raw_rows_v1 r WHERE r.normalized_punch->>'emp'=e AND r.rejection_reason IS NULL AND r.source_kind='TEXTTIME' AND (r.normalized_punch->>'stamp')::timestamp BETWEEN ps-interval '6 hours' AND pe+interval '8 hours')=2
 AND NOT EXISTS(SELECT 1 FROM ta_uta_private.raw_rows_v1 r WHERE r.normalized_punch->>'emp'=e AND r.rejection_reason IS NULL AND (r.normalized_punch->>'stamp')::timestamp BETWEEN ps-interval '6 hours' AND pe+interval '8 hours' AND (r.source_kind IS DISTINCT FROM 'TEXTTIME' OR (r.normalized_punch->>'stamp')::timestamp NOT IN(k.ts,o.ts)))
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date BETWEEN d-2 AND d+2 AND ((a.work_date<>d AND (a.source_in_date+a.first_in IN(k.ts,o.ts) OR a.source_out_date+a.last_out IN(k.ts,o.ts))) OR (a.work_date=d AND (a.source_in_date+a.first_in=o.ts OR a.source_out_date+a.last_out=o.ts))))
 AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date+l.inout_time=o.ts)
$function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.night_in_evidence_r127(text,date,timestamp,timestamp) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION ta_uta_prod_private.verify_night_in_r127(e text, d date, j jsonb)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
 SELECT coalesce(current_user='postgres' AND j->>'recovery_lane'='R127_NIGHT_IN_ONLY'
 AND ta_uta_prod_private.night_in_evidence_r127(e,d,(j->>'planned_start')::timestamp,(j->>'planned_end')::timestamp)=j->'evidence'
 AND (SELECT count(*) FROM public.attendance_workday a JOIN public.ta_attendance_calculations c USING(emp_code,work_date) WHERE a.emp_code=e AND a.work_date=d AND a.is_night_shift IS TRUE AND a.shift_code IN ('S134','S135') AND a.locked_at IS NULL AND a.confirmed_at IS NULL AND (j->'evidence'->>'side'='IN' AND a.source_in_date+a.first_in=(j->'evidence'->>'stamp')::timestamp AND a.last_out IS NULL AND a.source_out_date IS NULL AND a.actual_out_at IS NULL) AND c.expected_day=1 AND c.day_type='WORKDAY' AND c.calculation_status='COVERAGE_UNKNOWN' AND c.planned_start_at=(j->>'planned_start')::timestamp AND c.planned_end_at=(j->>'planned_end')::timestamp AND c.paid_work_minutes=0 AND c.payable_minutes=0 AND c.regular_minutes=0 AND c.overtime_minutes=0 AND c.offday_work_minutes=0 AND c.absence_minutes=0 AND c.actual_elapsed_minutes=0 AND c.comp_off_earned IS FALSE AND c.certificate_id IS NULL AND c.time_correction_request_id IS NULL AND c.leave_request_id IS NULL)=1
 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d)=1
 AND EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d AND l.inout_date+l.inout_time=(j->'evidence'->>'stamp')::timestamp AND l.normalized_mode=j->'evidence'->>'side' AND l.raw_data->>'raw_punch_id'=j->'evidence'->>'raw_id' AND l.raw_data->>'batch_id'=j->'evidence'->>'batch_id' AND l.source_file='TEXTTIME_R64_SINGLE')
 AND md5((ta_uta_prod_private.business_snapshot_r46(e,d)-'logs')::text)=j->>'target_hash'
 AND md5(ta_uta_prod_private.business_snapshot_r46(e,d-1)::text)=j->>'previous_hash'
 AND md5(ta_uta_prod_private.business_snapshot_r46(e,d+1)::text)=j->>'next_hash'
 AND md5(ta_uta_prod_private.business_snapshot_r46(e,d+2)::text)=j->>'next2_hash'
 AND (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x WHERE x.emp_code=e)=j->>'credit_hash'
 AND (SELECT md5(coalesce(jsonb_agg(to_jsonb(p) ORDER BY p.work_date)::text,'[]')) FROM public.ta_daily_work_plans p WHERE p.emp_code=e AND p.work_date BETWEEN d-1 AND d+2)=j->>'plan_hash'
 AND (SELECT count(*) FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=e AND g.work_date BETWEEN d-1 AND d AND g.status='PROCESSED' AND g.processed_source_at>=g.last_source_at)=2,false)
$function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.verify_night_in_r127(text,date,jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION ta_uta_prod_private.recover_night_in_r127(p_emp text, p_day date, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE e text:=public.normalize_emp_code(p_emp); d date:=p_day; ps timestamp; pe timestamp; zshift text; ev jsonb; side text; ts timestamp; raw_id bigint; n int; pre jsonb; nxt jsonb; nxt2 jsonb; ch text; plan_hash text; v jsonb; g jsonb; result jsonb; existing_log boolean;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR d IS NULL OR NOT (d BETWEEN greatest(date '2026-12-02',(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-62) AND (statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-2) THEN RETURN jsonb_build_object('status','HOLD_SCOPE'); END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY'); END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.night_in_evidence_r127(text,date,timestamp,timestamp)'::regprocedure)) IS DISTINCT FROM 'f42364649eacaba54d753f0e03f65511' OR md5(pg_get_functiondef('ta_uta_prod_private.verify_night_in_r127(text,date,jsonb)'::regprocedure)) IS DISTINCT FROM 'e8d87c8d4f08c89ef6b2f9d0e07e7b5b' OR md5(pg_get_functiondef('ta_uta_prod_private.recover_single_window_r122d(text,date,boolean)'::regprocedure)) IS DISTINCT FROM 'bfc7c9b077b862afe0d2c264a850e824' OR md5(pg_get_functiondef('public._ta_uta_v1_match(jsonb,jsonb,timestamp)'::regprocedure)) IS DISTINCT FROM 'b140d01e31708ea62497cd7eaaa34c9f' OR md5(pg_get_functiondef('public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])'::regprocedure)) IS DISTINCT FROM '632a1a818928284ef31c0ee36d8bb4a7' OR md5(pg_get_functiondef('public._ta_missing_punch_hold_r28b(text,date)'::regprocedure)) IS DISTINCT FROM '101beae960cca0340bbe00c03a2b4e18' OR md5(pg_get_functiondef('public._ta_pattern_gi_tick_v616gi()'::regprocedure)) IS DISTINCT FROM '25473708c26daac1f2c8b2a67c0a9f01' OR md5(pg_get_functiondef('ta_uta_prod_private.shared_postcheck_r70()'::regprocedure)) IS DISTINCT FROM 'e9cf61bb910c38bd8fbe2f4d371fdf93' OR md5(pg_get_functiondef('ta_uta_prod_private.business_snapshot_r46(text,date)'::regprocedure)) IS DISTINCT FROM 'bfa6280fb1cad12863dd6fe5a7e32610' OR md5(pg_get_functiondef('ta_uta_prod_private.postcheck_holiday_r79()'::regprocedure)) IS DISTINCT FROM '4eb14773d81c674c0dde3ec33a37fca2' OR md5(pg_get_functiondef('ta_uta_prod_private.r93_verified_exports(date,date)'::regprocedure)) IS DISTINCT FROM 'e54b4e49eb020a414164c0d99dcbb37a' OR md5(pg_get_functiondef('public._ta_resolve_work_context_v630(text,date)'::regprocedure)) IS DISTINCT FROM '9bbd6dce9526a45b8531835f8d77f133' OR md5(pg_get_functiondef('public._ta_resolve_effective_normal_shift_v61476(text,date)'::regprocedure)) IS DISTINCT FROM '11736f48874be26f99317aea947ed7ba' OR md5(pg_get_functiondef('public.ta_resolve_employee_work_pattern_v651(text,date)'::regprocedure)) IS DISTINCT FROM 'a7444d4e55e1384ef5040bd05229e96f' OR md5(pg_get_functiondef('ta_uta_prod_private.verify_holiday_night_r120(text,date,jsonb)'::regprocedure)) IS DISTINCT FROM 'cbd609e934e2d532edad35c004b138c9' OR md5(pg_get_functiondef('ta_uta_prod_private.postcheck_night_r75b()'::regprocedure)) IS DISTINCT FROM '4969d6e821a354ef15f32c615744faa9' OR md5(pg_get_functiondef('ta_uta_prod_private.postcheck_context_r46()'::regprocedure)) IS DISTINCT FROM '70b6a02dfb0aaa6c5ec5c6d6d3235c49'  THEN RETURN jsonb_build_object('status','STOP_BASELINE'); END IF;
 IF (clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time '20:50' AND time '21:35' THEN RETURN jsonb_build_object('status','HOLD_IMPORT_WINDOW'); END IF;
 g:=ta_uta_prod_private.shared_postcheck_r70();
 IF g->>'status' IS DISTINCT FROM 'POSTCHECK_OK' THEN RETURN jsonb_build_object('status','HOLD_SHARED_POSTCHECK','gate',g); END IF;
 LOCK TABLE public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.r75b_night_audit IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 LOCK TABLE public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,public.ta_time_csv_import_batches,ta_uta_prod_private.r90_csv_endpoint_receipts,public.ta_time_correction_requests,ta_uta_prod_private.r79_holiday_audit,ta_uta_prod_private.r64_workday_single_audit,ta_uta_prod_private.r66_single_out_audit,ta_uta_prod_private.reprocessing_worklist_r1 IN SHARE MODE NOWAIT;
 IF nullif(e,'') IS NULL OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r75b_night_audit a WHERE a.emp_code=e AND a.work_date=d AND a.status<>'HOLD')
 OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.reprocessing_worklist_r1 a WHERE a.emp_code=e AND a.work_date=d AND a.event_evidence->'texttime_reconcile_r30c'->>'discovery_version'='R45_RAW_FIRST' AND a.event_evidence->'texttime_reconcile_r30c'->>'expected_day'='1' AND a.event_evidence->'texttime_reconcile_r30c'->>'observed_punch_count'='2' AND a.event_evidence->'texttime_reconcile_r30c'->>'effective_shift' IN('S134','S135'))
 OR (SELECT count(*) FROM public.employees x WHERE public.normalize_emp_code(x."EmployeeId")=e AND x.start_date<=d-1 AND coalesce(x.resign_date,'infinity')>=d+2)<>1
 OR EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments WHERE emp_code=e AND work_date BETWEEN d-1 AND d+2)
 OR EXISTS(SELECT 1 FROM public.ta_portal_partial_leave_overlays_v61511 WHERE emp_code=e AND work_date BETWEEN d-1 AND d+2 AND is_active)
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
 OR EXISTS(SELECT 1 FROM public.shift_calendar WHERE emp_code=e AND work_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_daily_work_plans WHERE emp_code=e AND work_date=d AND status<>'CANCELLED')
 OR NOT EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(e,d) z WHERE z.is_night_shift AND z.effective_shift_code IN ('S134','S135') AND z.shift_start_time=time '19:30' AND z.shift_end_time=CASE WHEN z.effective_shift_code='S134' THEN time '05:00' ELSE time '04:30' END AND z.pattern_code IN ('TECH_6D','TECH_5D') AND z.schedule_source IN ('EMPLOYEE_DEFAULT_SHIFT','WORK_PATTERN_DEFAULT_SHIFT'))
 OR NOT EXISTS(SELECT 1 FROM public.ta_resolve_employee_work_pattern_v651(e,d) z WHERE z.pattern_code IN ('TECH_6D','TECH_5D') AND z.break_minutes=60)
 OR EXISTS(SELECT 1 FROM generate_series(-1,2) x(j) WHERE NOT EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(e,d+x.j) z WHERE z.is_night_shift AND z.effective_shift_code IN ('S134','S135') AND z.shift_start_time=time '19:30' AND z.shift_end_time IN(time '04:30',time '05:00')))
 OR EXISTS(SELECT 1 FROM public.shift_calendar WHERE emp_code=e AND work_date BETWEEN d-1 AND d+2)
 OR EXISTS(SELECT 1 FROM public.ta_daily_work_plans WHERE emp_code=e AND work_date BETWEEN d-1 AND d+2 AND status<>'CANCELLED')
 OR EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date BETWEEN d-1 AND d+2)
 OR NOT EXISTS(SELECT 1 FROM public._ta_resolve_work_context_v630(e,d) x WHERE x.expected_day=1 AND x.day_type='WORKDAY' AND x.effective_start_time=time '19:30' AND x.effective_end_time IN(time '04:30',time '05:00') AND x.custom_segments IS NULL AND x.customer_window_start IS NULL AND x.customer_window_end IS NULL AND x.day_override_type IS NULL)
 OR (SELECT count(*) FROM public.attendance_workday a JOIN public.ta_attendance_calculations c USING(emp_code,work_date) WHERE a.emp_code=e AND a.work_date=d AND a.first_in IS NULL AND a.last_out IS NULL AND a.actual_in_at IS NULL AND a.actual_out_at IS NULL AND a.source_in_date IS NULL AND a.source_out_date IS NULL AND a.is_night_shift AND a.shift_code IN('S134','S135') AND c.expected_day=1 AND c.day_type='WORKDAY' AND c.calculation_status='COVERAGE_UNKNOWN' AND c.segment_count=1 AND c.planned_start_at=d+time '19:30' AND c.planned_end_at IN(d+1+time '04:30',d+1+time '05:00') AND c.paid_work_minutes=0 AND c.payable_minutes=0 AND c.actual_elapsed_minutes=0 AND c.absence_minutes=0 AND c.comp_off_earned IS FALSE AND c.absence_reason IS NULL)<>1
 OR (SELECT count(*) FROM public.ta_attendance_segment_results seg WHERE seg.emp_code=e AND seg.work_date=d AND seg.segment_type='WORK' AND seg.actual_start_at IS NULL AND seg.actual_end_at IS NULL AND seg.actual_overlap_minutes=0)<>1
 OR public._ta_expected_workday_v61448(e,d) IS DISTINCT FROM 1
 OR EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date=d)
 OR (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(d-1,d+2))<>4
 THEN RETURN jsonb_build_object('status','HOLD_GUARD'); END IF;

 SELECT z.effective_shift_code,d+z.shift_start_time,d+1+z.shift_end_time INTO zshift,ps,pe FROM public._ta_resolve_effective_normal_shift_v61476(e,d) z;
 ev:=ta_uta_prod_private.night_in_evidence_r127(e,d,ps,pe);
 IF ev IS NULL THEN RETURN jsonb_build_object('status','HOLD_SOURCE'); END IF;
 side:=ev->>'side'; ts:=(ev->>'stamp')::timestamp; raw_id:=(ev->>'raw_id')::bigint;
 IF side IS DISTINCT FROM 'IN' THEN RETURN jsonb_build_object('status','HOLD_SIDE'); END IF;
 existing_log:=false;
 IF EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d) THEN RETURN jsonb_build_object('status','HOLD_EXISTING_LOG'); END IF;
 IF EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date+l.inout_time BETWEEN ps-interval '6 hours' AND pe+interval '8 hours' AND NOT(existing_log AND l.inout_date+l.inout_time=ts AND l.normalized_mode=side)) THEN RETURN jsonb_build_object('status','HOLD_WINDOW_LOG'); END IF;
 pre:=ta_uta_prod_private.business_snapshot_r46(e,d-1); nxt:=ta_uta_prod_private.business_snapshot_r46(e,d+1); nxt2:=ta_uta_prod_private.business_snapshot_r46(e,d+2);
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO ch FROM public.ta_comp_off_credits x;
 SELECT md5(coalesce(jsonb_agg(to_jsonb(p) ORDER BY p.work_date)::text,'[]')) INTO plan_hash FROM public.ta_daily_work_plans p WHERE p.emp_code=e AND p.work_date BETWEEN d-1 AND d+2;
 BEGIN
 IF NOT existing_log THEN
 INSERT INTO public.time_logs(emp_code,inout_date,inout_time,inout_mode,verify_mode,reader_name,remarks,source_sheet,source_file,source_row_no,raw_data,source_hash)
 VALUES(e,d,ts::time,side,'TEXTTIME_R64','TEXTTIME_EMAIL','R127 verified night IN; extra raw retained','TEXTTIME','TEXTTIME_R64_SINGLE',(ev->>'line_no')::int,jsonb_build_object('batch_id',ev->>'batch_id','raw_punch_id',raw_id,'work_date',d,'source_coverage_verified',false,'recovery_version','R127_NIGHT_IN_ONLY','recovery_lane','R127_NIGHT_IN_ONLY','excluded_raw_punch_id',ev->>'excluded_raw_id','excluded_raw_batch_id',ev->>'excluded_batch_id','excluded_raw_time',(ev->>'excluded_stamp')::timestamp::time,'excluded_reason',ev->>'excluded_reason'),'TEXTTIME_R64:'||md5(e||'|'||d||'|'||side||'|'||raw_id));
 v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,array[e]);
 IF v->>'recalculated' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'R127_REBUILD'; END IF;
 END IF;
 result:=jsonb_build_object('recovery_lane','R127_NIGHT_IN_ONLY','evidence',ev,'planned_start',ps,'planned_end',pe,'existing_endpoint',existing_log,'target_hash',md5((ta_uta_prod_private.business_snapshot_r46(e,d)-'logs')::text),'previous_hash',md5(pre::text),'next_hash',md5(nxt::text),'next2_hash',md5(nxt2::text),'credit_hash',(SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x WHERE x.emp_code=e),'plan_hash',plan_hash,'source_coverage_verified',false,'finalization_authorized',false,'canonical_status','COVERAGE_UNKNOWN','partial_only',true,'latest_window_evaluation','NOT_YET_PUBLISHED');
 IF NOT existing_log THEN
 g:=public._ta_pattern_gi_tick_v616gi();
 IF g->>'status' IS DISTINCT FROM 'PROCESSED_BATCH' OR (g->>'processed_in_tick')::int IS DISTINCT FROM 2 OR (g->'schedule_dispatch'->>'dispatched')::int IS DISTINCT FROM 0 OR (g->'schedule_dispatch'->>'pattern_dispatched')::int IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'R122D_WORKER_SCOPE %/%',g->>'status',g->>'processed_in_tick'; END IF;
 END IF;
 IF NOT ta_uta_prod_private.verify_night_in_r127(e,d,result) OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x) IS DISTINCT FROM ch THEN RAISE EXCEPTION 'R122D_POSTCHECK'; END IF;
 result:=result||jsonb_build_object('independent_postcheck',true,'worker_keys',CASE WHEN existing_log THEN 0 ELSE 2 END,'punches',CASE WHEN existing_log OR p_preview THEN 0 ELSE 1 END,'status',CASE WHEN p_preview THEN 'PREVIEW_ROLLED_BACK' ELSE 'COMMITTED' END);
 IF p_preview THEN RAISE EXCEPTION USING ERRCODE='ZX12D',MESSAGE='ROLLBACK'; END IF;
 INSERT INTO ta_uta_prod_private.r75b_night_audit(emp_code,work_date,status,detail,verified_at) VALUES(e,d,'VERIFIED',result,clock_timestamp()) ON CONFLICT(emp_code,work_date) DO UPDATE SET status=excluded.status,detail=excluded.detail,attempted_at=clock_timestamp(),verified_at=clock_timestamp() WHERE r75b_night_audit.status='HOLD';
 IF NOT FOUND THEN RAISE EXCEPTION 'R122D_AUDIT_CONFLICT'; END IF;
 RETURN result;
 EXCEPTION WHEN SQLSTATE 'ZX12D' THEN RETURN result; WHEN OTHERS THEN RETURN jsonb_build_object('status','HOLD_ROLLED_BACK','sqlstate',SQLSTATE,'reason',left(SQLERRM,160)); END;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY'); END
$function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.recover_night_in_r127(text,date,boolean) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION ta_uta_prod_private.discover_night_in_r127(p_limit integer DEFAULT 1)
RETURNS TABLE(emp_code text,work_date date,ci timestamp,co timestamp)
LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $function$
WITH p AS MATERIALIZED(SELECT (statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date today),
verified AS MATERIALIZED(SELECT v.* FROM p CROSS JOIN LATERAL ta_uta_prod_private.r93_verified_exports(greatest(date '2026-12-02',p.today-62)-1,p.today-1) v),
days AS MATERIALIZED(SELECT g.d::date d FROM p CROSS JOIN LATERAL generate_series(greatest(date '2026-12-02',p.today-62),least(date '2026-12-30',p.today-2),interval '1 day') g(d)
JOIN public.ta_system_periods sp ON sp.period_month=date_trunc('month',g.d)::date AND sp.schedule_open AND sp.certification_open AND sp.schedule_edit_deadline>=p.today AND sp.attendance_certify_deadline>=p.today
WHERE (SELECT count(*) FROM verified v WHERE v.export_day BETWEEN g.d::date-1 AND g.d::date+2)=4),
w AS MATERIALIZED(SELECT w.emp_code,w.work_date,w.last_changed_capture_at,(w.event_evidence->'texttime_reconcile_r30c'->>'observed_first')::timestamp ci,(w.event_evidence->'texttime_reconcile_r30c'->>'observed_last')::timestamp co
FROM ta_uta_prod_private.reprocessing_worklist_r1 w JOIN days dy ON dy.d=w.work_date
WHERE w.event_evidence->'texttime_reconcile_r30c'->>'discovery_version'='R45_RAW_FIRST' AND w.event_evidence->'texttime_reconcile_r30c'->>'effective_shift' IN('S134','S135') AND w.event_evidence->'texttime_reconcile_r30c'->>'is_night'='true' AND w.event_evidence->'texttime_reconcile_r30c'->>'expected_day'='1' AND w.event_evidence->'texttime_reconcile_r30c'->>'observed_punch_count'='2')
SELECT w.emp_code,w.work_date,w.ci,w.co FROM w
WHERE current_user='postgres' AND p_limit BETWEEN 1 AND 2 AND w.ci<w.co AND w.ci BETWEEN w.work_date+time '16:30' AND w.work_date+time '22:30' AND w.co BETWEEN w.work_date+time '16:30' AND w.work_date+time '22:30' AND w.co-w.ci<=interval '60 seconds'
AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r75b_night_audit a WHERE a.emp_code=w.emp_code AND a.work_date=w.work_date AND (a.status<>'HOLD' OR (coalesce((a.detail->'r127_attempt'->>'at')::timestamptz,'-infinity')>statement_timestamp()-interval '6 hours' AND w.last_changed_capture_at<=coalesce((a.detail->'r127_attempt'->>'at')::timestamptz,'-infinity'))))
AND EXISTS(SELECT 1 FROM public.attendance_workday a JOIN public.ta_attendance_calculations c USING(emp_code,work_date) WHERE a.emp_code=w.emp_code AND a.work_date=w.work_date AND a.is_night_shift AND a.first_in IS NULL AND a.last_out IS NULL AND a.confirmed_at IS NULL AND a.locked_at IS NULL AND c.expected_day=1 AND c.calculation_status='COVERAGE_UNKNOWN' AND c.paid_work_minutes=0 AND c.absence_minutes=0)
AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=w.emp_code AND l.inout_date+l.inout_time BETWEEN w.work_date+time '13:30' AND w.work_date+1+time '13:00')
AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_certifications r WHERE r.emp_code=w.emp_code AND r.work_date BETWEEN w.work_date-2 AND w.work_date+2)
AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts r WHERE r.emp_code=w.emp_code AND r.punch_date BETWEEN w.work_date-1 AND w.work_date+2)
ORDER BY w.work_date DESC,w.emp_code LIMIT greatest(0,least(coalesce(p_limit,0),2))
$function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.discover_night_in_r127(integer) FROM PUBLIC,anon,authenticated,service_role;


-- Verify a guarded live candidate separately before promotion. No data write embedded.

CREATE OR REPLACE FUNCTION ta_uta_prod_private.approved_night_in_evaluation_r127(e text,d date,ps timestamp,pe timestamp,fi time,lo time)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $function$
SELECT coalesce((SELECT current_user='postgres' AND fi IS NOT NULL AND lo IS NULL AND d+fi=(a.detail->'evidence'->>'stamp')::timestamp
AND ps=(a.detail->>'planned_start')::timestamp AND pe=(a.detail->>'planned_end')::timestamp
AND ta_uta_prod_private.night_in_evidence_r127(e,d,ps,pe)=a.detail->'evidence'
AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d)=1
AND EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d AND l.inout_date+l.inout_time=(a.detail->'evidence'->>'stamp')::timestamp AND l.normalized_mode='IN' AND l.raw_data->>'raw_punch_id'=a.detail->'evidence'->>'raw_id' AND l.raw_data->>'batch_id'=a.detail->'evidence'->>'batch_id' AND l.source_file='TEXTTIME_R64_SINGLE' AND l.raw_data->>'recovery_lane'='R127_NIGHT_IN_ONLY')
AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts r WHERE r.emp_code=e AND r.punch_date BETWEEN d-1 AND d+2)
AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_certifications r WHERE r.emp_code=e AND r.work_date BETWEEN d-2 AND d+2)
AND NOT EXISTS(SELECT 1 FROM public.ta_time_correction_requests r WHERE r.emp_code=e AND r.work_date BETWEEN d-2 AND d+2)
FROM ta_uta_prod_private.r75b_night_audit a WHERE a.emp_code=e AND a.work_date=d AND a.status='VERIFIED' AND a.detail->>'recovery_lane'='R127_NIGHT_IN_ONLY' AND a.detail->>'independent_postcheck'='true' AND a.detail->>'finalization_authorized'='false'),false)
$function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.approved_night_in_evaluation_r127(text,date,timestamp,timestamp,time,time) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION ta_uta_prod_private.preview_email_evaluation_r127(p_from date, p_through date, p_emp_codes text[] DEFAULT NULL::text[])
 RETURNS TABLE(emp_code text, work_date date, evaluation text)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R91H_PRIVATE'; END IF;
 IF p_from IS NULL OR p_through IS NULL OR NOT isfinite(p_from) OR NOT isfinite(p_through) OR p_through<p_from OR p_through-p_from>30 THEN RAISE EXCEPTION 'R91H_RANGE'; END IF;
 IF ta_uta_prod_private.assert_baseline_r1()<>14 OR md5(pg_get_functiondef('public._ta_missing_punch_hold_r28b(text,date)'::regprocedure))<>'101beae960cca0340bbe00c03a2b4e18' THEN RAISE EXCEPTION 'R91H_BASELINE'; END IF;
 IF EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches b WHERE b.status='PROCESSING') THEN RETURN; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.r109_unrelated_waiting_batch(date)'::regprocedure)) IS DISTINCT FROM 'a99d457a02acd7ec5e3a7065dda6c6a3' THEN RAISE EXCEPTION 'R111_ISOLATION_BASELINE'; END IF;
 RETURN QUERY
 WITH dates AS MATERIALIZED (
 SELECT g.d::date d FROM generate_series(greatest(p_from,date '2026-12-01'),least(p_through+1,(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date),interval '1 day') g(d)
 ), verified AS MATERIALIZED (
 SELECT z.d FROM dates z
 JOIN ta_uta_prod_private.intake_receipts_r1 i ON i.source_kind='TEXTTIME' AND i.export_date=z.d
 JOIN public.ta_texttime_import_batches_v616gm02 b ON b.id=i.batch_id AND b.source='EMAIL' AND b.status='SHADOW_READY'
 JOIN ta_uta_private.raw_batches_v1 m ON m.source_kind='TEXTTIME' AND m.batch_id=i.batch_id AND m.payload_md5=i.payload_md5 AND m.received_count=i.raw_count AND m.accepted_count=i.raw_count AND m.rejected_count=0 AND m.normalization_status='NORMALIZED_PREVIEW'
 JOIN public.ta_texttime_auto_queue_v616gm06b q ON q.batch_id=b.id AND q.status='COMPLETED'
 WHERE z.d+time '21:00'<=statement_timestamp() AT TIME ZONE 'Asia/Bangkok'
 AND b.finished_at IS NOT NULL AND b.received_at>=((z.d+time '21:00') AT TIME ZONE 'Asia/Bangkok')
 AND b.raw_rows=i.raw_count AND b.valid_rows=b.raw_rows AND b.invalid_rows=0 AND b.attachment_sha256 ~ '^[0-9a-f]{64}$' AND coalesce(b.error_message,'')=''
 AND left(upper(b.attachment_name),20)='MOBILE_CPR_'||(extract(year FROM z.d)::int+543)::text||to_char(z.d,'MMDD')||'_'
 AND (SELECT count(*) FROM public.ta_texttime_import_batches_v616gm02 b2 WHERE left(upper(b2.attachment_name),20)=left(upper(b.attachment_name),20))=1
 AND (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.batch_id=b.id)=b.raw_rows
 GROUP BY z.d HAVING count(*)=1
 ), eligible_days AS MATERIALIZED (
 SELECT v.d FROM verified v JOIN verified v2 ON v2.d=v.d+1
 WHERE NOT EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b q WHERE q.status IS DISTINCT FROM 'COMPLETED')
 OR ta_uta_prod_private.r109_unrelated_waiting_batch(v.d)
 ), held AS MATERIALIZED (
 SELECT c.emp_code e,c.work_date d,c.planned_start_at ps,c.planned_end_at pe,a.first_in,a.last_out,a.source_in_date,a.source_out_date,c.template_code,c.segment_count
 FROM public.ta_attendance_calculations c JOIN public.attendance_workday a USING(emp_code,work_date)
 JOIN eligible_days v ON v.d=c.work_date
 WHERE c.work_date BETWEEN greatest(p_from,date '2026-12-01') AND p_through
 AND (p_emp_codes IS NULL OR c.emp_code=ANY(p_emp_codes))
 AND c.day_type='WORKDAY' AND c.expected_day=1 AND c.calculation_status='COVERAGE_UNKNOWN'
 AND c.paid_work_minutes=0 AND c.absence_minutes=0 AND c.leave_request_id IS NULL AND coalesce(c.leave_units,0)=0
 AND c.certificate_id IS NULL AND c.time_correction_request_id IS NULL AND a.confirmed_at IS NULL AND a.locked_at IS NULL
 AND (a.first_in IS NULL OR a.last_out IS NULL)
 AND (a.first_in IS NULL OR a.source_in_date=c.work_date) AND (a.last_out IS NULL OR a.source_out_date=c.work_date)
 AND c.template_code IN('ST5','ST6') AND c.segment_count=1 AND ((c.planned_start_at=c.work_date+time '08:30' AND c.planned_end_at IN(c.work_date+time '17:30',c.work_date+time '18:00'))
 OR (a.is_night_shift AND a.last_out IS NULL AND a.actual_out_at IS NULL AND a.source_out_date IS NULL
 AND ((a.first_in IS NULL AND a.actual_in_at IS NULL AND a.source_in_date IS NULL) OR (a.first_in IS NOT NULL AND a.source_in_date=c.work_date AND ta_uta_prod_private.approved_night_in_evaluation_r127(c.emp_code,c.work_date,c.planned_start_at,c.planned_end_at,a.first_in,a.last_out)))
 AND c.planned_start_at=c.work_date+time '19:30' AND ((a.shift_code='S134' AND c.planned_end_at=c.work_date+1+time '05:00') OR (a.shift_code='S135' AND c.planned_end_at=c.work_date+1+time '04:30'))))
 AND c.planned_end_at+interval '3 hours'<=statement_timestamp() AT TIME ZONE 'Asia/Bangkok'
 )
 SELECT h.e,h.d,CASE WHEN h.first_in IS NULL AND h.last_out IS NULL THEN 'PRELIMINARY_MISSING_BOTH' WHEN h.first_in IS NULL THEN 'PRELIMINARY_MISSING_IN' ELSE 'PRELIMINARY_MISSING_OUT' END
 FROM held h
 WHERE public._ta_missing_punch_hold_r28b(h.e,h.d)
 AND (SELECT count(*) FROM public.employees e WHERE public.normalize_emp_code(e."EmployeeId")=h.e AND e.start_date<=h.d AND coalesce(e.resign_date,'infinity')>=h.d)=1
 AND NOT EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=h.e AND x.work_date=h.d AND x.work_mode_code IS DISTINCT FROM 'NORMAL')
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_certifications x WHERE x.emp_code=h.e AND x.work_date BETWEEN h.d-1 AND h.d+1)
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=h.e AND a.work_date BETWEEN h.d-1 AND h.d+1 AND (a.locked_at IS NOT NULL OR a.confirmed_at IS NOT NULL))
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_calculations c WHERE c.emp_code=h.e AND c.work_date BETWEEN h.d-1 AND h.d+1 AND (c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL))
 AND NOT EXISTS(SELECT 1 FROM public.ta_leave_requests l JOIN public.ta_leave_request_days ld ON ld.request_id=l.id WHERE l.emp_code=h.e AND ld.leave_date=h.d)
 AND EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=h.e AND g.work_date=h.d AND g.status='PROCESSED' AND g.processed_source_at>=g.last_source_at)
 AND NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=h.e AND g.work_date BETWEEN h.d-1 AND h.d+1 AND g.status IS DISTINCT FROM 'PROCESSED')
 AND NOT EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j o WHERE o.emp_code=h.e AND o.work_date BETWEEN h.d-1 AND h.d+1 AND o.dispatched_at IS NULL)
 AND EXISTS(SELECT 1 FROM public._ta_resolve_work_context_v630(h.e,h.d) x WHERE x.expected_day=1 AND x.day_type='WORKDAY' AND (CASE WHEN x.template_code IN('SINGLE_0830','SINGLE_0830_1730') THEN 'ST6' WHEN x.template_code='SINGLE_0830_1800' THEN 'ST5' ELSE x.template_code END)=h.template_code AND x.effective_start_time=h.ps::time AND x.effective_end_time=h.pe::time AND x.custom_segments IS NULL AND x.customer_window_start IS NULL AND x.customer_window_end IS NULL AND x.day_override_type IS NULL)
 AND (NOT EXISTS(SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=h.e AND r.punch_date=h.d AND r.parse_status='VALID' AND (r.punch_date+r.punch_time) IS DISTINCT FROM h.source_in_date+h.first_in AND (r.punch_date+r.punch_time) IS DISTINCT FROM h.source_out_date+h.last_out)
 OR ta_uta_prod_private.approved_single_window_evaluation_r122d(h.e,h.d,h.ps,h.pe,h.first_in,h.last_out) OR ta_uta_prod_private.approved_single_window_evaluation_r125(h.e,h.d,h.ps,h.pe,h.first_in,h.last_out) OR ta_uta_prod_private.approved_night_in_evaluation_r127(h.e,h.d,h.ps,h.pe,h.first_in,h.last_out))
 AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=h.e AND l.inout_date=h.d AND (l.inout_date+l.inout_time) IS DISTINCT FROM h.source_in_date+h.first_in AND (l.inout_date+l.inout_time) IS DISTINCT FROM h.source_out_date+h.last_out)
 AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts x WHERE x.emp_code=h.e AND x.punch_date=h.d)
 AND (h.pe::date=h.d OR (
   NOT EXISTS(SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=h.e AND r.punch_date=h.d+1 AND r.parse_status='VALID' AND r.punch_date+r.punch_time BETWEEN h.ps-interval '3 hours' AND h.pe+interval '3 hours')
   AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=h.e AND l.inout_date=h.d+1 AND l.inout_date+l.inout_time BETWEEN h.ps-interval '3 hours' AND h.pe+interval '3 hours')
   AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts r WHERE r.emp_code=h.e AND r.punch_date=h.d+1)
   AND NOT EXISTS(SELECT 1 FROM public.attendance_workday n WHERE n.emp_code=h.e AND n.work_date IN(h.d-1,h.d+1) AND (n.actual_in_at BETWEEN h.ps-interval '3 hours' AND h.pe+interval '3 hours' OR n.actual_out_at BETWEEN h.ps-interval '3 hours' AND h.pe+interval '3 hours' OR n.source_in_date+n.first_in BETWEEN h.ps-interval '3 hours' AND h.pe+interval '3 hours' OR n.source_out_date+n.last_out BETWEEN h.ps-interval '3 hours' AND h.pe+interval '3 hours'))
 ))
 AND (h.first_in IS NULL OR EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=h.e AND l.inout_date=h.d AND l.inout_time=h.first_in AND l.normalized_mode='IN'))
 AND (h.last_out IS NULL OR EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=h.e AND l.inout_date=h.d AND l.inout_time=h.last_out AND l.normalized_mode='OUT'));
END $function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.preview_email_evaluation_r127(date,date,text[]) FROM PUBLIC,anon,authenticated,service_role;
DO $deploy$
DECLARE
 ev_old text:='6d602b0a9a878c55d052d86a3f4440ea';
 r95_old text:='0c2319b0c59b5992344f490baef44461';
 r125_old text:='5af13158c6f08674644464f1dcec523e';
 ev_new text; r95_new text; r125_new text;
 k record; body text; acl_before aclitem[];
BEGIN
IF current_user<>'postgres' OR NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RAISE EXCEPTION 'R127_DEPLOY_BUSY';END IF;
FOR k IN SELECT * FROM (VALUES
 ('ta_uta_prod_private.preview_email_evaluation_r91h(date,date,text[])',ev_old),
 ('ta_uta_prod_private.preview_email_evaluation_r127(date,date,text[])','3096435476581c44dc46de244c65c9f1'),
 ('ta_uta_prod_private.approved_night_in_evaluation_r127(text,date,timestamp,timestamp,time,time)','1529bbf78e61197169c8df9599392344'),
 ('ta_uta_prod_private.refresh_latest_email_evaluation_r95(date)',r95_old),
 ('ta_uta_prod_private.refresh_latest_email_batch_r125b(integer)','5526f94707ac5ca4aed34d324407b1f5'),
 ('ta_uta_prod_private.tick_supplemental_recovery_r125()',r125_old),
 ('ta_uta_prod_private.tick_supplemental_recovery_r126()','75844729f6fa2466d0385d9410b5519f'),
 ('public.ta_get_dashboard_latest_evaluation_r96(date,date,uuid,uuid,text,uuid)','04a793a9b73bb39753b441b537a31516')
 ) t(sig,h) LOOP
 IF md5(pg_get_functiondef(k.sig::regprocedure)) IS DISTINCT FROM k.h THEN RAISE EXCEPTION 'R127_BASELINE_CHANGED %',k.sig;END IF;
END LOOP;
SELECT proacl INTO acl_before FROM pg_proc WHERE oid='public.ta_get_dashboard_latest_evaluation_r96(date,date,uuid,uuid,text,uuid)'::regprocedure;
body:=replace(pg_get_functiondef('ta_uta_prod_private.preview_email_evaluation_r127(date,date,text[])'::regprocedure),'ta_uta_prod_private.preview_email_evaluation_r127(','ta_uta_prod_private.preview_email_evaluation_r91h(');
EXECUTE body;
ev_new:=md5(pg_get_functiondef('ta_uta_prod_private.preview_email_evaluation_r91h(date,date,text[])'::regprocedure));
EXECUTE replace(pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_evaluation_r95(date)'::regprocedure),ev_old,ev_new);
r95_new:=md5(pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_evaluation_r95(date)'::regprocedure));
EXECUTE replace(replace(pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_batch_r125b(integer)'::regprocedure),ev_old,ev_new),r95_old,r95_new);
EXECUTE replace(pg_get_functiondef('public.ta_get_dashboard_latest_evaluation_r96(date,date,uuid,uuid,text,uuid)'::regprocedure),ev_old,ev_new);
EXECUTE replace(pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r125()'::regprocedure),r95_old,r95_new);
r125_new:=md5(pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r125()'::regprocedure));
EXECUTE replace(pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r126()'::regprocedure),r125_old,r125_new);
IF (SELECT proacl FROM pg_proc WHERE oid='public.ta_get_dashboard_latest_evaluation_r96(date,date,uuid,uuid,text,uuid)'::regprocedure) IS DISTINCT FROM acl_before THEN RAISE EXCEPTION 'R127_DASHBOARD_ACL_CHANGED';END IF;
IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r75b_night_audit a CROSS JOIN LATERAL ta_uta_prod_private.preview_email_evaluation_r91h(a.work_date,a.work_date,ARRAY[a.emp_code]) e WHERE a.status='VERIFIED' AND a.detail->>'recovery_lane'='R127_NIGHT_IN_ONLY' AND e.emp_code=a.emp_code AND e.work_date=a.work_date AND e.evaluation='PRELIMINARY_MISSING_OUT') THEN RAISE EXCEPTION 'R127_EVALUATION_POSTCHECK';END IF;
END $deploy$;

CREATE OR REPLACE FUNCTION ta_uta_prod_private.run_night_in_r127(p_preview boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $function$
DECLARE k record;r jsonb;v jsonb;t timestamptz:=clock_timestamp();s text;
BEGIN
IF current_user<>'postgres' OR p_preview IS NULL THEN RAISE EXCEPTION 'R127_OWNER';END IF;
IF (t AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time '20:45' AND time '21:40' THEN RETURN jsonb_build_object('status','YIELD_IMPORT_WINDOW');END IF;
IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.discover_night_in_r127(integer)'::regprocedure)) IS DISTINCT FROM '14af3c312fdc99df2791ad3edaae1776'
OR md5(pg_get_functiondef('ta_uta_prod_private.recover_night_in_r127(text,date,boolean)'::regprocedure)) IS DISTINCT FROM '6224f20372132dfb29e7d58a76c60d16'
OR md5(pg_get_functiondef('ta_uta_prod_private.preview_email_evaluation_r91h(date,date,text[])'::regprocedure)) IS DISTINCT FROM '0f1acdd580acc5d9b482b370afcbb65d'
OR ta_uta_prod_private.assert_baseline_r1()<>14 THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
SELECT * INTO k FROM ta_uta_prod_private.discover_night_in_r127(1);
IF NOT FOUND THEN RETURN jsonb_build_object('status','SCAN_COMPLETE','attempted',0,'recovered',0);END IF;
BEGIN
r:=ta_uta_prod_private.recover_night_in_r127(k.emp_code,k.work_date,true);v:=r;
IF r->>'status'='PREVIEW_ROLLED_BACK' THEN
IF r->>'independent_postcheck' IS DISTINCT FROM 'true' OR r->'evidence'->>'side' IS DISTINCT FROM 'IN' OR (r->'evidence'->>'stamp')::timestamp IS DISTINCT FROM k.ci OR (r->'evidence'->>'excluded_stamp')::timestamp IS DISTINCT FROM k.co THEN RAISE EXCEPTION 'R127_PREVIEW_PARITY';END IF;
IF NOT p_preview THEN
v:=ta_uta_prod_private.recover_night_in_r127(k.emp_code,k.work_date,false);
IF v->>'status'='COMMITTED' AND (v->>'independent_postcheck' IS DISTINCT FROM 'true' OR v->'evidence' IS DISTINCT FROM r->'evidence' OR v->>'target_hash' IS DISTINCT FROM r->>'target_hash'
OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.preview_email_evaluation_r91h(k.work_date,k.work_date,ARRAY[k.emp_code]) e WHERE e.emp_code=k.emp_code AND e.work_date=k.work_date AND e.evaluation='PRELIMINARY_MISSING_OUT')) THEN RAISE EXCEPTION 'R127_COMMIT_EVAL_PARITY';END IF;
IF v->>'status'='COMMITTED' THEN UPDATE ta_uta_prod_private.r75b_night_audit a SET detail=a.detail||jsonb_build_object('latest_window_evaluation','PRELIMINARY_MISSING_OUT') WHERE a.emp_code=k.emp_code AND a.work_date=k.work_date AND a.status='VERIFIED' AND a.detail->>'recovery_lane'='R127_NIGHT_IN_ONLY';END IF;
END IF;END IF;
EXCEPTION WHEN OTHERS THEN v:=jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(SQLERRM,140),'sqlstate',SQLSTATE);END;
s:=coalesce(v->>'status','UNKNOWN');
IF s='COMMITTED' THEN RETURN jsonb_build_object('status','BATCH_COMMITTED','attempted',1,'recovered',1,'work_date',k.work_date);
ELSIF s='PREVIEW_ROLLED_BACK' THEN RETURN jsonb_build_object('status','PREVIEW_COMPLETE','attempted',1,'preview_passed',1,'recovered',0);
ELSIF s IN('BUSY','BUSY_NO_CHANGES','YIELD_WORKER','HOLD_SHARED_POSTCHECK','STOP_BASELINE','STOP_BASELINE_CHANGED','HOLD_IMPORT_WINDOW') THEN RETURN v||jsonb_build_object('attempted',1,'recovered',0);
ELSE
IF NOT p_preview THEN
INSERT INTO ta_uta_prod_private.r75b_night_audit(emp_code,work_date,status,detail) VALUES(k.emp_code,k.work_date,'HOLD',jsonb_build_object('status','HOLD_R127_REVIEW','recovery_lane','R127_AUTO_REVIEW','r127_attempt',jsonb_build_object('at',clock_timestamp(),'result',v)))
ON CONFLICT(emp_code,work_date) DO UPDATE SET detail=r75b_night_audit.detail||jsonb_build_object('r127_attempt',jsonb_build_object('at',clock_timestamp(),'result',v)) WHERE r75b_night_audit.status='HOLD';
END IF;
RETURN jsonb_build_object('status','SCAN_COMPLETE','attempted',1,'recovered',0,'held',1,'route',s);
END IF;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END
$function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.run_night_in_r127(boolean) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_supplemental_recovery_r127()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $function$
DECLARE t timestamptz:=clock_timestamp();m int:=extract(minute FROM t AT TIME ZONE 'Asia/Bangkok');r jsonb;g jsonb;
BEGIN
IF current_user<>'postgres' THEN RAISE EXCEPTION 'R127_OWNER';END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r126()'::regprocedure)) IS DISTINCT FROM 'ab362401a2efedf913395ed6b33ce63f'
OR md5(pg_get_functiondef('ta_uta_prod_private.run_night_in_r127(boolean)'::regprocedure)) IS DISTINCT FROM 'ef188b90dce242681a398315dad93425'
OR md5(pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_evaluation_r95(date)'::regprocedure)) IS DISTINCT FROM '3241fef541348d88eb584b0ef262d652' THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
IF m<>41 THEN RETURN ta_uta_prod_private.tick_supplemental_recovery_r126();END IF;
-- An idle night scan falls through to existing R126/R125/R124 routing.
r:=ta_uta_prod_private.run_night_in_r127(false);
IF r->>'status'='SCAN_COMPLETE' AND r->>'attempted'='0' AND clock_timestamp()-t<interval '5 seconds' THEN RETURN ta_uta_prod_private.tick_supplemental_recovery_r126()||jsonb_build_object('r127_idle',r);END IF;
IF r->>'status'='BATCH_COMMITTED' AND clock_timestamp()-t<interval '22 seconds' THEN
BEGIN g:=ta_uta_prod_private.refresh_latest_email_evaluation_r95((r->>'work_date')::date);
EXCEPTION WHEN OTHERS THEN g:=jsonb_build_object('status','SNAPSHOT_DEFERRED','sqlstate',SQLSTATE);END;
END IF;
RETURN r||jsonb_build_object('router','R127','snapshot',g);
END $function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_supplemental_recovery_r127() FROM PUBLIC,anon,authenticated,service_role;
DO $block$
DECLARE j record;
BEGIN
SELECT jobid,schedule,command,active,username INTO STRICT j FROM cron.job WHERE jobname='timeclock_r99_verified_raw_workday_10min';
IF j.schedule IS DISTINCT FROM '1,11,21,31,41,51 * * * *' OR j.command IS DISTINCT FROM 'SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(4); SELECT ta_uta_prod_private.tick_supplemental_recovery_r126();' OR j.active IS DISTINCT FROM true OR j.username IS DISTINCT FROM 'postgres' THEN RAISE EXCEPTION 'R127_CRON_BASELINE_CHANGED';END IF;
PERFORM cron.alter_job(j.jobid,command:='SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(4); SELECT ta_uta_prod_private.tick_supplemental_recovery_r127();');
END $block$;
