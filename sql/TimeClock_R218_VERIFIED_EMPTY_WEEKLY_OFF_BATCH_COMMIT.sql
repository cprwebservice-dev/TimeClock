-- R218: materialize verified, genuinely empty weekly-off days, without creating any punches.
-- December backlog only. Canonical attendance_workday insert trigger calculates the result.
CREATE OR REPLACE FUNCTION ta_uta_prod_private.reconcile_empty_weekly_off_r218(p_day date,p_limit integer DEFAULT 40,p_preview boolean DEFAULT true,p_emps text[] DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql
SET search_path TO 'pg_catalog','public'
SET "TimeZone" TO 'UTC'
SET lock_timeout TO '1s'
SET statement_timeout TO '50s'
AS $r218$
DECLARE d date:=p_day; t timestamp:=clock_timestamp() AT TIME ZONE 'Asia/Bangkok'; emps text[]; n int; inserted int; good int; h text; h2 text; credits text; logs text; qhash text; sch text; r jsonb; err text;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR d IS NULL OR d<date'2026-12-01' OR d>least(date'2026-12-31',t::date-2) OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 80 THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF ta_uta_prod_private.assert_baseline_r1()<>14 OR EXISTS(SELECT 1 FROM (VALUES
 ('public._ta_attendance_calc_trigger_v630()','33941cf8316b233472661b348e9ff1ce'),
 ('public._ta_stamp_effective_shift_aw_v61476()','abde308e59ddb0abdd247013f6ba86d5'),
 ('public._ta_resolve_work_context_v630(text,date)','9bbd6dce9526a45b8531835f8d77f133'),
 ('public._ta_refresh_attendance_with_certification_v61139(date,date,text[])','17c0c99365101c084efb96f39014d392'),
 ('public._ta_refresh_attendance_calc_core_v630(date,date,text[])','e87569855fc6d4edd6ab257df9a092fa'),
 ('public._ta_expected_workday_v61448(text,date)','5d718ffd213d85d70927a5eeb011ab2a'),
 ('public._ta_resolve_effective_normal_shift_v61476(text,date)','11736f48874be26f99317aea947ed7ba'),
 ('public._ta_missing_punch_hold_r28b(text,date)','101beae960cca0340bbe00c03a2b4e18'),
 ('ta_uta_prod_private.business_snapshot_r46(text,date)','bfa6280fb1cad12863dd6fe5a7e32610'),
 ('ta_uta_prod_private.r93_verified_exports(date,date)','e54b4e49eb020a414164c0d99dcbb37a')
 ) x(sig,hash) WHERE md5(pg_get_functiondef(to_regprocedure(x.sig))) IS DISTINCT FROM x.hash) THEN RETURN jsonb_build_object('status','STOP_BASELINE');END IF;
 IF t::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status<>'COMPLETED') OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN jsonb_build_object('status','YIELD_IMPORT');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 LOCK TABLE public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_comp_off_credits,public.ta_pattern_gf_punch_days_v616gf,ta_uta_prod_private.r206b_context_audit IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 LOCK TABLE public.time_logs,public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,ta_uta_prod_private.r90_csv_endpoint_receipts,public.ta_time_csv_import_batches,public.ta_time_correction_requests IN SHARE MODE NOWAIT;
 IF NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',d)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=t::date AND p.attendance_certify_deadline>=t::date)
 OR NOT coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d)->>'configured')::boolean,false)
 OR NOT coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d)->>'allowed')::boolean,false)
 OR (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(d,d+1))<>2
 OR EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status<>'COMPLETED') OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 THEN RETURN jsonb_build_object('status','HOLD_PERIOD_EXPORT_OR_CONTEXT');END IF;
 WITH master AS MATERIALIZED(
 SELECT public.normalize_emp_code(m."EmployeeId") e FROM public.employees m
 WHERE m.start_date<=d AND coalesce(m.resign_date,'infinity')>=d AND nullif(public.normalize_emp_code(m."EmployeeId"),'') IS NOT NULL AND (p_emps IS NULL OR public.normalize_emp_code(m."EmployeeId")=ANY(p_emps)) GROUP BY 1 HAVING count(*)=1
 ), empty AS MATERIALIZED(
 SELECT m.e FROM master m WHERE
 NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=m.e AND a.work_date=d)
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_calculations a WHERE a.emp_code=m.e AND a.work_date=d)
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_segment_results a WHERE a.emp_code=m.e AND a.work_date=d)
 AND NOT EXISTS(SELECT 1 FROM public.shift_calendar a WHERE a.emp_code=m.e AND a.work_date=d)
 AND NOT EXISTS(SELECT 1 FROM public.ta_daily_work_plans a WHERE a.emp_code=m.e AND a.work_date=d AND a.status<>'CANCELLED')
 AND NOT EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments a WHERE a.emp_code=m.e AND a.work_date=d)
 AND NOT EXISTS(SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 a WHERE public.normalize_emp_code(a.emp_code)=m.e AND a.punch_date=d AND a.parse_status='VALID')
 AND NOT EXISTS(SELECT 1 FROM public.time_logs a WHERE a.emp_code=m.e AND a.inout_date=d)
 AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts a WHERE a.emp_code=m.e AND a.punch_date=d)
 AND NOT EXISTS(SELECT 1 FROM ta_uta_private.raw_rows_v1 a WHERE a.rejection_reason IS NULL AND a.normalized_punch->>'emp'=m.e AND (a.normalized_punch->>'stamp')::timestamp::date=d)
 ), eligible AS MATERIALIZED(
 SELECT m.e FROM empty m
 CROSS JOIN LATERAL public._ta_resolve_effective_normal_shift_v61476(m.e,d) z
 WHERE z.is_night_shift IS FALSE AND z.effective_shift_code IN('STD','S043') AND z.shift_start_time=time'08:30' AND z.shift_end_time=CASE z.effective_shift_code WHEN 'STD' THEN time'18:00' ELSE time'17:30' END AND z.schedule_source IN('EMPLOYEE_DEFAULT_SHIFT','WORK_PATTERN_DEFAULT_SHIFT')
 AND EXISTS(SELECT 1 FROM public.shift_master s WHERE s.shift_code=CASE z.effective_shift_code WHEN 'STD' THEN 'OSTD' ELSE 'OS043' END AND s.is_active AND NOT s.is_workday AND NOT s.is_night_shift AND s.start_time=z.shift_start_time AND s.end_time=z.shift_end_time)
 AND EXISTS(SELECT 1 FROM public.ta_resolve_employee_work_pattern_v651(m.e,d) p WHERE extract(dow FROM d)::int=any(p.weekly_off_dows))
 AND public._ta_expected_workday_v61448(m.e,d)=0
 AND public._ta_is_employee_suspended_v616az(m.e,d) IS FALSE
 AND public._ta_missing_punch_hold_r28b(m.e,d) IS TRUE
 AND NOT EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(m.e,d-1) x WHERE x.is_night_shift)
 AND NOT EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(m.e,d+1) x WHERE x.is_night_shift)
 AND NOT EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(m.e,d) x WHERE x.previous_cross_midnight)
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_certifications a WHERE a.emp_code=m.e AND a.work_date BETWEEN d-2 AND d+2)
 AND NOT EXISTS(SELECT 1 FROM public.ta_time_correction_requests a WHERE a.emp_code=m.e AND a.work_date BETWEEN d-1 AND d+1)
 AND NOT EXISTS(SELECT 1 FROM public.ta_portal_partial_leave_overlays_v61511 a WHERE a.emp_code=m.e AND a.work_date BETWEEN d-1 AND d+1 AND a.is_active)
 AND NOT EXISTS(SELECT 1 FROM public.ta_leave_requests a JOIN public.ta_leave_request_days b ON b.request_id=a.id WHERE a.emp_code=m.e AND b.leave_date BETWEEN d-1 AND d+1)
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=m.e AND a.work_date BETWEEN d-1 AND d+1 AND (a.locked_at IS NOT NULL OR a.confirmed_at IS NOT NULL OR a.source_in_date=d OR a.source_out_date=d))
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_calculations a WHERE a.emp_code=m.e AND a.work_date BETWEEN d-1 AND d+1 AND (a.certificate_id IS NOT NULL OR a.time_correction_request_id IS NOT NULL OR a.leave_request_id IS NOT NULL OR coalesce(a.leave_units,0)>0))
 AND NOT EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j a WHERE a.emp_code=m.e AND a.work_date BETWEEN d-1 AND d+1 AND a.dispatched_at IS NULL)
 AND NOT EXISTS(SELECT 1 FROM public.ta_comp_off_credits a WHERE a.emp_code=m.e AND a.earned_from_date=d)
 AND NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf a WHERE a.emp_code=m.e AND a.work_date BETWEEN d-1 AND d+1 AND (a.status<>'PROCESSED' OR a.processed_source_at IS NULL OR a.processed_source_at<a.last_source_at))
 ORDER BY m.e LIMIT p_limit
 )
 SELECT array_agg(e ORDER BY e) INTO emps FROM eligible;
 n:=coalesce(cardinality(emps),0);IF n=0 THEN RETURN jsonb_build_object('status','NO_ELIGIBLE_EMPTY_OFFDAY','count',0,'work_date',d);END IF;
 SELECT md5(string_agg(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text||ta_uta_prod_private.business_snapshot_r46(e,d-1)::text||ta_uta_prod_private.business_snapshot_r46(e,d+1)::text||ta_uta_prod_private.business_snapshot_r46(e,d+2)::text,'|' ORDER BY e)) INTO h FROM unnest(emps) e;
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO credits FROM public.ta_comp_off_credits x;
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO logs FROM public.time_logs x WHERE x.emp_code=ANY(emps) AND x.inout_date BETWEEN d-2 AND d+2;
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.emp_code,x.work_date)::text,'[]')) INTO qhash FROM public.ta_pattern_gf_punch_days_v616gf x WHERE x.emp_code=ANY(emps) AND x.work_date BETWEEN d-2 AND d+2;
 SELECT md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.emp_code,x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=ANY(emps) AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.emp_code,x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=ANY(emps) AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.emp_code,x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=ANY(emps) AND x.work_date BETWEEN d-2 AND d+2),'[]')) INTO sch;
 BEGIN
 INSERT INTO public.attendance_workday(work_date,display_date,emp_code,full_name,position_name,department,pc,area,sub_area,car_team,manager_department,manager_division,first_in,last_out,source_in_date,source_out_date,is_night_shift,expected_day,shift_code,shift_name,shift_start_time,shift_end_time,schedule_source,raw_meta,updated_at)
 SELECT d,to_char(d,'DD/MM/YYYY'),e,coalesce(nullif(to_jsonb(m)->>'full_name',''),nullif(to_jsonb(m)->>'ชื่อ-สกุล ภาษาไทย',''),nullif(to_jsonb(m)->>'FullName','')),coalesce(nullif(to_jsonb(m)->>'position_name',''),nullif(to_jsonb(m)->>'ตำแหน่ง','')),coalesce(nullif(to_jsonb(m)->>'department',''),nullif(to_jsonb(m)->>'หน่วยงาน','')),coalesce(nullif(to_jsonb(m)->>'pc',''),nullif(to_jsonb(m)->>'PC','')),coalesce(nullif(to_jsonb(m)->>'area',''),nullif(to_jsonb(m)->>'zone',''),nullif(to_jsonb(m)->>'พื้นที่','')),coalesce(nullif(to_jsonb(m)->>'sub_area',''),nullif(to_jsonb(m)->>'พื้นที่ย่อย','')),coalesce(nullif(to_jsonb(m)->>'car_team',''),nullif(to_jsonb(m)->>'ทีมรถ','')),coalesce(nullif(to_jsonb(m)->>'manager_department',''),nullif(to_jsonb(m)->>'ผู้บริหารระดับแผนก','')),coalesce(nullif(to_jsonb(m)->>'manager_division',''),nullif(to_jsonb(m)->>'ผู้บริหารระดับฝ่าย','')),NULL,NULL,NULL,NULL,false,0,s.shift_code,s.shift_name,s.start_time,s.end_time,z.schedule_source,jsonb_build_object('r218_verified_empty_weekly_off',true,'source_exports_verified',true,'capture_window_hours',3,'no_punch_created',true),clock_timestamp()
 FROM unnest(emps) e JOIN public.employees m ON public.normalize_emp_code(m."EmployeeId")=e AND m.start_date<=d AND coalesce(m.resign_date,'infinity')>=d
 CROSS JOIN LATERAL public._ta_resolve_effective_normal_shift_v61476(e,d) z
 JOIN public.shift_master s ON s.shift_code=CASE z.effective_shift_code WHEN 'STD' THEN 'OSTD' ELSE 'OS043' END AND s.is_active;
 GET DIAGNOSTICS inserted=ROW_COUNT;IF inserted<>n THEN RAISE EXCEPTION 'R218_INSERT_SCOPE';END IF;
 SELECT count(*) INTO good FROM public.attendance_workday a JOIN public.ta_attendance_calculations c USING(emp_code,work_date) JOIN public.ta_attendance_detail_view v USING(emp_code,work_date)
 WHERE a.emp_code=ANY(emps) AND a.work_date=d AND a.expected_day=0 AND a.first_in IS NULL AND a.last_out IS NULL AND a.actual_in_at IS NULL AND a.actual_out_at IS NULL AND a.source_in_date IS NULL AND a.source_out_date IS NULL AND a.locked_at IS NULL AND a.confirmed_at IS NULL
 AND c.expected_day=0 AND c.day_type='WEEKLY_OFF' AND c.calculation_status='NORMAL' AND c.absence_minutes=0 AND c.absence_reason IS NULL AND c.paid_work_minutes=0 AND c.payable_minutes=0 AND c.comp_off_earned=false AND c.certificate_id IS NULL AND c.time_correction_request_id IS NULL AND c.leave_request_id IS NULL AND v.expected_day=0 AND v.first_in IS NULL AND v.last_out IS NULL;
 IF good<>n OR EXISTS(SELECT 1 FROM public.ta_attendance_segment_results a WHERE a.emp_code=ANY(emps) AND a.work_date=d AND (a.actual_start_at IS NOT NULL OR a.actual_end_at IS NOT NULL OR a.actual_overlap_minutes<>0))
 OR (SELECT md5(string_agg(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text||ta_uta_prod_private.business_snapshot_r46(e,d-1)::text||ta_uta_prod_private.business_snapshot_r46(e,d+1)::text||ta_uta_prod_private.business_snapshot_r46(e,d+2)::text,'|' ORDER BY e)) FROM unnest(emps) e) IS DISTINCT FROM h
 OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x) IS DISTINCT FROM credits
 OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.time_logs x WHERE x.emp_code=ANY(emps) AND x.inout_date BETWEEN d-2 AND d+2) IS DISTINCT FROM logs
 OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.emp_code,x.work_date)::text,'[]')) FROM public.ta_pattern_gf_punch_days_v616gf x WHERE x.emp_code=ANY(emps) AND x.work_date BETWEEN d-2 AND d+2) IS DISTINCT FROM qhash
 OR md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.emp_code,x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=ANY(emps) AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.emp_code,x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=ANY(emps) AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.emp_code,x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=ANY(emps) AND x.work_date BETWEEN d-2 AND d+2),'[]')) IS DISTINCT FROM sch
 THEN RAISE EXCEPTION 'R218_POSTCHECK %/%',good,n;END IF;
 r:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ROLLED_BACK' ELSE 'COMMITTED' END,'work_date',d,'count',n,'target_verified',true,'neighbor_unchanged',true,'source_unchanged',true,'schedule_unchanged',true,'no_punch_created',true,'day_type','WEEKLY_OFF','r218',true);
 INSERT INTO ta_uta_prod_private.r206b_context_audit(emp_code,work_date,original_calculation,detail) SELECT e,d,jsonb_build_object('absent_before',true),r FROM unnest(emps) e ON CONFLICT(emp_code,work_date) DO UPDATE SET original_calculation=excluded.original_calculation,detail=excluded.detail,verified_at=clock_timestamp();
 IF p_preview THEN RAISE EXCEPTION USING ERRCODE='ZX218',MESSAGE='PREVIEW';END IF;RETURN r;
 EXCEPTION WHEN SQLSTATE 'ZX218' THEN RETURN r;WHEN OTHERS THEN GET STACKED DIAGNOSTICS err=MESSAGE_TEXT;RETURN jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,200),'sqlstate',SQLSTATE);END;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END
$r218$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.reconcile_empty_weekly_off_r218(date,integer,boolean,text[]) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ta_uta_prod_private.reconcile_empty_weekly_off_r218(date,integer,boolean,text[]) TO postgres;