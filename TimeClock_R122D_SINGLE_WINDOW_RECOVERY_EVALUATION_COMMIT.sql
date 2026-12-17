-- TimeClock R122D installed on Production 2026-12-17.
-- Phase 1: 21/21 guarded workday single-window evaluations, 18 new endpoints,
-- 3 existing R84 endpoints retained, no new opposite endpoint invented.
-- Phase 2: additive preliminary evaluation only for verified R122D audits and live
-- exact two-row source evidence; excluded raw preserved. R91h original checks retained.
-- Original R95 and R96 guard hashes updated atomically, no scope/role changes.
-- Rollback comparison: 371 original visible evaluations, 392 after; exactly +21,
-- none removed. Live and R95 snapshot 9 MISSING_IN + 12 MISSING_OUT.
-- Canonical COVERAGE_UNKNOWN/zero pay and absence preserved; not final certification.
-- New evidence or extra raw causes evaluation to fail closed on the next live evaluation.
-- Owner-only helper functions. No new cron; apply tracked migrations once in this order.

CREATE FUNCTION ta_uta_prod_private.single_window_evidence_r122d(e text,d date,ps timestamp,pe timestamp)
RETURNS jsonb LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $fn$
 WITH x AS MATERIALIZED (
 SELECT r.id,r.batch_id,r.line_no,r.punch_date+r.punch_time ts,
 CASE WHEN r.punch_date+r.punch_time BETWEEN ps-interval '3 hours' AND ps+interval '3 hours' THEN 'IN'
 WHEN r.punch_date+r.punch_time BETWEEN pe-interval '3 hours' AND pe+interval '3 hours' THEN 'OUT' END side
 FROM public.ta_texttime_raw_punches_v616gm02 r JOIN ta_uta_prod_private.r93_verified_exports(d-1,d+2) v ON v.batch=r.batch_id
 WHERE public.normalize_emp_code(r.emp_code)=e AND r.punch_date=d AND r.parse_status='VALID' AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=r.punch_date+r.punch_time
 ), k AS (SELECT * FROM x WHERE side IS NOT NULL), o AS (SELECT * FROM x WHERE side IS NULL)
 SELECT jsonb_build_object('side',k.side,'raw_id',k.id,'batch_id',k.batch_id,'line_no',k.line_no,'stamp',k.ts,'excluded_raw_id',o.id,'excluded_batch_id',o.batch_id,'excluded_stamp',o.ts,'excluded_reason',CASE WHEN k.side='IN' THEN 'OUTSIDE_3H_END_WINDOW' ELSE 'OUTSIDE_3H_START_WINDOW' END)
 FROM k CROSS JOIN o WHERE current_user='postgres' AND d IN(date '2026-12-05',date '2026-12-08',date '2026-12-11',date '2026-12-12') AND ps=d+time '08:30' AND pe IN(d+time '17:30',d+time '18:00')
 AND (SELECT count(*) FROM x)=2 AND (SELECT count(*) FROM k)=1 AND (SELECT count(*) FROM o)=1 AND k.id<>o.id
 AND ((k.side='IN' AND o.ts>pe+interval '3 hours') OR (k.side='OUT' AND o.ts<ps-interval '3 hours'))
 AND (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date+r.punch_time BETWEEN ps-interval '6 hours' AND pe+interval '8 hours')=2
 AND (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date=d)=2
 AND (SELECT count(*) FROM ta_uta_private.raw_rows_v1 r WHERE r.normalized_punch->>'emp'=e AND r.rejection_reason IS NULL AND r.source_kind='TEXTTIME' AND (r.normalized_punch->>'stamp')::timestamp BETWEEN ps-interval '6 hours' AND pe+interval '8 hours')=2
 AND NOT EXISTS(SELECT 1 FROM ta_uta_private.raw_rows_v1 r WHERE r.normalized_punch->>'emp'=e AND r.rejection_reason IS NULL AND (r.normalized_punch->>'stamp')::timestamp BETWEEN ps-interval '6 hours' AND pe+interval '8 hours' AND (r.source_kind IS DISTINCT FROM 'TEXTTIME' OR (r.normalized_punch->>'stamp')::timestamp NOT IN(k.ts,o.ts)))
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date BETWEEN d-2 AND d+2 AND ((a.work_date<>d AND (a.source_in_date+a.first_in IN(k.ts,o.ts) OR a.source_out_date+a.last_out IN(k.ts,o.ts))) OR (a.work_date=d AND (a.source_in_date+a.first_in=o.ts OR a.source_out_date+a.last_out=o.ts))))
 AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date+l.inout_time=o.ts)
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.single_window_evidence_r122d(text,date,timestamp,timestamp) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.verify_single_window_r122d(e text,d date,j jsonb)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $fn$
 SELECT coalesce(current_user='postgres' AND j->>'recovery_lane'='R122D_SINGLE_WINDOW'
 AND ta_uta_prod_private.single_window_evidence_r122d(e,d,(j->>'planned_start')::timestamp,(j->>'planned_end')::timestamp)=j->'evidence'
 AND (SELECT count(*) FROM public.attendance_workday a JOIN public.ta_attendance_calculations c USING(emp_code,work_date) WHERE a.emp_code=e AND a.work_date=d AND a.is_night_shift IS FALSE AND a.locked_at IS NULL AND a.confirmed_at IS NULL AND ((j->'evidence'->>'side'='IN' AND a.source_in_date+a.first_in=(j->'evidence'->>'stamp')::timestamp AND a.last_out IS NULL AND a.source_out_date IS NULL AND a.actual_out_at IS NULL) OR (j->'evidence'->>'side'='OUT' AND a.source_out_date+a.last_out=(j->'evidence'->>'stamp')::timestamp AND a.first_in IS NULL AND a.source_in_date IS NULL AND a.actual_in_at IS NULL)) AND c.expected_day=1 AND c.day_type='WORKDAY' AND c.calculation_status='COVERAGE_UNKNOWN' AND c.planned_start_at=(j->>'planned_start')::timestamp AND c.planned_end_at=(j->>'planned_end')::timestamp AND c.paid_work_minutes=0 AND c.payable_minutes=0 AND c.regular_minutes=0 AND c.overtime_minutes=0 AND c.offday_work_minutes=0 AND c.absence_minutes=0 AND c.comp_off_earned IS FALSE AND c.certificate_id IS NULL AND c.time_correction_request_id IS NULL AND c.leave_request_id IS NULL)=1
 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d)=1
 AND EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d AND l.inout_date+l.inout_time=(j->'evidence'->>'stamp')::timestamp AND l.normalized_mode=j->'evidence'->>'side' AND l.raw_data->>'raw_punch_id'=j->'evidence'->>'raw_id' AND l.raw_data->>'batch_id'=j->'evidence'->>'batch_id' AND l.source_file='TEXTTIME_R64_SINGLE')
 AND md5((ta_uta_prod_private.business_snapshot_r46(e,d)-'logs')::text)=j->>'target_hash'
 AND md5(ta_uta_prod_private.business_snapshot_r46(e,d-1)::text)=j->>'previous_hash'
 AND md5(ta_uta_prod_private.business_snapshot_r46(e,d+1)::text)=j->>'next_hash'
 AND md5(ta_uta_prod_private.business_snapshot_r46(e,d+2)::text)=j->>'next2_hash'
 AND (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x WHERE x.emp_code=e)=j->>'credit_hash'
 AND (SELECT md5(coalesce(jsonb_agg(to_jsonb(p) ORDER BY p.work_date)::text,'[]')) FROM public.ta_daily_work_plans p WHERE p.emp_code=e AND p.work_date BETWEEN d-1 AND d+2)=j->>'plan_hash'
 AND (SELECT count(*) FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=e AND g.work_date BETWEEN d-1 AND d AND g.status='PROCESSED' AND g.processed_source_at>=g.last_source_at)=2,false)
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.verify_single_window_r122d(text,date,jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.recover_single_window_r122d(p_emp text, p_day date, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE e text:=public.normalize_emp_code(p_emp); d date:=p_day; ps timestamp; pe timestamp; zshift text; ev jsonb; side text; ts timestamp; raw_id bigint; n int; pre jsonb; nxt jsonb; nxt2 jsonb; ch text; plan_hash text; v jsonb; g jsonb; result jsonb; existing_log boolean;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR d IS NULL OR d NOT IN(date '2026-12-05',date '2026-12-08',date '2026-12-11',date '2026-12-12') THEN RETURN jsonb_build_object('status','HOLD_SCOPE'); END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY'); END IF;
 IF md5(pg_get_functiondef('public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])'::regprocedure)) IS DISTINCT FROM '632a1a818928284ef31c0ee36d8bb4a7' OR md5(pg_get_functiondef('public._ta_missing_punch_hold_r28b(text,date)'::regprocedure)) IS DISTINCT FROM '101beae960cca0340bbe00c03a2b4e18' OR md5(pg_get_functiondef('public._ta_pattern_gi_tick_v616gi()'::regprocedure)) IS DISTINCT FROM '25473708c26daac1f2c8b2a67c0a9f01' OR md5(pg_get_functiondef('ta_uta_prod_private.shared_postcheck_r70()'::regprocedure)) IS DISTINCT FROM 'e9cf61bb910c38bd8fbe2f4d371fdf93' OR md5(pg_get_functiondef('ta_uta_prod_private.business_snapshot_r46(text,date)'::regprocedure)) IS DISTINCT FROM 'bfa6280fb1cad12863dd6fe5a7e32610' OR md5(pg_get_functiondef('ta_uta_prod_private.postcheck_holiday_r79()'::regprocedure)) IS DISTINCT FROM '4eb14773d81c674c0dde3ec33a37fca2' OR md5(pg_get_functiondef('ta_uta_prod_private.r93_verified_exports(date,date)'::regprocedure)) IS DISTINCT FROM 'e54b4e49eb020a414164c0d99dcbb37a' OR md5(pg_get_functiondef('public._ta_resolve_work_context_v630(text,date)'::regprocedure)) IS DISTINCT FROM '9bbd6dce9526a45b8531835f8d77f133' OR md5(pg_get_functiondef('public._ta_resolve_effective_normal_shift_v61476(text,date)'::regprocedure)) IS DISTINCT FROM '11736f48874be26f99317aea947ed7ba' OR md5(pg_get_functiondef('public.ta_resolve_employee_work_pattern_v651(text,date)'::regprocedure)) IS DISTINCT FROM 'a7444d4e55e1384ef5040bd05229e96f' OR md5(pg_get_functiondef('ta_uta_prod_private.verify_holiday_night_r120(text,date,jsonb)'::regprocedure)) IS DISTINCT FROM 'cbd609e934e2d532edad35c004b138c9' OR md5(pg_get_functiondef('ta_uta_prod_private.postcheck_night_r75b()'::regprocedure)) IS DISTINCT FROM '4969d6e821a354ef15f32c615744faa9' OR md5(pg_get_functiondef('ta_uta_prod_private.postcheck_context_r46()'::regprocedure)) IS DISTINCT FROM '70b6a02dfb0aaa6c5ec5c6d6d3235c49' OR md5(pg_get_functiondef('ta_uta_prod_private.restore_verified_single_out_r66()'::regprocedure)) IS DISTINCT FROM '76f3acce6f5e5bb04949458edac85ba0' THEN RETURN jsonb_build_object('status','STOP_BASELINE'); END IF;
 IF (clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time '20:50' AND time '21:35' THEN RETURN jsonb_build_object('status','HOLD_IMPORT_WINDOW'); END IF;
 g:=ta_uta_prod_private.shared_postcheck_r70();
 IF g->>'status' IS DISTINCT FROM 'POSTCHECK_OK' THEN RETURN jsonb_build_object('status','HOLD_SHARED_POSTCHECK','gate',g); END IF;
 LOCK TABLE public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.r46_context_recovery_audit,ta_uta_prod_private.r66_verified_out_permits IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 LOCK TABLE public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,public.ta_time_csv_import_batches,ta_uta_prod_private.r90_csv_endpoint_receipts,public.ta_time_correction_requests,ta_uta_prod_private.r79_holiday_audit,ta_uta_prod_private.r64_workday_single_audit,ta_uta_prod_private.r66_single_out_audit IN SHARE MODE NOWAIT;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r46_context_recovery_audit a WHERE a.emp_code=e AND a.work_date=d AND a.status='HOLD' AND a.detail->>'status'='HOLD_REVIEW' AND (a.detail->'review'->>'HOLD_CONTEXT'='1' OR a.detail->'review'->>'WAITING_SOURCE_OR_MATCH_REVIEW'='1'))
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
 OR NOT EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(e,d) z WHERE NOT z.is_night_shift AND z.effective_shift_code IN ('S043','STD') AND z.shift_start_time=time '08:30' AND z.shift_end_time=CASE WHEN z.effective_shift_code='S043' THEN time '17:30' ELSE time '18:00' END AND z.pattern_code IN ('TECH_6D','TECH_5D') AND z.schedule_source IN ('EMPLOYEE_DEFAULT_SHIFT','WORK_PATTERN_DEFAULT_SHIFT'))
 OR NOT EXISTS(SELECT 1 FROM public.ta_resolve_employee_work_pattern_v651(e,d) z WHERE z.pattern_code IN ('TECH_6D','TECH_5D') AND z.break_minutes=60)
 OR EXISTS(SELECT 1 FROM generate_series(-1,1) x(j) WHERE NOT EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(e,d+x.j) z WHERE NOT z.is_night_shift AND z.effective_shift_code IN ('S043','STD','OS043','OSTD')))
 OR NOT EXISTS(SELECT 1 FROM public.attendance_workday a JOIN public.ta_attendance_calculations c USING(emp_code,work_date) WHERE a.emp_code=e AND a.work_date=d-1 AND a.first_in IS NOT NULL AND a.last_out IS NOT NULL AND a.source_in_date=d-1 AND a.source_out_date=d-1 AND a.is_night_shift IS FALSE AND c.expected_day=1 AND c.paid_work_minutes>0 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d-1)=2 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d-1 AND ((l.normalized_mode='IN' AND l.inout_time=a.first_in) OR (l.normalized_mode='OUT' AND l.inout_time=a.last_out)))=2)
 OR public._ta_expected_workday_v61448(e,d) IS DISTINCT FROM 1
 OR EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date=d)
 OR (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(d-1,d+2))<>4
 THEN RETURN jsonb_build_object('status','HOLD_GUARD'); END IF;

 SELECT z.effective_shift_code,d+z.shift_start_time,d+z.shift_end_time INTO zshift,ps,pe FROM public._ta_resolve_effective_normal_shift_v61476(e,d) z;
 ev:=ta_uta_prod_private.single_window_evidence_r122d(e,d,ps,pe);
 IF ev IS NULL THEN RETURN jsonb_build_object('status','HOLD_SOURCE'); END IF;
 side:=ev->>'side'; ts:=(ev->>'stamp')::timestamp; raw_id:=(ev->>'raw_id')::bigint;
 IF side='OUT' AND (NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='public.attendance_workday'::regclass AND tgname='trg_ab_aw_verified_single_out_r66' AND tgenabled='O' AND tgfoid='ta_uta_prod_private.restore_verified_single_out_r66()'::regprocedure)
 OR EXISTS(SELECT 1 FROM public.shift_calendar WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_daily_work_plans WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 AND status<>'CANCELLED')
 OR EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r66_verified_out_permits WHERE emp_code=e AND work_date=d)) THEN RETURN jsonb_build_object('status','HOLD_OUT_HOOK'); END IF;
 SELECT count(*) INTO n FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d;
 existing_log:=n=1;
 IF n>1 OR (existing_log AND NOT EXISTS(SELECT 1 FROM public.time_logs l JOIN ta_uta_prod_private.r64_workday_single_audit a ON a.emp_code=l.emp_code AND a.work_date=l.inout_date WHERE l.emp_code=e AND l.inout_date=d AND l.normalized_mode=side AND side='IN' AND l.inout_date+l.inout_time=ts AND l.source_file='TEXTTIME_R64_SINGLE' AND l.raw_data->>'raw_punch_id'=ev->>'raw_id' AND l.raw_data->>'batch_id'=ev->>'batch_id' AND a.status='VERIFIED' AND a.detail->>'recovery_lane'='R84_WORKDAY_IN_OUTSIDE_WINDOW')) THEN RETURN jsonb_build_object('status','HOLD_EXISTING_LOG'); END IF;
 IF NOT existing_log AND (EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date=d AND (a.first_in IS NOT NULL OR a.last_out IS NOT NULL OR a.actual_in_at IS NOT NULL OR a.actual_out_at IS NOT NULL OR a.source_in_date IS NOT NULL OR a.source_out_date IS NOT NULL)) OR EXISTS(SELECT 1 FROM public.ta_attendance_calculations c WHERE c.emp_code=e AND c.work_date=d AND (c.calculation_status IS DISTINCT FROM 'COVERAGE_UNKNOWN' OR c.expected_day IS DISTINCT FROM 1 OR c.paid_work_minutes<>0 OR c.absence_minutes<>0 OR c.comp_off_earned IS TRUE))) THEN RETURN jsonb_build_object('status','HOLD_TARGET_CONTEXT'); END IF;
 IF EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date+l.inout_time BETWEEN ps-interval '6 hours' AND pe+interval '8 hours' AND NOT(existing_log AND l.inout_date+l.inout_time=ts AND l.normalized_mode=side)) THEN RETURN jsonb_build_object('status','HOLD_WINDOW_LOG'); END IF;
 pre:=ta_uta_prod_private.business_snapshot_r46(e,d-1); nxt:=ta_uta_prod_private.business_snapshot_r46(e,d+1); nxt2:=ta_uta_prod_private.business_snapshot_r46(e,d+2);
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO ch FROM public.ta_comp_off_credits x;
 SELECT md5(coalesce(jsonb_agg(to_jsonb(p) ORDER BY p.work_date)::text,'[]')) INTO plan_hash FROM public.ta_daily_work_plans p WHERE p.emp_code=e AND p.work_date BETWEEN d-1 AND d+2;
 BEGIN
 IF NOT existing_log THEN
 IF side='OUT' THEN INSERT INTO ta_uta_prod_private.r66_verified_out_permits(emp_code,work_date,raw_punch_id,batch_id,punch_time) VALUES(e,d,ev->>'raw_id',ev->>'batch_id',ts::time); END IF;
 INSERT INTO public.time_logs(emp_code,inout_date,inout_time,inout_mode,verify_mode,reader_name,remarks,source_sheet,source_file,source_row_no,raw_data,source_hash)
 VALUES(e,d,ts::time,side,'TEXTTIME_R64','TEXTTIME_EMAIL','R122D isolated window endpoint; outside raw retained','TEXTTIME','TEXTTIME_R64_SINGLE',(ev->>'line_no')::int,jsonb_build_object('batch_id',ev->>'batch_id','raw_punch_id',raw_id,'work_date',d,'source_coverage_verified',false,'recovery_version',case when side='OUT' then 'R64_SINGLE_WORKDAY' else 'R122D_SINGLE_WINDOW' end,'recovery_lane','R122D_SINGLE_WINDOW','excluded_raw_punch_id',ev->>'excluded_raw_id','excluded_raw_batch_id',ev->>'excluded_batch_id','excluded_raw_time',(ev->>'excluded_stamp')::timestamp::time,'excluded_reason',ev->>'excluded_reason'),'TEXTTIME_R64:'||md5(e||'|'||d||'|'||side||'|'||raw_id));
 v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,array[e]);
 IF v->>'recalculated' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'R122D_REBUILD'; END IF;
 END IF;
 result:=jsonb_build_object('recovery_lane','R122D_SINGLE_WINDOW','evidence',ev,'planned_start',ps,'planned_end',pe,'existing_endpoint',existing_log,'target_hash',md5((ta_uta_prod_private.business_snapshot_r46(e,d)-'logs')::text),'previous_hash',md5(pre::text),'next_hash',md5(nxt::text),'next2_hash',md5(nxt2::text),'credit_hash',(SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x WHERE x.emp_code=e),'plan_hash',plan_hash,'source_coverage_verified',false,'finalization_authorized',false,'latest_window_evaluation',CASE WHEN side='IN' THEN 'PRELIMINARY_MISSING_OUT' ELSE 'PRELIMINARY_MISSING_IN' END);
 IF NOT existing_log THEN
 g:=public._ta_pattern_gi_tick_v616gi();
 IF g->>'status' IS DISTINCT FROM 'PROCESSED_BATCH' OR (g->>'processed_in_tick')::int IS DISTINCT FROM 2 OR (g->'schedule_dispatch'->>'dispatched')::int IS DISTINCT FROM 0 OR (g->'schedule_dispatch'->>'pattern_dispatched')::int IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'R122D_WORKER_SCOPE %/%',g->>'status',g->>'processed_in_tick'; END IF;
 END IF;
 IF NOT ta_uta_prod_private.verify_single_window_r122d(e,d,result) OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x) IS DISTINCT FROM ch THEN RAISE EXCEPTION 'R122D_POSTCHECK'; END IF;
 result:=result||jsonb_build_object('independent_postcheck',true,'worker_keys',CASE WHEN existing_log THEN 0 ELSE 2 END,'punches',CASE WHEN existing_log OR p_preview THEN 0 ELSE 1 END,'status',CASE WHEN p_preview THEN 'PREVIEW_ROLLED_BACK' ELSE 'COMMITTED' END);
 IF p_preview THEN RAISE EXCEPTION USING ERRCODE='ZX12D',MESSAGE='ROLLBACK'; END IF;
 UPDATE ta_uta_prod_private.r46_context_recovery_audit SET status='VERIFIED',detail=result,attempted_at=clock_timestamp(),verified_at=clock_timestamp() WHERE emp_code=e AND work_date=d AND status='HOLD' AND detail->>'status'='HOLD_REVIEW';
 IF NOT FOUND THEN RAISE EXCEPTION 'R122D_AUDIT_CONFLICT'; END IF;
 RETURN result;
 EXCEPTION WHEN SQLSTATE 'ZX12D' THEN RETURN result; WHEN OTHERS THEN RETURN jsonb_build_object('status','HOLD_ROLLED_BACK','sqlstate',SQLSTATE,'reason',left(SQLERRM,160)); END;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY'); END
$function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.recover_single_window_r122d(text,date,boolean) FROM PUBLIC,anon,authenticated,service_role;

-- Phase 2: guarded latest-evaluation extension
DO $guard$ BEGIN IF md5(pg_get_functiondef('ta_uta_prod_private.preview_email_evaluation_r91h(date,date,text[])'::regprocedure)) IS DISTINCT FROM '4f5ad6f4a7ebbdd997eb38a5052124d5' OR md5(pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_evaluation_r95(date)'::regprocedure)) IS DISTINCT FROM '01cd1b9e349fa1638b5910b2e8133bb7' OR md5(pg_get_functiondef('public.ta_get_dashboard_latest_evaluation_r96(date,date,uuid,uuid,text,uuid)'::regprocedure)) IS DISTINCT FROM '57a6459d83cd7d6d03fb41a40756393f' THEN RAISE EXCEPTION 'R122D_EVALUATION_BASELINE_CHANGED'; END IF; END $guard$;
CREATE FUNCTION ta_uta_prod_private.approved_single_window_evaluation_r122d(e text,d date,ps timestamp,pe timestamp,fi time,lo time)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $fn$
 SELECT coalesce((SELECT CASE
 WHEN a.detail->'evidence'->>'side'='IN' AND fi IS NOT NULL AND lo IS NULL AND d+fi=(a.detail->'evidence'->>'stamp')::timestamp
 OR a.detail->'evidence'->>'side'='OUT' AND lo IS NOT NULL AND fi IS NULL AND d+lo=(a.detail->'evidence'->>'stamp')::timestamp
 THEN ta_uta_prod_private.single_window_evidence_r122d(e,d,ps,pe)=a.detail->'evidence'
 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d)=1
 AND EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d AND l.inout_date+l.inout_time=(a.detail->'evidence'->>'stamp')::timestamp AND l.normalized_mode=a.detail->'evidence'->>'side' AND l.raw_data->>'raw_punch_id'=a.detail->'evidence'->>'raw_id' AND l.raw_data->>'batch_id'=a.detail->'evidence'->>'batch_id' AND l.source_file='TEXTTIME_R64_SINGLE')
 ELSE false END
 FROM ta_uta_prod_private.r46_context_recovery_audit a WHERE current_user='postgres' AND a.emp_code=e AND a.work_date=d AND a.status='VERIFIED' AND a.detail->>'recovery_lane'='R122D_SINGLE_WINDOW' AND a.detail->>'independent_postcheck'='true'),false)
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.approved_single_window_evaluation_r122d(text,date,timestamp,timestamp,time,time) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.preview_email_evaluation_r91h(p_from date, p_through date, p_emp_codes text[] DEFAULT NULL::text[])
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
 OR (a.is_night_shift AND a.first_in IS NULL AND a.last_out IS NULL AND a.actual_in_at IS NULL AND a.actual_out_at IS NULL AND a.source_in_date IS NULL AND a.source_out_date IS NULL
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
 OR ta_uta_prod_private.approved_single_window_evaluation_r122d(h.e,h.d,h.ps,h.pe,h.first_in,h.last_out))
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
END $function$;
DO $hash$ DECLARE h text; f text; f1 text; f2 text; BEGIN
 h:=md5(pg_get_functiondef('ta_uta_prod_private.preview_email_evaluation_r91h(date,date,text[])'::regprocedure));
 f1:=pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_evaluation_r95(date)'::regprocedure); f2:=pg_get_functiondef('public.ta_get_dashboard_latest_evaluation_r96(date,date,uuid,uuid,text,uuid)'::regprocedure);
 IF (length(f1)-length(replace(f1,'4f5ad6f4a7ebbdd997eb38a5052124d5','')))<>32 OR (length(f2)-length(replace(f2,'4f5ad6f4a7ebbdd997eb38a5052124d5','')))<>32 THEN RAISE EXCEPTION 'R122D_EVALUATION_HASH_REFERENCE'; END IF;
 EXECUTE replace(f1,'4f5ad6f4a7ebbdd997eb38a5052124d5',h); EXECUTE replace(f2,'4f5ad6f4a7ebbdd997eb38a5052124d5',h);
 END $hash$;