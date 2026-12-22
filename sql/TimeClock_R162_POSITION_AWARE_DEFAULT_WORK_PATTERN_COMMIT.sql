-- Production migration 20261221081956: r162_position_aware_default_work_pattern
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
CREATE FUNCTION ta_uta_prod_private.initial_pattern_code_r162(p_position text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO 'pg_catalog' AS $$ SELECT CASE WHEN btrim(coalesce(p_position,'')) IN ('ผู้จัดการ','ผู้จัดการแผนก','ผู้จัดการฝ่าย','ผู้ช่วยผู้จัดการทั่วไป','รองผู้จัดการทั่วไป','ผู้จัดการทั่วไป') THEN 'TECH_5D' ELSE 'TECH_6D' END $$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.initialize_new_hire_patterns_r162(p_preview boolean DEFAULT true, p_limit integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
 SET "TimeZone" TO 'UTC'
AS $function$
DECLARE v_today date:=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date; v_result jsonb; n int;
BEGIN
IF current_user<>'postgres' OR p_preview IS NULL OR p_limit NOT BETWEEN 1 AND 20 OR p_limit IS NULL THEN RAISE EXCEPTION 'R31A_INVALID'; END IF;
IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES'); END IF;
IF ta_uta_prod_private.assert_baseline_r1()<>14
 OR md5(pg_get_functiondef('public._ta_capture_pattern_recalc_v616ga()'::regprocedure))<>'79c6f9d56bc8729a2933d5459268e824'
 OR md5(pg_get_functiondef('public._ta_pattern_gf_today_pattern_capture_v616gf()'::regprocedure))<>'408e8452e618bf0af22da015952540f1'
 OR md5(pg_get_functiondef('public._ta_enqueue_pattern_recalc_v616ga(text,date,date,text)'::regprocedure))<>'be35092298849e9e7e60e111af82d580'
 OR (SELECT count(*) FROM public.ta_work_patterns p JOIN public.ta_work_pattern_default_shifts s USING(pattern_code) WHERE p.is_active AND ((p.pattern_code='TECH_6D' AND p.work_days_per_week=6 AND p.standard_work_minutes=480 AND p.weekly_off_dows=ARRAY[0] AND s.shift_code='S043') OR (p.pattern_code='TECH_5D' AND p.work_days_per_week=5 AND p.standard_work_minutes=510 AND p.weekly_off_dows=ARRAY[0,6] AND s.shift_code='STD')))<>2
 OR (SELECT count(*) FROM pg_trigger WHERE tgrelid='public.ta_employee_work_patterns'::regclass AND tgname IN('trg_ta_capture_pattern_recalc_v616ga','trg_ta_pattern_gf_today_capture_v616gf') AND tgenabled='O')<>2
 THEN RAISE EXCEPTION 'R31A_BASELINE'; END IF;
IF NOT p_preview THEN
 IF (clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time '20:50' AND time '21:35'
 OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED'))
 OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND daily_limit-day_handled>=100)
 THEN RETURN jsonb_build_object('status','YIELD_WORKER_CAPACITY'); END IF;
 LOCK TABLE public.ta_employee_work_patterns IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 LOCK TABLE public.employees,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.ta_system_periods,public.ta_attendance_certifications,public.attendance_workday,public.ta_attendance_calculations,public.shift_calendar,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_leave_requests,public.ta_leave_request_days,public.ta_time_correction_requests,public.ta_portal_partial_leave_overlays_v61511 IN SHARE MODE NOWAIT;
END IF;
WITH master AS MATERIALIZED (
 SELECT public.normalize_emp_code(e."EmployeeId") emp,e.start_date,e.resign_date,ta_uta_prod_private.initial_pattern_code_r162(e.position_name) code
 FROM public.employees e
 WHERE e.start_date>=date '2026-12-10' AND e.start_date<=v_today+interval '1 month'
 AND (e.resign_date IS NULL OR e.resign_date>=greatest(e.start_date,v_today))
 AND nullif(public.normalize_emp_code(e."EmployeeId"),'') IS NOT NULL
 AND (SELECT count(*) FROM public.employees x WHERE public.normalize_emp_code(x."EmployeeId")=public.normalize_emp_code(e."EmployeeId"))=1
 AND NOT EXISTS(SELECT 1 FROM public.ta_employee_work_patterns p WHERE public.normalize_emp_code(p.emp_code)=public.normalize_emp_code(e."EmployeeId"))
), eligible AS MATERIALIZED (
 SELECT m.* FROM master m WHERE m.code IS NOT NULL
 AND NOT EXISTS(SELECT 1 FROM generate_series(date_trunc('month',m.start_date),date_trunc('month',greatest(m.start_date,v_today)),interval '1 month') d WHERE NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=d::date AND p.schedule_open AND p.certification_open AND v_today<=p.schedule_edit_deadline AND v_today<=p.attendance_certify_deadline))
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_certifications c WHERE public.normalize_emp_code(c.emp_code)=m.emp AND c.work_date>=m.start_date)
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE public.normalize_emp_code(a.emp_code)=m.emp AND a.work_date>=m.start_date AND (a.locked_at IS NOT NULL OR a.first_in IS NOT NULL OR a.last_out IS NOT NULL OR a.actual_in_at IS NOT NULL OR a.actual_out_at IS NOT NULL))
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_calculations c WHERE public.normalize_emp_code(c.emp_code)=m.emp AND c.work_date>=m.start_date AND (c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL OR c.leave_request_id IS NOT NULL))
 AND NOT EXISTS(SELECT 1 FROM public.shift_calendar s WHERE public.normalize_emp_code(s.emp_code)=m.emp AND s.work_date>=m.start_date)
 AND NOT EXISTS(SELECT 1 FROM public.ta_daily_work_plans s WHERE s.emp_code=m.emp AND s.work_date>=m.start_date AND s.status<>'CANCELLED')
 AND NOT EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments s WHERE s.emp_code=m.emp AND s.work_date>=m.start_date)
 AND NOT EXISTS(SELECT 1 FROM public.ta_time_correction_requests c WHERE c.emp_code=m.emp AND c.work_date>=m.start_date)
 AND NOT EXISTS(SELECT 1 FROM public.ta_leave_requests l JOIN public.ta_leave_request_days d ON d.request_id=l.id WHERE l.emp_code=m.emp AND d.leave_date>=m.start_date)
 AND NOT EXISTS(SELECT 1 FROM public.ta_portal_partial_leave_overlays_v61511 l WHERE l.emp_code=m.emp AND l.work_date>=m.start_date AND l.is_active)
), chosen AS MATERIALIZED(SELECT * FROM eligible ORDER BY start_date,emp LIMIT p_limit),
 inserted AS (
 INSERT INTO public.ta_employee_work_patterns(emp_code,pattern_code,effective_from,default_shift_code,note)
 SELECT emp,code,start_date,NULL,'R162_AUTO_INITIAL_HIRE_DATE'
 FROM chosen WHERE NOT p_preview
 RETURNING pattern_code
)
SELECT jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ONLY' ELSE 'INITIAL_PATTERN_CHECKED' END,'new_hire_cutoff','2026-12-10','unassigned_new_hires',(SELECT count(*) FROM master),'unclassified',(SELECT count(*) FROM master WHERE code IS NULL),'eligible',(SELECT count(*) FROM eligible),'selected',(SELECT count(*) FROM chosen),'inserted',(SELECT count(*) FROM inserted),'inserted_5d',(SELECT count(*) FROM inserted WHERE pattern_code='TECH_5D'),'inserted_6d',(SELECT count(*) FROM inserted WHERE pattern_code='TECH_6D'),'attendance_direct_writes',0) INTO v_result;
IF NOT p_preview AND (v_result->>'inserted')::int IS DISTINCT FROM (v_result->>'selected')::int THEN RAISE EXCEPTION 'R31A_INSERT_PARITY'; END IF;
RETURN v_result;
END $function$
;
CREATE FUNCTION ta_uta_prod_private.existing_manager_candidates_r162() RETURNS TABLE(emp text,effective_from date,assignment_scope text)
LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $$
WITH t AS MATERIALIZED(SELECT (statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date today),
m AS MATERIALIZED (
 SELECT public.normalize_emp_code(e."EmployeeId") emp,greatest(e.start_date,date'2026-12-01') d,t.today
 FROM public.employees e CROSS JOIN t WHERE current_user='postgres' AND e.start_date<=t.today
 AND coalesce(e.resign_date,'infinity'::date)>=t.today+1
 AND ta_uta_prod_private.initial_pattern_code_r162(e.position_name)='TECH_5D'
 AND nullif(public.normalize_emp_code(e."EmployeeId"),'') IS NOT NULL
 AND (SELECT count(*) FROM public.employees z WHERE public.normalize_emp_code(z."EmployeeId")=public.normalize_emp_code(e."EmployeeId"))=1
 AND NOT EXISTS(SELECT 1 FROM public.ta_employee_work_patterns p WHERE public.normalize_emp_code(p.emp_code)=public.normalize_emp_code(e."EmployeeId"))
), choice AS MATERIALIZED(
 SELECT m.*,CASE WHEN NOT EXISTS(SELECT 1 FROM generate_series(date_trunc('month',m.d),date_trunc('month',m.today),interval'1 month') g WHERE NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=g::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=m.today AND p.attendance_certify_deadline>=m.today))
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=m.emp AND a.work_date>=m.d)
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_calculations a WHERE a.emp_code=m.emp AND a.work_date>=m.d)
 AND NOT EXISTS(SELECT 1 FROM public.time_logs a WHERE a.emp_code=m.emp AND a.inout_date>=m.d)
 AND NOT EXISTS(SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 a WHERE public.normalize_emp_code(a.emp_code)=m.emp AND a.punch_date>=m.d AND a.parse_status='VALID')
 AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts a WHERE a.emp_code=m.emp AND a.punch_date>=m.d)
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_segment_results a WHERE a.emp_code=m.emp AND a.work_date>=m.d)
 AND NOT EXISTS(SELECT 1 FROM public.shift_calendar a WHERE a.emp_code=m.emp AND a.work_date>=m.d)
 AND NOT EXISTS(SELECT 1 FROM public.ta_daily_work_plans a WHERE a.emp_code=m.emp AND a.work_date>=m.d AND a.status<>'CANCELLED')
 AND NOT EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments a WHERE a.emp_code=m.emp AND a.work_date>=m.d)
 THEN m.d ELSE greatest(date'2026-12-22',m.today+1) END eff FROM m
)
SELECT c.emp,c.eff,CASE WHEN c.eff=c.d THEN 'EMPTY_OPEN_HISTORY' ELSE 'FUTURE_PRESERVE_HISTORY' END FROM choice c
WHERE EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',c.eff)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=c.today AND p.attendance_certify_deadline>=c.today)
AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_certifications a WHERE a.emp_code=c.emp AND a.work_date>=c.eff)
AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=c.emp AND a.work_date>=c.eff AND (a.locked_at IS NOT NULL OR a.confirmed_at IS NOT NULL OR a.first_in IS NOT NULL OR a.last_out IS NOT NULL OR a.actual_in_at IS NOT NULL OR a.actual_out_at IS NOT NULL))
AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_calculations a WHERE a.emp_code=c.emp AND a.work_date>=c.eff AND (a.certificate_id IS NOT NULL OR a.time_correction_request_id IS NOT NULL OR a.leave_request_id IS NOT NULL))
AND NOT EXISTS(SELECT 1 FROM public.ta_time_correction_requests a WHERE a.emp_code=c.emp AND a.work_date>=c.eff)
AND NOT EXISTS(SELECT 1 FROM public.ta_leave_requests a JOIN public.ta_leave_request_days b ON b.request_id=a.id WHERE a.emp_code=c.emp AND b.leave_date>=c.eff)
AND NOT EXISTS(SELECT 1 FROM public.ta_portal_partial_leave_overlays_v61511 a WHERE a.emp_code=c.emp AND a.work_date>=c.eff AND a.is_active)
AND NOT EXISTS(SELECT 1 FROM public.ta_comp_off_credits a WHERE a.emp_code=c.emp AND a.earned_from_date>=c.eff)
AND NOT EXISTS(SELECT 1 FROM public.shift_calendar a WHERE a.emp_code=c.emp AND a.work_date>=c.eff)
AND NOT EXISTS(SELECT 1 FROM public.ta_daily_work_plans a WHERE a.emp_code=c.emp AND a.work_date>=c.eff AND a.status<>'CANCELLED')
AND NOT EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments a WHERE a.emp_code=c.emp AND a.work_date>=c.eff)
AND NOT EXISTS(SELECT 1 FROM public.time_logs a WHERE a.emp_code=c.emp AND a.inout_date>=c.eff)
AND NOT EXISTS(SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 a WHERE public.normalize_emp_code(a.emp_code)=c.emp AND a.punch_date>=c.eff AND a.parse_status='VALID')
AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts a WHERE a.emp_code=c.emp AND a.punch_date>=c.eff)
AND NOT EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j a WHERE a.emp_code=c.emp AND a.work_date>=c.eff AND a.dispatched_at IS NULL)
$$;
CREATE FUNCTION ta_uta_prod_private.assign_existing_managers_r162(p_preview boolean DEFAULT true,p_limit integer DEFAULT 20) RETURNS jsonb 
LANGUAGE plpgsql SET search_path TO 'public','pg_catalog' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $$
DECLARE k record; n int:=0; hist int:=0; fut int:=0; total int; chosen jsonb;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR p_limit NOT BETWEEN 1 AND 20 OR p_limit IS NULL THEN RAISE EXCEPTION 'R162_OWNER_LIMIT';END IF;
 IF ta_uta_prod_private.assert_baseline_r1()<>14 OR md5(pg_get_functiondef('public._ta_capture_pattern_recalc_v616ga()'::regprocedure))<>'79c6f9d56bc8729a2933d5459268e824' OR md5(pg_get_functiondef('public._ta_pattern_gf_today_pattern_capture_v616gf()'::regprocedure))<>'408e8452e618bf0af22da015952540f1' OR md5(pg_get_functiondef('public._ta_enqueue_pattern_recalc_v616ga(text,date,date,text)'::regprocedure))<>'be35092298849e9e7e60e111af82d580' OR (SELECT count(*) FROM pg_trigger WHERE tgrelid='public.ta_employee_work_patterns'::regclass AND tgname IN('trg_ta_capture_pattern_recalc_v616ga','trg_ta_pattern_gf_today_capture_v616gf') AND tgenabled='O')<>2 OR (SELECT count(*) FROM public.ta_work_patterns p JOIN public.ta_work_pattern_default_shifts s USING(pattern_code) WHERE p.is_active AND p.pattern_code='TECH_5D' AND p.work_days_per_week=5 AND p.standard_work_minutes=510 AND p.weekly_off_dows=ARRAY[0,6] AND s.shift_code='STD')<>1 THEN RETURN jsonb_build_object('status','STOP_R162_BASELINE');END IF;
 IF NOT p_preview THEN
 IF (clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status<>'COMPLETED') OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND daily_limit-day_handled>=100) THEN RETURN jsonb_build_object('status','YIELD_WORKER');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 LOCK TABLE public.ta_employee_work_patterns IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 LOCK TABLE public.employees,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.ta_system_periods,public.ta_attendance_certifications,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.shift_calendar,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_time_correction_requests,public.ta_leave_requests,public.ta_leave_request_days,public.ta_portal_partial_leave_overlays_v61511,public.ta_comp_off_credits,public.time_logs,public.ta_texttime_raw_punches_v616gm02,ta_uta_prod_private.r90_csv_endpoint_receipts,public.ta_master_schedule_outbox_m02j IN SHARE MODE NOWAIT;
 END IF;
 SELECT count(*),count(*) FILTER(WHERE assignment_scope='EMPTY_OPEN_HISTORY'),count(*) FILTER(WHERE assignment_scope='FUTURE_PRESERVE_HISTORY') INTO total,hist,fut FROM ta_uta_prod_private.existing_manager_candidates_r162();
 IF p_preview THEN RETURN jsonb_build_object('status','PREVIEW_ONLY','eligible',total,'empty_open_history',hist,'future_preserve_history',fut,'selected',least(total,p_limit),'inserted',0);END IF;
 hist:=0;fut:=0;
 FOR k IN SELECT * FROM ta_uta_prod_private.existing_manager_candidates_r162() ORDER BY effective_from,emp LIMIT p_limit LOOP
 INSERT INTO public.ta_employee_work_patterns(emp_code,pattern_code,effective_from,default_shift_code,note) VALUES(k.emp,'TECH_5D',k.effective_from,NULL,'R162_DEFAULT_MANAGER_'||k.assignment_scope);
 IF (SELECT count(*) FROM public.ta_resolve_employee_work_pattern_v651(k.emp,k.effective_from) p WHERE p.pattern_code='TECH_5D' AND p.default_shift_code='STD' AND p.work_days_per_week=5 AND p.standard_work_minutes=510 AND p.weekly_off_dows=ARRAY[0,6])<>1 THEN RAISE EXCEPTION 'R162_RESOLVER_PARITY';END IF;
 n:=n+1;IF k.assignment_scope='EMPTY_OPEN_HISTORY' THEN hist:=hist+1; ELSE fut:=fut+1;END IF;
 END LOOP;
 RETURN jsonb_build_object('status','MANAGER_DEFAULT_CHECKED','eligible_before',total,'inserted',n,'empty_open_history',hist,'future_preserve_history',fut,'attendance_direct_writes',0);
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');
END $$;
CREATE FUNCTION ta_uta_prod_private.tick_default_patterns_r162() RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET lock_timeout TO '1s' AS $$
DECLARE r jsonb;g jsonb; t timestamptz:=clock_timestamp();
BEGIN IF current_user<>'postgres' THEN RAISE EXCEPTION 'R162_OWNER';END IF;
 r:=ta_uta_prod_private.initialize_new_hire_patterns_r162(false,20);
 IF r->>'status' IS DISTINCT FROM 'INITIAL_PATTERN_CHECKED' OR clock_timestamp()-t>interval'6 seconds' OR coalesce((r->>'inserted')::int,0)>0 THEN RETURN r;END IF;
 g:=ta_uta_prod_private.assign_existing_managers_r162(false,20); RETURN r||jsonb_build_object('existing_managers',g);
END $$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.initial_pattern_code_r162(text),ta_uta_prod_private.initialize_new_hire_patterns_r162(boolean,integer),ta_uta_prod_private.existing_manager_candidates_r162(),ta_uta_prod_private.assign_existing_managers_r162(boolean,integer),ta_uta_prod_private.tick_default_patterns_r162() FROM PUBLIC,anon,authenticated;
