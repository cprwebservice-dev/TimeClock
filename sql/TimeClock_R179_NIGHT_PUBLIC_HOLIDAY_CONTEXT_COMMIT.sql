-- Production migration 20261222022538: timeclock_r179_night_public_holiday_context
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
DO $guard$ DECLARE s text[]:=ARRAY['ta_uta_prod_private.default_night_context_r30k(text,date)','ta_uta_prod_private.recover_offday_out_r128(text,date,boolean)','ta_uta_prod_private.run_boundary_bulk_r43f(date,integer)','ta_uta_prod_private.run_offday_out_r128(integer,boolean)','ta_uta_prod_private.tick_supplemental_recovery_r128()','ta_uta_prod_private.tick_supplemental_recovery_r129()','ta_uta_prod_private.run_night_r175(date,uuid,boolean)','ta_uta_prod_private.tick_texttime_scheduled_r175()','ta_uta_prod_private.run_night_r177(date,uuid,boolean)','ta_uta_prod_private.tick_texttime_scheduled_r177()'];h text[]:=ARRAY['a284fce039f3ebac30bb3d30117db8e3','469671089c35a0ef3aa614e8883e593e','11435301c3922b4397031c19e3822c3f','b5451e9c350e9b04ddafe17ffbd5e457','28a41240befc197f7f51b4f2c27a62ff','fafe81c90bde9912ce6f2a7ee3cfc910','e98a43e81706391c743a38296a41fbf9','48206a54ce86042d516ff59857438d18','135f99f792387c04b37ff9c21ba9dee0','cfc1c35ed8cb1f14d20a370d2c027083'];i int;BEGIN FOR i IN 1..array_length(s,1) LOOP IF md5(pg_get_functiondef(to_regprocedure(s[i]))) IS DISTINCT FROM h[i] THEN RAISE EXCEPTION 'R179_BASELINE_%',i;END IF;END LOOP;END $guard$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.default_holiday_night_context_r179(p_emp text, p_day date)
 RETURNS TABLE(effective_shift_code text, schedule_source text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
WITH s AS MATERIALIZED (
 SELECT z.effective_shift_code,z.schedule_source,p_day+z.shift_start_time ps,p_day+1+z.shift_end_time pe
 FROM public._ta_resolve_effective_normal_shift_v61476(p_emp,p_day) z
 WHERE current_user='postgres' AND p_day>=date'2026-12-01' AND p_day<(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date
 AND z.effective_shift_code IN('S134','S135') AND z.is_workday AND z.is_night_shift AND z.shift_start_time=time'19:30'
 AND z.shift_end_time=CASE z.effective_shift_code WHEN 'S134' THEN time'05:00' ELSE time'04:30' END
 AND z.schedule_source IN('EMPLOYEE_DEFAULT_SHIFT','WORK_PATTERN_DEFAULT_SHIFT')
 AND public._ta_expected_workday_v61448(p_emp,p_day)=0
 AND EXISTS(SELECT 1 FROM public.holidays h WHERE h.holiday_date=p_day)
 AND NOT EXISTS(SELECT 1 FROM public.shift_calendar sc WHERE sc.emp_code=public.normalize_emp_code(p_emp) AND sc.work_date=p_day)
 AND NOT EXISTS(SELECT 1 FROM generate_series(-1,1) g(i) WHERE public._ta_missing_punch_hold_r28b(p_emp,p_day+i) IS DISTINCT FROM true OR public._ta_is_employee_suspended_v616az(p_emp,p_day+i) IS DISTINCT FROM false)
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_certifications c WHERE c.emp_code=public.normalize_emp_code(p_emp) AND c.work_date BETWEEN p_day-1 AND p_day+1)
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=public.normalize_emp_code(p_emp) AND a.work_date BETWEEN p_day-1 AND p_day+1 AND (a.confirmed_at IS NOT NULL OR a.locked_at IS NOT NULL))
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_calculations c WHERE c.emp_code=public.normalize_emp_code(p_emp) AND c.work_date BETWEEN p_day-1 AND p_day+1 AND (c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL OR c.leave_request_id IS NOT NULL OR coalesce(c.leave_units,0)>0))
 AND NOT EXISTS(SELECT 1 FROM public.ta_leave_requests l JOIN public.ta_leave_request_days ld ON ld.request_id=l.id WHERE l.emp_code=public.normalize_emp_code(p_emp) AND ld.leave_date BETWEEN p_day-1 AND p_day+1)
 AND NOT EXISTS(SELECT 1 FROM public.ta_time_correction_requests c WHERE c.emp_code=public.normalize_emp_code(p_emp) AND c.work_date BETWEEN p_day-1 AND p_day+1)
 AND EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(p_emp,p_day-1) z1 WHERE z1.is_night_shift AND z1.shift_start_time=time'19:30' AND z1.shift_end_time IN(time'04:30',time'05:00'))
 AND EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(p_emp,p_day+1) z2 WHERE z2.is_night_shift AND z2.shift_start_time=time'19:30' AND z2.shift_end_time IN(time'04:30',time'05:00'))
), pair AS MATERIALIZED (
 SELECT s.*,l.n,l.ni,l.no,l.ci,l.co FROM s CROSS JOIN LATERAL(
 SELECT count(*) n,count(*) FILTER(WHERE normalized_mode='IN' AND inout_date+inout_time BETWEEN s.ps-interval'3 hours' AND s.ps+interval'3 hours') ni,
 count(*) FILTER(WHERE normalized_mode='OUT' AND inout_date+inout_time BETWEEN s.pe-interval'3 hours' AND s.pe+interval'3 hours') no,
 min(inout_date+inout_time) FILTER(WHERE normalized_mode='IN') ci,max(inout_date+inout_time) FILTER(WHERE normalized_mode='OUT') co
 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=public.normalize_emp_code(p_emp) AND l.inout_date+l.inout_time BETWEEN s.ps-interval'6 hours' AND s.pe+interval'8 hours'
 ) l
)
SELECT p.effective_shift_code,p.schedule_source FROM pair p WHERE p.n=2 AND p.ni=1 AND p.no=1 AND p.ci::date=p_day AND p.co::date=p_day+1 AND p.co>p.ci
 AND p.pe+interval'3 hours'<=statement_timestamp() AT TIME ZONE 'Asia/Bangkok'
 AND ta_uta_prod_private.default_night_plan_guard_r40c(p_emp,p_day,p.ci,p.co)
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=public.normalize_emp_code(p_emp) AND a.work_date IN(p_day-1,p_day+1) AND (a.source_in_date+a.first_in IN(p.ci,p.co) OR a.source_out_date+a.last_out IN(p.ci,p.co) OR a.actual_in_at IN(p.ci,p.co) OR a.actual_out_at IN(p.ci,p.co)))
 AND NOT EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(p_emp,p_day) x WHERE x.previous_cross_midnight AND x.previous_owned_until_at>=p.ci)
$function$
;REVOKE ALL ON FUNCTION ta_uta_prod_private.default_holiday_night_context_r179(text,date) FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.default_night_context_r30k(p_emp text, p_day date)
 RETURNS TABLE(effective_shift_code text, schedule_source text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
WITH assignment AS MATERIALIZED (
 SELECT count(*) n,min(upper(btrim(w.default_shift_code))) code
 FROM public.ta_employee_work_patterns w WHERE public.normalize_emp_code(w.emp_code)=public.normalize_emp_code(p_emp)
 AND w.effective_from<=p_day AND (w.effective_to IS NULL OR w.effective_to>=p_day)
), eligible AS MATERIALIZED (
 SELECT a.code FROM assignment a WHERE current_user='postgres' AND a.n=1 AND a.code IN('S134','S135')
 AND p_day>=date '2026-11-01' AND p_day<(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date
 AND (public._ta_missing_punch_hold_r28b(p_emp,p_day-1) OR ta_uta_prod_private.closed_previous_readonly_r43f(p_emp,p_day)) AND public._ta_missing_punch_hold_r28b(p_emp,p_day) AND public._ta_missing_punch_hold_r28b(p_emp,p_day+1)
 AND public._ta_employee_start_date_v61529f9(p_emp) IS NOT NULL AND public._ta_employee_start_date_v61529f9(p_emp)<=p_day-1
 AND coalesce(public._ta_employee_resign_date_v61529f14(p_emp),'infinity'::date)>=p_day+1
 AND public._ta_expected_workday_v61448(p_emp,p_day)=1
 AND NOT EXISTS(SELECT 1 FROM public.shift_calendar s WHERE public.normalize_emp_code(s.emp_code)=public.normalize_emp_code(p_emp) AND s.work_date=p_day)
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_certifications c WHERE public.normalize_emp_code(c.emp_code)=public.normalize_emp_code(p_emp) AND c.work_date BETWEEN p_day-1 AND p_day+1)
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_calculations c WHERE public.normalize_emp_code(c.emp_code)=public.normalize_emp_code(p_emp) AND c.work_date BETWEEN p_day-1 AND p_day+1 AND (c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL OR c.leave_request_id IS NOT NULL OR coalesce(c.leave_units,0)>0))

 AND NOT EXISTS(SELECT 1 FROM public.ta_leave_requests r JOIN public.ta_leave_request_days d ON d.request_id=r.id WHERE public.normalize_emp_code(r.emp_code)=public.normalize_emp_code(p_emp) AND d.leave_date BETWEEN p_day-1 AND p_day+1)
 AND NOT EXISTS(SELECT 1 FROM public.holidays h WHERE h.holiday_date=p_day)
 AND NOT EXISTS(SELECT 1 FROM generate_series(-1,1) o(i) WHERE public._ta_is_employee_suspended_v616az(p_emp,p_day+o.i) IS DISTINCT FROM false)
), ctx AS MATERIALIZED (
 SELECT r.effective_shift_code,r.schedule_source,p_day+r.shift_start_time ps,p_day+1+r.shift_end_time pe
 FROM eligible a CROSS JOIN LATERAL public._ta_resolve_effective_normal_shift_v61476(p_emp,p_day) r
 WHERE r.effective_shift_code=a.code AND r.is_workday IS TRUE AND r.is_night_shift IS TRUE AND r.shift_start_time=time '19:30'
 AND ((a.code='S134' AND r.shift_end_time=time '05:00') OR (a.code='S135' AND r.shift_end_time=time '04:30'))
 AND p_day+1+r.shift_end_time+interval '3 hours'<=statement_timestamp() AT TIME ZONE 'Asia/Bangkok'
), pairs AS MATERIALIZED (
 SELECT c.*,l.n,l.ins,l.outs,l.ci,l.co FROM ctx c CROSS JOIN LATERAL (
 SELECT count(*) n,count(*) FILTER(WHERE normalized_mode='IN' AND inout_date+inout_time BETWEEN c.ps-interval '3 hours' AND c.ps+interval '3 hours') ins,
 count(*) FILTER(WHERE normalized_mode='OUT' AND inout_date+inout_time BETWEEN c.pe-interval '3 hours' AND c.pe+interval '3 hours') outs,
 min(inout_date+inout_time) FILTER(WHERE normalized_mode='IN') ci,max(inout_date+inout_time) FILTER(WHERE normalized_mode='OUT') co
 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=public.normalize_emp_code(p_emp) AND l.inout_date+l.inout_time BETWEEN c.ps-interval '6 hours' AND c.pe+interval '8 hours') l
)
SELECT p.effective_shift_code,p.schedule_source FROM pairs p
WHERE p.n=2 AND p.ins=1 AND p.outs=1 AND p.ci::date=p_day AND p.co::date=p_day+1 AND p.co>p.ci
 AND ta_uta_prod_private.default_night_plan_guard_r40c(p_emp,p_day,p.ci,p.co)
AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE public.normalize_emp_code(a.emp_code)=public.normalize_emp_code(p_emp) AND a.work_date IN(p_day-1,p_day+1) AND (a.source_in_date+a.first_in IN(p.ci,p.co) OR a.source_out_date+a.last_out IN(p.ci,p.co)))
AND NOT EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(p_emp,p_day) x WHERE x.previous_cross_midnight AND x.previous_owned_until_at>=p.ci)
UNION ALL SELECT r.effective_shift_code,r.schedule_source FROM ta_uta_prod_private.offday_out_context_r128(p_emp,p_day) r
UNION ALL SELECT r.effective_shift_code,r.schedule_source FROM ta_uta_prod_private.default_weekly_off_night_context_r175(p_emp,p_day) r
UNION ALL SELECT r.effective_shift_code,r.schedule_source FROM ta_uta_prod_private.default_holiday_night_context_r179(p_emp,p_day) r
$function$
;
DO $cascade$ DECLARE s text[]:=ARRAY['ta_uta_prod_private.default_night_context_r30k(text,date)','ta_uta_prod_private.recover_offday_out_r128(text,date,boolean)','ta_uta_prod_private.run_boundary_bulk_r43f(date,integer)','ta_uta_prod_private.run_offday_out_r128(integer,boolean)','ta_uta_prod_private.tick_supplemental_recovery_r128()','ta_uta_prod_private.tick_supplemental_recovery_r129()','ta_uta_prod_private.run_night_r175(date,uuid,boolean)','ta_uta_prod_private.tick_texttime_scheduled_r175()','ta_uta_prod_private.run_night_r177(date,uuid,boolean)','ta_uta_prod_private.tick_texttime_scheduled_r177()'];h text[]:=ARRAY['a284fce039f3ebac30bb3d30117db8e3','469671089c35a0ef3aa614e8883e593e','11435301c3922b4397031c19e3822c3f','b5451e9c350e9b04ddafe17ffbd5e457','28a41240befc197f7f51b4f2c27a62ff','fafe81c90bde9912ce6f2a7ee3cfc910','e98a43e81706391c743a38296a41fbf9','48206a54ce86042d516ff59857438d18','135f99f792387c04b37ff9c21ba9dee0','cfc1c35ed8cb1f14d20a370d2c027083'];i int;j int;d text;n text; BEGIN FOR i IN 2..array_length(s,1) LOOP d:=pg_get_functiondef(to_regprocedure(s[i]));IF md5(d) IS DISTINCT FROM h[i] THEN RAISE EXCEPTION 'R179_CASCADE_%',i;END IF; FOR j IN 1..i-1 LOOP n:=md5(pg_get_functiondef(to_regprocedure(s[j])));IF n IS DISTINCT FROM h[j] THEN d:=replace(d,h[j],n);END IF;END LOOP;EXECUTE d;END LOOP;END $cascade$;
