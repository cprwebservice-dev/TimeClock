SET LOCAL lock_timeout='2s';
-- R196: Match the R162 approved job-position default for verified empty workdays.
-- No Attendance, certification, closed-period, raw data, or GF writes in this migration.
-- Existing effective assignments, historical assignment gaps, exact source and workday gates stay unchanged.
DO $r196$
BEGIN
 IF current_user <> 'postgres' OR
 md5(pg_get_functiondef('ta_uta_prod_private.empty_verified_workdays_r159(date,integer)'::regprocedure)) <> 'da5e539a5738c3acca9116da1e9665b1' OR
 md5(pg_get_functiondef('ta_uta_prod_private.tick_missing_coverage_r185()'::regprocedure)) <> 'b18e7af5c79350e630b07424127f9dec' OR
 md5(pg_get_functiondef('ta_uta_prod_private.tick_missing_coverage_r193(boolean)'::regprocedure)) <> '4129c51a3ca87342179ad7aba48bb678' OR
 md5(pg_get_functiondef('ta_uta_prod_private.queue_empty_verified_workdays_r159(date,integer,boolean)'::regprocedure)) <> 'd636df49e3692fbeee163aa20464e646' OR
 md5(pg_get_functiondef('ta_uta_prod_private.initial_pattern_code_r162(text)'::regprocedure)) <> '009520ccee74b27367406cbf26669cb8' OR
 md5(pg_get_functiondef('public.ta_resolve_employee_work_pattern_v651(text,date)'::regprocedure)) <> 'a7444d4e55e1384ef5040bd05229e96f'
 THEN RAISE EXCEPTION 'R196_BASELINE_CHANGED'; END IF;
 IF ta_uta_prod_private.initial_pattern_code_r162('ผู้จัดการ') IS DISTINCT FROM 'TECH_5D'
 OR ta_uta_prod_private.initial_pattern_code_r162('ผู้จัดการฝ่าย') IS DISTINCT FROM 'TECH_5D'
 OR ta_uta_prod_private.initial_pattern_code_r162('เจ้าหน้าที่') IS DISTINCT FROM 'TECH_6D'
 OR ta_uta_prod_private.initial_pattern_code_r162('ช่างเทคนิค') IS DISTINCT FROM 'TECH_6D'
 THEN RAISE EXCEPTION 'R196_DEFAULT_POLICY_CHANGED'; END IF;
END $r196$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.empty_verified_workdays_r159(p_day date, p_limit integer DEFAULT 20)
 RETURNS TABLE(emp text, shift text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$ WITH gate AS MATERIALIZED (SELECT 1 WHERE current_user='postgres' AND p_limit BETWEEN 1 AND 50 AND p_day BETWEEN greatest(date'2026-12-01',(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-62) AND (statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-1 AND (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(p_day,p_day+1))=2), m AS MATERIALIZED (
 SELECT public.normalize_emp_code(e."EmployeeId") emp, min(e.position_name) pos
 FROM public.employees e CROSS JOIN gate WHERE e.start_date<=p_day AND coalesce(e.resign_date,'infinity'::date)>=p_day
 GROUP BY 1 HAVING count(*)=1 AND nullif(public.normalize_emp_code(min(e."EmployeeId")),'') IS NOT NULL
), occupied AS MATERIALIZED(
 SELECT public.normalize_emp_code(emp_code) emp FROM public.ta_texttime_raw_punches_v616gm02 WHERE punch_date=p_day AND parse_status='VALID'
 UNION SELECT public.normalize_emp_code(emp_code) FROM public.time_logs WHERE inout_date=p_day
 UNION SELECT emp_code FROM ta_uta_prod_private.r90_csv_endpoint_receipts WHERE punch_date=p_day
 UNION SELECT emp_code FROM public.attendance_workday WHERE work_date=p_day
 UNION SELECT emp_code FROM public.ta_attendance_calculations WHERE work_date=p_day
 UNION SELECT emp_code FROM public.ta_pattern_gf_punch_days_v616gf WHERE work_date=p_day
), k AS MATERIALIZED (
 SELECT m.emp,m.pos FROM m WHERE NOT EXISTS(SELECT 1 FROM occupied o WHERE o.emp=m.emp)
 AND NOT EXISTS(SELECT 1 FROM public.holidays h WHERE h.holiday_date=p_day)
 AND ((SELECT count(*) FROM public.ta_employee_work_patterns p WHERE public.normalize_emp_code(p.emp_code)=m.emp AND p.effective_from<=p_day AND coalesce(p.effective_to,'infinity'::date)>=p_day)=1 OR (ta_uta_prod_private.initial_pattern_code_r162(m.pos)='TECH_6D' AND NOT EXISTS(SELECT 1 FROM public.ta_employee_work_patterns p WHERE public.normalize_emp_code(p.emp_code)=m.emp) AND EXISTS(SELECT 1 FROM public.ta_resolve_employee_work_pattern_v651(m.emp,p_day) p WHERE p.pattern_code='TECH_6D' AND p.default_shift_code='S043' AND p.weekly_off_dows=ARRAY[0] AND p.standard_work_minutes=480)))
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_certifications a WHERE a.emp_code=m.emp AND a.work_date BETWEEN p_day-1 AND p_day+1)
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=m.emp AND a.work_date BETWEEN p_day-1 AND p_day+1 AND (a.confirmed_at IS NOT NULL OR a.locked_at IS NOT NULL))
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_calculations a WHERE a.emp_code=m.emp AND a.work_date BETWEEN p_day-1 AND p_day+1 AND (a.certificate_id IS NOT NULL OR a.time_correction_request_id IS NOT NULL OR a.leave_request_id IS NOT NULL))
 AND NOT EXISTS(SELECT 1 FROM public.ta_leave_requests a JOIN public.ta_leave_request_days b ON b.request_id=a.id WHERE a.emp_code=m.emp AND b.leave_date=p_day)
 AND NOT EXISTS(SELECT 1 FROM public.ta_time_correction_requests a WHERE a.emp_code=m.emp AND a.work_date BETWEEN p_day-1 AND p_day+1)
 AND NOT EXISTS(SELECT 1 FROM public.ta_portal_partial_leave_overlays_v61511 a WHERE a.emp_code=m.emp AND a.work_date=p_day AND a.is_active)
 AND NOT EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments a WHERE a.emp_code=m.emp AND a.work_date=p_day AND a.work_mode_code IS DISTINCT FROM 'NORMAL')
 AND NOT EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j a WHERE a.emp_code=m.emp AND a.work_date BETWEEN p_day-1 AND p_day+1 AND a.dispatched_at IS NULL)
 AND NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=m.emp AND g.work_date BETWEEN p_day-1 AND p_day+1 AND (g.status IS DISTINCT FROM 'PROCESSED' OR g.processed_source_at IS NULL OR g.processed_source_at<g.last_source_at))
 AND public._ta_missing_punch_hold_r28b(m.emp,p_day)
), eligible AS MATERIALIZED (
 SELECT k.emp,z.effective_shift_code shift FROM k CROSS JOIN LATERAL public._ta_resolve_effective_normal_shift_v61476(k.emp,p_day) z
 WHERE z.is_workday AND (
 (z.effective_shift_code IN('STD','S043') AND NOT z.is_night_shift AND z.shift_start_time=time'08:30' AND z.shift_end_time=CASE z.effective_shift_code WHEN 'STD' THEN time'18:00' ELSE time'17:30' END)
 OR (z.effective_shift_code IN('S134','S135') AND z.is_night_shift AND z.shift_start_time=time'19:30' AND z.shift_end_time=CASE z.effective_shift_code WHEN 'S134' THEN time'05:00' ELSE time'04:30' END
 AND EXISTS(SELECT 1 FROM public.shift_calendar sc WHERE sc.emp_code=k.emp AND sc.work_date=p_day AND upper(btrim(sc.shift_code))=z.effective_shift_code)
 AND NOT EXISTS(SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=k.emp AND r.punch_date=p_day+1 AND r.parse_status='VALID' AND r.punch_time<=z.shift_end_time+interval '3h')
 AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=k.emp AND l.inout_date=p_day+1 AND l.inout_time<=z.shift_end_time+interval'3h')
 AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts l WHERE l.emp_code=k.emp AND l.punch_date=p_day+1)
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=k.emp AND a.work_date=p_day+1 AND (a.source_in_date+a.first_in BETWEEN p_day+time'16:30' AND p_day+1+z.shift_end_time+interval'3h' OR a.source_out_date+a.last_out BETWEEN p_day+time'16:30' AND p_day+1+z.shift_end_time+interval'3h' OR a.actual_in_at BETWEEN p_day+time'16:30' AND p_day+1+z.shift_end_time+interval'3h' OR a.actual_out_at BETWEEN p_day+time'16:30' AND p_day+1+z.shift_end_time+interval'3h'))
 ))
 AND public._ta_expected_workday_v61448(k.emp,p_day)=1
 AND (SELECT count(*) FROM public.shift_calendar a WHERE a.emp_code=k.emp AND a.work_date=p_day)<=1
 AND NOT EXISTS(SELECT 1 FROM public.ta_daily_work_plans a WHERE a.emp_code=k.emp AND a.work_date=p_day AND a.status<>'CANCELLED' AND (a.status='CONFIRMED' AND a.calculation_note='V6.14.4 NORMAL' AND a.custom_segments IS NULL AND a.day_override_type IS NULL AND a.customer_window_start IS NULL AND a.customer_window_end IS NULL AND a.source_leave_request_id IS NULL AND a.note IS NULL AND a.template_code=CASE WHEN z.effective_shift_code IN('STD','S134') THEN 'ST5' ELSE 'ST6' END) IS NOT TRUE)
 AND (SELECT count(*) FROM public.ta_daily_work_plans a WHERE a.emp_code=k.emp AND a.work_date=p_day AND a.status<>'CANCELLED')<=1
) SELECT emp,shift FROM eligible ORDER BY emp LIMIT greatest(least(p_limit,50),0) $function$;
DO $r196$
DECLARE h text; h185 text; v text;
BEGIN
 h:=md5(pg_get_functiondef('ta_uta_prod_private.empty_verified_workdays_r159(date,integer)'::regprocedure));
 IF h='da5e539a5738c3acca9116da1e9665b1' THEN RAISE EXCEPTION 'R196_CANDIDATE_NOT_CHANGED'; END IF;
 v:=pg_get_functiondef('ta_uta_prod_private.tick_missing_coverage_r185()'::regprocedure);
 EXECUTE replace(v,'da5e539a5738c3acca9116da1e9665b1',h);
 h185:=md5(pg_get_functiondef('ta_uta_prod_private.tick_missing_coverage_r185()'::regprocedure));
 v:=pg_get_functiondef('ta_uta_prod_private.tick_missing_coverage_r193(boolean)'::regprocedure);
 EXECUTE replace(replace(v,'da5e539a5738c3acca9116da1e9665b1',h),'b18e7af5c79350e630b07424127f9dec',h185);
 IF ta_uta_prod_private.tick_missing_coverage_r193(true)->>'status' IS DISTINCT FROM 'PREVIEW_ONLY' THEN RAISE EXCEPTION 'R196_SCHEDULER_POSTCHECK_FAILED'; END IF;
END $r196$;
