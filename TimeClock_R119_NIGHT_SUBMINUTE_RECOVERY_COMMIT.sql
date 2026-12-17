-- TimeClock R119 | Production postcheck VERIFIED on 2026-12-17
-- Recover only existing HOLD_WRITER blank night-shift days with verified IN/OUT,
-- 0 < late seconds < 60 AND rounded late minutes < 1, actual OUT >= shift end.
-- Align the recovery preview guard and calculated status with existing V6.14.55.
-- No existing function, trigger, live policy, cron, raw source or certification changed.
-- Four verified exports; no CSV/correction/certification or holiday boundary;
-- no source write unless canonical pair provenance, neighbor and credit parity pass.
-- Owner-only manual recovery. Preview+commit parity and shared postcheck required.
-- Does not enable recurring dispatch or write attendance during installation.
SET LOCAL lock_timeout='1s';
DO $guard$
BEGIN
 IF current_user<>'postgres'
 OR md5(pg_get_functiondef('ta_uta_prod_private.recover_night_pair_r30i(text,date)'::regprocedure)) IS DISTINCT FROM '6d13cdeb9dd64167574993bba75ab115'
 OR md5(pg_get_functiondef('ta_uta_prod_private.recover_blank_night_r91d(text,date,boolean)'::regprocedure)) IS DISTINCT FROM '2a9427ec570cb075d20a9095c4fc21bb'
 OR md5(pg_get_functiondef('ta_uta_prod_private.postcheck_night_r75b()'::regprocedure)) IS DISTINCT FROM '4969d6e821a354ef15f32c615744faa9'
 OR md5(pg_get_functiondef('public._ta_apply_absence_v664()'::regprocedure)) IS DISTINCT FROM '64400badf370fbb65c43a630ac97576d'
 OR to_regprocedure('ta_uta_prod_private.recover_night_pair_subminute_r119(text,date)') IS NOT NULL
 OR to_regprocedure('ta_uta_prod_private.recover_blank_night_subminute_r119(text,date,boolean)') IS NOT NULL
 THEN RAISE EXCEPTION 'R119_BASELINE_OR_ALREADY_INSTALLED'; END IF;
END $guard$;
-- R119 isolated cross-midnight 0<late<1 minute recovery; no change to canonical payroll engine or existing cron.
CREATE FUNCTION ta_uta_prod_private.recover_night_pair_subminute_r119(p_emp text, p_day date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
 SET "TimeZone" TO 'UTC'
AS $function$
DECLARE e text:=public.normalize_emp_code(p_emp); d date:=p_day; j jsonb; v jsonb; ci timestamp; co timestamp; ps timestamp; pe timestamp; a bigint; b bigint; n integer; h text; credits text; now0 timestamptz:=clock_timestamp(); exp_regular numeric; exp_ot numeric; exp_status text; guard_entry record;
BEGIN
IF current_user<>'postgres' OR NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RAISE EXCEPTION 'R30F_BUSY'; END IF;
IF nullif(e,'') IS NULL OR d IS NULL OR d<date '2026-11-01' OR d>=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date THEN RAISE EXCEPTION 'R30F_INVALID_TARGET'; END IF;
FOR guard_entry IN SELECT * FROM (VALUES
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
OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED'))
OR EXISTS(SELECT 1 FROM public.ta_tt_full_loop_control_r1 WHERE enabled)
OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND day_handled<daily_limit-3)
OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND handled_steps<max_total_steps-3)
OR NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='public.time_logs'::regclass AND tgname='trg_ta_pattern_gf_punch_capture_v616gf' AND tgenabled='O')
OR NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='public.ta_attendance_calculations'::regclass AND tgname='trg_zz_ta_calc_absence_v664' AND tgenabled='O') THEN RAISE EXCEPTION 'R30F_WORKER_OR_GUARD'; END IF;
LOCK TABLE public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.reprocessing_review_r1 IN SHARE ROW EXCLUSIVE MODE NOWAIT;
LOCK TABLE public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,ta_uta_prod_private.reprocessing_worklist_r1,public.ta_time_csv_import_batches,ta_uta_prod_private.r90_csv_endpoint_receipts,public.ta_time_correction_requests IN SHARE MODE NOWAIT;
IF EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts WHERE emp_code=e AND punch_date BETWEEN d-1 AND d+2) OR EXISTS(SELECT 1 FROM public.ta_time_correction_requests WHERE emp_code=e AND work_date BETWEEN d-2 AND d+2) OR EXISTS(SELECT 1 FROM public.ta_attendance_certifications WHERE emp_code=e AND work_date BETWEEN d-2 AND d+2) OR EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date BETWEEN d-1 AND d+2) OR (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(d-1,d+2))<>4 THEN RAISE EXCEPTION 'R119_SOURCE_OR_CONTEXT_GUARD'; END IF;
IF EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE status IN('AVAILABLE','PARTIAL') AND expires_on<current_date) THEN RAISE EXCEPTION 'R30F_CREDIT_EXPIRY'; END IF;
IF EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=e AND l.raw_data->>'work_date'=d::text AND l.source_file IN('TEXTTIME_R30F_PILOT','TEXTTIME_R30F_RECOVERY')) THEN RETURN jsonb_build_object('status','ALREADY_RECOVERED_REVIEW_ONLY','new_punches',0,'work_date',d); END IF;
IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.reprocessing_review_r1 r JOIN ta_uta_prod_private.reprocessing_worklist_r1 w USING(emp_code,work_date) WHERE r.emp_code=e AND r.work_date=d AND r.reviewed_at=statement_timestamp() AND r.event_capture_token=w.event_capture_token AND r.review_route='REVIEW_PAIR_MISSING_LOGS' AND r.evidence->>'write_authorized'='false') THEN RETURN jsonb_build_object('status','HOLD_FRESH_BATCH_REVIEW','new_punches',0); END IF;
SELECT evidence INTO j FROM ta_uta_prod_private.reprocessing_review_r1 WHERE emp_code=e AND work_date=d;
ci:=(j->'matcher_target'->>'actual_in')::timestamp; co:=(j->'matcher_target'->>'actual_out')::timestamp; ps:=(j->'matcher_target'->>'starts')::timestamp; pe:=(j->'matcher_target'->>'ends')::timestamp;
IF coalesce(j->'route_result'->'evaluation'->>'candidate_status','') NOT IN('NORMAL','LATE','EARLY_LEAVE','ABSENT') OR j->'route_result'->'evaluation'->>'intent' IS DISTINCT FROM 'LATEST_PAIR_REVIEW'
OR j->'matcher_target'->>'endpoint_shape' IS DISTINCT FROM 'PAIR' OR j->'matcher_target'->'review_reasons' IS DISTINCT FROM '[]'::jsonb
OR j->>'window_log_n' IS DISTINCT FROM '0' OR j->>'in_n' IS DISTINCT FROM '1' OR j->>'out_n' IS DISTINCT FROM '1'
OR jsonb_array_length(j->'matcher_target'->'in_source_ids') IS DISTINCT FROM 1 OR jsonb_array_length(j->'matcher_target'->'out_source_ids') IS DISTINCT FROM 1
OR ci IS NULL OR co IS NULL OR ps IS NULL OR pe IS NULL OR ci::date<>d OR co::date<>d+1 OR ps::date<>d OR pe::date<>d+1 OR ci<ps-interval '3 hours' OR ci>ps+interval '3 hours' OR co<pe-interval '3 hours' OR co>pe+interval '3 hours' OR co-greatest(ci,ps)<interval '5 hours'
-- R119 narrowly aligns the review classification with live V6.14.55: 0 < late < 1 minute is not LATE.
OR ci<=ps OR extract(epoch FROM(ci-ps))>=60 OR round(extract(epoch FROM(ci-ps))/60,2)>=1 OR co<pe
OR j->'route_result'->'evaluation'->>'candidate_status' IS DISTINCT FROM 'NORMAL'
OR ps::time<>time '19:30' OR pe::time NOT IN(time '04:30',time '05:00')
OR j->'context'->1->>'shift_code' NOT IN('S134','S135') OR j->'context'->1->>'is_night' IS DISTINCT FROM 'true'
OR NOT coalesce(public._ta_missing_punch_hold_r28b(e,d+2),false)
OR coalesce(public._ta_employee_resign_date_v61529f14(e),'infinity'::date)<d+2
OR (statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date<=d+1
OR co> (statement_timestamp() AT TIME ZONE 'Asia/Bangkok') OR pe+interval '3 hours'>(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')
OR NOT coalesce(public._ta_missing_punch_hold_r28b(e,d),false) OR NOT coalesce(public._ta_missing_punch_hold_r28b(e,d-1),false) OR NOT coalesce(public._ta_missing_punch_hold_r28b(e,d+1),false)
OR public._ta_employee_start_date_v61529f9(e) IS NULL OR public._ta_employee_start_date_v61529f9(e)>d-1 OR coalesce(public._ta_employee_resign_date_v61529f14(e),'infinity'::date)<d+1
-- R30F_NOV: only unambiguous regular day-shift pairs; old MISSING_BOTH is not final coverage proof.
OR jsonb_array_length(j->'context') IS DISTINCT FROM 3
OR EXISTS(SELECT 1 FROM jsonb_array_elements(j->'context') c WHERE coalesce(c->>'shift_code','') NOT IN('S134','S135','OS134','OS135','OFF') OR (c->>'is_workday'='true' AND c->>'is_night' IS DISTINCT FROM 'true'))
OR EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=e AND l.inout_date+l.inout_time BETWEEN ps-interval '6 hours' AND pe+interval '8 hours')
OR EXISTS(SELECT 1 FROM public.attendance_workday l WHERE public.normalize_emp_code(l.emp_code)=e AND l.work_date=d AND (l.first_in IS NOT NULL OR l.last_out IS NOT NULL OR l.actual_in_at IS NOT NULL OR l.actual_out_at IS NOT NULL))
OR EXISTS(SELECT 1 FROM public.attendance_workday aw WHERE public.normalize_emp_code(aw.emp_code)=e AND aw.work_date IN(d-1,d+1) AND (
 (aw.first_in IS NULL)<>(aw.last_out IS NULL) OR
 (aw.first_in IS NULL AND (aw.actual_in_at IS NOT NULL OR aw.actual_out_at IS NOT NULL)) OR
 (aw.first_in IS NOT NULL AND (aw.source_in_date IS DISTINCT FROM aw.work_date OR aw.source_out_date IS DISTINCT FROM aw.work_date+1 OR aw.source_in_date+aw.first_in>=aw.source_out_date+aw.last_out OR
 NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=e AND l.normalized_mode='IN' AND l.inout_date=aw.source_in_date AND l.inout_time=aw.first_in) OR
 NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=e AND l.normalized_mode='OUT' AND l.inout_date=aw.source_out_date AND l.inout_time=aw.last_out)))))

OR EXISTS(SELECT 1 FROM public.ta_attendance_calculations c WHERE public.normalize_emp_code(c.emp_code)=e AND c.work_date BETWEEN d-2 AND d+2 AND (c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL))
OR (SELECT count(*) FROM public.ta_attendance_calculations c WHERE public.normalize_emp_code(c.emp_code)=e AND c.work_date=d AND ((c.calculation_status='ABSENT' AND c.absence_reason='MISSING_BOTH' AND c.absence_minutes=c.planned_paid_minutes AND c.absence_minutes>0) OR (c.calculation_status='COVERAGE_UNKNOWN' AND c.absence_minutes=0 AND c.absence_reason IS NULL)) AND c.expected_day=1 AND c.paid_work_minutes=0 AND c.actual_elapsed_minutes=0 AND c.certificate_id IS NULL AND c.time_correction_request_id IS NULL AND c.planned_start_at=ps AND c.planned_end_at=pe)<>1
OR EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=e AND g.work_date BETWEEN d-1 AND d+2 AND (g.status IS DISTINCT FROM 'PROCESSED' OR g.processed_source_at IS NULL OR g.processed_source_at<g.last_source_at))
OR EXISTS(SELECT 1 FROM jsonb_array_elements(j->'context') x WHERE x->>'is_workday'='true' AND ((x->>'starts')::time<>time '19:30' OR (x->>'ends')::time NOT IN(time '04:30',time '05:00')))
THEN RETURN jsonb_build_object('status','HOLD_STRICT_CANDIDATE','new_punches',0,'work_date',d); END IF;
SELECT count(*),min(r.id) INTO n,a FROM public.ta_texttime_raw_punches_v616gm02 r JOIN public.ta_texttime_import_batches_v616gm02 b ON b.id=r.batch_id AND b.source='EMAIL' JOIN public.ta_texttime_auto_queue_v616gm06b q ON q.batch_id=b.id AND q.status='COMPLETED' JOIN ta_uta_prod_private.intake_receipts_r1 i ON i.batch_id=b.id AND i.source_kind='TEXTTIME' WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=ci AND 'TEXTTIME:'||r.batch_id::text||':'||r.id::text=j->'matcher_target'->'in_source_ids'->>0;
IF n<>1 THEN RAISE EXCEPTION 'R30F_IN_PROVENANCE'; END IF;
SELECT count(*),min(r.id) INTO n,b FROM public.ta_texttime_raw_punches_v616gm02 r JOIN public.ta_texttime_import_batches_v616gm02 b ON b.id=r.batch_id AND b.source='EMAIL' JOIN public.ta_texttime_auto_queue_v616gm06b q ON q.batch_id=b.id AND q.status='COMPLETED' JOIN ta_uta_prod_private.intake_receipts_r1 i ON i.batch_id=b.id AND i.source_kind='TEXTTIME' WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=co AND 'TEXTTIME:'||r.batch_id::text||':'||r.id::text=j->'matcher_target'->'out_source_ids'->>0;
IF n<>1 OR a=b THEN RAISE EXCEPTION 'R30F_OUT_PROVENANCE'; END IF;
h:=public._ta_pattern_ge_neighbor_hash_v616ge(e,d);
SELECT md5(coalesce(jsonb_agg(to_jsonb(c) ORDER BY to_jsonb(c)::text)::text,'[]')) INTO credits FROM public.ta_comp_off_credits c;
INSERT INTO public.time_logs(emp_code,inout_date,inout_time,inout_mode,verify_mode,reader_name,remarks,source_sheet,source_file,source_row_no,raw_data,source_hash)
SELECT e,x.ts::date,x.ts::time,x.mode,'TEXTTIME_R30F','TEXTTIME_EMAIL','Guarded cross-midnight bulk recovery','TEXTTIME','TEXTTIME_R30F_RECOVERY',r.line_no,jsonb_build_object('integration_stage','R30G_NIGHT_BULK','batch_id',r.batch_id,'raw_punch_id',r.id,'work_date',d,'source_coverage_verified',false,'recovery_version','R119','late_policy','SUBMINUTE_NOT_LATE'),'TEXTTIME_R30F:'||md5(e||'|'||d::text||'|'||x.mode||'|'||r.id::text)
FROM (VALUES(a,ci,'IN'),(b,co,'OUT')) x(id,ts,mode) JOIN public.ta_texttime_raw_punches_v616gm02 r ON r.id=x.id;
GET DIAGNOSTICS n=ROW_COUNT;
IF n<>2 OR (SELECT count(*) FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=e AND ((l.normalized_mode='IN' AND l.inout_date=ci::date AND l.inout_time=ci::time) OR (l.normalized_mode='OUT' AND l.inout_date=co::date AND l.inout_time=co::time)))<>2 THEN RAISE EXCEPTION 'R30F_INSERT_PARITY'; END IF;
IF (SELECT count(*) FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=e AND g.work_date IN(d-1,d,d+1) AND g.status='PENDING' AND g.last_source_at>=now0)<>3 THEN RAISE EXCEPTION 'R30F_CAPTURE_PARITY'; END IF;
v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,ARRAY[e]::text[]);
IF v->>'recalculated' IS DISTINCT FROM 'true' OR v->>'attendance_workday_rebuilt' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'R30F_REBUILD_FAILED'; END IF;
IF (SELECT count(*) FROM public.attendance_workday a WHERE public.normalize_emp_code(a.emp_code)=e AND a.work_date=d AND a.source_in_date+a.first_in=ci AND a.source_out_date+a.last_out=co)<>1 THEN RAISE EXCEPTION 'R30F_ENDPOINT_PARITY'; END IF;
exp_ot:=round(greatest(0,extract(epoch FROM(co-pe))/60),2); exp_regular:=round(round(extract(epoch FROM(co-greatest(ci,ps)))/60-60,2)-greatest(0,extract(epoch FROM(co-pe))/60),2); exp_status:=CASE WHEN round(extract(epoch FROM(ci-ps))/60,2)>=30 THEN 'ABSENT' WHEN round(extract(epoch FROM(ci-ps))/60,2)>=1 THEN 'LATE' WHEN co<pe THEN 'EARLY_LEAVE' WHEN co>pe THEN 'OVERTIME' ELSE 'NORMAL' END;
IF (SELECT count(*) FROM public.ta_attendance_calculations c WHERE public.normalize_emp_code(c.emp_code)=e AND c.work_date=d AND c.calculation_status=exp_status AND c.expected_day=1 AND c.planned_start_at=ps AND c.planned_end_at=pe AND abs(c.paid_work_minutes-c.regular_minutes-c.overtime_minutes)<=0.01 AND coalesce(c.absence_minutes,0)=CASE WHEN exp_status='ABSENT' THEN round(extract(epoch FROM(ci-ps))/60,2) ELSE 0 END AND c.late_minutes=round(greatest(0,extract(epoch FROM(ci-ps))/60),2) AND c.early_leave_minutes=round(greatest(0,extract(epoch FROM(pe-co))/60),2) AND abs(c.regular_minutes-exp_regular)<=0.01 AND abs(c.overtime_minutes-exp_ot)<=0.01 AND c.paid_work_minutes=round(extract(epoch FROM(co-greatest(ci,ps)))/60-60,2) AND c.absence_reason IS NULL)<>1 THEN RAISE EXCEPTION 'R30F_METRICS_PARITY'; END IF;
IF public._ta_pattern_ge_neighbor_hash_v616ge(e,d) IS DISTINCT FROM h OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(c) ORDER BY to_jsonb(c)::text)::text,'[]')) FROM public.ta_comp_off_credits c) IS DISTINCT FROM credits THEN RAISE EXCEPTION 'R30F_NEIGHBOR_OR_CREDIT_CHANGED'; END IF;
IF NOT EXISTS(SELECT 1 FROM public.ta_attendance_segment_results s WHERE public.normalize_emp_code(s.emp_code)=e AND s.work_date=d) THEN RAISE EXCEPTION 'R30F_SEGMENT_MISSING'; END IF;
RETURN jsonb_build_object('status','RECOVERED','work_date',d,'new_punches',2,'regular_minutes',exp_regular,'overtime_minutes',exp_ot,'endpoint_parity',true,'neighbor_snapshot_unchanged',true,'source_coverage_verified',false,'finalization_authorized',false);
END $function$
;
CREATE FUNCTION ta_uta_prod_private.recover_blank_night_subminute_r119(p_emp text, p_day date, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
declare e text:=public.normalize_emp_code(p_emp);d date:=p_day;r jsonb;j jsonb;v jsonb;rep jsonb;h text;ch text;ps timestamp;pe timestamp;st text;msg text; prev jsonb;nxt jsonb;prev_after jsonb;nxt_after jsonb; ci timestamp;co timestamp; nd date; old_state jsonb; new_state jsonb;
begin
if current_user<>'postgres' or p_preview is null then raise exception 'R75_OWNER';end if;
if d is null or d<date '2026-12-02' or d>least(date '2026-12-30',(now() at time zone 'Asia/Bangkok')::date-2) then return jsonb_build_object('status','HOLD_DATE');end if;
if not pg_try_advisory_xact_lock(616,1606) or not pg_try_advisory_xact_lock(616,1601) then return jsonb_build_object('status','BUSY_NO_CHANGES');end if;
if md5(pg_get_functiondef('ta_uta_prod_private.recover_blank_night_r91d(text,date,boolean)'::regprocedure)) IS DISTINCT FROM '2a9427ec570cb075d20a9095c4fc21bb' or ta_uta_prod_private.assert_baseline_r1()<>14 or md5(pg_get_functiondef('ta_uta_prod_private.recover_night_pair_r30i(text,date)'::regprocedure))<>'6d13cdeb9dd64167574993bba75ab115' or md5(pg_get_functiondef('ta_uta_prod_private.review_batch_r30h(text[],date)'::regprocedure))<>'d9be9e69b9b6d6d2b3119b2d8c51089e' then return jsonb_build_object('status','STOP_BASELINE_CHANGED','baseline',ta_uta_prod_private.assert_baseline_r1(),'night_hash',md5(pg_get_functiondef('ta_uta_prod_private.recover_night_pair_r30i(text,date)'::regprocedure)),'review_hash',md5(pg_get_functiondef('ta_uta_prod_private.review_batch_r30h(text[],date)'::regprocedure)),'search_path',current_setting('search_path'));end if;
if (clock_timestamp() at time zone 'Asia/Bangkok')::time between time '20:45' and time '21:40' or exists(select 1 from ta_uta_prod_private.r75b_night_audit a where a.emp_code=e and a.work_date=d and a.status<>'HOLD') or not exists(select 1 from public.ta_pattern_gi_control_v616gi where id=1 and is_enabled and daily_limit-day_handled>=100) or not exists(select 1 from public.ta_pattern_gf_control_v616gf where id=1 and is_enabled and max_total_steps-handled_steps>=100) or not exists(select 1 from ta_uta_prod_private.r44b4_control where singleton and enabled) or exists(select 1 from public.ta_texttime_auto_queue_v616gm06b where status<>'COMPLETED') or exists(select 1 from public.ta_attendance_rebuild_tasks where status='RUNNING') then return jsonb_build_object('status','YIELD_WORKER');end if;
lock table public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.reprocessing_review_r1 in share row exclusive mode nowait;
lock table public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,ta_uta_prod_private.reprocessing_worklist_r1,public.ta_time_csv_import_batches,ta_uta_prod_private.r90_csv_endpoint_receipts,public.ta_time_correction_requests in share mode nowait;
if not exists(select 1 from ta_uta_prod_private.r75b_night_audit a where a.emp_code=e and a.work_date=d and a.status='HOLD' and a.detail->>'status'='HOLD_WRITER') then return jsonb_build_object('status','HOLD_R119_SCOPE'); end if;
if exists(select 1 from public.ta_texttime_auto_queue_v616gm06b where status is distinct from 'COMPLETED') or exists(select 1 from public.ta_time_csv_import_batches where status='PROCESSING') or exists(select 1 from ta_uta_prod_private.r90_csv_endpoint_receipts where emp_code=e and punch_date between d-1 and d+2) or exists(select 1 from public.ta_time_correction_requests where emp_code=e and work_date between d-2 and d+2) or exists(select 1 from public.ta_attendance_certifications where emp_code=e and work_date between d-2 and d+2) or exists(select 1 from public.holidays where holiday_date between d-1 and d+2) or (select count(*) from ta_uta_prod_private.r93_verified_exports(d-1,d+2))<>4 then return jsonb_build_object('status','HOLD_R119_SOURCE_OR_CONTEXT');end if;
if exists(select 1 from generate_series(-1,2) g(i) where public._ta_missing_punch_hold_r28b(e,d+g.i) is distinct from true) or (select count(*) from public.attendance_workday a join public.ta_attendance_calculations c using(emp_code,work_date) where a.emp_code=e and a.work_date=d and a.first_in is null and a.last_out is null and a.actual_in_at is null and a.actual_out_at is null and a.source_in_date is null and a.source_out_date is null and a.locked_at is null and a.confirmed_at is null and c.expected_day=1 and c.day_type='WORKDAY' and c.calculation_status='COVERAGE_UNKNOWN' and c.paid_work_minutes=0 and c.payable_minutes=0 and c.actual_elapsed_minutes=0 and c.absence_minutes=0 and c.absence_reason is null and c.certificate_id is null and c.time_correction_request_id is null and c.leave_request_id is null and c.segment_count=1 and c.planned_start_at=d+time '19:30' and c.planned_end_at in(d+1+time '04:30',d+1+time '05:00'))<>1
or (select count(*) from public.ta_attendance_segment_results s where s.emp_code=e and s.work_date=d)<>1
or not exists(select 1 from public.ta_attendance_segment_results s where s.emp_code=e and s.work_date=d and s.segment_type='WORK' and s.actual_start_at is null and s.actual_end_at is null and s.actual_overlap_minutes=0)
or exists(select 1 from public.attendance_workday a where a.emp_code=e and a.work_date between d-1 and d+2 and (a.confirmed_at is not null or a.locked_at is not null))
or exists(select 1 from public.ta_attendance_calculations c where c.emp_code=e and c.work_date between d-1 and d+2 and (c.certificate_id is not null or c.time_correction_request_id is not null or c.leave_request_id is not null))
or exists(select 1 from public.ta_leave_requests l join public.ta_leave_request_days ld on ld.request_id=l.id where l.emp_code=e and ld.leave_date between d-1 and d+2)
or exists(select 1 from public.ta_master_schedule_outbox_m02j m where m.emp_code=e and m.work_date between d-1 and d+2 and m.dispatched_at is null)
or exists(select 1 from public.ta_time_csv_import_batches b where b.status='PROCESSING') or exists(select 1 from public.ta_comp_off_credits a where a.emp_code=e and a.earned_from_date between d-1 and d+2) or exists(select 1 from public.ta_pattern_gf_punch_days_v616gf a where a.emp_code=e and a.work_date between d-1 and d+2 and (a.status<>'PROCESSED' or a.processed_source_at<a.last_source_at or a.processed_source_at is null)) then return jsonb_build_object('status','HOLD_CONTEXT');end if;
begin
r:=ta_uta_prod_private.review_batch_r30h(array[e],d);
if r->'routes'->>'REVIEW_PAIR_MISSING_LOGS' is distinct from '1' then rep:=jsonb_build_object('status','HOLD_REVIEW','review',r);raise exception using errcode='ZX075',message='ROLLBACK';end if;
select evidence into strict j from ta_uta_prod_private.reprocessing_review_r1 where emp_code=e and work_date=d;
ps:=(j->'matcher_target'->>'starts')::timestamp;pe:=(j->'matcher_target'->>'ends')::timestamp;
if j->'context'->1->>'shift_code' not in('S134','S135') or ps::time<>time '19:30' or pe::time not in(time '04:30',time '05:00') or exists(select 1 from public.time_logs l where public.normalize_emp_code(l.emp_code)=e and l.inout_date+l.inout_time between ps-interval '6 hours' and pe+interval '8 hours') then rep:=jsonb_build_object('status','HOLD_NIGHT_CONTEXT');raise exception using errcode='ZX075',message='ROLLBACK';end if;
prev:=ta_uta_prod_private.business_snapshot_r46(e,d-1)-'logs';nxt:=ta_uta_prod_private.business_snapshot_r46(e,d+1)-'logs';
ci:=(j->'matcher_target'->>'actual_in')::timestamp;co:=(j->'matcher_target'->>'actual_out')::timestamp;
h:=public._ta_pattern_ge_neighbor_hash_v616ge(e,d);
select md5(coalesce(jsonb_agg(to_jsonb(c) order by c.id)::text,'[]')) into ch from public.ta_comp_off_credits c;
v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,array[e]);
if v->>'recalculated' is distinct from 'true' or not exists(select 1 from public.attendance_workday a join public.ta_attendance_calculations c using(emp_code,work_date) where a.emp_code=e and a.work_date=d and a.first_in is null and a.last_out is null and a.locked_at is null and c.expected_day=1 and c.calculation_status='COVERAGE_UNKNOWN' and c.paid_work_minutes=0 and c.absence_minutes=0 and c.planned_start_at=ps and c.planned_end_at=pe) or public._ta_pattern_ge_neighbor_hash_v616ge(e,d) is distinct from h or (select md5(coalesce(jsonb_agg(to_jsonb(c) order by c.id)::text,'[]')) from public.ta_comp_off_credits c) is distinct from ch then
rep:=jsonb_build_object('status','HOLD_SEED_PARITY','rebuild',v->>'recalculated','planned_start',ps,'planned_end',pe,'calc',(select jsonb_build_object('status',c.calculation_status,'start',c.planned_start_at,'end',c.planned_end_at,'expected',c.expected_day,'paid',c.paid_work_minutes,'absence',c.absence_minutes) from public.ta_attendance_calculations c where c.emp_code=e and c.work_date=d));raise exception using errcode='ZX075',message='ROLLBACK';end if;
r:=ta_uta_prod_private.recover_night_pair_subminute_r119(e,d);
if r->>'status' is distinct from 'RECOVERED' then rep:=jsonb_build_object('status','HOLD_WRITER','writer',r);raise exception using errcode='ZX075',message='ROLLBACK';end if;
foreach nd in array array[d-1,d+1] loop
old_state:=case when nd=d-1 then prev else nxt end;
v:=public._ta_rebuild_recalculate_schedule_v616ba(nd,nd,array[e]);
new_state:=ta_uta_prod_private.business_snapshot_r46(e,nd)-'logs';
if v->>'recalculated' is distinct from 'true' or (old_state is distinct from new_state and not (old_state=jsonb_build_object('workday','[]'::jsonb,'calc','[]'::jsonb,'segments','[]'::jsonb) and exists(select 1 from public.attendance_workday a join public.ta_attendance_calculations c using(emp_code,work_date) where a.emp_code=e and a.work_date=nd and a.first_in is null and a.last_out is null and a.actual_in_at is null and a.actual_out_at is null and a.locked_at is null and c.expected_day=1 and c.calculation_status='COVERAGE_UNKNOWN' and c.paid_work_minutes=0 and c.absence_minutes=0 and c.comp_off_earned=false))) then rep:=jsonb_build_object('status','HOLD_NEIGHBOR_PARITY','neighbor',nd,'recalculated',v->>'recalculated','new_calc',(select jsonb_build_object('status',c.calculation_status,'paid',c.paid_work_minutes,'absence',c.absence_minutes) from public.ta_attendance_calculations c where c.emp_code=e and c.work_date=nd));raise exception using errcode='ZX075',message='ROLLBACK';end if;
end loop;
v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,array[e]);
if v->>'recalculated' is distinct from 'true' or not exists(select 1 from public.attendance_workday a join public.ta_attendance_calculations c using(emp_code,work_date) where a.emp_code=e and a.work_date=d and a.source_in_date+a.first_in=ci and a.source_out_date+a.last_out=co and c.expected_day=1 and c.regular_minutes=(r->>'regular_minutes')::numeric and c.overtime_minutes=(r->>'overtime_minutes')::numeric and c.absence_minutes=0) or (select md5(coalesce(jsonb_agg(to_jsonb(c) order by c.id)::text,'[]')) from public.ta_comp_off_credits c) is distinct from ch then rep:=jsonb_build_object('status','HOLD_FINAL_TARGET_PARITY');raise exception using errcode='ZX075',message='ROLLBACK';end if;
rep:=jsonb_build_object('status',case when p_preview then 'PREVIEW_ROLLED_BACK' else 'COMMITTED' end,'seed_pass',true,'recovery_lane','R119_NIGHT_SUBMINUTE','late_policy','SUBMINUTE_NOT_LATE','writer',r,'in',ci,'out',co,'neighbor_parity',true,'previous_hash',jsonb_hash_extended(ta_uta_prod_private.business_snapshot_r46(e,d-1)-'logs',0)::text,'next_hash',jsonb_hash_extended(ta_uta_prod_private.business_snapshot_r46(e,d+1)-'logs',0)::text,'committed_changes',case when p_preview then 0 else 1 end,'target_hash',jsonb_hash_extended(ta_uta_prod_private.business_snapshot_r46(e,d)-'logs',0)::text,'credit_hash',(select md5(coalesce(jsonb_agg(to_jsonb(c) order by c.id)::text,'[]')) from public.ta_comp_off_credits c where c.emp_code=e));
if p_preview then raise exception using errcode='ZX075',message='ROLLBACK';end if;
insert into ta_uta_prod_private.r75b_night_audit(emp_code,work_date,status,detail) values(e,d,'PENDING_POSTCHECK',rep) on conflict(emp_code,work_date) do update set status=excluded.status,detail=excluded.detail,attempted_at=clock_timestamp(),verified_at=null where r75b_night_audit.status='HOLD';
if not found then raise exception 'R75B_AUDIT_CONFLICT';end if;return rep;
exception when sqlstate 'ZX075' then return rep;when others then get stacked diagnostics st=returned_sqlstate,msg=message_text;return jsonb_build_object('status','HOLD_ROLLED_BACK','sqlstate',st,'reason',left(msg,150),'committed_changes',0);end;
exception when lock_not_available then return jsonb_build_object('status','BUSY_NO_CHANGES');
end $function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.recover_night_pair_subminute_r119(text,date) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION ta_uta_prod_private.recover_blank_night_subminute_r119(text,date,boolean) FROM PUBLIC,anon,authenticated,service_role;

DO $acl$
DECLARE f regprocedure;
BEGIN
 FOREACH f IN ARRAY ARRAY['ta_uta_prod_private.recover_night_pair_subminute_r119(text,date)'::regprocedure,'ta_uta_prod_private.recover_blank_night_subminute_r119(text,date,boolean)'::regprocedure] LOOP
 IF EXISTS(SELECT 1 FROM pg_proc WHERE oid=f AND (prosecdef OR proowner<>'postgres'::regrole))
 OR has_function_privilege('anon',f,'EXECUTE') OR has_function_privilege('authenticated',f,'EXECUTE') OR has_function_privilege('service_role',f,'EXECUTE')
 THEN RAISE EXCEPTION 'R119_ACL'; END IF;
 END LOOP;
END $acl$;
