-- TimeClock R206B: genuine weekly-off context materialization for stale orphan calculations.
-- No employee-specific identifiers or fabricated time logs. Existing calculator and protections remain unchanged.
BEGIN;
CREATE TABLE IF NOT EXISTS ta_uta_prod_private.r206b_context_audit (
 emp_code text NOT NULL,work_date date NOT NULL,verified_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 original_calculation jsonb NOT NULL,detail jsonb NOT NULL,PRIMARY KEY(emp_code,work_date)
);
ALTER TABLE ta_uta_prod_private.r206b_context_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ta_uta_prod_private.r206b_context_audit FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.reconcile_stale_offday_r206b(p_emp text,p_day date,p_preview boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO pg_catalog,public SET lock_timeout TO '1s' SET "TimeZone" TO 'UTC'
AS $fn$
DECLARE e text:=public.normalize_emp_code(p_emp);d date:=p_day;t timestamp:=clock_timestamp() AT TIME ZONE 'Asia/Bangkok';z record;offz record;ps timestamp;pe timestamp;h text;h2 text;credits text;logs text;qhash text;sch text;v jsonb;r jsonb;err text;old_calc jsonb;new_calc public.ta_attendance_calculations%rowtype;aw public.attendance_workday%rowtype;n integer;offcode text;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR nullif(e,'') IS NULL OR d IS NULL OR d<greatest(date'2026-12-01',t::date-62) OR d>t::date-2 THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF ta_uta_prod_private.assert_baseline_r1()<>14 OR EXISTS(SELECT 1 FROM (VALUES ('public._ta_refresh_attendance_with_certification_v61139(date,date,text[])','17c0c99365101c084efb96f39014d392'),
('public._ta_refresh_attendance_calc_core_v630(date,date,text[])','e87569855fc6d4edd6ab257df9a092fa'),
('public._ta_expected_workday_v61448(text,date)','5d718ffd213d85d70927a5eeb011ab2a'),
('public._ta_resolve_effective_normal_shift_v61476(text,date)','11736f48874be26f99317aea947ed7ba'),
('public._ta_resolve_work_context_v630(text,date)','9bbd6dce9526a45b8531835f8d77f133'),
('public._ta_pattern_ge_neighbor_hash_v616ge(text,date)','6feed5eb5bde25e6f67b065ed8cd37c4'),
('ta_uta_prod_private.business_snapshot_r46(text,date)','bfa6280fb1cad12863dd6fe5a7e32610'),
('ta_uta_prod_private.r93_verified_exports(date,date)','e54b4e49eb020a414164c0d99dcbb37a')) x(sig,hash) WHERE md5(pg_get_functiondef(to_regprocedure(x.sig))) IS DISTINCT FROM x.hash) THEN RETURN jsonb_build_object('status','STOP_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF t::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status<>'COMPLETED') OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND daily_limit-day_handled>=100) OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND expires_at>clock_timestamp() AND max_total_steps-handled_steps>=100) THEN RETURN jsonb_build_object('status','YIELD_GATE');END IF;
 LOCK TABLE public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_comp_off_credits,public.ta_pattern_gf_punch_days_v616gf,ta_uta_prod_private.r206b_context_audit IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 LOCK TABLE public.time_logs,public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,ta_uta_prod_private.r90_csv_endpoint_receipts,public.ta_time_csv_import_batches,public.ta_time_correction_requests IN SHARE MODE NOWAIT;
 IF NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',d)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=t::date AND p.attendance_certify_deadline>=t::date)
 OR NOT coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d)->>'configured')::boolean,false) OR NOT coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d)->>'allowed')::boolean,false)
 OR public._ta_expected_workday_v61448(e,d) IS DISTINCT FROM 0 OR NOT EXISTS(SELECT 1 FROM public.ta_resolve_employee_work_pattern_v651(e,d) p WHERE extract(dow FROM d)::int=any(p.weekly_off_dows))
 OR (SELECT count(*) FROM public.employees x WHERE public.normalize_emp_code(x."EmployeeId")=e AND x.start_date<=d AND coalesce(x.resign_date,'infinity')>=d)<>1 OR public._ta_is_employee_suspended_v616az(e,d) IS DISTINCT FROM false
 OR EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date=d) OR EXISTS(SELECT 1 FROM public.shift_calendar WHERE emp_code=e AND work_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_daily_work_plans p WHERE p.emp_code=e AND p.work_date=d AND p.status<>'CANCELLED') OR EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments p WHERE p.emp_code=e AND p.work_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_attendance_certifications ce WHERE ce.emp_code=e AND ce.work_date BETWEEN d-2 AND d+2)
 OR EXISTS(SELECT 1 FROM public.ta_time_correction_requests ce WHERE ce.emp_code=e AND ce.work_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_portal_partial_leave_overlays_v61511 ce WHERE ce.emp_code=e AND ce.work_date BETWEEN d-1 AND d+1 AND ce.is_active)
 OR EXISTS(SELECT 1 FROM public.ta_leave_requests l JOIN public.ta_leave_request_days ld ON ld.request_id=l.id WHERE l.emp_code=e AND ld.leave_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date BETWEEN d-1 AND d+1 AND (a.locked_at IS NOT NULL OR a.confirmed_at IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_attendance_calculations c WHERE c.emp_code=e AND c.work_date BETWEEN d-1 AND d+1 AND (c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL OR c.leave_request_id IS NOT NULL OR coalesce(c.leave_units,0)>0))
 OR EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j o WHERE o.emp_code=e AND o.work_date BETWEEN d-1 AND d+1 AND o.dispatched_at IS NULL)
 OR EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE emp_code=e AND earned_from_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 AND (status<>'PROCESSED' OR processed_source_at IS NULL OR processed_source_at<last_source_at))
 THEN RETURN jsonb_build_object('status','HOLD_PROTECTED_CONTEXT');END IF;
 SELECT * INTO z FROM public._ta_resolve_effective_normal_shift_v61476(e,d);
 IF NOT FOUND OR z.is_night_shift IS DISTINCT FROM false OR z.effective_shift_code NOT IN('STD','S043') OR z.shift_start_time<>time'08:30' OR z.shift_end_time NOT IN(time'17:30',time'18:00') OR z.schedule_source NOT IN('EMPLOYEE_DEFAULT_SHIFT','WORK_PATTERN_DEFAULT_SHIFT') OR EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(e,d-1) x WHERE x.is_night_shift) OR EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(e,d+1) x WHERE x.is_night_shift) THEN RETURN jsonb_build_object('status','HOLD_SHIFT');END IF;
 ps:=d+z.shift_start_time;pe:=d+z.shift_end_time;offcode:=CASE z.effective_shift_code WHEN 'STD' THEN 'OSTD' ELSE 'OS043' END;
 SELECT * INTO offz FROM public.shift_master sm WHERE sm.shift_code=offcode AND sm.is_active AND NOT sm.is_workday AND NOT sm.is_night_shift AND sm.start_time=z.shift_start_time AND sm.end_time=z.shift_end_time;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','HOLD_OFFDAY_MASTER');END IF;
 IF (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(d,d+1))<>2
 OR EXISTS(SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 x WHERE public.normalize_emp_code(x.emp_code)=e AND x.parse_status='VALID' AND (x.punch_date+x.punch_time BETWEEN ps-interval'3 hours' AND ps+interval'3 hours' OR x.punch_date+x.punch_time BETWEEN pe-interval'3 hours' AND pe+interval'3 hours'))
 OR EXISTS(SELECT 1 FROM public.time_logs x WHERE x.emp_code=e AND (x.inout_date=d OR x.inout_date+x.inout_time BETWEEN ps-interval'3 hours' AND pe+interval'3 hours'))
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts x WHERE x.emp_code=e AND x.punch_date=d)
 OR EXISTS(SELECT 1 FROM ta_uta_private.raw_rows_v1 x WHERE x.source_kind<>'TEXTTIME' AND x.rejection_reason IS NULL AND x.normalized_punch->>'emp'=e AND (x.normalized_punch->>'stamp')::timestamp::date=d)
 THEN RETURN jsonb_build_object('status','HOLD_SOURCE_OR_WINDOW');END IF;
 IF EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date=d) OR EXISTS(SELECT 1 FROM public.ta_attendance_segment_results WHERE emp_code=e AND work_date=d) THEN RETURN jsonb_build_object('status','HOLD_HAS_TARGET');END IF;
 SELECT to_jsonb(c) INTO old_calc FROM public.ta_attendance_calculations c WHERE c.emp_code=e AND c.work_date=d AND c.expected_day=1 AND c.day_type='WORKDAY' AND c.calculation_status IN('ABSENT','COVERAGE_UNKNOWN') AND c.paid_work_minutes=0 AND c.payable_minutes=0 AND c.actual_elapsed_minutes=0 AND (c.calculation_status='COVERAGE_UNKNOWN' AND c.absence_minutes=0 AND c.absence_reason IS NULL OR c.calculation_status='ABSENT' AND c.absence_reason='MISSING_BOTH');
 IF old_calc IS NULL THEN RETURN jsonb_build_object('status','HOLD_NOT_STALE');END IF;
 h:=public._ta_pattern_ge_neighbor_hash_v616ge(e,d);
 h2:=md5(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text||ta_uta_prod_private.business_snapshot_r46(e,d+2)::text);
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO credits FROM public.ta_comp_off_credits x;
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO logs FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date BETWEEN d-2 AND d+2;
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text,'[]')) INTO qhash FROM public.ta_pattern_gf_punch_days_v616gf x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2;
 SELECT md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')) INTO sch;
 BEGIN
 -- Materialize only the genuine weekly-off context. All punch fields remain NULL.
 INSERT INTO public.attendance_workday(work_date,display_date,emp_code,full_name,position_name,department,pc,area,sub_area,car_team,manager_department,manager_division,first_in,last_out,source_in_date,source_out_date,is_night_shift,expected_day,shift_code,shift_name,shift_start_time,shift_end_time,schedule_source,raw_meta,updated_at)
 SELECT d,to_char(d,'DD/MM/YYYY'),e,coalesce(nullif(to_jsonb(m)->>'full_name',''),nullif(to_jsonb(m)->>'ชื่อ-สกุล ภาษาไทย',''),nullif(to_jsonb(m)->>'FullName','')),coalesce(nullif(to_jsonb(m)->>'position_name',''),nullif(to_jsonb(m)->>'ตำแหน่ง','')),coalesce(nullif(to_jsonb(m)->>'department',''),nullif(to_jsonb(m)->>'หน่วยงาน','')),coalesce(nullif(to_jsonb(m)->>'pc',''),nullif(to_jsonb(m)->>'PC','')),coalesce(nullif(to_jsonb(m)->>'area',''),nullif(to_jsonb(m)->>'zone',''),nullif(to_jsonb(m)->>'พื้นที่','')),coalesce(nullif(to_jsonb(m)->>'sub_area',''),nullif(to_jsonb(m)->>'พื้นที่ย่อย','')),coalesce(nullif(to_jsonb(m)->>'car_team',''),nullif(to_jsonb(m)->>'ทีมรถ','')),coalesce(nullif(to_jsonb(m)->>'manager_department',''),nullif(to_jsonb(m)->>'ผู้บริหารระดับแผนก','')),coalesce(nullif(to_jsonb(m)->>'manager_division',''),nullif(to_jsonb(m)->>'ผู้บริหารระดับฝ่าย','')),NULL,NULL,NULL,NULL,false,0,offcode,offz.shift_name,offz.start_time,offz.end_time,z.schedule_source,jsonb_build_object('r206b_schedule_context_only',true,'source_exports_verified',true,'capture_window_hours',3,'no_punch_created',true,'default_shift_code',z.effective_shift_code),clock_timestamp()
 FROM public.employees m WHERE public.normalize_emp_code(m."EmployeeId")=e AND m.start_date<=d AND coalesce(m.resign_date,'infinity')>=d;
 GET DIAGNOSTICS n=ROW_COUNT;IF n<>1 THEN RAISE EXCEPTION 'R206B_CONTEXT_SCOPE';END IF;
 -- The normal insert trigger invokes the canonical certification-aware calculator.
 SELECT * INTO STRICT aw FROM public.attendance_workday WHERE emp_code=e AND work_date=d;
 SELECT * INTO STRICT new_calc FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d;
 IF new_calc.day_type IS DISTINCT FROM 'WEEKLY_OFF' OR new_calc.expected_day IS DISTINCT FROM 0 OR new_calc.calculation_status IS DISTINCT FROM 'NORMAL' OR new_calc.absence_minutes IS DISTINCT FROM 0 OR new_calc.absence_reason IS NOT NULL OR new_calc.paid_work_minutes IS DISTINCT FROM 0 OR new_calc.payable_minutes IS DISTINCT FROM 0 OR new_calc.comp_off_earned IS DISTINCT FROM false OR new_calc.certificate_id IS NOT NULL OR new_calc.time_correction_request_id IS NOT NULL OR new_calc.leave_request_id IS NOT NULL
 OR aw.first_in IS NOT NULL OR aw.last_out IS NOT NULL OR aw.actual_in_at IS NOT NULL OR aw.actual_out_at IS NOT NULL OR aw.source_in_date IS NOT NULL OR aw.source_out_date IS NOT NULL OR aw.expected_day IS DISTINCT FROM 0 OR aw.locked_at IS NOT NULL OR aw.confirmed_at IS NOT NULL
 OR NOT EXISTS(SELECT 1 FROM public.ta_attendance_detail_view ds WHERE ds.emp_code=e AND ds.work_date=d AND ds.expected_day=0 AND ds.first_in IS NULL AND ds.last_out IS NULL)
 OR EXISTS(SELECT 1 FROM public.ta_attendance_segment_results s WHERE s.emp_code=e AND s.work_date=d AND (s.actual_start_at IS NOT NULL OR s.actual_end_at IS NOT NULL OR s.actual_overlap_minutes<>0))
 OR public._ta_pattern_ge_neighbor_hash_v616ge(e,d) IS DISTINCT FROM h OR md5(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text||ta_uta_prod_private.business_snapshot_r46(e,d+2)::text) IS DISTINCT FROM h2
 OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x) IS DISTINCT FROM credits
 OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date BETWEEN d-2 AND d+2) IS DISTINCT FROM logs
 OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text,'[]')) FROM public.ta_pattern_gf_punch_days_v616gf x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2) IS DISTINCT FROM qhash
 OR md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')) IS DISTINCT FROM sch
 THEN RAISE EXCEPTION 'R206B_PARITY status:% day:% expected:% aw:% paid:%',new_calc.calculation_status,new_calc.day_type,new_calc.expected_day,aw.expected_day,new_calc.payable_minutes;END IF;
 r:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ROLLED_BACK' ELSE 'COMMITTED' END,'work_date',d,'old_status',old_calc->>'calculation_status','new_status',new_calc.calculation_status,'day_type',new_calc.day_type,'expected_day',new_calc.expected_day,'neighbor_unchanged',true,'target_verified',true,'source_unchanged',true,'schedule_unchanged',true,'no_punch_created',true);
 INSERT INTO ta_uta_prod_private.r206b_context_audit(emp_code,work_date,original_calculation,detail) VALUES(e,d,old_calc,r) ON CONFLICT(emp_code,work_date) DO UPDATE SET original_calculation=excluded.original_calculation,detail=excluded.detail,verified_at=clock_timestamp();
 IF p_preview THEN RAISE EXCEPTION USING ERRCODE='ZX206',MESSAGE='PREVIEW';END IF;
 RETURN r;
 EXCEPTION WHEN SQLSTATE 'ZX206' THEN RETURN r; WHEN OTHERS THEN GET STACKED DIAGNOSTICS err=MESSAGE_TEXT;RETURN jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,250),'sqlstate',SQLSTATE);END;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END $fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.reconcile_stale_offday_r206b(text,date,boolean) FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE IF NOT EXISTS ta_uta_prod_private.r206b_route_state(
 emp_code text NOT NULL,work_date date NOT NULL,source_at timestamptz,checked_at timestamptz NOT NULL DEFAULT clock_timestamp(),result jsonb NOT NULL,PRIMARY KEY(emp_code,work_date)
);
ALTER TABLE ta_uta_prod_private.r206b_route_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ta_uta_prod_private.r206b_route_state FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_stale_offday_r206b(p_preview boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO pg_catalog,public SET lock_timeout TO '1s' SET statement_timeout TO '35s'
AS $fn$
DECLARE d date:=(clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::date;k record;r jsonb;s text;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.reconcile_stale_offday_r206b(text,date,boolean)'::regprocedure)) IS DISTINCT FROM '9855240208f63f978ef5ef7d62d3f29b' THEN RETURN jsonb_build_object('status','STOP_R206B_BASELINE');END IF;
 IF (clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status<>'COMPLETED') OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND bangkok_day=d AND daily_limit-day_handled>=100) OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND expires_at>clock_timestamp() AND max_total_steps-handled_steps>=100) THEN RETURN jsonb_build_object('status','YIELD_GATE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 WITH orphan AS MATERIALIZED(
 SELECT c.emp_code,c.work_date,c.calculated_at FROM public.ta_attendance_calculations c
 LEFT JOIN ta_uta_prod_private.r206b_route_state q USING(emp_code,work_date)
 WHERE c.work_date BETWEEN greatest(date'2026-12-01',d-62) AND d-2 AND c.day_type='WORKDAY' AND c.expected_day=1 AND c.calculation_status IN('ABSENT','COVERAGE_UNKNOWN') AND c.actual_elapsed_minutes=0 AND c.paid_work_minutes=0 AND c.payable_minutes=0 AND c.certificate_id IS NULL AND c.time_correction_request_id IS NULL AND c.leave_request_id IS NULL
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=c.emp_code AND a.work_date=c.work_date)
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_segment_results a WHERE a.emp_code=c.emp_code AND a.work_date=c.work_date)
 AND (q.emp_code IS NULL OR q.source_at IS DISTINCT FROM c.calculated_at OR q.checked_at<clock_timestamp()-interval'30 min')
 )
 SELECT o.* INTO k FROM orphan o
 CROSS JOIN LATERAL public._ta_resolve_effective_normal_shift_v61476(o.emp_code,o.work_date) z
 WHERE z.effective_shift_code IN('STD','S043') AND NOT z.is_night_shift AND public._ta_expected_workday_v61448(o.emp_code,o.work_date)=0
 AND EXISTS(SELECT 1 FROM public.ta_resolve_employee_work_pattern_v651(o.emp_code,o.work_date) p WHERE extract(dow FROM o.work_date)::int=any(p.weekly_off_dows))
 ORDER BY o.work_date,o.emp_code LIMIT 1;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','NO_STALE_OFFDAY_CONTEXT');END IF;
 BEGIN
 r:=ta_uta_prod_private.reconcile_stale_offday_r206b(k.emp_code,k.work_date,true);
 IF NOT p_preview AND r->>'status'='PREVIEW_ROLLED_BACK' THEN r:=ta_uta_prod_private.reconcile_stale_offday_r206b(k.emp_code,k.work_date,false);END IF;
 EXCEPTION WHEN OTHERS THEN r:=jsonb_build_object('status','DEFERRED_ERROR','sqlstate',SQLSTATE);END;
 s:=coalesce(r->>'status','HOLD_UNKNOWN');
 IF NOT p_preview AND s NOT IN('BUSY_NO_CHANGES','YIELD_GATE') THEN INSERT INTO ta_uta_prod_private.r206b_route_state(emp_code,work_date,source_at,result,checked_at) VALUES(k.emp_code,k.work_date,k.calculated_at,jsonb_build_object('status',s,'reason',r->'reason','target_verified',r->'target_verified','neighbor_unchanged',r->'neighbor_unchanged'),clock_timestamp()) ON CONFLICT(emp_code,work_date) DO UPDATE SET source_at=excluded.source_at,result=excluded.result,checked_at=excluded.checked_at;END IF;
 RETURN jsonb_build_object('status',s,'attempted',1,'committed',CASE WHEN s='COMMITTED' THEN 1 ELSE 0 END);
END $fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_stale_offday_r206b(boolean) FROM PUBLIC,anon,authenticated,service_role;
DO $migration$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM cron.job WHERE jobname='timeclock_r204_verified_adjacent_context_10min' AND active AND command='SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT ta_uta_prod_private.tick_verified_adjacent_context_r204(false); SELECT ta_uta_prod_private.tick_schedule_outbox_r205(false); SELECT ta_uta_prod_private.tick_orphan_night_r206(false);') THEN RAISE EXCEPTION 'R206B_CRON_BASELINE';END IF;
 PERFORM cron.alter_job((SELECT jobid FROM cron.job WHERE jobname='timeclock_r204_verified_adjacent_context_10min'),command:='SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT ta_uta_prod_private.tick_verified_adjacent_context_r204(false); SELECT ta_uta_prod_private.tick_schedule_outbox_r205(false); SELECT ta_uta_prod_private.tick_orphan_night_r206(false); SELECT ta_uta_prod_private.tick_stale_offday_r206b(false);');
END $migration$;
COMMIT;
