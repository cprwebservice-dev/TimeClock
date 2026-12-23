-- TimeClock R213: Work Pattern handoff for mature days with adjacent certification.
-- Existing GF writers keep certification, source ownership, +/-3h windows, period,
-- and postcheck safeguards. Only queue missing calculations; no direct attendance
-- or certification write, no reopening, no status fabrication and no new cron.
DO $r213_pre$
BEGIN
 IF md5(pg_get_functiondef('public._ta_dispatch_effective_pattern_r29h(integer)'::regprocedure)) IS DISTINCT FROM 'c2d35de017ddf37e44090851aa288ee9' THEN
   RAISE EXCEPTION 'R213_DISPATCH_BASELINE_CHANGED';
 END IF;
 IF md5(pg_get_functiondef('public._ta_pattern_gf_punch_step_v616gf()'::regprocedure)) IS DISTINCT FROM '793d5d33af12bfa769ce2c942f855719'
 OR md5(pg_get_functiondef('ta_uta_prod_private.apply_adjacent_gf_r176(text,date,boolean)'::regprocedure)) IS DISTINCT FROM '6e061c7e342b581eb3edb83c9a1fc67e'
 OR md5(pg_get_functiondef('ta_uta_prod_private.run_adjacent_gf_r176(integer,boolean)'::regprocedure)) IS DISTINCT FROM 'a7d20d746d8c9ebe7d9db212b98ab958'
 OR md5(pg_get_functiondef('ta_uta_prod_private.tick_verified_adjacent_context_r204(boolean)'::regprocedure)) IS DISTINCT FROM '4d8cbd7beb481147e20ed70c196a7214'
 THEN RAISE EXCEPTION 'R213_PROTECTED_GF_ROUTE_CHANGED'; END IF;
END
$r213_pre$;

CREATE OR REPLACE FUNCTION public._ta_dispatch_effective_pattern_r29h(p_limit integer)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
 SET lock_timeout TO '750ms'
AS $function$
 DECLARE
   v_today date:=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date;
   v_limit integer:=greatest(0,least(40,coalesce(p_limit,0)));
   v_count integer;
 BEGIN
   IF current_user<>'postgres' THEN RAISE EXCEPTION 'R29H_OWNER_REQUIRED'; END IF;
   IF v_limit=0 THEN RETURN 0; END IF;
   IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN 0; END IF;
   IF NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled)
     OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled)
     OR md5(pg_get_functiondef('public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])'::regprocedure))<>'632a1a818928284ef31c0ee36d8bb4a7'
     OR md5(pg_get_functiondef('public._ta_missing_punch_hold_r28b(text,date)'::regprocedure))<>'101beae960cca0340bbe00c03a2b4e18'
     OR md5(pg_get_functiondef('public._ta_apply_absence_v664()'::regprocedure))<>'64400badf370fbb65c43a630ac97576d'
     OR NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='public.ta_attendance_calculations'::regclass AND tgname='trg_zz_ta_calc_absence_v664' AND tgenabled='O')
   THEN RAISE EXCEPTION 'R29H_PIPELINE_GUARD_FAILED'; END IF;
   -- First effective month only: GE retains its original historical snapshot.
   -- No future days, no reopening, and no rewriting existing GF keys.
   WITH events AS MATERIALIZED (
     SELECT e.emp_code,e.start_date,e.end_date
     FROM public.ta_pattern_recalc_events_v616ga e
     WHERE e.event_status='PENDING' AND e.start_date<v_today
       AND e.start_date>=date '2026-11-01'
       AND e.start_date>=(e.created_at AT TIME ZONE 'Asia/Bangkok')::date
       AND e.start_date>=date_trunc('month',v_today-31)::date
   ), days AS MATERIALIZED (
     SELECT DISTINCT e.emp_code,g::date AS work_date
     FROM events e CROSS JOIN LATERAL generate_series(
       greatest(e.start_date,v_today-31),
       least(coalesce(e.end_date,v_today-1),v_today-1,
         (date_trunc('month',e.start_date)+interval '1 month - 1 day')::date,
         coalesce((SELECT min(p.effective_from)-1 FROM public.ta_employee_work_patterns p
           WHERE public.normalize_emp_code(p.emp_code)=e.emp_code AND p.effective_from>e.start_date),'infinity'::date)),
       interval '1 day') g
   ), missing AS MATERIALIZED (
     SELECT d.* FROM days d
     WHERE NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf p
       WHERE p.emp_code=d.emp_code AND p.work_date=d.work_date)
   ), eligible AS MATERIALIZED (
     SELECT d.* FROM missing d
     WHERE public._ta_employee_start_date_v61529f9(d.emp_code)<=d.work_date
       AND coalesce(public._ta_employee_resign_date_v61529f14(d.emp_code),'infinity'::date)>=d.work_date
       AND (
         public._ta_missing_punch_hold_r28b(d.emp_code,d.work_date)
         OR (
           -- R213: route only uncalculated, matured, open-period days to the
           -- existing adjacent-certification GF handlers. Never loosen R28B
           -- itself (it also controls absence evaluation and UI).
           d.work_date>=date '2026-12-01' AND d.work_date<=v_today-2
           AND EXISTS (SELECT 1 FROM public.ta_system_periods sp
             WHERE sp.period_month=date_trunc('month',d.work_date)::date
               AND sp.schedule_open IS TRUE AND sp.certification_open IS TRUE
               AND v_today<=sp.schedule_edit_deadline AND v_today<=sp.attendance_certify_deadline)
           AND EXISTS (SELECT 1 FROM public.ta_attendance_certifications c
             WHERE public.normalize_emp_code(c.emp_code)=d.emp_code
               AND c.work_date IN(d.work_date-1,d.work_date+1)
               AND upper(btrim(coalesce(c.status,'')))='CERTIFIED')
           AND NOT EXISTS (SELECT 1 FROM public.ta_attendance_certifications c
             WHERE public.normalize_emp_code(c.emp_code)=d.emp_code AND c.work_date=d.work_date)
           AND NOT EXISTS (SELECT 1 FROM public.attendance_workday a
             WHERE public.normalize_emp_code(a.emp_code)=d.emp_code
               AND a.work_date BETWEEN d.work_date-1 AND d.work_date+1
               AND (a.locked_at IS NOT NULL OR (a.work_date=d.work_date AND a.confirmed_at IS NOT NULL)))
           AND NOT EXISTS (SELECT 1 FROM public.ta_portal_partial_leave_overlays_v61511 lo
             WHERE public.normalize_emp_code(lo.emp_code)=d.emp_code AND lo.work_date=d.work_date AND lo.is_active)
           AND NOT EXISTS (SELECT 1 FROM public.ta_attendance_calculations c
             WHERE public.normalize_emp_code(c.emp_code)=d.emp_code AND c.work_date=d.work_date)
           AND (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(d.work_date,d.work_date+1))=2
           AND EXISTS (
             SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(d.emp_code,d.work_date) s
             WHERE s.effective_shift_code IN('STD','S043','S134','S135','OSTD','OS043','OS134','OS135')
               AND s.shift_start_time IS NOT NULL AND s.shift_end_time IS NOT NULL
               AND (public._ta_expected_workday_v61448(d.emp_code,d.work_date)=1
                 OR EXISTS (
                   SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 r
                   WHERE public.normalize_emp_code(r.emp_code)=d.emp_code AND r.parse_status='VALID'
                     AND r.punch_date BETWEEN d.work_date AND d.work_date+1
                     AND r.punch_date+r.punch_time BETWEEN d.work_date+s.shift_start_time-interval '3 hours'
                       AND d.work_date+s.shift_end_time+CASE WHEN s.shift_end_time<=s.shift_start_time THEN interval '1 day' ELSE interval '0 day' END+interval '3 hours'
                 )
                 OR EXISTS (
                   SELECT 1 FROM public.time_logs r
                   WHERE public.normalize_emp_code(r.emp_code)=d.emp_code
                     AND r.inout_date BETWEEN d.work_date AND d.work_date+1
                     AND r.inout_date+r.inout_time BETWEEN d.work_date+s.shift_start_time-interval '3 hours'
                       AND d.work_date+s.shift_end_time+CASE WHEN s.shift_end_time<=s.shift_start_time THEN interval '1 day' ELSE interval '0 day' END+interval '3 hours'
                 ))
           )
         )
       )
       AND coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d.work_date)->>'allowed')::boolean,false)
       AND coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d.work_date)->>'configured')::boolean,false)
     ORDER BY d.work_date,d.emp_code LIMIT v_limit
   )
   INSERT INTO public.ta_pattern_gf_punch_days_v616gf(emp_code,work_date,status,last_source_at)
   SELECT emp_code,work_date,'PENDING',statement_timestamp() FROM eligible
   ON CONFLICT(emp_code,work_date) DO NOTHING;
   GET DIAGNOSTICS v_count=ROW_COUNT;
   RETURN v_count;
 END
 $function$
;

DO $r213_post$
BEGIN
 IF NOT EXISTS (SELECT 1 FROM pg_proc WHERE oid='public._ta_dispatch_effective_pattern_r29h(integer)'::regprocedure
   AND NOT prosecdef AND pg_get_userbyid(proowner)='postgres' AND proacl::text='{postgres=X/postgres}'
   AND prosrc LIKE '%R213: route only uncalculated%')
 THEN RAISE EXCEPTION 'R213_FUNCTION_OR_ACL_POSTCHECK_FAILED'; END IF;
END
$r213_post$;
