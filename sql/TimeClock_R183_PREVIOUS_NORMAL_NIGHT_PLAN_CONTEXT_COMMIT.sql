-- Production migration 20261222062621: r183_previous_normal_night_plan_context
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
SET LOCAL lock_timeout='2s';
DO $guard$ BEGIN
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RAISE EXCEPTION 'R183_WORKER_BUSY'; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.default_night_plan_guard_r40c(text,date,timestamp,timestamp)'::regprocedure)) <> '9e9bf1ed523af3d9caf28ad18d922015' THEN RAISE EXCEPTION 'R183_BASELINE_CHANGED'; END IF;
 END $guard$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.default_night_plan_guard_r40c(p_emp text, p_day date, p_ci timestamp without time zone, p_co timestamp without time zone)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog'
AS $function$
WITH affected AS MATERIALIZED (
 SELECT p.work_date d FROM public.ta_daily_work_plans p WHERE public.normalize_emp_code(p.emp_code)=public.normalize_emp_code(p_emp) AND p.work_date BETWEEN p_day-1 AND p_day+1 AND coalesce(p.status,'')<>'CANCELLED'
 UNION SELECT r.work_date FROM public.ta_schedule_rule_assignments r WHERE public.normalize_emp_code(r.emp_code)=public.normalize_emp_code(p_emp) AND r.work_date BETWEEN p_day-1 AND p_day+1
)
SELECT current_user='postgres' AND p_ci::date=p_day AND p_co::date=p_day+1 AND p_ci<p_co
 AND NOT EXISTS(SELECT 1 FROM affected x WHERE NOT (
 x.d IN(p_day-1,p_day+1)
 AND public._ta_expected_workday_v61448(p_emp,x.d)=0
 AND public._ta_missing_punch_hold_r28b(p_emp,x.d)
 AND EXISTS(SELECT 1 FROM public.ta_daily_work_plans p JOIN public.ta_schedule_rule_assignments r ON public.normalize_emp_code(r.emp_code)=public.normalize_emp_code(p.emp_code) AND r.work_date=p.work_date
 JOIN public.shift_calendar s ON public.normalize_emp_code(s.emp_code)=public.normalize_emp_code(p.emp_code) AND s.work_date=p.work_date
 WHERE public.normalize_emp_code(p.emp_code)=public.normalize_emp_code(p_emp) AND p.work_date=x.d
 AND p.status='CONFIRMED' AND p.calculation_note='V6.14.4 NORMAL' AND p.day_override_type IS NULL AND p.custom_segments IS NULL AND p.customer_window_start IS NULL AND p.customer_window_end IS NULL AND p.source_leave_request_id IS NULL AND p.note IS NULL
 AND r.work_mode_code='DYNAMIC_OFF' AND r.off_basis_shift_code IN('S134','S135') AND r.off_window_start=time '19:30' AND r.off_window_end=CASE r.off_basis_shift_code WHEN 'S134' THEN time '05:00' ELSE time '04:30' END AND r.note IS NULL
 AND s.shift_code='O'||r.off_basis_shift_code)
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE public.normalize_emp_code(a.emp_code)=public.normalize_emp_code(p_emp) AND a.work_date=x.d AND (a.first_in IS NOT NULL OR a.last_out IS NOT NULL OR a.actual_in_at IS NOT NULL OR a.actual_out_at IS NOT NULL OR a.locked_at IS NOT NULL))
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_segment_results s WHERE public.normalize_emp_code(s.emp_code)=public.normalize_emp_code(p_emp) AND s.work_date=x.d AND (s.actual_start_at IS NOT NULL OR s.actual_end_at IS NOT NULL))
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_calculations c WHERE public.normalize_emp_code(c.emp_code)=public.normalize_emp_code(p_emp) AND c.work_date=x.d AND (c.expected_day IS DISTINCT FROM 0 OR coalesce(c.paid_work_minutes,0)<>0 OR coalesce(c.payable_minutes,0)<>0 OR coalesce(c.overtime_minutes,0)<>0 OR coalesce(c.offday_work_minutes,0)<>0 OR coalesce(c.absence_minutes,0)<>0 OR c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL OR c.leave_request_id IS NOT NULL))
 AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=public.normalize_emp_code(p_emp) AND l.inout_date=x.d AND l.inout_date+l.inout_time NOT IN(p_ci,p_co))
 AND NOT EXISTS(SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 z WHERE z.emp_code=public.normalize_emp_code(p_emp) AND z.punch_date=x.d AND z.parse_status='VALID' AND (z.punch_at AT TIME ZONE 'Asia/Bangkok') NOT IN(p_ci,p_co))
 AND NOT EXISTS(SELECT 1 FROM ta_uta_private.raw_rows_v1 z WHERE z.source_kind<>'TEXTTIME' AND z.rejection_reason IS NULL AND z.normalized_punch->>'emp'=public.normalize_emp_code(p_emp) AND (z.normalized_punch->>'stamp')::timestamp::date=x.d AND (z.normalized_punch->>'stamp')::timestamp NOT IN(p_ci,p_co))
 OR (
 x.d=p_day-1 AND public._ta_expected_workday_v61448(p_emp,p_day)=1
 AND public._ta_missing_punch_hold_r28b(p_emp,x.d)
 AND (SELECT count(*) FROM public.ta_daily_work_plans p
 WHERE public.normalize_emp_code(p.emp_code)=public.normalize_emp_code(p_emp) AND p.work_date=x.d AND coalesce(p.status,'')<>'CANCELLED')=1
 AND EXISTS(SELECT 1 FROM public.ta_daily_work_plans p
 WHERE public.normalize_emp_code(p.emp_code)=public.normalize_emp_code(p_emp) AND p.work_date=x.d
 AND p.status='CONFIRMED' AND p.template_code IN('ST5','ST6') AND p.calculation_note='V6.14.4 NORMAL'
 AND p.day_override_type IS NULL AND p.custom_segments IS NULL AND p.customer_window_start IS NULL AND p.customer_window_end IS NULL AND p.source_leave_request_id IS NULL AND p.note IS NULL)
 AND NOT EXISTS(SELECT 1 FROM public.ta_daily_work_plans p WHERE public.normalize_emp_code(p.emp_code)=public.normalize_emp_code(p_emp) AND p.work_date=x.d AND coalesce(p.status,'')<>'CANCELLED'
 AND NOT coalesce(p.status='CONFIRMED' AND p.template_code IN('ST5','ST6') AND p.calculation_note='V6.14.4 NORMAL'
 AND p.day_override_type IS NULL AND p.custom_segments IS NULL AND p.customer_window_start IS NULL AND p.customer_window_end IS NULL AND p.source_leave_request_id IS NULL AND p.note IS NULL,false))
 AND EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(p_emp,x.d) z WHERE z.effective_shift_code IN('S134','S135','OS134','OS135') AND z.is_night_shift IS TRUE AND z.shift_start_time=time'19:30' AND z.shift_end_time IN(time'04:30',time'05:00')
 AND p_day+z.shift_end_time+interval'3 hours'<p_ci)
 AND NOT EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments r WHERE public.normalize_emp_code(r.emp_code)=public.normalize_emp_code(p_emp) AND r.work_date=x.d AND NOT coalesce(
 public._ta_expected_workday_v61448(p_emp,x.d)=0 AND r.work_mode_code='DYNAMIC_OFF' AND r.off_basis_shift_code IN('S134','S135') AND r.off_window_start=time'19:30' AND r.off_window_end=CASE r.off_basis_shift_code WHEN 'S134' THEN time'05:00' ELSE time'04:30' END AND r.note IS NULL AND r.generated_shift_code IS NULL AND r.first_segment_end IS NULL AND r.second_segment_start IS NULL AND r.second_segment_planned_end IS NULL AND r.custom_start_time IS NULL AND r.custom_end_time IS NULL AND r.planned_minutes=0,false))
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE public.normalize_emp_code(a.emp_code)=public.normalize_emp_code(p_emp) AND a.work_date=x.d AND (a.source_in_date+a.first_in IN(p_ci,p_co) OR a.source_out_date+a.last_out IN(p_ci,p_co) OR a.actual_in_at IN(p_ci,p_co) OR a.actual_out_at IN(p_ci,p_co) OR a.locked_at IS NOT NULL OR a.confirmed_at IS NOT NULL))
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_calculations c WHERE public.normalize_emp_code(c.emp_code)=public.normalize_emp_code(p_emp) AND c.work_date=x.d AND (c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL OR c.leave_request_id IS NOT NULL OR coalesce(c.leave_units,0)>0))
 AND NOT EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(p_emp,p_day) x WHERE x.previous_owned_until_at>=p_ci)
 )
 ) IS TRUE)
$function$
;
DO $post$ BEGIN
 IF has_function_privilege('anon','ta_uta_prod_private.default_night_plan_guard_r40c(text,date,timestamp,timestamp)','execute') OR has_function_privilege('authenticated','ta_uta_prod_private.default_night_plan_guard_r40c(text,date,timestamp,timestamp)','execute') THEN RAISE EXCEPTION 'R183_PRIVATE_GRANTS'; END IF;
 IF ta_uta_prod_private.assert_baseline_r1()<>14 THEN RAISE EXCEPTION 'R183_BASELINE'; END IF;
 END $post$;
