-- R129 Production installation, 2026-12-19. Owner-only. Apply in listed order.
-- Short same-side bursts <=60s / exact duplicate canonical rows; normal STD/S043 only.
-- Latest evaluation, not final certification. Existing cron wrapper retained on alternate slots.
CREATE OR REPLACE FUNCTION ta_uta_prod_private.multipunch_evidence_r129(e text,d date,ps timestamp,pe timestamp)
RETURNS jsonb LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $fn$
WITH x AS MATERIALIZED (
 SELECT r.id,r.batch_id,r.line_no,r.punch_date+r.punch_time ts,r.normalized_key,r.raw_line,r.record_type,r.exact_duplicate_in_batch dup,r.seen_in_prior_batch prior,
 CASE WHEN r.punch_date+r.punch_time BETWEEN ps-interval '3 hours' AND ps+interval '3 hours' THEN 'IN' WHEN r.punch_date+r.punch_time BETWEEN pe-interval '3 hours' AND pe+interval '3 hours' THEN 'OUT' END side
 FROM public.ta_texttime_raw_punches_v616gm02 r JOIN ta_uta_prod_private.r93_verified_exports(d-1,d+2) v ON v.batch=r.batch_id
 WHERE public.normalize_emp_code(r.emp_code)=e AND r.punch_date=d AND r.parse_status='VALID' AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=r.punch_date+r.punch_time
), grp AS MATERIALIZED (
 SELECT ts,side,count(*) n,count(distinct batch_id) bn,count(distinct normalized_key) kn,count(distinct raw_line) ln,count(distinct record_type) rn,count(*) filter(where dup is false) cn,count(*) filter(where dup is true) dn,count(*) filter(where prior IS DISTINCT FROM false OR normalized_key is null OR raw_line is null OR record_type is null OR dup is null) invalid
 FROM x GROUP BY ts,side
), i AS (SELECT * FROM x WHERE side='IN' AND dup=false ORDER BY ts,id LIMIT 1), o AS (SELECT * FROM x WHERE side='OUT' AND dup=false ORDER BY ts DESC,id LIMIT 1)
SELECT jsonb_build_object('in',jsonb_build_object('stamp',i.ts,'raw_id',i.id,'batch_id',i.batch_id,'line_no',i.line_no),'out',jsonb_build_object('stamp',o.ts,'raw_id',o.id,'batch_id',o.batch_id,'line_no',o.line_no),'raw_count',(SELECT count(*) FROM x),'raw_ids',(SELECT jsonb_agg(jsonb_build_object('id',id,'batch',batch_id,'stamp',ts,'side',side,'duplicate',dup) ORDER BY ts,id) FROM x),'policy','FIRST_IN_LAST_OUT_SIDE_SPAN_LE_60S')
FROM i CROSS JOIN o
WHERE current_user='postgres' AND d BETWEEN greatest(date '2026-12-02',(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-62) AND (statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-3
AND ps=d+time '08:30' AND pe IN(d+time '17:30',d+time '18:00') AND i.ts<=ps AND o.ts>=pe
AND (SELECT count(*) FROM x) BETWEEN 3 AND 6
AND NOT EXISTS(SELECT 1 FROM grp WHERE side IS NULL OR invalid<>0 OR bn<>1 OR kn<>1 OR ln<>1 OR rn<>1 OR cn<>1 OR dn<>n-1)
AND (SELECT max(ts)-min(ts) FROM x WHERE side='IN')<=interval '60 seconds' AND (SELECT max(ts)-min(ts) FROM x WHERE side='OUT')<=interval '60 seconds'
AND (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date=d)=(SELECT count(*) FROM x)
AND (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date+r.punch_time BETWEEN ps-interval '6 hours' AND pe+interval '8 hours')=(SELECT count(*) FROM x)
AND (SELECT count(*) FROM ta_uta_private.raw_rows_v1 r WHERE r.normalized_punch->>'emp'=e AND r.rejection_reason IS NULL AND r.source_kind='TEXTTIME' AND r.normalized_punch->>'direction'='UNKNOWN' AND (r.normalized_punch->>'stamp')::timestamp BETWEEN ps-interval '6 hours' AND pe+interval '8 hours')=(SELECT count(*) FROM x)
AND NOT EXISTS(SELECT 1 FROM (SELECT batch_id,ts,count(*) n FROM x GROUP BY batch_id,ts) g WHERE g.n<>(SELECT count(*) FROM ta_uta_private.raw_rows_v1 r WHERE r.source_kind='TEXTTIME' AND r.normalized_punch->>'emp'=e AND r.rejection_reason IS NULL AND r.normalized_punch->>'direction'='UNKNOWN' AND r.batch_id=g.batch_id AND (r.normalized_punch->>'stamp')::timestamp=g.ts))
AND NOT EXISTS(SELECT 1 FROM ta_uta_private.raw_rows_v1 r WHERE r.normalized_punch->>'emp'=e AND r.rejection_reason IS NULL AND (r.normalized_punch->>'stamp')::timestamp BETWEEN ps-interval '6 hours' AND pe+interval '8 hours' AND (r.source_kind IS DISTINCT FROM 'TEXTTIME' OR r.normalized_punch->>'direction' IS DISTINCT FROM 'UNKNOWN' OR NOT EXISTS(SELECT 1 FROM x WHERE x.batch_id=r.batch_id AND x.ts=(r.normalized_punch->>'stamp')::timestamp)))
AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date BETWEEN d-2 AND d+2 AND ((a.work_date<>d AND EXISTS(SELECT 1 FROM x WHERE x.ts IN(a.source_in_date+a.first_in,a.source_out_date+a.last_out))) OR (a.work_date=d AND ((a.first_in IS NOT NULL AND a.source_in_date+a.first_in IS DISTINCT FROM i.ts) OR (a.last_out IS NOT NULL AND a.source_out_date+a.last_out IS DISTINCT FROM o.ts)))))
AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date+l.inout_time BETWEEN ps-interval '6 hours' AND pe+interval '8 hours' AND NOT(l.inout_date=d AND ((l.inout_date+l.inout_time=i.ts AND l.normalized_mode='IN' AND l.raw_data->>'raw_punch_id'=i.id::text) OR (l.inout_date+l.inout_time=o.ts AND l.normalized_mode='OUT' AND l.raw_data->>'raw_punch_id'=o.id::text))))
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.multipunch_evidence_r129(text,date,timestamp,timestamp) FROM PUBLIC,anon,authenticated,service_role;


CREATE OR REPLACE FUNCTION ta_uta_prod_private.recover_multipunch_r129(p_emp text,p_day date,p_preview boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE e text:=public.normalize_emp_code(p_emp);d date:=p_day;ps timestamp;pe timestamp;ev jsonb;j jsonb;rv jsonb;ci timestamp;co timestamp;z record;pre jsonb;pre_after jsonb;nxt jsonb;nxt2 jsonb;target jsonb;ch text;v jsonb;g jsonb;rep jsonb;rg numeric;ot numeric;paid numeric;st text;prev_empty boolean;n int;
BEGIN
IF current_user<>'postgres' OR p_preview IS NULL OR nullif(e,'') IS NULL OR d IS NULL OR d NOT BETWEEN greatest(date '2026-12-02',(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-62) AND (statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-3 THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
IF ta_uta_prod_private.assert_baseline_r1()<>14 OR md5(pg_get_functiondef('ta_uta_prod_private.multipunch_evidence_r129(text,date,timestamp,timestamp)'::regprocedure)) IS DISTINCT FROM 'c3f921025204293e5de126e0c31dcafa' OR md5(pg_get_functiondef('ta_uta_prod_private.review_target_r30f(text,date)'::regprocedure)) IS DISTINCT FROM '77230c3caf75bdedd01965169ea738c0' OR md5(pg_get_functiondef('public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])'::regprocedure)) IS DISTINCT FROM '632a1a818928284ef31c0ee36d8bb4a7' OR md5(pg_get_functiondef('public._ta_pattern_gi_tick_v616gi()'::regprocedure)) IS DISTINCT FROM '25473708c26daac1f2c8b2a67c0a9f01' OR md5(pg_get_functiondef('ta_uta_prod_private.shared_postcheck_r70()'::regprocedure)) IS DISTINCT FROM 'e9cf61bb910c38bd8fbe2f4d371fdf93' OR md5(pg_get_functiondef('ta_uta_prod_private.business_snapshot_r46(text,date)'::regprocedure)) IS DISTINCT FROM 'bfa6280fb1cad12863dd6fe5a7e32610' THEN RETURN jsonb_build_object('status','STOP_BASELINE');END IF;
IF (clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time '20:45' AND time '21:40' OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND enabled) OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND daily_limit-day_handled>=100) OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND max_total_steps-handled_steps>=100) OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status<>'COMPLETED') OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') OR EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE status IN('AVAILABLE','PARTIAL') AND expires_on<current_date) THEN RETURN jsonb_build_object('status','YIELD_WORKER');END IF;
g:=ta_uta_prod_private.shared_postcheck_r70();IF g->>'status' IS DISTINCT FROM 'POSTCHECK_OK' THEN RETURN jsonb_build_object('status','HOLD_SHARED_POSTCHECK','gate',g);END IF;
LOCK TABLE public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.reprocessing_review_r1,ta_uta_prod_private.r46_context_recovery_audit IN SHARE ROW EXCLUSIVE MODE NOWAIT;
LOCK TABLE public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,ta_uta_prod_private.reprocessing_worklist_r1,public.ta_time_csv_import_batches,ta_uta_prod_private.r90_csv_endpoint_receipts,public.ta_time_correction_requests IN SHARE MODE NOWAIT;
SELECT * INTO z FROM public._ta_resolve_effective_normal_shift_v61476(e,d) s WHERE NOT s.is_night_shift AND s.effective_shift_code IN('STD','S043') AND s.shift_start_time=time '08:30' AND s.shift_end_time=CASE WHEN s.effective_shift_code='STD' THEN time '18:00' ELSE time '17:30' END AND s.pattern_code IN('TECH_5D','TECH_6D') AND s.schedule_source IN('EMPLOYEE_DEFAULT_SHIFT','WORK_PATTERN_DEFAULT_SHIFT');
IF NOT FOUND THEN RETURN jsonb_build_object('status','HOLD_SHIFT');END IF;
ps:=d+z.shift_start_time;pe:=d+z.shift_end_time;
IF public._ta_expected_workday_v61448(e,d) IS DISTINCT FROM 1 OR (SELECT count(*) FROM public.employees x WHERE public.normalize_emp_code(x."EmployeeId")=e AND x.start_date<=d-1 AND coalesce(x.resign_date,'infinity')>=d+2)<>1
OR NOT EXISTS(SELECT 1 FROM public.ta_resolve_employee_work_pattern_v651(e,d) p WHERE p.pattern_code IN('TECH_5D','TECH_6D') AND p.break_minutes=60)
OR EXISTS(SELECT 1 FROM generate_series(-1,2) x(j) WHERE public._ta_missing_punch_hold_r28b(e,d+x.j) IS DISTINCT FROM true OR public._ta_is_employee_suspended_v616az(e,d+x.j) IS DISTINCT FROM false OR NOT EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(e,d+x.j) z2 WHERE NOT z2.is_night_shift AND z2.effective_shift_code IN('STD','S043','OSTD','OS043')) OR EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(e,d+x.j) z2 WHERE z2.previous_cross_midnight))
OR EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date BETWEEN d-1 AND d+2)
OR EXISTS(SELECT 1 FROM public.shift_calendar WHERE emp_code=e AND work_date=d)
OR EXISTS(SELECT 1 FROM public.ta_daily_work_plans WHERE emp_code=e AND work_date BETWEEN d-1 AND d+2 AND status<>'CANCELLED')
OR EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments WHERE emp_code=e AND work_date BETWEEN d-1 AND d+2)
OR EXISTS(SELECT 1 FROM public.ta_portal_partial_leave_overlays_v61511 WHERE emp_code=e AND work_date BETWEEN d-1 AND d+2 AND is_active)
OR EXISTS(SELECT 1 FROM public.ta_attendance_certifications WHERE emp_code=e AND work_date BETWEEN d-2 AND d+2)
OR EXISTS(SELECT 1 FROM public.ta_time_correction_requests WHERE emp_code=e AND work_date BETWEEN d-2 AND d+2)
OR EXISTS(SELECT 1 FROM public.ta_leave_requests l JOIN public.ta_leave_request_days ld ON ld.request_id=l.id WHERE l.emp_code=e AND ld.leave_date BETWEEN d-1 AND d+2)
OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts WHERE emp_code=e AND punch_date BETWEEN d-1 AND d+2)
OR EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date BETWEEN d-1 AND d+2 AND (locked_at IS NOT NULL OR confirmed_at IS NOT NULL))
OR EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date BETWEEN d-1 AND d+2 AND (certificate_id IS NOT NULL OR time_correction_request_id IS NOT NULL OR leave_request_id IS NOT NULL))
OR EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j WHERE emp_code=e AND work_date BETWEEN d-1 AND d+2 AND dispatched_at IS NULL)
OR EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date BETWEEN d-1 AND d+2 AND (status IS DISTINCT FROM 'PROCESSED' OR processed_source_at IS NULL OR processed_source_at<last_source_at))
OR EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE emp_code=e AND earned_from_date BETWEEN d-1 AND d+2)
OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r46_context_recovery_audit WHERE emp_code=e AND work_date=d AND status<>'HOLD')
OR EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date+l.inout_time BETWEEN ps-interval '6 hours' AND pe+interval '8 hours')
OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.reprocessing_worklist_r1 w WHERE w.emp_code=e AND w.work_date=d AND w.event_evidence->'texttime_reconcile_r30c'->>'discovery_version'='R45_RAW_FIRST' AND w.event_evidence->'texttime_reconcile_r30c'->>'expected_day'='1' AND w.event_evidence->'texttime_reconcile_r30c'->>'effective_shift'=z.effective_shift_code)
OR (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(d-1,d+2))<>4
THEN RETURN jsonb_build_object('status','HOLD_GUARD');END IF;
IF EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date=d) OR EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d) OR EXISTS(SELECT 1 FROM public.ta_attendance_segment_results WHERE emp_code=e AND work_date=d) THEN
 IF (SELECT count(*) FROM public.attendance_workday a JOIN public.ta_attendance_calculations c USING(emp_code,work_date) WHERE a.emp_code=e AND a.work_date=d AND NOT a.is_night_shift AND a.first_in IS NULL AND a.last_out IS NULL AND a.actual_in_at IS NULL AND a.actual_out_at IS NULL AND a.source_in_date IS NULL AND a.source_out_date IS NULL AND c.expected_day=1 AND c.day_type='WORKDAY' AND c.calculation_status='COVERAGE_UNKNOWN' AND c.planned_start_at=ps AND c.planned_end_at=pe AND c.paid_work_minutes=0 AND c.payable_minutes=0 AND c.actual_elapsed_minutes=0 AND c.regular_minutes=0 AND c.overtime_minutes=0 AND c.absence_minutes=0 AND c.comp_off_earned=false AND c.segment_count=1)<>1 OR (SELECT count(*) FROM public.ta_attendance_segment_results s WHERE s.emp_code=e AND s.work_date=d AND s.actual_start_at IS NULL AND s.actual_end_at IS NULL AND s.actual_overlap_minutes=0)<>1 THEN RETURN jsonb_build_object('status','HOLD_TARGET_CONTEXT');END IF;
END IF;
ev:=ta_uta_prod_private.multipunch_evidence_r129(e,d,ps,pe);IF ev IS NULL THEN RETURN jsonb_build_object('status','HOLD_SOURCE');END IF;
ci:=(ev->'in'->>'stamp')::timestamp;co:=(ev->'out'->>'stamp')::timestamp;rg:=round(extract(epoch FROM pe-ps)/60-60,2);ot:=round(extract(epoch FROM co-pe)/60,2);paid:=round(extract(epoch FROM co-ps)/60-60,2);st:=CASE WHEN co>pe THEN 'OVERTIME' ELSE 'NORMAL' END;
pre:=ta_uta_prod_private.business_snapshot_r46(e,d-1);nxt:=ta_uta_prod_private.business_snapshot_r46(e,d+1);nxt2:=ta_uta_prod_private.business_snapshot_r46(e,d+2);
prev_empty:=jsonb_array_length(pre->'workday')=0 AND jsonb_array_length(pre->'calc')=0 AND jsonb_array_length(pre->'segments')=0 AND jsonb_array_length(pre->'logs')=0;
SELECT md5(coalesce(jsonb_agg(to_jsonb(c) ORDER BY c.id)::text,'[]')) INTO ch FROM public.ta_comp_off_credits c;
BEGIN
rv:=ta_uta_prod_private.review_target_r30f(e,d);
SELECT evidence INTO STRICT j FROM ta_uta_prod_private.reprocessing_review_r1 WHERE emp_code=e AND work_date=d;
IF coalesce(rv->'routes'->>'REVIEW_PAIR_MISSING_LOGS','0')<>'1' AND coalesce(rv->'routes'->>'HOLD_MATCH_REVIEW','0')<>'1' THEN RAISE EXCEPTION 'R129_REVIEW_ROUTE';END IF;
IF j->'matcher_target'->>'endpoint_shape' IS DISTINCT FROM 'PAIR' OR j->'matcher_target'->'review_reasons' IS DISTINCT FROM '[]'::jsonb OR (j->'matcher_target'->>'actual_in')::timestamp IS DISTINCT FROM ci OR (j->'matcher_target'->>'actual_out')::timestamp IS DISTINCT FROM co OR (j->'matcher_target'->>'starts')::timestamp IS DISTINCT FROM ps OR (j->'matcher_target'->>'ends')::timestamp IS DISTINCT FROM pe OR j->>'window_log_n' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'R129_MATCHER_PARITY';END IF;
INSERT INTO public.time_logs(emp_code,inout_date,inout_time,inout_mode,verify_mode,reader_name,remarks,source_sheet,source_file,source_row_no,raw_data,source_hash)
SELECT e,d,(x.j->>'stamp')::timestamp::time,x.side,'TEXTTIME_R30F','TEXTTIME_EMAIL','R129 guarded multipunch recovery','TEXTTIME','TEXTTIME_R30F_RECOVERY',(x.j->>'line_no')::int,jsonb_build_object('batch_id',x.j->>'batch_id','raw_punch_id',(x.j->>'raw_id')::bigint,'work_date',d,'source_coverage_verified',false,'recovery_version','R129_MULTIPUNCH_PAIR','raw_count',ev->>'raw_count'),'TEXTTIME_R30F:'||md5(e||'|'||d||'|'||x.side||'|'||(x.j->>'raw_id')) FROM (VALUES ('IN',ev->'in'),('OUT',ev->'out')) x(side,j);
GET DIAGNOSTICS n=ROW_COUNT;IF n<>2 THEN RAISE EXCEPTION 'R129_INSERT_PARITY';END IF;
v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,array[e]);IF v->>'recalculated' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'R129_REBUILD';END IF;
v:=public._ta_rebuild_recalculate_schedule_v616ba(d-1,d-1,array[e]);IF v->>'recalculated' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'R129_PREVIOUS_REBUILD';END IF;
pre_after:=ta_uta_prod_private.business_snapshot_r46(e,d-1);
IF pre IS DISTINCT FROM pre_after AND NOT(prev_empty AND public._ta_expected_workday_v61448(e,d-1)=1 AND EXISTS(SELECT 1 FROM public.attendance_workday a JOIN public.ta_attendance_calculations c USING(emp_code,work_date) WHERE a.emp_code=e AND a.work_date=d-1 AND a.first_in IS NULL AND a.last_out IS NULL AND a.actual_in_at IS NULL AND a.actual_out_at IS NULL AND c.expected_day=1 AND c.calculation_status='COVERAGE_UNKNOWN' AND c.paid_work_minutes=0 AND c.absence_minutes=0 AND NOT c.comp_off_earned) AND NOT EXISTS(SELECT 1 FROM public.time_logs WHERE emp_code=e AND inout_date=d-1)) THEN RAISE EXCEPTION 'R129_PREVIOUS_PARITY';END IF;
v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,array[e]);IF v->>'recalculated' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'R129_TARGET_REBUILD';END IF;
target:=ta_uta_prod_private.business_snapshot_r46(e,d)-'logs';
g:=public._ta_pattern_gi_tick_v616gi();
IF g->>'status' IS DISTINCT FROM 'PROCESSED_BATCH' OR (g->>'processed_in_tick')::int IS DISTINCT FROM 2 OR (g->'schedule_dispatch'->>'dispatched')::int IS DISTINCT FROM 0 OR (g->'schedule_dispatch'->>'pattern_dispatched')::int IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'R129_WORKER_SCOPE %/%',g->>'status',g->>'processed_in_tick';END IF;
IF target IS DISTINCT FROM ta_uta_prod_private.business_snapshot_r46(e,d)-'logs' OR pre_after IS DISTINCT FROM ta_uta_prod_private.business_snapshot_r46(e,d-1) OR nxt IS DISTINCT FROM ta_uta_prod_private.business_snapshot_r46(e,d+1) OR nxt2 IS DISTINCT FROM ta_uta_prod_private.business_snapshot_r46(e,d+2)
OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(c) ORDER BY c.id)::text,'[]')) FROM public.ta_comp_off_credits c) IS DISTINCT FROM ch
OR ev IS DISTINCT FROM ta_uta_prod_private.multipunch_evidence_r129(e,d,ps,pe)
OR (SELECT count(*) FROM public.attendance_workday a JOIN public.ta_attendance_calculations c USING(emp_code,work_date) WHERE a.emp_code=e AND a.work_date=d AND a.source_in_date+a.first_in=ci AND a.source_out_date+a.last_out=co AND NOT a.is_night_shift AND a.locked_at IS NULL AND a.confirmed_at IS NULL AND c.expected_day=1 AND c.day_type='WORKDAY' AND c.calculation_status=st AND c.planned_start_at=ps AND c.planned_end_at=pe AND c.break_deducted_minutes=60 AND c.regular_minutes=rg AND abs(c.overtime_minutes-ot)<=0.01 AND abs(c.paid_work_minutes-paid)<=0.01 AND c.absence_minutes=0 AND c.offday_work_minutes=0 AND NOT c.comp_off_earned AND c.certificate_id IS NULL AND c.time_correction_request_id IS NULL AND c.leave_request_id IS NULL)<>1
OR (SELECT count(*) FROM public.time_logs WHERE emp_code=e AND inout_date=d)<>2
OR (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d AND l.source_file='TEXTTIME_R30F_RECOVERY' AND ((l.normalized_mode='IN' AND l.inout_date+l.inout_time=ci AND l.raw_data->>'raw_punch_id'=ev->'in'->>'raw_id' AND l.raw_data->>'batch_id'=ev->'in'->>'batch_id') OR (l.normalized_mode='OUT' AND l.inout_date+l.inout_time=co AND l.raw_data->>'raw_punch_id'=ev->'out'->>'raw_id' AND l.raw_data->>'batch_id'=ev->'out'->>'batch_id')))<>2
OR (SELECT count(*) FROM public.ta_pattern_gf_punch_days_v616gf q WHERE q.emp_code=e AND q.work_date IN(d-1,d) AND q.status='PROCESSED' AND q.processed_source_at>=q.last_source_at)<>2
THEN RAISE EXCEPTION 'R129_INDEPENDENT_POSTCHECK';END IF;
rep:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ROLLED_BACK' ELSE 'COMMITTED' END,'recovery_lane','R129_MULTIPUNCH_PAIR','in',ci,'out',co,'regular',rg,'ot',ot,'paid',paid,'calculation_status',st,'evidence',ev,'planned_start',ps,'planned_end',pe,'previous_snapshot_hash',jsonb_hash_extended(pre_after,0),'previous_hash',md5(pre_after::text),'next_hash',md5(nxt::text),'next2_hash',md5(nxt2::text),'target_hash',md5(target::text),'credit_hash',ch,'previous_neutral_seed',pre IS DISTINCT FROM pre_after,'independent_postcheck',true,'worker_keys',2,'source_coverage_verified',false,'finalization_authorized',false,'punches',CASE WHEN p_preview THEN 0 ELSE 2 END);
IF p_preview THEN RAISE EXCEPTION USING ERRCODE='ZX129',MESSAGE='ROLLBACK';END IF;
INSERT INTO ta_uta_prod_private.r46_context_recovery_audit(emp_code,work_date,status,detail,verified_at) VALUES(e,d,'VERIFIED',rep,clock_timestamp()) ON CONFLICT(emp_code,work_date) DO UPDATE SET status=excluded.status,detail=excluded.detail,attempted_at=clock_timestamp(),verified_at=clock_timestamp() WHERE r46_context_recovery_audit.status='HOLD';
IF NOT FOUND THEN RAISE EXCEPTION 'R129_AUDIT_CONFLICT';END IF;
RETURN rep;
EXCEPTION WHEN SQLSTATE 'ZX129' THEN RETURN rep;WHEN OTHERS THEN RETURN jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(SQLERRM,160),'sqlstate',SQLSTATE);END;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.recover_multipunch_r129(text,date,boolean) FROM PUBLIC,anon,authenticated,service_role;


CREATE OR REPLACE FUNCTION ta_uta_prod_private.discover_multipunch_r129(p_limit integer DEFAULT 2) RETURNS TABLE(emp_code text,work_date date,ci timestamp,co timestamp) LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $fn$
WITH p AS MATERIALIZED (SELECT (statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date today), verified AS MATERIALIZED (SELECT v.* FROM p CROSS JOIN LATERAL ta_uta_prod_private.r93_verified_exports(date '2026-12-01',p.today-1) v), days AS MATERIALIZED (SELECT g.d::date d FROM p CROSS JOIN LATERAL generate_series(greatest(date '2026-12-02',p.today-62),p.today-3,interval '1 day') g(d) JOIN public.ta_system_periods sp ON sp.period_month=date_trunc('month',g.d)::date AND sp.schedule_open AND sp.certification_open AND sp.schedule_edit_deadline>=p.today AND sp.attendance_certify_deadline>=p.today WHERE (SELECT count(*) FROM verified v WHERE v.export_day BETWEEN g.d::date-1 AND g.d::date+2)=4), dups AS MATERIALIZED (SELECT DISTINCT public.normalize_emp_code(r.emp_code) emp_code,r.punch_date work_date FROM public.ta_texttime_raw_punches_v616gm02 r JOIN days dy ON dy.d=r.punch_date WHERE r.parse_status='VALID' AND r.exact_duplicate_in_batch), w AS MATERIALIZED (SELECT w.emp_code,w.work_date,w.last_changed_capture_at,(w.event_evidence->'texttime_reconcile_r30c'->>'observed_punch_count')::int n,w.work_date+time '08:30' ps,w.work_date+CASE WHEN w.event_evidence->'texttime_reconcile_r30c'->>'effective_shift'='STD' THEN time '18:00' ELSE time '17:30' END pe FROM ta_uta_prod_private.reprocessing_worklist_r1 w JOIN days dy ON dy.d=w.work_date WHERE w.event_evidence->'texttime_reconcile_r30c'->>'discovery_version'='R45_RAW_FIRST' AND w.event_evidence->'texttime_reconcile_r30c'->>'effective_shift' IN('S043','STD') AND w.event_evidence->'texttime_reconcile_r30c'->>'expected_day'='1' AND (w.event_evidence->'texttime_reconcile_r30c'->>'observed_punch_count')::int BETWEEN 2 AND 6 AND ((w.event_evidence->'texttime_reconcile_r30c'->>'observed_punch_count')::int>=3 OR EXISTS(SELECT 1 FROM dups dd WHERE dd.emp_code=w.emp_code AND dd.work_date=w.work_date)) AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=w.emp_code AND l.inout_date=w.work_date) AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r46_context_recovery_audit a WHERE a.emp_code=w.emp_code AND a.work_date=w.work_date AND (a.status<>'HOLD' OR (a.detail->'r129_attempt'->>'at')::timestamptz > statement_timestamp()-interval '12 hours')) AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=w.emp_code AND a.work_date=w.work_date AND (a.first_in IS NOT NULL OR a.last_out IS NOT NULL OR a.confirmed_at IS NOT NULL OR a.locked_at IS NOT NULL))), x AS MATERIALIZED (SELECT w.*,r.id,r.punch_date+r.punch_time ts, r.batch_id,r.exact_duplicate_in_batch,r.seen_in_prior_batch,r.raw_line,r.normalized_key,CASE WHEN r.punch_date+r.punch_time BETWEEN w.ps-interval '3 hours' AND w.ps+interval '3 hours' THEN 'IN' WHEN r.punch_date+r.punch_time BETWEEN w.pe-interval '3 hours' AND w.pe+interval '3 hours' THEN 'OUT' ELSE 'OTHER' END side FROM w JOIN public.ta_texttime_raw_punches_v616gm02 r ON public.normalize_emp_code(r.emp_code)=w.emp_code AND r.punch_date=w.work_date AND r.parse_status='VALID'), z AS (SELECT emp_code,work_date,n,count(*) raw,count(distinct ts) stamps,count(*) filter(where side='IN') ni,count(*) filter(where side='OUT') no,count(*) filter(where side='OTHER') nx, max(ts) filter(where side='IN')-min(ts) filter(where side='IN') igap,max(ts) filter(where side='OUT')-min(ts) filter(where side='OUT') ogap,min(ts) filter(where side='IN') ci,max(ts) filter(where side='OUT') co,count(*) filter(where exact_duplicate_in_batch=true) duplicates FROM x GROUP BY emp_code,work_date,n) 
SELECT z.emp_code,z.work_date,z.ci,z.co FROM z WHERE raw BETWEEN 3 AND 6 AND ni>0 AND no>0 AND nx=0 AND igap<=interval '60 seconds' AND ogap<=interval '60 seconds' AND ci<=work_date+time '08:30' AND co>= (SELECT w.pe FROM w WHERE w.emp_code=z.emp_code AND w.work_date=z.work_date LIMIT 1) ORDER BY EXISTS(SELECT 1 FROM ta_uta_prod_private.r46_context_recovery_audit a WHERE a.emp_code=z.emp_code AND a.work_date=z.work_date AND a.status='HOLD') DESC,z.work_date DESC,z.emp_code LIMIT greatest(0,least(p_limit,2))
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.discover_multipunch_r129(integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION ta_uta_prod_private.run_multipunch_r129(p_limit integer DEFAULT 2,p_preview boolean DEFAULT true) RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE k record;r jsonb;v jsonb;g jsonb;t timestamptz:=clock_timestamp();n int:=0;attempted int:=0;held int:=0;passed int:=0;stats jsonb:='{}';s text;
BEGIN
IF current_user<>'postgres' OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 2 OR p_preview IS NULL THEN RAISE EXCEPTION 'R129_OWNER_LIMIT';END IF;
IF (t AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time '20:45' AND time '21:40' THEN RETURN jsonb_build_object('status','YIELD_IMPORT_WINDOW');END IF;
IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.recover_multipunch_r129(text,date,boolean)'::regprocedure)) IS DISTINCT FROM 'f453f0d3fcfb3b5dc53ac2c6c9597a53' OR md5(pg_get_functiondef('ta_uta_prod_private.discover_multipunch_r129(integer)'::regprocedure)) IS DISTINCT FROM 'fa523f65b683370a447a636de9cb067c' OR ta_uta_prod_private.assert_baseline_r1()<>14 THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
FOR k IN SELECT * FROM ta_uta_prod_private.discover_multipunch_r129(p_limit) LOOP
 EXIT WHEN clock_timestamp()-t>interval '18 seconds';
 BEGIN
 r:=ta_uta_prod_private.recover_multipunch_r129(k.emp_code,k.work_date,true);v:=r;
 IF r->>'status'='PREVIEW_ROLLED_BACK' THEN
 IF r->>'independent_postcheck' IS DISTINCT FROM 'true' OR (r->>'in')::timestamp IS DISTINCT FROM k.ci OR (r->>'out')::timestamp IS DISTINCT FROM k.co THEN RAISE EXCEPTION 'R129_PREVIEW_PARITY';END IF;
 IF NOT p_preview THEN
 v:=ta_uta_prod_private.recover_multipunch_r129(k.emp_code,k.work_date,false);
 IF v->>'status'='COMMITTED' AND (v->>'independent_postcheck' IS DISTINCT FROM 'true' OR v->'evidence' IS DISTINCT FROM r->'evidence' OR v->>'target_hash' IS DISTINCT FROM r->>'target_hash') THEN RAISE EXCEPTION 'R129_COMMIT_PARITY';END IF;
 END IF;END IF;
 EXCEPTION WHEN OTHERS THEN v:=jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(SQLERRM,140),'sqlstate',SQLSTATE);END;
 s:=coalesce(v->>'status','UNKNOWN');attempted:=attempted+1;
 stats:=jsonb_set(stats,ARRAY[s],to_jsonb(coalesce((stats->>s)::int,0)+1),true);
 IF s='HOLD_ROLLED_BACK' AND coalesce(v->>'reason','') LIKE 'R129_WORKER_SCOPE%' THEN RETURN jsonb_build_object('status','YIELD_WORKER_SCOPE','attempted',attempted,'recovered',n,'routes',stats);END IF;
 IF s='COMMITTED' THEN n:=n+1;ELSIF s='PREVIEW_ROLLED_BACK' THEN passed:=passed+1;
 ELSIF s IN('BUSY','BUSY_NO_CHANGES','YIELD_WORKER','HOLD_SHARED_POSTCHECK','STOP_BASELINE','STOP_BASELINE_CHANGED') THEN RETURN v||jsonb_build_object('attempted',attempted,'recovered',n,'routes',stats);
 ELSE held:=held+1;
 IF NOT p_preview THEN
 INSERT INTO ta_uta_prod_private.r46_context_recovery_audit(emp_code,work_date,status,detail) VALUES(k.emp_code,k.work_date,'HOLD',jsonb_build_object('status','HOLD_R129_REVIEW','recovery_lane','R129_AUTO_REVIEW','r129_attempt',jsonb_build_object('at',clock_timestamp(),'result',v)))
 ON CONFLICT(emp_code,work_date) DO UPDATE SET detail=r46_context_recovery_audit.detail||jsonb_build_object('r129_attempt',jsonb_build_object('at',clock_timestamp(),'result',v)) WHERE r46_context_recovery_audit.status='HOLD';END IF;
 END IF;
END LOOP;
RETURN jsonb_build_object('status',case when n>0 then 'BATCH_COMMITTED' when p_preview then 'PREVIEW_COMPLETE' else 'SCAN_COMPLETE' end,'attempted',attempted,'recovered',n,'held',held,'preview_passed',passed,'routes',stats,'runtime_ms',round(extract(epoch from clock_timestamp()-t)*1000,1));
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.run_multipunch_r129(integer,boolean) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_supplemental_recovery_r129() RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $fn$
DECLARE t timestamptz:=clock_timestamp();m int:=extract(minute FROM t AT TIME ZONE 'Asia/Bangkok');h int:=extract(hour FROM t AT TIME ZONE 'Asia/Bangkok');r jsonb;
BEGIN
IF current_user<>'postgres' THEN RAISE EXCEPTION 'R129_OWNER';END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r128()'::regprocedure)) IS DISTINCT FROM 'ad77af3a63aff3fed9a88e30370ca4d9' OR md5(pg_get_functiondef('ta_uta_prod_private.run_multipunch_r129(integer,boolean)'::regprocedure)) IS DISTINCT FROM 'f950465e232e48ee6e1d7f176b259651' THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
IF NOT ((m=31 AND h%2=0) OR (m=1 AND h%2=1)) THEN RETURN ta_uta_prod_private.tick_supplemental_recovery_r128();END IF;
r:=ta_uta_prod_private.run_multipunch_r129(2,false);
IF r->>'status'='SCAN_COMPLETE' AND r->>'attempted'='0' AND clock_timestamp()-t<interval '5 seconds' THEN RETURN ta_uta_prod_private.tick_supplemental_recovery_r128()||jsonb_build_object('r129_idle',r);END IF;
RETURN r||jsonb_build_object('router','R129');
END
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_supplemental_recovery_r129() FROM PUBLIC,anon,authenticated,service_role;
DO $guard$
DECLARE j record;
BEGIN
SELECT * INTO STRICT j FROM cron.job WHERE jobname='timeclock_r99_verified_raw_workday_10min';
IF NOT j.active OR j.schedule IS DISTINCT FROM '1,11,21,31,41,51 * * * *' OR j.command IS DISTINCT FROM 'SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(4); SELECT ta_uta_prod_private.tick_supplemental_recovery_r128();' THEN RAISE EXCEPTION 'R129_CRON_BASELINE';END IF;
PERFORM cron.alter_job(j.jobid,command:='SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(4); SELECT ta_uta_prod_private.tick_supplemental_recovery_r129();');
END
$guard$;