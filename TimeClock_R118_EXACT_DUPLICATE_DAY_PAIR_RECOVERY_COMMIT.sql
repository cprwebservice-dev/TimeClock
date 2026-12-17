-- TimeClock R118 | Production verified 2026-12-17
-- Purpose: recover only historical HOLD_SIMPLE_PAIR days with exactly three VALID raw
-- rows representing two distinct endpoints, where exactly one endpoint is an exact
-- duplicate from the same verified email batch. Canonical non-duplicate row is used;
-- every matched source ID is kept in time_logs.raw_data, and raw rows are untouched.
-- Existing R113 / R114 / R99 / shared postcheck / cron definitions are unchanged.
-- Manual owner-only recovery: preview=true; commit only after exact preview parity
-- and successful shared postcheck. Do not enable recurring dispatch without UAT.
-- No final certification is authorized. No RLS/API privileges are expanded.
-- This file installs the two new private functions; it does not write Attendance.
-- R118 production migration: isolated exact-duplicate recovery, no cron or existing function changes.
SET LOCAL lock_timeout='1s';
DO $r118_guard$
BEGIN
 IF current_user<>'postgres'
 OR md5(pg_get_functiondef('ta_uta_prod_private.recover_missing_context_r113(text,date,boolean)'::regprocedure)) IS DISTINCT FROM '2a905efe362b37b9624e168e6b8d6108'
 OR md5(pg_get_functiondef('ta_uta_prod_private.recover_day_pair_isolated_r113(text,date)'::regprocedure)) IS DISTINCT FROM '3e65fc0603c1101f8157499c6ef23ec9'
 OR md5(pg_get_functiondef('ta_uta_prod_private.postcheck_context_r46()'::regprocedure)) IS DISTINCT FROM '70b6a02dfb0aaa6c5ec5c6d6d3235c49'
 OR to_regprocedure('ta_uta_prod_private.recover_exact_duplicate_r118(text,date,boolean)') IS NOT NULL
 OR to_regprocedure('ta_uta_prod_private.recover_day_pair_exact_dup_r118(text,date)') IS NOT NULL
 THEN RAISE EXCEPTION 'R118_BASELINE_OR_ALREADY_INSTALLED'; END IF;
END $r118_guard$;
-- R118 exact duplicate only; no changes to live existing function definitions or cron.
CREATE FUNCTION ta_uta_prod_private.recover_day_pair_exact_dup_r118(p_emp text, p_day date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
 SET "TimeZone" TO 'UTC'
AS $function$
DECLARE e text:=public.normalize_emp_code(p_emp); d date:=p_day; j jsonb; v jsonb; ci timestamp; co timestamp; ps timestamp; pe timestamp; a bigint; b bigint; n integer; v_endpoint record; v_raw record; v_ids jsonb; h text; credits text; now0 timestamptz:=clock_timestamp(); exp_regular numeric; exp_ot numeric; exp_status text; guard_entry record;
BEGIN
IF current_user<>'postgres' OR NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RAISE EXCEPTION 'R30F_BUSY'; END IF;
IF nullif(e,'') IS NULL OR d IS NULL OR d<date '2026-11-01' OR d>=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date THEN RAISE EXCEPTION 'R30F_INVALID_TARGET'; END IF;
FOR guard_entry IN SELECT * FROM (VALUES
('ta_uta_prod_private.recover_day_pair_r30i(text,date)','c706786843ece8176bf108bd21022335'),
('ta_uta_prod_private.r109_unrelated_waiting_batch(date)','a99d457a02acd7ec5e3a7065dda6c6a3'),
('ta_uta_prod_private.review_target_r30f(text,date)','77230c3caf75bdedd01965169ea738c0'),
('public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])','632a1a818928284ef31c0ee36d8bb4a7'),
('public.rebuild_attendance_workday(date,date,text[])','e4044b9fa4ed2c983177ffed191831de'),
('public._ta_missing_punch_hold_r28b(text,date)','101beae960cca0340bbe00c03a2b4e18'),
('public._ta_pattern_gf_punch_capture_v616gf()','9cb005eb1433e35a60bd518eb47b7049'),
('public._ta_pattern_ge_neighbor_hash_v616ge(text,date)','6feed5eb5bde25e6f67b065ed8cd37c4'),
('public._ta_refresh_attendance_with_certification_v61139(date,date,text[])','17c0c99365101c084efb96f39014d392'),
('public._ta_resolve_work_context_v630(text,date)','9bbd6dce9526a45b8531835f8d77f133'),
('public._ta_apply_absence_v664()','64400badf370fbb65c43a630ac97576d')
) x(sig,hash) LOOP
IF md5(pg_get_functiondef(to_regprocedure(guard_entry.sig))) IS DISTINCT FROM guard_entry.hash THEN RAISE EXCEPTION 'R30F_BASELINE_CHANGED %',guard_entry.sig; END IF;
END LOOP;
IF NOT EXISTS(SELECT 1 FROM public.ta_master_reconcile_control_rc1 WHERE id=1 AND mode='SHADOW')
OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.reprocessing_dispatch_tick_state_r1 WHERE singleton AND NOT enabled)
OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
OR ta_uta_prod_private.r109_unrelated_waiting_batch(d) IS DISTINCT FROM true
OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING')
OR EXISTS(SELECT 1 FROM public.ta_tt_full_loop_control_r1 WHERE enabled)
OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND day_handled<daily_limit-2)
OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND handled_steps<max_total_steps-2)
OR NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='public.time_logs'::regclass AND tgname='trg_ta_pattern_gf_punch_capture_v616gf' AND tgenabled='O')
OR NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='public.ta_attendance_calculations'::regclass AND tgname='trg_zz_ta_calc_absence_v664' AND tgenabled='O') THEN RAISE EXCEPTION 'R30F_WORKER_OR_GUARD'; END IF;
LOCK TABLE public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.reprocessing_review_r1 IN SHARE ROW EXCLUSIVE MODE NOWAIT;
LOCK TABLE public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,ta_uta_prod_private.reprocessing_worklist_r1,public.ta_time_csv_import_batches,ta_uta_prod_private.r90_csv_endpoint_receipts,public.ta_time_correction_requests IN SHARE MODE NOWAIT;
IF ta_uta_prod_private.r109_unrelated_waiting_batch(d) IS DISTINCT FROM true OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts WHERE emp_code=e AND punch_date BETWEEN d-1 AND d+1) OR EXISTS(SELECT 1 FROM public.ta_time_correction_requests WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1) THEN RAISE EXCEPTION 'R113_SOURCE_ISOLATION'; END IF;
IF EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE status IN('AVAILABLE','PARTIAL') AND expires_on<current_date) THEN RAISE EXCEPTION 'R30F_CREDIT_EXPIRY'; END IF;
IF EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=e AND l.inout_date=d AND l.source_file IN('TEXTTIME_R30F_PILOT','TEXTTIME_R30F_RECOVERY')) THEN RETURN jsonb_build_object('status','ALREADY_RECOVERED_REVIEW_ONLY','new_punches',0,'work_date',d); END IF;
IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.reprocessing_review_r1 r JOIN ta_uta_prod_private.reprocessing_worklist_r1 w USING(emp_code,work_date) WHERE r.emp_code=e AND r.work_date=d AND r.reviewed_at=statement_timestamp() AND r.event_capture_token=w.event_capture_token AND r.review_route='REVIEW_PAIR_MISSING_LOGS' AND r.evidence->>'write_authorized'='false') THEN RETURN jsonb_build_object('status','HOLD_FRESH_BATCH_REVIEW','new_punches',0); END IF;
SELECT evidence INTO j FROM ta_uta_prod_private.reprocessing_review_r1 WHERE emp_code=e AND work_date=d;
ci:=(j->'matcher_target'->>'actual_in')::timestamp; co:=(j->'matcher_target'->>'actual_out')::timestamp; ps:=(j->'matcher_target'->>'starts')::timestamp; pe:=(j->'matcher_target'->>'ends')::timestamp;
IF coalesce(j->'route_result'->'evaluation'->>'candidate_status','') NOT IN('NORMAL','LATE','EARLY_LEAVE','ABSENT') OR j->'route_result'->'evaluation'->>'intent' IS DISTINCT FROM 'LATEST_PAIR_REVIEW'
OR j->'matcher_target'->>'endpoint_shape' IS DISTINCT FROM 'PAIR' OR j->'matcher_target'->'review_reasons' IS DISTINCT FROM '[]'::jsonb
OR j->>'window_log_n' IS DISTINCT FROM '0' OR j->>'in_n' IS DISTINCT FROM '1' OR j->>'out_n' IS DISTINCT FROM '1'
OR (jsonb_array_length(j->'matcher_target'->'in_source_ids'),jsonb_array_length(j->'matcher_target'->'out_source_ids')) NOT IN ((2,1),(1,2))
OR (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.punch_date=d AND r.parse_status='VALID')<>3
OR ci IS NULL OR co IS NULL OR ps IS NULL OR pe IS NULL OR ci::date<>d OR co::date<>d OR ps::date<>d OR pe::date<>d OR ci<ps-interval '3 hours' OR ci>ps+interval '3 hours' OR co<pe-interval '3 hours' OR co>pe+interval '3 hours' OR co-greatest(ci,ps)<interval '5 hours'
OR (CASE WHEN round(extract(epoch FROM(ci-ps))/60,2)>=30 AND co>=pe THEN 'ABSENT' WHEN round(extract(epoch FROM(ci-ps))/60,2)>=1 AND round(extract(epoch FROM(ci-ps))/60,2)<30 AND co>=pe THEN 'LATE' WHEN ci<=ps AND co<pe THEN 'EARLY_LEAVE' WHEN ci<=ps AND co>=pe THEN 'NORMAL' ELSE 'UNSUPPORTED' END) IS DISTINCT FROM j->'route_result'->'evaluation'->>'candidate_status'
OR ps::time<>time '08:30' OR pe::time NOT IN(time '17:30',time '18:00')
OR co> (statement_timestamp() AT TIME ZONE 'Asia/Bangkok') OR pe+interval '3 hours'>(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')
OR NOT coalesce(public._ta_missing_punch_hold_r28b(e,d),false) OR NOT coalesce(public._ta_missing_punch_hold_r28b(e,d-1),false) OR NOT coalesce(public._ta_missing_punch_hold_r28b(e,d+1),false)
OR public._ta_employee_start_date_v61529f9(e) IS NULL OR public._ta_employee_start_date_v61529f9(e)>d-1 OR coalesce(public._ta_employee_resign_date_v61529f14(e),'infinity'::date)<d+1
-- R30F_NOV: only unambiguous regular day-shift pairs; old MISSING_BOTH is not final coverage proof.
OR jsonb_array_length(j->'context') IS DISTINCT FROM 3
OR EXISTS(SELECT 1 FROM jsonb_array_elements(j->'context') c WHERE coalesce(c->>'shift_code','') NOT IN('STD','S043','OSTD','OS043','OFF') OR c->>'is_night'='true')
OR EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=e AND l.inout_date=d)
OR EXISTS(SELECT 1 FROM public.attendance_workday l WHERE public.normalize_emp_code(l.emp_code)=e AND l.work_date=d AND (l.first_in IS NOT NULL OR l.last_out IS NOT NULL OR l.actual_in_at IS NOT NULL OR l.actual_out_at IS NOT NULL))
OR (SELECT count(*) FROM public.ta_attendance_calculations c WHERE public.normalize_emp_code(c.emp_code)=e AND c.work_date=d AND ((c.calculation_status='ABSENT' AND c.absence_reason='MISSING_BOTH' AND c.absence_minutes=c.planned_paid_minutes AND c.absence_minutes>0) OR (c.calculation_status='COVERAGE_UNKNOWN' AND c.absence_minutes=0 AND c.absence_reason IS NULL)) AND c.expected_day=1 AND c.paid_work_minutes=0 AND c.actual_elapsed_minutes=0 AND c.certificate_id IS NULL AND c.time_correction_request_id IS NULL AND c.planned_start_at=ps AND c.planned_end_at=pe)<>1
OR EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=e AND g.work_date BETWEEN d-1 AND d+1 AND g.status IS DISTINCT FROM 'PROCESSED')
OR EXISTS(SELECT 1 FROM public.attendance_workday aw WHERE public.normalize_emp_code(aw.emp_code)=e AND aw.work_date IN(d-1,d+1) AND (coalesce(aw.is_night_shift,false) OR (aw.source_in_date IS NOT NULL AND aw.source_in_date<>aw.work_date) OR (aw.source_out_date IS NOT NULL AND aw.source_out_date<>aw.work_date)))
OR EXISTS(SELECT 1 FROM jsonb_array_elements(j->'context') x WHERE x->>'is_workday'='true' AND ((x->>'starts')::time<>time '08:30' OR (x->>'ends')::time NOT IN(time '17:30',time '18:00')))
THEN RETURN jsonb_build_object('status','HOLD_STRICT_CANDIDATE','new_punches',0,'work_date',d); END IF;
-- R118: require exact duplicate in one completed batch, preserve all raw IDs.
FOR v_endpoint IN SELECT * FROM (VALUES(ci,'IN',j->'matcher_target'->'in_source_ids'),(co,'OUT',j->'matcher_target'->'out_source_ids')) x(ts,mode,ids) LOOP
 SELECT count(*) n, count(DISTINCT r.batch_id) batch_n, count(DISTINCT r.normalized_key) key_n,
 count(DISTINCT r.raw_line) line_n,count(DISTINCT r.record_type) type_n,
 count(*) FILTER(WHERE r.normalized_key IS NULL OR r.raw_line IS NULL OR r.record_type IS NULL OR r.exact_duplicate_in_batch IS NULL OR r.seen_in_prior_batch IS DISTINCT FROM false) invalid_n,
 count(*) FILTER(WHERE r.exact_duplicate_in_batch IS FALSE) canonical_n,
 count(*) FILTER(WHERE r.exact_duplicate_in_batch IS TRUE) duplicate_n,
 min(r.id) FILTER(WHERE r.exact_duplicate_in_batch IS FALSE) canonical_id,
 count(*) FILTER(WHERE v_endpoint.ids ? ('TEXTTIME:'||r.batch_id::text||':'||r.id::text)) matched_n
 INTO v_raw
 FROM public.ta_texttime_raw_punches_v616gm02 r
 JOIN public.ta_texttime_import_batches_v616gm02 b ON b.id=r.batch_id AND b.source='EMAIL'
 JOIN public.ta_texttime_auto_queue_v616gm06b q ON q.batch_id=b.id AND q.status='COMPLETED'
 WHERE public.normalize_emp_code(r.emp_code)=e AND r.punch_date=d AND r.parse_status='VALID'
 AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=v_endpoint.ts
 AND r.punch_date+r.punch_time=v_endpoint.ts
 AND EXISTS(SELECT 1 FROM ta_uta_prod_private.intake_receipts_r1 i WHERE i.batch_id=b.id AND i.source_kind='TEXTTIME');
 IF v_raw.n IS DISTINCT FROM jsonb_array_length(v_endpoint.ids)::bigint
 OR v_raw.matched_n IS DISTINCT FROM v_raw.n OR v_raw.batch_n<>1 OR v_raw.key_n<>1 OR v_raw.line_n<>1 OR v_raw.type_n<>1
 OR v_raw.invalid_n<>0 OR v_raw.canonical_n<>1 OR v_raw.duplicate_n<>v_raw.n-1 OR v_raw.canonical_id IS NULL
 THEN RAISE EXCEPTION 'R118_EXACT_DUPLICATE_PROVENANCE'; END IF;
 IF v_endpoint.mode='IN' THEN a:=v_raw.canonical_id; ELSE b:=v_raw.canonical_id; END IF;
END LOOP;
IF a IS NULL OR b IS NULL OR a=b THEN RAISE EXCEPTION 'R118_ENDPOINT_PROVENANCE'; END IF;
h:=public._ta_pattern_ge_neighbor_hash_v616ge(e,d);
SELECT md5(coalesce(jsonb_agg(to_jsonb(c) ORDER BY to_jsonb(c)::text)::text,'[]')) INTO credits FROM public.ta_comp_off_credits c;
INSERT INTO public.time_logs(emp_code,inout_date,inout_time,inout_mode,verify_mode,reader_name,remarks,source_sheet,source_file,source_row_no,raw_data,source_hash)
SELECT e,d,x.ts::time,x.mode,'TEXTTIME_R30F','TEXTTIME_EMAIL','Guarded day-shift bulk recovery','TEXTTIME','TEXTTIME_R30F_RECOVERY',r.line_no,jsonb_build_object('integration_stage','R30G_DAY_BULK','batch_id',r.batch_id,'raw_punch_id',r.id,'work_date',d,'source_coverage_verified',false,'recovery_version','R118','matched_source_ids',CASE WHEN x.mode='IN' THEN j->'matcher_target'->'in_source_ids' ELSE j->'matcher_target'->'out_source_ids' END),'TEXTTIME_R30F:'||md5(e||'|'||d::text||'|'||x.mode||'|'||r.id::text)
FROM (VALUES(a,ci,'IN'),(b,co,'OUT')) x(id,ts,mode) JOIN public.ta_texttime_raw_punches_v616gm02 r ON r.id=x.id;
GET DIAGNOSTICS n=ROW_COUNT;
IF n<>2 OR (SELECT count(*) FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=e AND l.inout_date=d AND ((l.normalized_mode='IN' AND l.inout_time=ci::time) OR (l.normalized_mode='OUT' AND l.inout_time=co::time)))<>2 THEN RAISE EXCEPTION 'R30F_INSERT_PARITY'; END IF;
IF (SELECT count(*) FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=e AND g.work_date IN(d-1,d) AND g.status='PENDING' AND g.last_source_at>=now0)<>2 THEN RAISE EXCEPTION 'R30F_CAPTURE_PARITY'; END IF;
v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,ARRAY[e]::text[]);
IF v->>'recalculated' IS DISTINCT FROM 'true' OR v->>'attendance_workday_rebuilt' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'R30F_REBUILD_FAILED'; END IF;
IF (SELECT count(*) FROM public.attendance_workday a WHERE public.normalize_emp_code(a.emp_code)=e AND a.work_date=d AND a.source_in_date+a.first_in=ci AND a.source_out_date+a.last_out=co)<>1 THEN RAISE EXCEPTION 'R30F_ENDPOINT_PARITY'; END IF;
exp_ot:=round(greatest(0,extract(epoch FROM(co-pe))/60),2); exp_regular:=round(round(extract(epoch FROM(co-greatest(ci,ps)))/60-60,2)-greatest(0,extract(epoch FROM(co-pe))/60),2); exp_status:=CASE WHEN round(extract(epoch FROM(ci-ps))/60,2)>=30 THEN 'ABSENT' WHEN ci>ps THEN 'LATE' WHEN co<pe THEN 'EARLY_LEAVE' WHEN co>pe THEN 'OVERTIME' ELSE 'NORMAL' END;
IF (SELECT count(*) FROM public.ta_attendance_calculations c WHERE public.normalize_emp_code(c.emp_code)=e AND c.work_date=d AND c.calculation_status=exp_status AND c.expected_day=1 AND c.planned_start_at=ps AND c.planned_end_at=pe AND abs(c.paid_work_minutes-c.regular_minutes-c.overtime_minutes)<=0.01 AND coalesce(c.absence_minutes,0)=CASE WHEN exp_status='ABSENT' THEN round(extract(epoch FROM(ci-ps))/60,2) ELSE 0 END AND c.late_minutes=round(greatest(0,extract(epoch FROM(ci-ps))/60),2) AND c.early_leave_minutes=round(greatest(0,extract(epoch FROM(pe-co))/60),2) AND abs(c.regular_minutes-exp_regular)<=0.01 AND abs(c.overtime_minutes-exp_ot)<=0.01 AND c.paid_work_minutes=round(extract(epoch FROM(co-greatest(ci,ps)))/60-60,2) AND c.absence_reason IS NULL)<>1 THEN RAISE EXCEPTION 'R30F_METRICS_PARITY'; END IF;
IF public._ta_pattern_ge_neighbor_hash_v616ge(e,d) IS DISTINCT FROM h OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(c) ORDER BY to_jsonb(c)::text)::text,'[]')) FROM public.ta_comp_off_credits c) IS DISTINCT FROM credits THEN RAISE EXCEPTION 'R30F_NEIGHBOR_OR_CREDIT_CHANGED'; END IF;
IF NOT EXISTS(SELECT 1 FROM public.ta_attendance_segment_results s WHERE public.normalize_emp_code(s.emp_code)=e AND s.work_date=d) THEN RAISE EXCEPTION 'R30F_SEGMENT_MISSING'; END IF;
RETURN jsonb_build_object('status','RECOVERED','work_date',d,'new_punches',2,'regular_minutes',exp_regular,'overtime_minutes',exp_ot,'endpoint_parity',true,'neighbor_snapshot_unchanged',true,'source_coverage_verified',false,'finalization_authorized',false);
END $function$
;
CREATE FUNCTION ta_uta_prod_private.recover_exact_duplicate_r118(p_emp text, p_day date, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
 SET "TimeZone" TO 'UTC'
AS $function$
declare e text:=public.normalize_emp_code(p_emp); d date:=p_day; today date:=(statement_timestamp() at time zone 'Asia/Bangkok')::date;
rv jsonb;j jsonb;v jsonb;result jsonb;rep jsonb;prev jsonb;before_neighbor text;credits text; ci timestamp;co timestamp;ps timestamp;pe timestamp;prev_expected int;prev_exists boolean;err text;st text;
begin
if current_user<>'postgres' or p_preview is null then raise exception 'R45_OWNER'; end if;
if d is null or d<date '2026-12-02' or d>today-2 or nullif(e,'') is null then return jsonb_build_object('status','HOLD_DATE'); end if;
if not pg_try_advisory_xact_lock(616,1606) or not pg_try_advisory_xact_lock(616,1601) then return jsonb_build_object('status','BUSY_NO_CHANGES'); end if;
if md5(pg_get_functiondef('ta_uta_prod_private.recover_missing_context_r113(text,date,boolean)'::regprocedure)) IS DISTINCT FROM '2a905efe362b37b9624e168e6b8d6108'
or md5(pg_get_functiondef('ta_uta_prod_private.recover_day_pair_isolated_r113(text,date)'::regprocedure)) IS DISTINCT FROM '3e65fc0603c1101f8157499c6ef23ec9'
or md5(pg_get_functiondef('ta_uta_prod_private.recover_missing_context_r46(text,date,boolean)'::regprocedure)) IS DISTINCT FROM 'c2ca3c8c30922b89e69d10fe613fc1bc'
or md5(pg_get_functiondef('ta_uta_prod_private.r109_unrelated_waiting_batch(date)'::regprocedure)) IS DISTINCT FROM 'a99d457a02acd7ec5e3a7065dda6c6a3'
or ta_uta_prod_private.assert_baseline_r1()<>14
or md5(pg_get_functiondef('ta_uta_prod_private.review_target_r30f(text,date)'::regprocedure))<>'77230c3caf75bdedd01965169ea738c0'
or md5(pg_get_functiondef('ta_uta_prod_private.recover_day_pair_r30i(text,date)'::regprocedure))<>'c706786843ece8176bf108bd21022335'
or md5(pg_get_functiondef('public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])'::regprocedure))<>'632a1a818928284ef31c0ee36d8bb4a7'
or md5(pg_get_functiondef('public.rebuild_attendance_workday(date,date,text[])'::regprocedure))<>'e4044b9fa4ed2c983177ffed191831de'
or md5(pg_get_functiondef('public._ta_pattern_ge_neighbor_hash_v616ge(text,date)'::regprocedure))<>'6feed5eb5bde25e6f67b065ed8cd37c4'
then return jsonb_build_object('status','STOP_BASELINE_CHANGED'); end if;
if (clock_timestamp() at time zone 'Asia/Bangkok')::time between time '20:45' and time '21:40'
or exists(select 1 from public.ta_attendance_rebuild_tasks where status='RUNNING')
or ta_uta_prod_private.r109_unrelated_waiting_batch(d) IS DISTINCT FROM true
or exists(select 1 from public.ta_time_csv_import_batches where status='PROCESSING')
or not exists(select 1 from ta_uta_prod_private.r44b4_control where singleton and enabled)
or not exists(select 1 from public.ta_pattern_gi_control_v616gi where id=1 and is_enabled and daily_limit-day_handled>=100)
or not exists(select 1 from public.ta_pattern_gf_control_v616gf where id=1 and is_enabled and max_total_steps-handled_steps>=100)
or exists(select 1 from public.ta_comp_off_credits where status in('AVAILABLE','PARTIAL') and expires_on<current_date)
then return jsonb_build_object('status','YIELD_CAPACITY'); end if;
lock table public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.reprocessing_review_r1 in share row exclusive mode nowait;
lock table public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,ta_uta_prod_private.reprocessing_worklist_r1,public.ta_time_csv_import_batches,ta_uta_prod_private.r90_csv_endpoint_receipts,public.ta_time_correction_requests in share mode nowait;
if ta_uta_prod_private.r109_unrelated_waiting_batch(d) IS DISTINCT FROM true or exists(select 1 from public.ta_time_csv_import_batches where status='PROCESSING') or exists(select 1 from ta_uta_prod_private.r90_csv_endpoint_receipts where emp_code=e and punch_date between d-1 and d+1) or exists(select 1 from public.ta_time_correction_requests where emp_code=e and work_date between d-1 and d+1) then return jsonb_build_object('status','HOLD_R113_SOURCE_ISOLATION');end if;
if (select count(*) from ta_uta_prod_private.r93_verified_exports(d-1,d+1))<>3 then return jsonb_build_object('status','HOLD_R113_VERIFIED_EXPORTS');end if;
if exists(select 1 from public.holidays where holiday_date between d-1 and d+1) or exists(select 1 from public.ta_attendance_certifications where emp_code=e and work_date between d-1 and d+1) or exists(select 1 from public.attendance_workday where emp_code=e and work_date between d-1 and d+1 and (confirmed_at is not null or locked_at is not null)) or exists(select 1 from ta_uta_prod_private.r46_context_recovery_audit where emp_code=e and work_date between d-1 and d+1 and status in('PENDING_POSTCHECK','POSTCHECK_FAILED')) then return jsonb_build_object('status','HOLD_R113_CONTEXT');end if;
if not exists(select 1 from ta_uta_prod_private.r46_context_recovery_audit a where a.emp_code=e and a.work_date=d and a.status='HOLD' and a.detail->>'status'='HOLD_SIMPLE_PAIR') then return jsonb_build_object('status','HOLD_R118_SCOPE');end if;
if not exists(select 1 from ta_uta_prod_private.reprocessing_worklist_r1 w where w.emp_code=e and w.work_date=d and w.event_evidence->'texttime_reconcile_r30c'->>'discovery_version'='R45_RAW_FIRST')
or exists(select 1 from generate_series(-1,1)g(x) where public._ta_missing_punch_hold_r28b(e,d+x) is distinct from true)
or public._ta_expected_workday_v61448(e,d) is distinct from 1
or exists(select 1 from public.time_logs l where public.normalize_emp_code(l.emp_code)=e and l.inout_date=d)
or exists(select 1 from public.attendance_workday a where public.normalize_emp_code(a.emp_code)=e and a.work_date=d)
or exists(select 1 from public.ta_attendance_calculations c where public.normalize_emp_code(c.emp_code)=e and c.work_date=d)
or exists(select 1 from public.ta_attendance_segment_results s where public.normalize_emp_code(s.emp_code)=e and s.work_date=d)
or exists(select 1 from public.ta_pattern_gf_punch_days_v616gf g where g.emp_code=e and g.work_date between d-1 and d+1 and (g.status<>'PROCESSED' or g.processed_source_at<g.last_source_at))
or exists(select 1 from public.ta_comp_off_credits c where c.emp_code=e and c.earned_from_date between d-1 and d+1)
then return jsonb_build_object('status','HOLD_TARGET_CONTEXT'); end if;
rv:=ta_uta_prod_private.review_target_r30f(e,d);
if rv->'routes'->>'REVIEW_PAIR_MISSING_LOGS' is distinct from '1' then return jsonb_build_object('status','HOLD_REVIEW','review',rv->'routes'); end if;
select r.evidence into strict j from ta_uta_prod_private.reprocessing_review_r1 r where r.emp_code=e and r.work_date=d;
ci:=(j->'matcher_target'->>'actual_in')::timestamp; co:=(j->'matcher_target'->>'actual_out')::timestamp; ps:=(j->'matcher_target'->>'starts')::timestamp; pe:=(j->'matcher_target'->>'ends')::timestamp;
if j->'context'->1->>'shift_code' not in('STD','S043') or ci is null or co is null or ps is null or pe is null or ci::date<>d or co::date<>d or ci>ps or co-greatest(ci,ps)<interval '5 hours' or ps::time<>time '08:30' or pe::time not in(time '17:30',time '18:00') or (select count(*) from public.ta_texttime_raw_punches_v616gm02 r where public.normalize_emp_code(r.emp_code)=e and r.punch_date=d and r.parse_status='VALID')<>3 then return jsonb_build_object('status','HOLD_SIMPLE_PAIR'); end if;
prev:=ta_uta_prod_private.business_snapshot_r46(e,d-1);
prev_expected:=public._ta_expected_workday_v61448(e,d-1);
prev_exists:=jsonb_array_length(prev->'workday')>0 or jsonb_array_length(prev->'calc')>0 or jsonb_array_length(prev->'segments')>0;
if prev_exists and not exists(select 1 from public.attendance_workday a join public.ta_attendance_calculations c using(emp_code,work_date)
where a.emp_code=e and a.work_date=d-1 and a.locked_at is null and c.certificate_id is null and c.time_correction_request_id is null and c.leave_request_id is null and coalesce(c.leave_units,0)=0 and coalesce(c.absence_minutes,0)=0 and coalesce(a.is_night_shift,false)=false and
((a.first_in is not null and a.last_out is not null and a.source_in_date=d-1 and a.source_out_date=d-1 and c.paid_work_minutes>0 and c.calculation_status in('NORMAL','OVERTIME','EARLY_LEAVE') and (select count(*) from public.time_logs l where l.emp_code=e and l.inout_date=d-1)=2 and exists(select 1 from public.time_logs l where l.emp_code=e and l.inout_date=d-1 and l.inout_time=a.first_in and l.normalized_mode='IN') and exists(select 1 from public.time_logs l where l.emp_code=e and l.inout_date=d-1 and l.inout_time=a.last_out and l.normalized_mode='OUT'))
or (a.first_in is null and a.last_out is null and a.actual_in_at is null and a.actual_out_at is null and coalesce(c.paid_work_minutes,0)=0 and not exists(select 1 from public.time_logs l where l.emp_code=e and l.inout_date=d-1) and ((prev_expected=1 and c.calculation_status='COVERAGE_UNKNOWN') or prev_expected=0))))
then return jsonb_build_object('status','HOLD_PREVIOUS_CONTEXT'); end if;
if not prev_exists and (jsonb_array_length(prev->'logs')<>0 or prev_expected is distinct from 1) then return jsonb_build_object('status','HOLD_PREVIOUS_EMPTY_CONTEXT'); end if;
before_neighbor:=public._ta_pattern_ge_neighbor_hash_v616ge(e,d);
select md5(coalesce(jsonb_agg(to_jsonb(c) order by c.id)::text,'[]')) into credits from public.ta_comp_off_credits c;
begin
v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,array[e]);
if v->>'recalculated' is distinct from 'true' or not exists(select 1 from public.attendance_workday a join public.ta_attendance_calculations c using(emp_code,work_date) where a.emp_code=e and a.work_date=d and a.first_in is null and a.last_out is null and c.expected_day=1 and c.calculation_status='COVERAGE_UNKNOWN' and coalesce(c.paid_work_minutes,0)=0 and coalesce(c.absence_minutes,0)=0 and c.planned_start_at=ps and c.planned_end_at=pe) or public._ta_pattern_ge_neighbor_hash_v616ge(e,d) is distinct from before_neighbor or (select md5(coalesce(jsonb_agg(to_jsonb(c) order by c.id)::text,'[]')) from public.ta_comp_off_credits c) is distinct from credits then raise exception 'R45_SEED_PARITY'; end if;
result:=ta_uta_prod_private.recover_day_pair_exact_dup_r118(e,d);
if result->>'status' is distinct from 'RECOVERED' then raise exception 'R45_WRITER_%',result->>'status'; end if;
before_neighbor:=public._ta_pattern_ge_neighbor_hash_v616ge(e,d-1);
v:=public._ta_rebuild_recalculate_schedule_v616ba(d-1,d-1,array[e]);
if v->>'recalculated' is distinct from 'true' or public._ta_pattern_ge_neighbor_hash_v616ge(e,d-1) is distinct from before_neighbor or (select md5(coalesce(jsonb_agg(to_jsonb(c) order by c.id)::text,'[]')) from public.ta_comp_off_credits c) is distinct from credits then raise exception 'R45_NEIGHBOR_OR_CREDIT_PARITY'; end if;
if prev_exists then
 if ta_uta_prod_private.business_snapshot_r46(e,d-1) is distinct from prev then raise exception 'R45_PREVIOUS_DAY_PARITY'; end if;
else
 if not exists(select 1 from public.attendance_workday a join public.ta_attendance_calculations c using(emp_code,work_date) where a.emp_code=e and a.work_date=d-1 and a.first_in is null and a.last_out is null and c.expected_day=1 and c.calculation_status='COVERAGE_UNKNOWN' and coalesce(c.paid_work_minutes,0)=0 and coalesce(c.absence_minutes,0)=0) then raise exception 'R45_PREVIOUS_EMPTY_PARITY'; end if;
end if;
select jsonb_build_object('status',case when p_preview then 'PREVIEW_ROLLED_BACK' else 'COMMITTED' end,'in',ci,'out',co,'regular',c.regular_minutes,'ot',c.overtime_minutes,'paid',c.paid_work_minutes,'calculation_status',c.calculation_status,'boundary',d-1,'previous_snapshot_hash',jsonb_hash_extended(ta_uta_prod_private.business_snapshot_r46(e,d-1),0),'previous_existing',prev_exists,'credit_unchanged',true,'punches',case when p_preview then 0 else 2 end,'source_coverage_verified',false,'finalization_authorized',false,'recovery_lane','R118_EXACT_DUPLICATE_DAY_PAIR','exact_duplicate_policy','SAME_BATCH_SAME_RAW_LINE_CANONICAL') into strict rep from public.ta_attendance_calculations c where c.emp_code=e and c.work_date=d;
if p_preview then raise exception using errcode='ZX046',message='PREVIEW_ROLLBACK'; end if;
insert into ta_uta_prod_private.r46_context_recovery_audit(emp_code,work_date,status,detail) values(e,d,'PENDING_POSTCHECK',rep) on conflict(emp_code,work_date) do update set status=excluded.status,detail=excluded.detail,attempted_at=clock_timestamp(),verified_at=null;
exception when sqlstate 'ZX046' then null; when others then get stacked diagnostics err=message_text,st=returned_sqlstate; rep:=jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,150),'sqlstate',st); end;
return rep;
exception when lock_not_available then return jsonb_build_object('status','BUSY_NO_CHANGES');
end $function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.recover_day_pair_exact_dup_r118(text,date) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION ta_uta_prod_private.recover_exact_duplicate_r118(text,date,boolean) FROM PUBLIC,anon,authenticated,service_role;

DO $r118_acl$
DECLARE f regprocedure; 
BEGIN
 FOREACH f IN ARRAY ARRAY['ta_uta_prod_private.recover_exact_duplicate_r118(text,date,boolean)'::regprocedure,'ta_uta_prod_private.recover_day_pair_exact_dup_r118(text,date)'::regprocedure] LOOP
 IF EXISTS (SELECT 1 FROM pg_proc WHERE oid=f AND (prosecdef OR proowner<>'postgres'::regrole))
 OR has_function_privilege('anon',f,'EXECUTE') OR has_function_privilege('authenticated',f,'EXECUTE') OR has_function_privilege('service_role',f,'EXECUTE')
 THEN RAISE EXCEPTION 'R118_ACL'; END IF;
 END LOOP;
END $r118_acl$;
