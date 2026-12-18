-- TimeClock R125 installed Production 2026-12-18.
-- R122D lane generalized to rolling open-period scope. Exactly two verified source rows,
-- one valid side and other outside window, OR two same-side unknown-direction rows <=60s.
-- Matcher's existing earliest IN/latest OUT choice; retain extra raw, never invent opposite.
-- Preliminary evaluation only, zero canonical paid/absence, no final certification, owner-only.
-- Rollback trial: 1537 -> 1537 on install; after four trial recoveries 1541; zero removed.
-- Existing R124 router retains 01/11/21/41 slots; R125 gets 31/51, idle fallback.
-- Do not reapply to already-installed Production. Orchestration rollback only: restore
-- former R124 cron command and retain data; evaluation/hash rollback requires a guarded migration.

CREATE FUNCTION ta_uta_prod_private.single_window_evidence_r125(e text, d date, ps timestamp without time zone, pe timestamp without time zone)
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
 FROM k CROSS JOIN o WHERE current_user='postgres' AND d BETWEEN greatest(date '2026-12-02',(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-62) AND (statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-2 AND ps=d+time '08:30' AND pe IN(d+time '17:30',d+time '18:00')
 AND (SELECT count(*) FROM x)=2 AND (SELECT count(*) FROM k)=1 AND (SELECT count(*) FROM o)=1 AND k.id<>o.id
 AND ((o.side IS NULL AND ((k.side='IN' AND o.ts>pe+interval '3 hours') OR (k.side='OUT' AND o.ts<ps-interval '3 hours'))) OR (k.side=o.side AND k.ts<>o.ts AND abs(extract(epoch FROM (k.ts-o.ts)))<=60 AND ((k.side='IN' AND k.ts<o.ts) OR (k.side='OUT' AND k.ts>o.ts))))
 AND (SELECT count(*) FROM ta_uta_private.raw_rows_v1 r WHERE r.source_kind='TEXTTIME' AND r.normalized_punch->>'emp'=e AND r.rejection_reason IS NULL AND r.normalized_punch->>'direction'='UNKNOWN' AND ((r.batch_id=k.batch_id AND (r.normalized_punch->>'stamp')::timestamp=k.ts) OR (r.batch_id=o.batch_id AND (r.normalized_punch->>'stamp')::timestamp=o.ts)))=2
 AND (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date+r.punch_time BETWEEN ps-interval '6 hours' AND pe+interval '8 hours')=2
 AND (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date=d)=2
 AND (SELECT count(*) FROM ta_uta_private.raw_rows_v1 r WHERE r.normalized_punch->>'emp'=e AND r.rejection_reason IS NULL AND r.source_kind='TEXTTIME' AND (r.normalized_punch->>'stamp')::timestamp BETWEEN ps-interval '6 hours' AND pe+interval '8 hours')=2
 AND NOT EXISTS(SELECT 1 FROM ta_uta_private.raw_rows_v1 r WHERE r.normalized_punch->>'emp'=e AND r.rejection_reason IS NULL AND (r.normalized_punch->>'stamp')::timestamp BETWEEN ps-interval '6 hours' AND pe+interval '8 hours' AND (r.source_kind IS DISTINCT FROM 'TEXTTIME' OR (r.normalized_punch->>'stamp')::timestamp NOT IN(k.ts,o.ts)))
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date BETWEEN d-2 AND d+2 AND ((a.work_date<>d AND (a.source_in_date+a.first_in IN(k.ts,o.ts) OR a.source_out_date+a.last_out IN(k.ts,o.ts))) OR (a.work_date=d AND (a.source_in_date+a.first_in=o.ts OR a.source_out_date+a.last_out=o.ts))))
 AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date+l.inout_time=o.ts)
$function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.single_window_evidence_r125(text,date,timestamp,timestamp) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.verify_single_window_r125(e text, d date, j jsonb)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
 SELECT coalesce(current_user='postgres' AND j->>'recovery_lane'='R125_SINGLE_WINDOW'
 AND ta_uta_prod_private.single_window_evidence_r125(e,d,(j->>'planned_start')::timestamp,(j->>'planned_end')::timestamp)=j->'evidence'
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
$function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.verify_single_window_r125(text,date,jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.approved_single_window_evaluation_r125(e text, d date, ps timestamp without time zone, pe timestamp without time zone, fi time without time zone, lo time without time zone)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
 SELECT coalesce((SELECT CASE
 WHEN a.detail->'evidence'->>'side'='IN' AND fi IS NOT NULL AND lo IS NULL AND d+fi=(a.detail->'evidence'->>'stamp')::timestamp
 OR a.detail->'evidence'->>'side'='OUT' AND lo IS NOT NULL AND fi IS NULL AND d+lo=(a.detail->'evidence'->>'stamp')::timestamp
 THEN ta_uta_prod_private.single_window_evidence_r125(e,d,ps,pe)=a.detail->'evidence'
 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d)=1
 AND EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d AND l.inout_date+l.inout_time=(a.detail->'evidence'->>'stamp')::timestamp AND l.normalized_mode=a.detail->'evidence'->>'side' AND l.raw_data->>'raw_punch_id'=a.detail->'evidence'->>'raw_id' AND l.raw_data->>'batch_id'=a.detail->'evidence'->>'batch_id' AND l.source_file='TEXTTIME_R64_SINGLE')
 ELSE false END
 FROM ta_uta_prod_private.r46_context_recovery_audit a WHERE current_user='postgres' AND a.emp_code=e AND a.work_date=d AND a.status='VERIFIED' AND a.detail->>'recovery_lane'='R125_SINGLE_WINDOW' AND a.detail->>'independent_postcheck'='true'),false)
$function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.approved_single_window_evaluation_r125(text,date,timestamp,timestamp,time,time) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.recover_single_window_r125(p_emp text, p_day date, p_preview boolean DEFAULT true)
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
 IF md5(pg_get_functiondef('ta_uta_prod_private.recover_single_window_r122d(text,date,boolean)'::regprocedure)) IS DISTINCT FROM 'bfc7c9b077b862afe0d2c264a850e824' OR md5(pg_get_functiondef('public._ta_uta_v1_match(jsonb,jsonb,timestamp)'::regprocedure)) IS DISTINCT FROM 'b140d01e31708ea62497cd7eaaa34c9f' OR md5(pg_get_functiondef('public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])'::regprocedure)) IS DISTINCT FROM '632a1a818928284ef31c0ee36d8bb4a7' OR md5(pg_get_functiondef('public._ta_missing_punch_hold_r28b(text,date)'::regprocedure)) IS DISTINCT FROM '101beae960cca0340bbe00c03a2b4e18' OR md5(pg_get_functiondef('public._ta_pattern_gi_tick_v616gi()'::regprocedure)) IS DISTINCT FROM '25473708c26daac1f2c8b2a67c0a9f01' OR md5(pg_get_functiondef('ta_uta_prod_private.shared_postcheck_r70()'::regprocedure)) IS DISTINCT FROM 'e9cf61bb910c38bd8fbe2f4d371fdf93' OR md5(pg_get_functiondef('ta_uta_prod_private.business_snapshot_r46(text,date)'::regprocedure)) IS DISTINCT FROM 'bfa6280fb1cad12863dd6fe5a7e32610' OR md5(pg_get_functiondef('ta_uta_prod_private.postcheck_holiday_r79()'::regprocedure)) IS DISTINCT FROM '4eb14773d81c674c0dde3ec33a37fca2' OR md5(pg_get_functiondef('ta_uta_prod_private.r93_verified_exports(date,date)'::regprocedure)) IS DISTINCT FROM 'e54b4e49eb020a414164c0d99dcbb37a' OR md5(pg_get_functiondef('public._ta_resolve_work_context_v630(text,date)'::regprocedure)) IS DISTINCT FROM '9bbd6dce9526a45b8531835f8d77f133' OR md5(pg_get_functiondef('public._ta_resolve_effective_normal_shift_v61476(text,date)'::regprocedure)) IS DISTINCT FROM '11736f48874be26f99317aea947ed7ba' OR md5(pg_get_functiondef('public.ta_resolve_employee_work_pattern_v651(text,date)'::regprocedure)) IS DISTINCT FROM 'a7444d4e55e1384ef5040bd05229e96f' OR md5(pg_get_functiondef('ta_uta_prod_private.verify_holiday_night_r120(text,date,jsonb)'::regprocedure)) IS DISTINCT FROM 'cbd609e934e2d532edad35c004b138c9' OR md5(pg_get_functiondef('ta_uta_prod_private.postcheck_night_r75b()'::regprocedure)) IS DISTINCT FROM '4969d6e821a354ef15f32c615744faa9' OR md5(pg_get_functiondef('ta_uta_prod_private.postcheck_context_r46()'::regprocedure)) IS DISTINCT FROM '70b6a02dfb0aaa6c5ec5c6d6d3235c49' OR md5(pg_get_functiondef('ta_uta_prod_private.restore_verified_single_out_r66()'::regprocedure)) IS DISTINCT FROM '76f3acce6f5e5bb04949458edac85ba0' THEN RETURN jsonb_build_object('status','STOP_BASELINE'); END IF;
 IF (clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time '20:50' AND time '21:35' THEN RETURN jsonb_build_object('status','HOLD_IMPORT_WINDOW'); END IF;
 g:=ta_uta_prod_private.shared_postcheck_r70();
 IF g->>'status' IS DISTINCT FROM 'POSTCHECK_OK' THEN RETURN jsonb_build_object('status','HOLD_SHARED_POSTCHECK','gate',g); END IF;
 LOCK TABLE public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.r46_context_recovery_audit,ta_uta_prod_private.r66_verified_out_permits IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 LOCK TABLE public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,public.ta_time_csv_import_batches,ta_uta_prod_private.r90_csv_endpoint_receipts,public.ta_time_correction_requests,ta_uta_prod_private.r79_holiday_audit,ta_uta_prod_private.r64_workday_single_audit,ta_uta_prod_private.r66_single_out_audit,ta_uta_prod_private.reprocessing_worklist_r1 IN SHARE MODE NOWAIT;
 IF nullif(e,'') IS NULL OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r46_context_recovery_audit a WHERE a.emp_code=e AND a.work_date=d AND a.status<>'HOLD')
 OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.reprocessing_worklist_r1 a WHERE a.emp_code=e AND a.work_date=d AND a.event_evidence->'texttime_reconcile_r30c'->>'discovery_version'='R45_RAW_FIRST' AND a.event_evidence->'texttime_reconcile_r30c'->>'expected_day'='1' AND a.event_evidence->'texttime_reconcile_r30c'->>'observed_punch_count'='2' AND a.event_evidence->'texttime_reconcile_r30c'->>'effective_shift' IN('S043','STD'))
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
 OR NOT EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(e,d) z WHERE NOT z.is_night_shift AND z.effective_shift_code IN ('S043','STD') AND z.shift_start_time=time '08:30' AND z.shift_end_time=CASE WHEN z.effective_shift_code='S043' THEN time '17:30' ELSE time '18:00' END AND z.pattern_code IN ('TECH_6D','TECH_5D') AND z.schedule_source IN ('EMPLOYEE_DEFAULT_SHIFT','WORK_PATTERN_DEFAULT_SHIFT'))
 OR NOT EXISTS(SELECT 1 FROM public.ta_resolve_employee_work_pattern_v651(e,d) z WHERE z.pattern_code IN ('TECH_6D','TECH_5D') AND z.break_minutes=60)
 OR EXISTS(SELECT 1 FROM generate_series(-1,1) x(j) WHERE NOT EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(e,d+x.j) z WHERE NOT z.is_night_shift AND z.effective_shift_code IN ('S043','STD','OS043','OSTD')))
 OR NOT EXISTS(SELECT 1 FROM public.attendance_workday a JOIN public.ta_attendance_calculations c USING(emp_code,work_date) WHERE a.emp_code=e AND a.work_date=d-1 AND a.first_in IS NOT NULL AND a.last_out IS NOT NULL AND a.source_in_date=d-1 AND a.source_out_date=d-1 AND a.is_night_shift IS FALSE AND c.expected_day=1 AND c.paid_work_minutes>0 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d-1)=2 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d-1 AND ((l.normalized_mode='IN' AND l.inout_time=a.first_in) OR (l.normalized_mode='OUT' AND l.inout_time=a.last_out)))=2)
 OR public._ta_expected_workday_v61448(e,d) IS DISTINCT FROM 1
 OR EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date=d)
 OR (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(d-1,d+2))<>4
 THEN RETURN jsonb_build_object('status','HOLD_GUARD'); END IF;

 SELECT z.effective_shift_code,d+z.shift_start_time,d+z.shift_end_time INTO zshift,ps,pe FROM public._ta_resolve_effective_normal_shift_v61476(e,d) z;
 ev:=ta_uta_prod_private.single_window_evidence_r125(e,d,ps,pe);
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
 VALUES(e,d,ts::time,side,'TEXTTIME_R64','TEXTTIME_EMAIL','R125 isolated window endpoint; extra raw retained','TEXTTIME','TEXTTIME_R64_SINGLE',(ev->>'line_no')::int,jsonb_build_object('batch_id',ev->>'batch_id','raw_punch_id',raw_id,'work_date',d,'source_coverage_verified',false,'recovery_version',case when side='OUT' then 'R64_SINGLE_WORKDAY' else 'R125_SINGLE_WINDOW' end,'recovery_lane','R125_SINGLE_WINDOW','excluded_raw_punch_id',ev->>'excluded_raw_id','excluded_raw_batch_id',ev->>'excluded_batch_id','excluded_raw_time',(ev->>'excluded_stamp')::timestamp::time,'excluded_reason',ev->>'excluded_reason'),'TEXTTIME_R64:'||md5(e||'|'||d||'|'||side||'|'||raw_id));
 v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,array[e]);
 IF v->>'recalculated' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'R122D_REBUILD'; END IF;
 END IF;
 result:=jsonb_build_object('recovery_lane','R125_SINGLE_WINDOW','evidence',ev,'planned_start',ps,'planned_end',pe,'existing_endpoint',existing_log,'target_hash',md5((ta_uta_prod_private.business_snapshot_r46(e,d)-'logs')::text),'previous_hash',md5(pre::text),'next_hash',md5(nxt::text),'next2_hash',md5(nxt2::text),'credit_hash',(SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x WHERE x.emp_code=e),'plan_hash',plan_hash,'source_coverage_verified',false,'finalization_authorized',false,'latest_window_evaluation',CASE WHEN side='IN' THEN 'PRELIMINARY_MISSING_OUT' ELSE 'PRELIMINARY_MISSING_IN' END);
 IF NOT existing_log THEN
 g:=public._ta_pattern_gi_tick_v616gi();
 IF g->>'status' IS DISTINCT FROM 'PROCESSED_BATCH' OR (g->>'processed_in_tick')::int IS DISTINCT FROM 2 OR (g->'schedule_dispatch'->>'dispatched')::int IS DISTINCT FROM 0 OR (g->'schedule_dispatch'->>'pattern_dispatched')::int IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'R122D_WORKER_SCOPE %/%',g->>'status',g->>'processed_in_tick'; END IF;
 END IF;
 IF NOT ta_uta_prod_private.verify_single_window_r125(e,d,result) OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x) IS DISTINCT FROM ch THEN RAISE EXCEPTION 'R122D_POSTCHECK'; END IF;
 result:=result||jsonb_build_object('independent_postcheck',true,'worker_keys',CASE WHEN existing_log THEN 0 ELSE 2 END,'punches',CASE WHEN existing_log OR p_preview THEN 0 ELSE 1 END,'status',CASE WHEN p_preview THEN 'PREVIEW_ROLLED_BACK' ELSE 'COMMITTED' END);
 IF p_preview THEN RAISE EXCEPTION USING ERRCODE='ZX12D',MESSAGE='ROLLBACK'; END IF;
 INSERT INTO ta_uta_prod_private.r46_context_recovery_audit(emp_code,work_date,status,detail,verified_at) VALUES(e,d,'VERIFIED',result,clock_timestamp()) ON CONFLICT(emp_code,work_date) DO UPDATE SET status=excluded.status,detail=excluded.detail,attempted_at=clock_timestamp(),verified_at=clock_timestamp() WHERE r46_context_recovery_audit.status='HOLD';
 IF NOT FOUND THEN RAISE EXCEPTION 'R122D_AUDIT_CONFLICT'; END IF;
 RETURN result;
 EXCEPTION WHEN SQLSTATE 'ZX12D' THEN RETURN result; WHEN OTHERS THEN RETURN jsonb_build_object('status','HOLD_ROLLED_BACK','sqlstate',SQLSTATE,'reason',left(SQLERRM,160)); END;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY'); END
$function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.recover_single_window_r125(text,date,boolean) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.discover_single_window_r125(p_limit integer DEFAULT 2,p_shape text DEFAULT 'ALL')
RETURNS TABLE(emp_code text,work_date date,side text,shape text,ci timestamp,co timestamp)
LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $fn$
WITH p AS MATERIALIZED (SELECT (statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date today),
 verified AS MATERIALIZED (SELECT v.* FROM p CROSS JOIN LATERAL ta_uta_prod_private.r93_verified_exports(greatest(date '2026-12-02',p.today-62)-1,p.today-1) v),
 days AS MATERIALIZED (SELECT g.d::date d FROM p CROSS JOIN LATERAL generate_series(greatest(date '2026-12-02',p.today-62),p.today-2,interval '1 day') g(d)
 JOIN public.ta_system_periods sp ON sp.period_month=date_trunc('month',g.d)::date AND sp.schedule_open AND sp.certification_open AND sp.schedule_edit_deadline>=p.today AND sp.attendance_certify_deadline>=p.today
 WHERE (SELECT count(*) FROM verified v WHERE v.export_day BETWEEN g.d::date-1 AND g.d::date+2)=4),
 w AS MATERIALIZED (SELECT w.emp_code,w.work_date,w.last_changed_capture_at,(w.event_evidence->'texttime_reconcile_r30c'->>'observed_first')::timestamp ci,(w.event_evidence->'texttime_reconcile_r30c'->>'observed_last')::timestamp co,w.work_date+time '08:30' ps,w.work_date+CASE WHEN w.event_evidence->'texttime_reconcile_r30c'->>'effective_shift'='STD' THEN time '18:00' ELSE time '17:30' END pe
 FROM ta_uta_prod_private.reprocessing_worklist_r1 w JOIN days dy ON dy.d=w.work_date
 WHERE w.event_evidence->'texttime_reconcile_r30c'->>'discovery_version'='R45_RAW_FIRST' AND w.event_evidence->'texttime_reconcile_r30c'->>'effective_shift' IN('S043','STD') AND w.event_evidence->'texttime_reconcile_r30c'->>'expected_day'='1' AND w.event_evidence->'texttime_reconcile_r30c'->>'observed_punch_count'='2'),
 h AS MATERIALIZED (SELECT w.*,CASE WHEN ci BETWEEN ps-interval '3 hours' AND ps+interval '3 hours' AND (co>pe+interval '3 hours' OR (co BETWEEN ps-interval '3 hours' AND ps+interval '3 hours' AND co-ci<=interval '60 seconds')) THEN 'IN' WHEN co BETWEEN pe-interval '3 hours' AND pe+interval '3 hours' AND (ci<ps-interval '3 hours' OR (ci BETWEEN pe-interval '3 hours' AND pe+interval '3 hours' AND co-ci<=interval '60 seconds')) THEN 'OUT' END side,
 case when ci BETWEEN ps-interval '3 hours' AND ps+interval '3 hours' AND co BETWEEN ps-interval '3 hours' AND ps+interval '3 hours' OR ci BETWEEN pe-interval '3 hours' AND pe+interval '3 hours' AND co BETWEEN pe-interval '3 hours' AND pe+interval '3 hours' THEN 'SAME_SIDE' ELSE 'OUTSIDE' END shape FROM w WHERE ci<co AND ci::date=work_date AND co::date=work_date)
 SELECT h.emp_code,h.work_date,h.side,h.shape,h.ci,h.co FROM h
 WHERE h.side IS NOT NULL
 AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r46_context_recovery_audit a WHERE a.emp_code=h.emp_code AND a.work_date=h.work_date AND (a.status<>'HOLD' OR (coalesce((a.detail->'r125_attempt'->>'at')::timestamptz,'-infinity')>statement_timestamp()-interval '6 hours' AND h.last_changed_capture_at<=coalesce((a.detail->'r125_attempt'->>'at')::timestamptz,'-infinity'))))
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=h.emp_code AND a.work_date=h.work_date AND (a.locked_at IS NOT NULL OR a.confirmed_at IS NOT NULL OR (a.first_in IS NOT NULL AND a.last_out IS NOT NULL)))
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_certifications r WHERE r.emp_code=h.emp_code AND r.work_date BETWEEN h.work_date-2 AND h.work_date+2)
 AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts r WHERE r.emp_code=h.emp_code AND r.punch_date BETWEEN h.work_date-1 AND h.work_date+2)
 AND NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=h.emp_code AND g.work_date BETWEEN h.work_date-1 AND h.work_date+2 AND g.status IS DISTINCT FROM 'PROCESSED')
 AND (NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=h.emp_code AND l.inout_date=h.work_date) OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r64_workday_single_audit a WHERE a.emp_code=h.emp_code AND a.work_date=h.work_date AND a.status='VERIFIED' AND a.detail->>'recovery_lane'='R84_WORKDAY_IN_OUTSIDE_WINDOW'))
 AND EXISTS(SELECT 1 FROM public.attendance_workday a JOIN public.ta_attendance_calculations pc USING(emp_code,work_date) WHERE a.emp_code=h.emp_code AND a.work_date=h.work_date-1 AND a.first_in IS NOT NULL AND a.last_out IS NOT NULL AND a.locked_at IS NULL AND pc.expected_day=1 AND pc.paid_work_minutes>0 AND a.source_in_date=a.work_date AND a.source_out_date=a.work_date AND NOT a.is_night_shift)
 
 AND current_user='postgres' AND p_limit BETWEEN 1 AND 6 AND p_shape IN('ALL',h.shape)
 ORDER BY h.shape='SAME_SIDE' DESC,h.work_date DESC,h.emp_code LIMIT greatest(0,least(coalesce(p_limit,0),6))
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.discover_single_window_r125(integer,text) FROM PUBLIC,anon,authenticated,service_role;

DO $guard$ DECLARE oldf text;newf text;h text;f1 text;f2 text;needle text:='ta_uta_prod_private.approved_single_window_evaluation_r122d(h.e,h.d,h.ps,h.pe,h.first_in,h.last_out))';BEGIN
 IF md5(pg_get_functiondef('ta_uta_prod_private.preview_email_evaluation_r91h(date,date,text[])'::regprocedure)) IS DISTINCT FROM '963bf6eadaefb1cd78d6e0e2afc9113a' OR md5(pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_evaluation_r95(date)'::regprocedure)) IS DISTINCT FROM 'e2567b56fd2f13d4d466d9566a0aa624' OR md5(pg_get_functiondef('public.ta_get_dashboard_latest_evaluation_r96(date,date,uuid,uuid,text,uuid)'::regprocedure)) IS DISTINCT FROM '5dc94e88993a808975119ac14f870b13' THEN RAISE EXCEPTION 'R125_EVAL_BASELINE_CHANGED'; END IF;
 oldf:=pg_get_functiondef('ta_uta_prod_private.preview_email_evaluation_r91h(date,date,text[])'::regprocedure);
 IF length(oldf)-length(replace(oldf,needle,''))<>length(needle) THEN RAISE EXCEPTION 'R125_EVAL_PREDICATE';END IF;
 newf:=replace(oldf,needle,'ta_uta_prod_private.approved_single_window_evaluation_r122d(h.e,h.d,h.ps,h.pe,h.first_in,h.last_out) OR ta_uta_prod_private.approved_single_window_evaluation_r125(h.e,h.d,h.ps,h.pe,h.first_in,h.last_out))');
 EXECUTE newf;h:=md5(pg_get_functiondef('ta_uta_prod_private.preview_email_evaluation_r91h(date,date,text[])'::regprocedure));
 f1:=pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_evaluation_r95(date)'::regprocedure);f2:=pg_get_functiondef('public.ta_get_dashboard_latest_evaluation_r96(date,date,uuid,uuid,text,uuid)'::regprocedure);
 IF (length(f1)-length(replace(f1,'963bf6eadaefb1cd78d6e0e2afc9113a','')))<>32 OR (length(f2)-length(replace(f2,'963bf6eadaefb1cd78d6e0e2afc9113a','')))<>32 THEN RAISE EXCEPTION 'R125_EVAL_HASH_REFERENCE';END IF;
 EXECUTE replace(f1,'963bf6eadaefb1cd78d6e0e2afc9113a',h);EXECUTE replace(f2,'963bf6eadaefb1cd78d6e0e2afc9113a',h);
END $guard$;
CREATE FUNCTION ta_uta_prod_private.run_single_window_r125(p_shape text DEFAULT 'ALL',p_limit int DEFAULT 2,p_preview boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE k record;r jsonb;v jsonb;g jsonb;t timestamptz:=clock_timestamp();lt timestamp:=t at time zone 'Asia/Bangkok';s text;n int:=0;attempted int:=0;held int:=0;passed int:=0;punches int:=0;stats jsonb:='{}';attempt jsonb;err text;st text;selected_stamp timestamp;excluded_stamp timestamp;target_eval text;
BEGIN
 IF current_user<>'postgres' OR p_shape NOT IN('ALL','SAME_SIDE','OUTSIDE') OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 2 OR p_preview IS NULL THEN RAISE EXCEPTION 'R125_OWNER_LIMIT';END IF;
 IF lt::time BETWEEN time '20:45' AND time '21:40' THEN RETURN jsonb_build_object('status','YIELD_IMPORT_WINDOW');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.discover_single_window_r125(integer,text)'::regprocedure)) IS DISTINCT FROM 'ecf8e61b2f970567b74cee842de701da'
 OR md5(pg_get_functiondef('ta_uta_prod_private.recover_single_window_r125(text,date,boolean)'::regprocedure)) IS DISTINCT FROM '138a092c41827606253b000119016f97'
 OR md5(pg_get_functiondef('ta_uta_prod_private.single_window_evidence_r125(text,date,timestamp,timestamp)'::regprocedure)) IS DISTINCT FROM '1107ff9ecb04ac4814dfadb2a70eec8d'
 OR md5(pg_get_functiondef('ta_uta_prod_private.verify_single_window_r125(text,date,jsonb)'::regprocedure)) IS DISTINCT FROM 'dcad1c0b300fc4c06b711edc835a39bd'
 OR md5(pg_get_functiondef('ta_uta_prod_private.approved_single_window_evaluation_r125(text,date,timestamp,timestamp,time,time)'::regprocedure)) IS DISTINCT FROM '00533fc1c912a073e486c1eeda8c93e3'
 OR ta_uta_prod_private.assert_baseline_r1()<>14 THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND enabled)
 OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IS DISTINCT FROM 'COMPLETED')
 OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING')
 OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND daily_limit-day_handled>=100)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND max_total_steps-handled_steps>=100)
 THEN RETURN jsonb_build_object('status','YIELD_WORKER');END IF;
 g:=ta_uta_prod_private.shared_postcheck_r70();IF g->>'status' IS DISTINCT FROM 'POSTCHECK_OK' THEN RETURN g;END IF;
 FOR k IN SELECT * FROM ta_uta_prod_private.discover_single_window_r125(p_limit,p_shape) LOOP
 EXIT WHEN clock_timestamp()-t>interval '18 seconds';
 selected_stamp:=case when k.side='IN' THEN k.ci ELSE k.co END;excluded_stamp:=case when k.side='IN' THEN k.co ELSE k.ci END;
 target_eval:=case when k.side='IN' THEN 'PRELIMINARY_MISSING_OUT' ELSE 'PRELIMINARY_MISSING_IN' END;
 BEGIN
 r:=ta_uta_prod_private.recover_single_window_r125(k.emp_code,k.work_date,true);v:=r;
 IF r->>'status'='PREVIEW_ROLLED_BACK' THEN
 IF r->>'independent_postcheck' IS DISTINCT FROM 'true' OR r->'evidence'->>'side' IS DISTINCT FROM k.side OR (r->'evidence'->>'stamp')::timestamp IS DISTINCT FROM selected_stamp OR (r->'evidence'->>'excluded_stamp')::timestamp IS DISTINCT FROM excluded_stamp OR r->>'latest_window_evaluation' IS DISTINCT FROM target_eval THEN RAISE EXCEPTION 'R125_PREVIEW_PARITY';END IF;
 IF NOT p_preview THEN
 v:=ta_uta_prod_private.recover_single_window_r125(k.emp_code,k.work_date,false);
 IF v->>'status'='COMMITTED' AND (v->>'independent_postcheck' IS DISTINCT FROM 'true' OR v->'evidence' IS DISTINCT FROM r->'evidence' OR v->>'latest_window_evaluation' IS DISTINCT FROM target_eval
 OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.preview_email_evaluation_r91h(k.work_date,k.work_date,ARRAY[k.emp_code]) e WHERE e.emp_code=k.emp_code AND e.work_date=k.work_date AND e.evaluation=target_eval)) THEN RAISE EXCEPTION 'R125_EVALUATION_PARITY'; END IF;
 END IF;
 END IF;
 EXCEPTION WHEN OTHERS THEN GET STACKED DIAGNOSTICS err=MESSAGE_TEXT,st=RETURNED_SQLSTATE;v:=jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,140),'sqlstate',st);END;
 s:=coalesce(v->>'status','UNKNOWN');attempted:=attempted+1;
 stats:=jsonb_set(stats,ARRAY[s],to_jsonb(coalesce((stats->>s)::int,0)+1),true);
 IF s='COMMITTED' THEN n:=n+1;punches:=punches+coalesce((v->>'punches')::int,0);
 ELSIF s='PREVIEW_ROLLED_BACK' THEN passed:=passed+1;
 ELSIF s IN('BUSY','BUSY_NO_CHANGES','YIELD_CAPACITY','YIELD_WORKER','HOLD_SHARED_POSTCHECK','STOP_BASELINE','STOP_BASELINE_CHANGED') THEN RETURN v||jsonb_build_object('shape',p_shape,'attempted',attempted,'recovered',n,'routes',stats);
 ELSE held:=held+1;
 IF NOT p_preview THEN attempt:=jsonb_build_object('at',clock_timestamp(),'shape',k.shape,'result',v);
 INSERT INTO ta_uta_prod_private.r46_context_recovery_audit(emp_code,work_date,status,detail) VALUES(k.emp_code,k.work_date,'HOLD',jsonb_build_object('status','HOLD_R125_REVIEW','recovery_lane','R125_AUTO_REVIEW','r125_attempt',attempt))
 ON CONFLICT(emp_code,work_date) DO UPDATE SET detail=r46_context_recovery_audit.detail||jsonb_build_object('r125_attempt',attempt) WHERE r46_context_recovery_audit.status='HOLD';
 END IF;END IF;
 END LOOP;
 RETURN jsonb_build_object('status',case when n>0 then 'BATCH_COMMITTED' when p_preview then 'PREVIEW_COMPLETE' else 'SCAN_COMPLETE' end,'shape',p_shape,'attempted',attempted,'recovered',n,'preview_passed',passed,'held',held,'punches',punches,'routes',stats,'runtime_ms',round(extract(epoch FROM clock_timestamp()-t)*1000,1));
 EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');
END $fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.run_single_window_r125(text,integer,boolean) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.tick_supplemental_recovery_r125()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE r jsonb;g jsonb;t timestamptz:=clock_timestamp();lt timestamp:=t AT TIME ZONE 'Asia/Bangkok';m int:=extract(minute FROM lt)::int;shape text;k record;snapshots jsonb:='[]'::jsonb;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R125_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r124()'::regprocedure)) IS DISTINCT FROM 'd0f2095d2399fa7a0e60857023e44403'
 OR md5(pg_get_functiondef('ta_uta_prod_private.run_single_window_r125(text,integer,boolean)'::regprocedure)) IS DISTINCT FROM '6a88f0f91f2c14e7f39791bd82c364ed'
 OR md5(pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_evaluation_r95(date)'::regprocedure)) IS DISTINCT FROM '0c2319b0c59b5992344f490baef44461' THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
 -- Existing R124 retains four slots (01,11,21,41). R125 gets two bounded slots.
 IF m NOT IN(31,51) THEN RETURN ta_uta_prod_private.tick_supplemental_recovery_r124();END IF;
 shape:=case when m=31 THEN 'SAME_SIDE' ELSE 'OUTSIDE' END;
 r:=ta_uta_prod_private.run_single_window_r125(shape,2,false);
 IF r->>'status'='SCAN_COMPLETE' AND r->>'attempted'='0' AND clock_timestamp()-t<interval '5 seconds' AND shape='SAME_SIDE' THEN
 r:=ta_uta_prod_private.run_single_window_r125('OUTSIDE',2,false);
 END IF;
 IF r->>'status'='SCAN_COMPLETE' AND r->>'attempted'='0' AND clock_timestamp()-t<interval '5 seconds' THEN RETURN ta_uta_prod_private.tick_supplemental_recovery_r124()||jsonb_build_object('r125_idle',r);END IF;
 IF coalesce((r->>'recovered')::int,0)>0 THEN
 FOR k IN SELECT DISTINCT a.work_date FROM ta_uta_prod_private.r46_context_recovery_audit a WHERE a.status='VERIFIED' AND a.detail->>'recovery_lane'='R125_SINGLE_WINDOW' AND a.verified_at>=t ORDER BY 1 LIMIT 2 LOOP
 EXIT WHEN clock_timestamp()-t>interval '22 seconds';
 BEGIN g:=ta_uta_prod_private.refresh_latest_email_evaluation_r95(k.work_date);snapshots:=snapshots||jsonb_build_array(g); EXCEPTION WHEN OTHERS THEN snapshots:=snapshots||jsonb_build_array(jsonb_build_object('status','SNAPSHOT_DEFERRED','sqlstate',SQLSTATE));END;
 END LOOP;END IF;
 RETURN r||jsonb_build_object('router','R125','snapshots',snapshots);
END $fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_supplemental_recovery_r125() FROM PUBLIC,anon,authenticated,service_role;
DO $guard$ DECLARE j cron.job%rowtype;BEGIN
 SELECT * INTO STRICT j FROM cron.job WHERE jobname='timeclock_r99_verified_raw_workday_10min';
 IF j.schedule IS DISTINCT FROM '1,11,21,31,41,51 * * * *' OR j.username IS DISTINCT FROM 'postgres' OR j.active IS DISTINCT FROM true OR j.command IS DISTINCT FROM 'SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(4); SELECT ta_uta_prod_private.tick_supplemental_recovery_r124();' THEN RAISE EXCEPTION 'R125_CRON_BASELINE_CHANGED';END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RAISE EXCEPTION 'R125_WORKER_BUSY_NO_CHANGES';END IF;
 PERFORM cron.alter_job(job_id=>j.jobid,command=>'SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(4); SELECT ta_uta_prod_private.tick_supplemental_recovery_r125();');
END $guard$;