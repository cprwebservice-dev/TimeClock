-- Production migration 20261222015009: timeclock_r175_natural_off_night_shift_context
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
DO $$ BEGIN IF md5(pg_get_functiondef('ta_uta_prod_private.default_night_context_r30k(text,date)'::regprocedure)) IS DISTINCT FROM '68216c6f0334dd5400118ca4cc82657e' THEN RAISE EXCEPTION 'R175_BASELINE';END IF;END $$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.default_weekly_off_night_context_r175(p_emp text,p_day date)
RETURNS TABLE(effective_shift_code text,schedule_source text)
LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' AS $$
WITH s AS MATERIALIZED (
 SELECT z.effective_shift_code,z.schedule_source,p_day+z.shift_start_time ps,p_day+1+z.shift_end_time pe
 FROM public._ta_resolve_effective_normal_shift_v61476(p_emp,p_day) z
 WHERE current_user='postgres' AND p_day>=date'2026-12-01' AND p_day<(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date
 AND z.effective_shift_code IN('S134','S135') AND z.is_workday AND z.is_night_shift AND z.shift_start_time=time'19:30'
 AND z.shift_end_time=CASE z.effective_shift_code WHEN 'S134' THEN time'05:00' ELSE time'04:30' END
 AND z.schedule_source IN('EMPLOYEE_DEFAULT_SHIFT','WORK_PATTERN_DEFAULT_SHIFT')
 AND public._ta_expected_workday_v61448(p_emp,p_day)=0
 AND EXISTS(SELECT 1 FROM public.ta_resolve_employee_work_pattern_v651(p_emp,p_day) p WHERE extract(dow FROM p_day)::int=any(p.weekly_off_dows))
 AND NOT EXISTS(SELECT 1 FROM public.shift_calendar sc WHERE sc.emp_code=public.normalize_emp_code(p_emp) AND sc.work_date=p_day)
 AND NOT EXISTS(SELECT 1 FROM public.holidays h WHERE h.holiday_date BETWEEN p_day-1 AND p_day+1)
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
$$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.default_weekly_off_night_context_r175(text,date) FROM PUBLIC,anon,authenticated,service_role;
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
 AND NOT EXISTS(SELECT 1 FROM public.holidays h WHERE h.holiday_date BETWEEN p_day-1 AND p_day+1)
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
$function$
;
DO $$ DECLARE p oid; b oid; d text; nh text; BEGIN SELECT oid INTO STRICT p FROM pg_proc WHERE pronamespace='ta_uta_prod_private'::regnamespace AND proname='recover_offday_out_r128'; SELECT oid INTO STRICT b FROM pg_proc WHERE pronamespace='ta_uta_prod_private'::regnamespace AND proname='default_night_context_r30k'; d:=pg_get_functiondef(p); IF md5(d) IS DISTINCT FROM '823ea0aa4b6d9d70e153911a16cf7eb8' OR strpos(d,'68216c6f0334dd5400118ca4cc82657e')=0 THEN RAISE EXCEPTION 'R175_GUARD_BASELINE:recover_offday_out_r128';END IF;nh:=md5(pg_get_functiondef(b));IF nh='68216c6f0334dd5400118ca4cc82657e' THEN RAISE EXCEPTION 'R175_GUARD_NOT_CHANGED';END IF;EXECUTE replace(d,'68216c6f0334dd5400118ca4cc82657e',nh);END $$;
DO $$ DECLARE p oid; b oid; d text; nh text; BEGIN SELECT oid INTO STRICT p FROM pg_proc WHERE pronamespace='ta_uta_prod_private'::regnamespace AND proname='run_boundary_bulk_r43f'; SELECT oid INTO STRICT b FROM pg_proc WHERE pronamespace='ta_uta_prod_private'::regnamespace AND proname='default_night_context_r30k'; d:=pg_get_functiondef(p); IF md5(d) IS DISTINCT FROM 'a746a235ae527cc5d7f139e84c879eb9' OR strpos(d,'68216c6f0334dd5400118ca4cc82657e')=0 THEN RAISE EXCEPTION 'R175_GUARD_BASELINE:run_boundary_bulk_r43f';END IF;nh:=md5(pg_get_functiondef(b));IF nh='68216c6f0334dd5400118ca4cc82657e' THEN RAISE EXCEPTION 'R175_GUARD_NOT_CHANGED';END IF;EXECUTE replace(d,'68216c6f0334dd5400118ca4cc82657e',nh);END $$;
DO $$ DECLARE p oid; b oid; d text; nh text; BEGIN SELECT oid INTO STRICT p FROM pg_proc WHERE pronamespace='ta_uta_prod_private'::regnamespace AND proname='run_offday_out_r128'; SELECT oid INTO STRICT b FROM pg_proc WHERE pronamespace='ta_uta_prod_private'::regnamespace AND proname='recover_offday_out_r128'; d:=pg_get_functiondef(p); IF md5(d) IS DISTINCT FROM '4625fb2c3e502d9e9b0e0dd9a207800c' OR strpos(d,'823ea0aa4b6d9d70e153911a16cf7eb8')=0 THEN RAISE EXCEPTION 'R175_GUARD_BASELINE:run_offday_out_r128';END IF;nh:=md5(pg_get_functiondef(b));IF nh='823ea0aa4b6d9d70e153911a16cf7eb8' THEN RAISE EXCEPTION 'R175_GUARD_NOT_CHANGED';END IF;EXECUTE replace(d,'823ea0aa4b6d9d70e153911a16cf7eb8',nh);END $$;
DO $$ DECLARE p oid; b oid; d text; nh text; BEGIN SELECT oid INTO STRICT p FROM pg_proc WHERE pronamespace='ta_uta_prod_private'::regnamespace AND proname='tick_supplemental_recovery_r128'; SELECT oid INTO STRICT b FROM pg_proc WHERE pronamespace='ta_uta_prod_private'::regnamespace AND proname='run_offday_out_r128'; d:=pg_get_functiondef(p); IF md5(d) IS DISTINCT FROM 'ad77af3a63aff3fed9a88e30370ca4d9' OR strpos(d,'4625fb2c3e502d9e9b0e0dd9a207800c')=0 THEN RAISE EXCEPTION 'R175_GUARD_BASELINE:tick_supplemental_recovery_r128';END IF;nh:=md5(pg_get_functiondef(b));IF nh='4625fb2c3e502d9e9b0e0dd9a207800c' THEN RAISE EXCEPTION 'R175_GUARD_NOT_CHANGED';END IF;EXECUTE replace(d,'4625fb2c3e502d9e9b0e0dd9a207800c',nh);END $$;
DO $$ DECLARE p oid; b oid; d text; nh text; BEGIN SELECT oid INTO STRICT p FROM pg_proc WHERE pronamespace='ta_uta_prod_private'::regnamespace AND proname='tick_supplemental_recovery_r129'; SELECT oid INTO STRICT b FROM pg_proc WHERE pronamespace='ta_uta_prod_private'::regnamespace AND proname='tick_supplemental_recovery_r128'; d:=pg_get_functiondef(p); IF md5(d) IS DISTINCT FROM '76b2fac84cad89bef79f5c454e35970f' OR strpos(d,'ad77af3a63aff3fed9a88e30370ca4d9')=0 THEN RAISE EXCEPTION 'R175_GUARD_BASELINE:tick_supplemental_recovery_r129';END IF;nh:=md5(pg_get_functiondef(b));IF nh='ad77af3a63aff3fed9a88e30370ca4d9' THEN RAISE EXCEPTION 'R175_GUARD_NOT_CHANGED';END IF;EXECUTE replace(d,'ad77af3a63aff3fed9a88e30370ca4d9',nh);END $$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.apply_workday_night_r175(p_emp text, p_day date, p_batch uuid, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE e text:=public.normalize_emp_code(p_emp);d date:=p_day;t timestamp:=clock_timestamp() AT TIME ZONE 'Asia/Bangkok';today date:=t::date;
 z record;prevz record;nextz record;k record;src jsonb;src2 jsonb;ci timestamp;co timestamp;ps timestamp;pe timestamp;
 prior_g public.ta_pattern_gf_punch_days_v616gf%rowtype; prior_exists boolean; prior_json jsonb; next_g public.ta_pattern_gf_punch_days_v616gf%rowtype; next_exists boolean; next_json jsonb; next_hash text; source_at timestamptz; n int; qn int;
 h text; prev2_hash text; next2_hash text; prev_hash text; credit_hash text; log_hash text; plan_hash text;
 aw public.attendance_workday%rowtype;c public.ta_attendance_calculations%rowtype;
 paid numeric;reg numeric;ot numeric;late numeric;early numeric;expected_status text;v jsonb;report jsonb;err text;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR nullif(e,'') IS NULL OR d IS NULL OR p_batch IS NULL OR d<greatest(date'2026-12-02',today-62) OR t<d+1+time'21:00' OR d>today-1 THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF ta_uta_prod_private.assert_baseline_r1()<>14 OR EXISTS(SELECT 1 FROM (VALUES
 ('public._ta_pattern_ge_neighbor_hash_v616ge(text,date)','6feed5eb5bde25e6f67b065ed8cd37c4'),
 ('public._ta_pattern_gf_punch_capture_v616gf()','9cb005eb1433e35a60bd518eb47b7049'),
 ('public._ta_pattern_gf_punch_enqueue_v616gf(text,date)','b43ea1719ba8908e0a69c3ce327a8927'),
 ('public._ta_pattern_gf_punch_step_v616gf()','793d5d33af12bfa769ce2c942f855719'),
 ('public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])','632a1a818928284ef31c0ee36d8bb4a7'),
 ('public._ta_resolve_effective_normal_shift_v61476(text,date)','11736f48874be26f99317aea947ed7ba'),
 ('public._ta_missing_punch_hold_r28b(text,date)','101beae960cca0340bbe00c03a2b4e18'),
 ('public._ta_expected_workday_v61448(text,date)','5d718ffd213d85d70927a5eeb011ab2a'),
 ('public._ta_previous_cross_midnight_context_v61450(text,date)','94fa25e4a31283a20129c79f0555efb5'),
 ('ta_uta_prod_private.business_snapshot_r46(text,date)','bfa6280fb1cad12863dd6fe5a7e32610'),
 ('ta_uta_prod_private.export_evidence_r1(date)','1f698b01751ce6231093b8fa147970b9'),
 ('ta_uta_prod_private.csv_protected_r90(text,date)','7fbe747fcb4efd544cba721dbf99367e'),
 ('public.ta_import_time_csv_chunk_r90(uuid,jsonb)','305bebdbded12ef08c1a151f9513ea3f'),
 ('public.ta_finish_time_csv_import_r90(uuid)','b4f727b30532cfd4051f56aa11df82a0')
 ) x(sig,hash) WHERE md5(pg_get_functiondef(to_regprocedure(x.sig))) IS DISTINCT FROM x.hash) THEN RETURN jsonb_build_object('status','STOP_R140_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND enabled)
 OR NOT EXISTS(SELECT 1 FROM public.ta_texttime_auto_control_v616gm06b WHERE id=1 AND is_enabled AND arm_mode='LIVE') OR NOT EXISTS(SELECT 1 FROM public.ta_texttime_settings_v616gm02 WHERE singleton AND auto_apply_enabled)
 OR t::time BETWEEN time'20:45' AND time'21:40'
 OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING')
 OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED'))
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND daily_limit-day_handled>=100)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND max_total_steps-handled_steps>=100)
 THEN RETURN jsonb_build_object('status','YIELD_GATE');END IF;
 LOCK TABLE public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.r140_night_audit IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 LOCK TABLE public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,ta_uta_prod_private.r90_csv_endpoint_receipts,ta_uta_prod_private.r90_csv_finish_receipts,public.ta_time_csv_import_batches,public.ta_time_correction_requests IN SHARE MODE NOWAIT;
 IF NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',d)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today)
 OR EXISTS(SELECT 1 FROM generate_series(-1,1) g(i) WHERE public._ta_missing_punch_hold_r28b(e,d+i) IS DISTINCT FROM true)
 OR public._ta_expected_workday_v61448(e,d) IS DISTINCT FROM 1
 OR NOT coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d)->>'configured')::boolean,false) OR NOT coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d)->>'allowed')::boolean,false)
 THEN RETURN jsonb_build_object('status','HOLD_PERIOD_OR_EXPECTED');END IF;
 SELECT * INTO z FROM public._ta_resolve_effective_normal_shift_v61476(e,d);
 IF NOT FOUND OR z.is_workday IS DISTINCT FROM true OR z.is_night_shift IS DISTINCT FROM true OR z.effective_shift_code NOT IN('S134','S135') OR z.shift_start_time IS DISTINCT FROM time'19:30' OR z.shift_end_time IS DISTINCT FROM (CASE WHEN z.effective_shift_code='S135' THEN time'04:30' ELSE time'05:00' END) THEN RETURN jsonb_build_object('status','HOLD_SHIFT');END IF;
 ps:=d+z.shift_start_time;pe:=d+1+z.shift_end_time;
 SELECT * INTO prevz FROM public._ta_resolve_effective_normal_shift_v61476(e,d-1);
 IF NOT FOUND OR prevz.is_night_shift IS DISTINCT FROM true OR prevz.shift_start_time IS DISTINCT FROM time'19:30' OR prevz.shift_end_time IS NULL OR prevz.shift_end_time NOT IN(time'04:30',time'05:00') THEN RETURN jsonb_build_object('status','HOLD_PREVIOUS_OWNERSHIP');END IF;
 SELECT * INTO nextz FROM public._ta_resolve_effective_normal_shift_v61476(e,d+1);
 IF NOT FOUND OR nextz.is_night_shift IS DISTINCT FROM true OR nextz.shift_start_time IS DISTINCT FROM time'19:30' OR nextz.shift_end_time IS NULL OR nextz.shift_end_time NOT IN(time'04:30',time'05:00') THEN RETURN jsonb_build_object('status','HOLD_NEXT_OWNERSHIP');END IF;
 IF (SELECT count(*) FROM public.employees x WHERE public.normalize_emp_code(x."EmployeeId")=e AND x.start_date<=d-1 AND coalesce(x.resign_date,'infinity')>=d+1)<>1
 OR EXISTS(SELECT 1 FROM generate_series(-1,1) g(i) WHERE public._ta_is_employee_suspended_v616az(e,d+i) IS DISTINCT FROM false)
 OR (SELECT count(*) FROM public.ta_resolve_employee_work_pattern_v651(e,d) p WHERE p.break_minutes=60 AND p.standard_work_minutes IN(480,510))<>1
 OR EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_attendance_certifications WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_time_correction_requests WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_portal_partial_leave_overlays_v61511 WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1 AND is_active)
 OR EXISTS(SELECT 1 FROM public.ta_leave_requests l JOIN public.ta_leave_request_days ld ON ld.request_id=l.id WHERE l.emp_code=e AND ld.leave_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1 AND (locked_at IS NOT NULL OR confirmed_at IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1 AND (certificate_id IS NOT NULL OR time_correction_request_id IS NOT NULL OR leave_request_id IS NOT NULL OR coalesce(leave_units,0)>0))
 OR EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 AND dispatched_at IS NULL)
 OR EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE emp_code=e AND earned_from_date=d)
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts WHERE emp_code=e AND punch_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM ta_uta_private.raw_rows_v1 x WHERE x.source_kind<>'TEXTTIME' AND x.rejection_reason IS NULL AND x.normalized_punch->>'emp'=e AND (x.normalized_punch->>'stamp')::timestamp::date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 AND (status<>'PROCESSED' OR processed_source_at IS NULL OR processed_source_at<last_source_at))
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r140_night_audit WHERE batch_id=p_batch AND emp_code=e AND work_date=d AND status='VERIFIED')
 THEN RETURN jsonb_build_object('status','HOLD_PROTECTED_CONTEXT');END IF;
 IF EXISTS(SELECT 1 FROM public.ta_daily_work_plans p WHERE p.emp_code=e AND p.work_date BETWEEN d-1 AND d+1 AND p.status<>'CANCELLED' AND (p.status IS DISTINCT FROM 'CONFIRMED' OR p.template_code NOT IN('ST5','ST6') OR p.calculation_note IS DISTINCT FROM 'V6.14.4 NORMAL' OR p.day_override_type IS NOT NULL OR p.custom_segments IS NOT NULL OR p.customer_window_start IS NOT NULL OR p.customer_window_end IS NOT NULL OR p.source_leave_request_id IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments p WHERE p.emp_code=e AND p.work_date BETWEEN d-1 AND d+1 AND (p.work_date=d OR p.work_mode_code IS DISTINCT FROM 'DYNAMIC_OFF' OR p.generated_shift_code IS NOT NULL OR p.first_segment_end IS NOT NULL OR p.second_segment_start IS NOT NULL OR p.second_segment_planned_end IS NOT NULL OR p.custom_start_time IS NOT NULL OR p.custom_end_time IS NOT NULL OR p.planned_minutes IS DISTINCT FROM 0 OR public._ta_expected_workday_v61448(e,p.work_date) IS DISTINCT FROM 0))
 OR EXISTS(SELECT 1 FROM public.shift_calendar WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 GROUP BY work_date HAVING count(*)>1)
 THEN RETURN jsonb_build_object('status','HOLD_SPECIAL_PLAN');END IF;
 -- Allow an absent target or a precisely neutral blank target, not a certified/decided or partial result.
 IF EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date=d) THEN
  IF (SELECT count(*) FROM public.attendance_workday a JOIN public.ta_attendance_calculations pc USING(emp_code,work_date) WHERE a.emp_code=e AND a.work_date=d AND a.first_in IS NULL AND a.last_out IS NULL AND a.actual_in_at IS NULL AND a.actual_out_at IS NULL AND a.source_in_date IS NULL AND a.source_out_date IS NULL AND pc.expected_day=1 AND pc.day_type='WORKDAY' AND pc.calculation_status='COVERAGE_UNKNOWN' AND pc.paid_work_minutes=0 AND pc.payable_minutes=0 AND pc.actual_elapsed_minutes=0 AND pc.absence_minutes=0 AND pc.absence_reason IS NULL AND pc.segment_count=1 AND pc.planned_start_at=ps AND pc.planned_end_at=pe)<>1
  OR (SELECT count(*) FROM public.ta_attendance_segment_results s WHERE s.emp_code=e AND s.work_date=d AND s.segment_type='WORK' AND s.actual_start_at IS NULL AND s.actual_end_at IS NULL AND s.actual_overlap_minutes=0)<>1
  OR (SELECT count(*) FROM public.ta_attendance_segment_results WHERE emp_code=e AND work_date=d)<>1
  THEN RETURN jsonb_build_object('status','HOLD_TARGET_NOT_NEUTRAL');END IF;
 ELSIF EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d) OR EXISTS(SELECT 1 FROM public.ta_attendance_segment_results WHERE emp_code=e AND work_date=d) THEN RETURN jsonb_build_object('status','HOLD_ORPHAN_TARGET');END IF;
 SELECT count(*) n,min(r.punch_date+r.punch_time) ci,max(r.punch_date+r.punch_time) co,(array_agg(r.id ORDER BY r.punch_date,r.punch_time,r.id))[1] i,(array_agg(r.id ORDER BY r.punch_date,r.punch_time,r.id))[2] o,(array_agg(r.batch_id::text ORDER BY r.punch_date,r.punch_time,r.id))[1] ib,(array_agg(r.batch_id::text ORDER BY r.punch_date,r.punch_time,r.id))[2] ob INTO k
 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date+r.punch_time BETWEEN ps-interval'6 hours' AND pe+interval'8 hours';
 ci:=k.ci;co:=k.co;
 IF k.n<>2 OR ci IS NULL OR co IS NULL OR ci NOT BETWEEN ps-interval'3 hours' AND ps+interval'3 hours' OR co NOT BETWEEN pe-interval'3 hours' AND pe+interval'3 hours' OR ci::date<>d OR co::date<>d+1 OR co-greatest(ci,ps)<interval'5 hours' OR (ci>=ps+interval'1 minute' AND co<pe) THEN RETURN jsonb_build_object('status','HOLD_RAW_WINDOW');END IF;
 src:=ta_uta_prod_private.export_evidence_r1(d);src2:=ta_uta_prod_private.export_evidence_r1(d+1);
 IF src->>'exact_copy_match' IS DISTINCT FROM 'true' OR src->>'metadata_match' IS DISTINCT FROM 'true' OR (src->>'raw_mismatches')::int IS DISTINCT FROM 0 OR (src->>'normalized_mismatches')::int IS DISTINCT FROM 0
 OR src2->>'exact_copy_match' IS DISTINCT FROM 'true' OR src2->>'metadata_match' IS DISTINCT FROM 'true' OR (src2->>'raw_mismatches')::int IS DISTINCT FROM 0 OR (src2->>'normalized_mismatches')::int IS DISTINCT FROM 0
 OR src2->>'batch_id' IS DISTINCT FROM p_batch::text OR k.ib IS NULL OR k.ib NOT IN(src->>'batch_id',src2->>'batch_id') OR k.ob IS DISTINCT FROM p_batch::text
 OR (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(d,d+1))<>2
 OR (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.id IN(k.i,k.o) AND r.parse_status='VALID' AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=r.punch_date+r.punch_time)<>2 THEN RETURN jsonb_build_object('status','HOLD_SOURCE_EVIDENCE');END IF;
 IF EXISTS(SELECT 1 FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date+x.inout_time BETWEEN ps-interval'6 hours' AND pe+interval'8 hours')
 OR EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date IN(d-2,d-1,d+1,d+2) AND (a.source_in_date+a.first_in IN(ci,co) OR a.source_out_date+a.last_out IN(ci,co) OR a.actual_in_at IN(ci,co) OR a.actual_out_at IN(ci,co) OR (((a.first_in IS NULL)<>(a.last_out IS NULL)) AND (coalesce(a.actual_in_at,a.source_in_date+a.first_in,a.actual_out_at,a.source_out_date+a.last_out) IS NULL OR coalesce(a.actual_in_at,a.source_in_date+a.first_in,a.actual_out_at,a.source_out_date+a.last_out) BETWEEN ps-interval'6 hours' AND pe+interval'8 hours'))))
 OR EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(e,d) x WHERE x.previous_owned_until_at>=ci)
 THEN RETURN jsonb_build_object('status','HOLD_OWNERSHIP');END IF;
 SELECT * INTO prior_g FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d-1 FOR UPDATE NOWAIT;
 prior_exists:=FOUND;prior_json:=CASE WHEN prior_exists THEN to_jsonb(prior_g) ELSE NULL END;
 SELECT * INTO next_g FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d+1 FOR UPDATE NOWAIT;
 next_exists:=FOUND;next_json:=CASE WHEN next_exists THEN to_jsonb(next_g) ELSE NULL END;
 h:=public._ta_pattern_ge_neighbor_hash_v616ge(e,d);
 prev_hash:=md5((ta_uta_prod_private.business_snapshot_r46(e,d-1)-'logs')::text);next_hash:=md5((ta_uta_prod_private.business_snapshot_r46(e,d+1)-'logs')::text);
 prev2_hash:=md5(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text);
 next2_hash:=md5(ta_uta_prod_private.business_snapshot_r46(e,d+2)::text);
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO credit_hash FROM public.ta_comp_off_credits x;
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO log_hash FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date BETWEEN d-2 AND d+2 AND (x.inout_date+x.inout_time) NOT IN(ci,co);
 SELECT md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')) INTO plan_hash;
 paid:=round(extract(epoch FROM(co-greatest(ci,ps)))/60-60,2);
 ot:=round(greatest(0,extract(epoch FROM(co-pe))/60),2);
 reg:=round(paid-greatest(0,extract(epoch FROM(co-pe))/60),2);
 late:=round(greatest(0,extract(epoch FROM(ci-ps))/60),2);early:=round(greatest(0,extract(epoch FROM(pe-co))/60),2);
 expected_status:=CASE WHEN late>=30 THEN 'ABSENT' WHEN late>0 AND early>0 THEN 'LATE_AND_EARLY_LEAVE' WHEN late>0 THEN 'LATE' WHEN early>0 THEN 'EARLY_LEAVE' WHEN ot>0 THEN 'OVERTIME' ELSE 'NORMAL' END;
 BEGIN
  INSERT INTO public.time_logs(emp_code,inout_date,inout_time,inout_mode,verify_mode,reader_name,remarks,source_sheet,source_file,source_row_no,raw_data,source_hash)
  SELECT e,r.punch_date,r.punch_time,CASE WHEN r.id=k.i THEN 'IN' ELSE 'OUT' END,'TEXTTIME_R140','TEXTTIME_EMAIL','Verified overnight pair at intake','TEXTTIME','TEXTTIME_R140_NIGHT',r.line_no,jsonb_build_object('intake_version','R140_NIGHT','batch_id',r.batch_id,'raw_punch_id',r.id,'work_date',d,'source_coverage_verified',false),'TEXTTIME_R140:'||md5(e||'|'||d||'|'||r.id)
  FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.id IN(k.i,k.o) AND r.parse_status='VALID';
  GET DIAGNOSTICS n=ROW_COUNT;IF n<>2 THEN RAISE EXCEPTION 'R140_INSERT_SCOPE';END IF;
  SELECT count(*) INTO qn FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date IN(d-1,d,d+1) AND status='PENDING' AND last_source_at>=statement_timestamp();
  IF qn<>3 THEN RAISE EXCEPTION 'R140_QUEUE_SCOPE';END IF;
  SELECT last_source_at INTO STRICT source_at FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d AND status='PENDING';
  IF prior_exists THEN UPDATE public.ta_pattern_gf_punch_days_v616gf SET event_count=prior_g.event_count,last_source_at=prior_g.last_source_at,processed_source_at=prior_g.processed_source_at,status=prior_g.status,last_error=prior_g.last_error,updated_at=prior_g.updated_at WHERE emp_code=e AND work_date=d-1 AND status='PENDING' AND event_count=prior_g.event_count+1 AND last_source_at>=statement_timestamp();
  ELSE DELETE FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d-1 AND status='PENDING' AND event_count=1 AND processed_source_at IS NULL AND last_source_at>=statement_timestamp();END IF;
  GET DIAGNOSTICS n=ROW_COUNT;IF n<>1 THEN RAISE EXCEPTION 'R140_PREVIOUS_QUEUE';END IF;
  IF next_exists THEN UPDATE public.ta_pattern_gf_punch_days_v616gf SET event_count=next_g.event_count,last_source_at=next_g.last_source_at,processed_source_at=next_g.processed_source_at,status=next_g.status,last_error=next_g.last_error,updated_at=next_g.updated_at WHERE emp_code=e AND work_date=d+1 AND status='PENDING' AND event_count=next_g.event_count+1 AND last_source_at>=statement_timestamp();
  ELSE DELETE FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d+1 AND status='PENDING' AND event_count=1 AND processed_source_at IS NULL AND last_source_at>=statement_timestamp();END IF;
  GET DIAGNOSTICS n=ROW_COUNT;IF n<>1 THEN RAISE EXCEPTION 'R140_NEXT_QUEUE';END IF;
  v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,ARRAY[e]);
  SELECT * INTO STRICT aw FROM public.attendance_workday WHERE emp_code=e AND work_date=d;
  SELECT * INTO STRICT c FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d;
  IF v->>'recalculated' IS DISTINCT FROM 'true' OR v->>'attendance_workday_rebuilt' IS DISTINCT FROM 'true'
  OR aw.source_in_date+aw.first_in IS DISTINCT FROM ci OR aw.source_out_date+aw.last_out IS DISTINCT FROM co OR aw.is_night_shift IS DISTINCT FROM true OR aw.expected_day IS DISTINCT FROM 1 OR aw.locked_at IS NOT NULL OR aw.confirmed_at IS NOT NULL
  OR c.expected_day IS DISTINCT FROM 1 OR c.day_type IS DISTINCT FROM 'WORKDAY' OR c.planned_start_at IS DISTINCT FROM ps OR c.planned_end_at IS DISTINCT FROM pe OR c.calculation_status IS DISTINCT FROM expected_status OR c.paid_work_minutes IS DISTINCT FROM paid
  OR c.regular_minutes IS NULL OR abs(c.regular_minutes-reg)>0.01 OR c.overtime_minutes IS NULL OR abs(c.overtime_minutes-ot)>0.01 OR c.break_deducted_minutes IS DISTINCT FROM 60 OR c.late_minutes IS DISTINCT FROM late OR c.early_leave_minutes IS DISTINCT FROM early OR c.absence_minutes IS DISTINCT FROM (CASE WHEN late>=30 THEN late ELSE 0 END) OR c.absence_reason IS NOT NULL OR c.offday_work_minutes IS DISTINCT FROM 0 OR c.comp_off_earned IS DISTINCT FROM false
  OR c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL OR c.leave_request_id IS NOT NULL
  OR NOT EXISTS(SELECT 1 FROM public.ta_attendance_segment_results s WHERE s.emp_code=e AND s.work_date=d AND s.segment_type='WORK' AND s.actual_start_at IS NOT NULL AND s.actual_end_at IS NOT NULL)
  OR NOT EXISTS(SELECT 1 FROM public.ta_attendance_detail_view a WHERE a.emp_code=e AND a.work_date=d AND a.first_in=ci::time AND a.last_out=co::time)
  OR public._ta_pattern_ge_neighbor_hash_v616ge(e,d) IS DISTINCT FROM h
  OR md5((ta_uta_prod_private.business_snapshot_r46(e,d-1)-'logs')::text) IS DISTINCT FROM prev_hash OR md5((ta_uta_prod_private.business_snapshot_r46(e,d+1)-'logs')::text) IS DISTINCT FROM next_hash OR md5(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text) IS DISTINCT FROM prev2_hash OR md5(ta_uta_prod_private.business_snapshot_r46(e,d+2)::text) IS DISTINCT FROM next2_hash
  OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x) IS DISTINCT FROM credit_hash
  OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date BETWEEN d-2 AND d+2 AND (x.inout_date+x.inout_time) NOT IN(ci,co)) IS DISTINCT FROM log_hash
  OR md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')) IS DISTINCT FROM plan_hash
  OR (SELECT to_jsonb(x) FROM public.ta_pattern_gf_punch_days_v616gf x WHERE x.emp_code=e AND x.work_date=d-1) IS DISTINCT FROM prior_json OR (SELECT to_jsonb(x) FROM public.ta_pattern_gf_punch_days_v616gf x WHERE x.emp_code=e AND x.work_date=d+1) IS DISTINCT FROM next_json
  THEN RAISE EXCEPTION 'R140_CANONICAL_PARITY status:%/% paid:%/% regular:%/% ot:%/% neighbor:%',expected_status,c.calculation_status,paid,c.paid_work_minutes,reg,c.regular_minutes,ot,c.overtime_minutes,public._ta_pattern_ge_neighbor_hash_v616ge(e,d)=h;END IF;
  UPDATE public.ta_pattern_gf_punch_days_v616gf SET status='PROCESSED',processed_source_at=source_at,updated_at=clock_timestamp()
   WHERE emp_code=e AND work_date=d AND status='PENDING' AND last_source_at=source_at;
  IF NOT FOUND THEN RAISE EXCEPTION 'R140_TARGET_QUEUE_CHANGED';END IF;
  report:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ROLLED_BACK' ELSE 'COMMITTED' END,'batch_id',p_batch,'in_batch_id',k.ib,'out_batch_id',k.ob,'work_date',d,'in',ci,'out',co,'raw_in_id',k.i,'raw_out_id',k.o,'paid',paid,'regular',reg,'ot',ot,'calculation_status',c.calculation_status,'context_rule','R175_WORKDAY_NIGHT','previous_queue_existed',prior_exists,'previous_queue_unchanged',true,'next_queue_unchanged',true,'next_snapshot_hash',next_hash,'previous_snapshot_hash',prev_hash,'neighbor_unchanged',true,'schedule_unchanged',true,'credits_unchanged',true,'source_exports_verified',true,'target_verified',true,'source_coverage_verified',false,'finalization_authorized',false);
  INSERT INTO ta_uta_prod_private.r140_night_audit(batch_id,emp_code,work_date,status,detail) VALUES(p_batch,e,d,'VERIFIED',report)
   ON CONFLICT(batch_id,emp_code,work_date) DO UPDATE SET status=excluded.status,detail=excluded.detail,attempted_at=clock_timestamp() WHERE r140_night_audit.status='HOLD';
  IF NOT FOUND THEN RAISE EXCEPTION 'R140_AUDIT_CONFLICT';END IF;
  IF p_preview THEN RAISE EXCEPTION USING ERRCODE='ZX140',MESSAGE='PREVIEW';END IF;
  RETURN report;
 EXCEPTION WHEN SQLSTATE 'ZX140' THEN RETURN report;
 WHEN OTHERS THEN GET STACKED DIAGNOSTICS err=MESSAGE_TEXT;RETURN jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,250),'sqlstate',SQLSTATE);
 END;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$function$
;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.apply_weekly_off_night_r175(p_emp text, p_day date, p_batch uuid, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE e text:=public.normalize_emp_code(p_emp);d date:=p_day;t timestamp:=clock_timestamp() AT TIME ZONE 'Asia/Bangkok';today date:=t::date;
 z record;prevz record;nextz record;k record;src jsonb;src2 jsonb;ci timestamp;co timestamp;ps timestamp;pe timestamp;
 prior_g public.ta_pattern_gf_punch_days_v616gf%rowtype; prior_exists boolean; prior_json jsonb; next_g public.ta_pattern_gf_punch_days_v616gf%rowtype; next_exists boolean; next_json jsonb; next_hash text; source_at timestamptz; n int; qn int;
 h text; prev2_hash text; next2_hash text; prev_hash text; credit_hash text; log_hash text; plan_hash text;
 aw public.attendance_workday%rowtype;c public.ta_attendance_calculations%rowtype;
 paid numeric;reg numeric;ot numeric;late numeric;early numeric;expected_status text;expected_credit int;v jsonb;report jsonb;err text;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR nullif(e,'') IS NULL OR d IS NULL OR p_batch IS NULL OR d<greatest(date'2026-12-02',today-62) OR t<d+1+time'21:00' OR d>today-1 THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF ta_uta_prod_private.assert_baseline_r1()<>14 OR EXISTS(SELECT 1 FROM (VALUES
 ('public._ta_pattern_ge_neighbor_hash_v616ge(text,date)','6feed5eb5bde25e6f67b065ed8cd37c4'),
 ('public._ta_pattern_gf_punch_capture_v616gf()','9cb005eb1433e35a60bd518eb47b7049'),
 ('public._ta_pattern_gf_punch_enqueue_v616gf(text,date)','b43ea1719ba8908e0a69c3ce327a8927'),
 ('public._ta_pattern_gf_punch_step_v616gf()','793d5d33af12bfa769ce2c942f855719'),
 ('public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])','632a1a818928284ef31c0ee36d8bb4a7'),
 ('public._ta_resolve_effective_normal_shift_v61476(text,date)','11736f48874be26f99317aea947ed7ba'),
 ('public._ta_missing_punch_hold_r28b(text,date)','101beae960cca0340bbe00c03a2b4e18'),
 ('public._ta_expected_workday_v61448(text,date)','5d718ffd213d85d70927a5eeb011ab2a'),
 ('public._ta_previous_cross_midnight_context_v61450(text,date)','94fa25e4a31283a20129c79f0555efb5'),
 ('ta_uta_prod_private.business_snapshot_r46(text,date)','bfa6280fb1cad12863dd6fe5a7e32610'),
 ('ta_uta_prod_private.export_evidence_r1(date)','1f698b01751ce6231093b8fa147970b9'),
 ('ta_uta_prod_private.csv_protected_r90(text,date)','7fbe747fcb4efd544cba721dbf99367e'),
 ('public.ta_import_time_csv_chunk_r90(uuid,jsonb)','305bebdbded12ef08c1a151f9513ea3f'),
 ('public.ta_finish_time_csv_import_r90(uuid)','b4f727b30532cfd4051f56aa11df82a0')
 ) x(sig,hash) WHERE md5(pg_get_functiondef(to_regprocedure(x.sig))) IS DISTINCT FROM x.hash) THEN RETURN jsonb_build_object('status','STOP_R140_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND enabled)
 OR NOT EXISTS(SELECT 1 FROM public.ta_texttime_auto_control_v616gm06b WHERE id=1 AND is_enabled AND arm_mode='LIVE') OR NOT EXISTS(SELECT 1 FROM public.ta_texttime_settings_v616gm02 WHERE singleton AND auto_apply_enabled)
 OR t::time BETWEEN time'20:45' AND time'21:40'
 OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING')
 OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED'))
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND daily_limit-day_handled>=100)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND max_total_steps-handled_steps>=100)
 THEN RETURN jsonb_build_object('status','YIELD_GATE');END IF;
 LOCK TABLE public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.r140_night_audit IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 LOCK TABLE public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,ta_uta_prod_private.r90_csv_endpoint_receipts,ta_uta_prod_private.r90_csv_finish_receipts,public.ta_time_csv_import_batches,public.ta_time_correction_requests IN SHARE MODE NOWAIT;
 IF NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',d)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today)
 OR EXISTS(SELECT 1 FROM generate_series(-1,1) g(i) WHERE public._ta_missing_punch_hold_r28b(e,d+i) IS DISTINCT FROM true)
 OR public._ta_expected_workday_v61448(e,d) IS DISTINCT FROM 0
 OR EXISTS(SELECT 1 FROM public.shift_calendar WHERE emp_code=e AND work_date=d)
 OR NOT EXISTS(SELECT 1 FROM public.ta_resolve_employee_work_pattern_v651(e,d) p WHERE extract(dow FROM d)::int=any(p.weekly_off_dows))
 OR NOT coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d)->>'configured')::boolean,false) OR NOT coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d)->>'allowed')::boolean,false)
 THEN RETURN jsonb_build_object('status','HOLD_PERIOD_OR_EXPECTED');END IF;
 SELECT * INTO z FROM public._ta_resolve_effective_normal_shift_v61476(e,d);
 IF NOT FOUND OR z.is_workday IS DISTINCT FROM true OR z.is_night_shift IS DISTINCT FROM true OR z.effective_shift_code NOT IN('S134','S135') OR z.shift_start_time IS DISTINCT FROM time'19:30' OR z.shift_end_time IS DISTINCT FROM (CASE WHEN z.effective_shift_code='S135' THEN time'04:30' ELSE time'05:00' END) THEN RETURN jsonb_build_object('status','HOLD_SHIFT');END IF;
 ps:=d+z.shift_start_time;pe:=d+1+z.shift_end_time;
 SELECT * INTO prevz FROM public._ta_resolve_effective_normal_shift_v61476(e,d-1);
 IF NOT FOUND OR NOT coalesce((prevz.is_night_shift AND prevz.shift_start_time=time'19:30' AND prevz.shift_end_time IN(time'04:30',time'05:00')) OR (NOT prevz.is_night_shift AND prevz.effective_shift_code IN('S043','STD','OS043','OSTD') AND prevz.shift_start_time=time'08:30' AND prevz.shift_end_time IN(time'17:30',time'18:00') AND d-1+prevz.shift_end_time+interval'3 hours'<ps-interval'3 hours'),false) THEN RETURN jsonb_build_object('status','HOLD_PREVIOUS_OWNERSHIP');END IF;
 SELECT * INTO nextz FROM public._ta_resolve_effective_normal_shift_v61476(e,d+1);
 IF NOT FOUND OR NOT coalesce((nextz.is_night_shift AND nextz.shift_start_time=time'19:30' AND nextz.shift_end_time IN(time'04:30',time'05:00')) OR (NOT nextz.is_night_shift AND nextz.effective_shift_code IN('S043','STD','OS043','OSTD') AND nextz.shift_start_time=time'08:30' AND nextz.shift_end_time IN(time'17:30',time'18:00')),false) THEN RETURN jsonb_build_object('status','HOLD_NEXT_OWNERSHIP');END IF;
 IF NOT (prevz.is_night_shift AND nextz.is_night_shift) THEN RETURN jsonb_build_object('status','HOLD_R173_NOT_CONTINUOUS_NIGHT'); END IF;
 IF (SELECT count(*) FROM public.employees x WHERE public.normalize_emp_code(x."EmployeeId")=e AND x.start_date<=d-1 AND coalesce(x.resign_date,'infinity')>=d+1)<>1
 OR EXISTS(SELECT 1 FROM generate_series(-1,1) g(i) WHERE public._ta_is_employee_suspended_v616az(e,d+i) IS DISTINCT FROM false)
 OR (SELECT count(*) FROM public.ta_resolve_employee_work_pattern_v651(e,d) p WHERE p.break_minutes=60 AND p.standard_work_minutes IN(480,510))<>1
 OR EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_attendance_certifications WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_time_correction_requests WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_portal_partial_leave_overlays_v61511 WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1 AND is_active)
 OR EXISTS(SELECT 1 FROM public.ta_leave_requests l JOIN public.ta_leave_request_days ld ON ld.request_id=l.id WHERE l.emp_code=e AND ld.leave_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1 AND (locked_at IS NOT NULL OR confirmed_at IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1 AND (certificate_id IS NOT NULL OR time_correction_request_id IS NOT NULL OR leave_request_id IS NOT NULL OR coalesce(leave_units,0)>0))
 OR EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 AND dispatched_at IS NULL)
 OR EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE emp_code=e AND earned_from_date=d)
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts WHERE emp_code=e AND punch_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM ta_uta_private.raw_rows_v1 x WHERE x.source_kind<>'TEXTTIME' AND x.rejection_reason IS NULL AND x.normalized_punch->>'emp'=e AND (x.normalized_punch->>'stamp')::timestamp::date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 AND (status<>'PROCESSED' OR processed_source_at IS NULL OR processed_source_at<last_source_at))
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r140_night_audit WHERE batch_id=p_batch AND emp_code=e AND work_date=d AND status='VERIFIED')
 THEN RETURN jsonb_build_object('status','HOLD_PROTECTED_CONTEXT');END IF;
 IF EXISTS(SELECT 1 FROM public.ta_daily_work_plans p WHERE p.emp_code=e AND p.work_date BETWEEN d-1 AND d+1 AND p.status<>'CANCELLED' AND (p.status IS DISTINCT FROM 'CONFIRMED' OR p.template_code NOT IN('ST5','ST6') OR p.calculation_note IS DISTINCT FROM 'V6.14.4 NORMAL' OR p.day_override_type IS NOT NULL OR p.custom_segments IS NOT NULL OR p.customer_window_start IS NOT NULL OR p.customer_window_end IS NOT NULL OR p.source_leave_request_id IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments p WHERE p.emp_code=e AND p.work_date BETWEEN d-1 AND d+1 AND (p.work_date=d OR p.work_mode_code IS DISTINCT FROM 'DYNAMIC_OFF' OR p.generated_shift_code IS NOT NULL OR p.first_segment_end IS NOT NULL OR p.second_segment_start IS NOT NULL OR p.second_segment_planned_end IS NOT NULL OR p.custom_start_time IS NOT NULL OR p.custom_end_time IS NOT NULL OR p.planned_minutes IS DISTINCT FROM 0))
 OR EXISTS(SELECT 1 FROM public.shift_calendar WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 GROUP BY work_date HAVING count(*)>1)
 THEN RETURN jsonb_build_object('status','HOLD_SPECIAL_PLAN');END IF;
 -- Allow an absent target or a precisely neutral blank target, not a certified/decided or partial result.
 IF EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date=d) THEN RETURN jsonb_build_object('status','HOLD_TARGET_EXISTS');
 ELSIF EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d) OR EXISTS(SELECT 1 FROM public.ta_attendance_segment_results WHERE emp_code=e AND work_date=d) THEN RETURN jsonb_build_object('status','HOLD_ORPHAN_TARGET');END IF;
 SELECT count(*) n,min(r.punch_date+r.punch_time) ci,max(r.punch_date+r.punch_time) co,(array_agg(r.id ORDER BY r.punch_date,r.punch_time,r.id))[1] i,(array_agg(r.id ORDER BY r.punch_date,r.punch_time,r.id))[2] o,(array_agg(r.batch_id::text ORDER BY r.punch_date,r.punch_time,r.id))[1] ib,(array_agg(r.batch_id::text ORDER BY r.punch_date,r.punch_time,r.id))[2] ob INTO k
 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date+r.punch_time BETWEEN ps-interval'6 hours' AND pe+interval'8 hours';
 ci:=k.ci;co:=k.co;
 IF k.n<>2 OR ci IS NULL OR co IS NULL OR ci NOT BETWEEN ps-interval'3 hours' AND ps+interval'3 hours' OR co NOT BETWEEN pe-interval'3 hours' AND pe+interval'3 hours' OR ci::date<>d OR co::date<>d+1 OR co-greatest(ci,ps)<interval'5 hours' THEN RETURN jsonb_build_object('status','HOLD_RAW_WINDOW');END IF;
 IF NOT nextz.is_night_shift AND co>=d+1+nextz.shift_start_time-interval'3 hours' THEN RETURN jsonb_build_object('status','HOLD_R163_NEXT_WINDOW_OVERLAP');END IF;
 src:=ta_uta_prod_private.export_evidence_r1(d);src2:=ta_uta_prod_private.export_evidence_r1(d+1);
 IF src->>'exact_copy_match' IS DISTINCT FROM 'true' OR src->>'metadata_match' IS DISTINCT FROM 'true' OR (src->>'raw_mismatches')::int IS DISTINCT FROM 0 OR (src->>'normalized_mismatches')::int IS DISTINCT FROM 0
 OR src2->>'exact_copy_match' IS DISTINCT FROM 'true' OR src2->>'metadata_match' IS DISTINCT FROM 'true' OR (src2->>'raw_mismatches')::int IS DISTINCT FROM 0 OR (src2->>'normalized_mismatches')::int IS DISTINCT FROM 0
 OR src2->>'batch_id' IS DISTINCT FROM p_batch::text OR k.ib IS NULL OR k.ib NOT IN(src->>'batch_id',src2->>'batch_id') OR k.ob IS DISTINCT FROM p_batch::text
 OR (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(d,d+1))<>2
 OR (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.id IN(k.i,k.o) AND r.parse_status='VALID' AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=r.punch_date+r.punch_time)<>2 THEN RETURN jsonb_build_object('status','HOLD_SOURCE_EVIDENCE');END IF;
 IF EXISTS(SELECT 1 FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date+x.inout_time BETWEEN ps-interval'6 hours' AND pe+interval'8 hours')
 OR EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date IN(d-2,d-1,d+1,d+2) AND (a.source_in_date+a.first_in IN(ci,co) OR a.source_out_date+a.last_out IN(ci,co) OR a.actual_in_at IN(ci,co) OR a.actual_out_at IN(ci,co) OR a.actual_out_at IN(ci,co) OR (((a.first_in IS NULL)<>(a.last_out IS NULL)) AND (coalesce(a.actual_in_at,a.source_in_date+a.first_in,a.actual_out_at,a.source_out_date+a.last_out) IS NULL OR coalesce(a.actual_in_at,a.source_in_date+a.first_in,a.actual_out_at,a.source_out_date+a.last_out) BETWEEN ps-interval'6 hours' AND pe+interval'8 hours'))))
 OR EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(e,d) x WHERE x.previous_owned_until_at>=ci)
 THEN RETURN jsonb_build_object('status','HOLD_OWNERSHIP');END IF;
 SELECT * INTO prior_g FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d-1 FOR UPDATE NOWAIT;
 prior_exists:=FOUND;prior_json:=CASE WHEN prior_exists THEN to_jsonb(prior_g) ELSE NULL END;
 SELECT * INTO next_g FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d+1 FOR UPDATE NOWAIT;
 next_exists:=FOUND;next_json:=CASE WHEN next_exists THEN to_jsonb(next_g) ELSE NULL END;
 h:=public._ta_pattern_ge_neighbor_hash_v616ge(e,d);
 prev_hash:=md5((ta_uta_prod_private.business_snapshot_r46(e,d-1)-'logs')::text);next_hash:=md5((ta_uta_prod_private.business_snapshot_r46(e,d+1)-'logs')::text);
 prev2_hash:=md5(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text);
 next2_hash:=md5(ta_uta_prod_private.business_snapshot_r46(e,d+2)::text);
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO credit_hash FROM public.ta_comp_off_credits x WHERE NOT(x.emp_code=e AND x.earned_from_date=d);
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO log_hash FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date BETWEEN d-2 AND d+2 AND (x.inout_date+x.inout_time) NOT IN(ci,co);
 SELECT md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')) INTO plan_hash;
 paid:=round(extract(epoch FROM(co-greatest(ci,ps)))/60-60,2);
 ot:=0;reg:=0;late:=round(greatest(0,extract(epoch FROM(ci-ps))/60),2);early:=round(greatest(0,extract(epoch FROM(pe-co))/60),2);
 expected_status:='WORKED_ON_WEEKLY_OFF';
 BEGIN
  INSERT INTO public.time_logs(emp_code,inout_date,inout_time,inout_mode,verify_mode,reader_name,remarks,source_sheet,source_file,source_row_no,raw_data,source_hash)
  SELECT e,r.punch_date,r.punch_time,CASE WHEN r.id=k.i THEN 'IN' ELSE 'OUT' END,'TEXTTIME_R140','TEXTTIME_EMAIL','Verified overnight pair at intake','TEXTTIME','TEXTTIME_R140_NIGHT',r.line_no,jsonb_build_object('intake_version','R173_WEEKLY_OFF_NIGHT','batch_id',r.batch_id,'raw_punch_id',r.id,'work_date',d,'source_coverage_verified',false),'TEXTTIME_R140:'||md5(e||'|'||d||'|'||r.id)
  FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.id IN(k.i,k.o) AND r.parse_status='VALID';
  GET DIAGNOSTICS n=ROW_COUNT;IF n<>2 THEN RAISE EXCEPTION 'R140_INSERT_SCOPE';END IF;
  SELECT count(*) INTO qn FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date IN(d-1,d,d+1) AND status='PENDING' AND last_source_at>=statement_timestamp();
  IF qn<>3 THEN RAISE EXCEPTION 'R140_QUEUE_SCOPE';END IF;
  SELECT last_source_at INTO STRICT source_at FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d AND status='PENDING';
  IF prior_exists THEN UPDATE public.ta_pattern_gf_punch_days_v616gf SET event_count=prior_g.event_count,last_source_at=prior_g.last_source_at,processed_source_at=prior_g.processed_source_at,status=prior_g.status,last_error=prior_g.last_error,updated_at=prior_g.updated_at WHERE emp_code=e AND work_date=d-1 AND status='PENDING' AND event_count=prior_g.event_count+1 AND last_source_at>=statement_timestamp();
  ELSE DELETE FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d-1 AND status='PENDING' AND event_count=1 AND processed_source_at IS NULL AND last_source_at>=statement_timestamp();END IF;
  GET DIAGNOSTICS n=ROW_COUNT;IF n<>1 THEN RAISE EXCEPTION 'R140_PREVIOUS_QUEUE';END IF;
  IF next_exists THEN UPDATE public.ta_pattern_gf_punch_days_v616gf SET event_count=next_g.event_count,last_source_at=next_g.last_source_at,processed_source_at=next_g.processed_source_at,status=next_g.status,last_error=next_g.last_error,updated_at=next_g.updated_at WHERE emp_code=e AND work_date=d+1 AND status='PENDING' AND event_count=next_g.event_count+1 AND last_source_at>=statement_timestamp();
  ELSE DELETE FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d+1 AND status='PENDING' AND event_count=1 AND processed_source_at IS NULL AND last_source_at>=statement_timestamp();END IF;
  GET DIAGNOSTICS n=ROW_COUNT;IF n<>1 THEN RAISE EXCEPTION 'R140_NEXT_QUEUE';END IF;
  v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,ARRAY[e]);
  SELECT * INTO STRICT aw FROM public.attendance_workday WHERE emp_code=e AND work_date=d;
  SELECT * INTO STRICT c FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d;
  IF v->>'recalculated' IS DISTINCT FROM 'true' OR v->>'attendance_workday_rebuilt' IS DISTINCT FROM 'true'
  OR aw.source_in_date+aw.first_in IS DISTINCT FROM ci OR aw.source_out_date+aw.last_out IS DISTINCT FROM co OR aw.is_night_shift IS DISTINCT FROM true OR aw.expected_day IS DISTINCT FROM 0 OR aw.locked_at IS NOT NULL OR aw.confirmed_at IS NOT NULL
  OR c.expected_day IS DISTINCT FROM 0 OR c.day_type IS DISTINCT FROM 'WEEKLY_OFF' OR c.planned_start_at IS DISTINCT FROM ps OR c.planned_end_at IS DISTINCT FROM pe OR c.calculation_status IS DISTINCT FROM expected_status OR c.paid_work_minutes IS DISTINCT FROM paid
  OR c.regular_minutes IS NULL OR abs(c.regular_minutes-reg)>0.01 OR c.overtime_minutes IS NULL OR abs(c.overtime_minutes-ot)>0.01 OR c.break_deducted_minutes IS DISTINCT FROM 60 OR c.late_minutes IS DISTINCT FROM late OR c.early_leave_minutes IS DISTINCT FROM early OR c.absence_minutes IS DISTINCT FROM 0 OR c.absence_reason IS NOT NULL OR c.offday_work_minutes IS DISTINCT FROM paid OR c.comp_off_earned IS DISTINCT FROM c.allow_comp_off
  OR c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL OR c.leave_request_id IS NOT NULL
  OR NOT EXISTS(SELECT 1 FROM public.ta_attendance_segment_results s WHERE s.emp_code=e AND s.work_date=d AND s.segment_type='WORK' AND s.actual_start_at IS NOT NULL AND s.actual_end_at IS NOT NULL)
  OR NOT EXISTS(SELECT 1 FROM public.ta_attendance_detail_view a WHERE a.emp_code=e AND a.work_date=d AND a.first_in=ci::time AND a.last_out=co::time)
  OR public._ta_pattern_ge_neighbor_hash_v616ge(e,d) IS DISTINCT FROM h
  OR md5((ta_uta_prod_private.business_snapshot_r46(e,d-1)-'logs')::text) IS DISTINCT FROM prev_hash OR md5((ta_uta_prod_private.business_snapshot_r46(e,d+1)-'logs')::text) IS DISTINCT FROM next_hash OR md5(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text) IS DISTINCT FROM prev2_hash OR md5(ta_uta_prod_private.business_snapshot_r46(e,d+2)::text) IS DISTINCT FROM next2_hash
  OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x WHERE NOT(x.emp_code=e AND x.earned_from_date=d)) IS DISTINCT FROM credit_hash
  OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date BETWEEN d-2 AND d+2 AND (x.inout_date+x.inout_time) NOT IN(ci,co)) IS DISTINCT FROM log_hash
  OR md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')) IS DISTINCT FROM plan_hash
  OR (SELECT to_jsonb(x) FROM public.ta_pattern_gf_punch_days_v616gf x WHERE x.emp_code=e AND x.work_date=d-1) IS DISTINCT FROM prior_json OR (SELECT to_jsonb(x) FROM public.ta_pattern_gf_punch_days_v616gf x WHERE x.emp_code=e AND x.work_date=d+1) IS DISTINCT FROM next_json
  THEN RAISE EXCEPTION 'R173_PARITY status:% paid:%/% late:% early:% break:% absence:% off:% credit:%/% schedule:%/% aw:%/% segment:%',c.calculation_status,paid,c.paid_work_minutes,c.late_minutes,c.early_leave_minutes,c.break_deducted_minutes,c.absence_minutes,c.offday_work_minutes,c.comp_off_earned,c.allow_comp_off,c.planned_start_at=ps,c.planned_end_at=pe,aw.source_in_date+aw.first_in=ci,aw.source_out_date+aw.last_out=co,(SELECT count(*) FROM public.ta_attendance_segment_results s WHERE s.emp_code=e AND s.work_date=d AND s.segment_type='WORK' AND s.actual_start_at IS NOT NULL AND s.actual_end_at IS NOT NULL);END IF;
  expected_credit:=CASE WHEN c.comp_off_earned THEN 1 ELSE 0 END;
  IF (SELECT count(*) FROM public.ta_comp_off_credits WHERE emp_code=e AND earned_from_date=d)<>expected_credit OR (expected_credit=1 AND NOT EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE emp_code=e AND earned_from_date=d AND earned_units=1 AND used_units=0 AND status='AVAILABLE' AND source_type='AUTO_WEEKLY_OFF_WORK')) THEN RAISE EXCEPTION 'R173_CREDIT_PARITY';END IF;
  UPDATE public.ta_pattern_gf_punch_days_v616gf SET status='PROCESSED',processed_source_at=source_at,updated_at=clock_timestamp()
   WHERE emp_code=e AND work_date=d AND status='PENDING' AND last_source_at=source_at;
  IF NOT FOUND THEN RAISE EXCEPTION 'R140_TARGET_QUEUE_CHANGED';END IF;
  report:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ROLLED_BACK' ELSE 'COMMITTED' END,'batch_id',p_batch,'in_batch_id',k.ib,'out_batch_id',k.ob,'work_date',d,'in',ci,'out',co,'raw_in_id',k.i,'raw_out_id',k.o,'paid',paid,'regular',reg,'ot',ot,'calculation_status',c.calculation_status,'context_rule','R175_WEEKLY_OFF_CONTINUOUS_NIGHT','comp_off_earned',c.comp_off_earned,'previous_shift',prevz.effective_shift_code,'next_shift',nextz.effective_shift_code,'previous_queue_existed',prior_exists,'previous_queue_unchanged',true,'next_queue_unchanged',true,'next_snapshot_hash',next_hash,'previous_snapshot_hash',prev_hash,'neighbor_unchanged',true,'schedule_unchanged',true,'other_credits_unchanged',true,'source_exports_verified',true,'target_verified',true,'source_coverage_verified',false,'finalization_authorized',false);
  INSERT INTO ta_uta_prod_private.r140_night_audit(batch_id,emp_code,work_date,status,detail) VALUES(p_batch,e,d,'VERIFIED',report)
   ON CONFLICT(batch_id,emp_code,work_date) DO UPDATE SET status=excluded.status,detail=excluded.detail,attempted_at=clock_timestamp() WHERE r140_night_audit.status='HOLD';
  IF NOT FOUND THEN RAISE EXCEPTION 'R140_AUDIT_CONFLICT';END IF;
  IF p_preview THEN RAISE EXCEPTION USING ERRCODE='ZX140',MESSAGE='PREVIEW';END IF;
  RETURN report;
 EXCEPTION WHEN SQLSTATE 'ZX140' THEN RETURN report;
 WHEN OTHERS THEN GET STACKED DIAGNOSTICS err=MESSAGE_TEXT;RETURN jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,250),'sqlstate',SQLSTATE);
 END;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.apply_workday_night_r175(text,date,uuid,boolean),ta_uta_prod_private.apply_weekly_off_night_r175(text,date,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;
