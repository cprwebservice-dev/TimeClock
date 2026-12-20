CREATE TABLE ta_uta_prod_private.r137_recent_off_retry(
 emp_code text NOT NULL, work_date date NOT NULL, source_fingerprint text NOT NULL,
 last_attempt timestamptz NOT NULL DEFAULT clock_timestamp(), detail jsonb NOT NULL,
 PRIMARY KEY(emp_code,work_date,source_fingerprint)
);
ALTER TABLE ta_uta_prod_private.r137_recent_off_retry ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE ta_uta_prod_private.r137_recent_off_retry FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.run_recent_weekly_off_r137(p_preview boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql
SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s'
AS $fn$
DECLARE t timestamptz:=clock_timestamp(); local_t timestamp:=t AT TIME ZONE 'Asia/Bangkok'; today date:=local_t::date;
 k record; p jsonb; v jsonb; gate jsonb; route text; err text; attempted int:=0; done int:=0; passed int:=0; held int:=0; routes jsonb:='{}';
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL THEN RAISE EXCEPTION 'R137_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.recover_recent_weekly_off_r137(text,date,boolean)'::regprocedure)) IS DISTINCT FROM '62bc3a53ff5f2a2691459f083a42168c' THEN RETURN jsonb_build_object('status','STOP_R137_BASELINE');END IF;
 IF local_t::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED')) OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') THEN RETURN jsonb_build_object('status','YIELD_CAPACITY');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 gate:=ta_uta_prod_private.shared_postcheck_r70();
 IF gate->>'status' IS DISTINCT FROM 'POSTCHECK_OK' THEN RETURN gate;END IF;
 FOR k IN
  WITH raw AS MATERIALIZED (
   SELECT public.normalize_emp_code(r.emp_code) e,r.punch_date d,min(r.punch_time) ci,max(r.punch_time) co,md5(string_agg(r.id::text,',' ORDER BY r.id)) fingerprint
   FROM ta_uta_prod_private.r93_verified_exports(today-1,today) x
   JOIN public.ta_texttime_raw_punches_v616gm02 r ON r.batch_id=x.batch AND r.punch_date=x.export_day AND r.parse_status='VALID'
   WHERE local_t>=x.export_day+time'21:40'
   GROUP BY 1,2 HAVING count(*)=2
  )
  SELECT r.e,r.d,r.fingerprint FROM raw r
  WHERE ci BETWEEN time'05:30' AND time'11:30' AND co BETWEEN time'14:30' AND time'20:30' AND co-greatest(ci,time'08:30')>=interval'5 hours'
  AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=r.e AND a.work_date=r.d)
  AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=r.e AND l.inout_date=r.d)
  AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r137_recent_off_retry x WHERE x.emp_code=r.e AND x.work_date=r.d AND x.source_fingerprint=r.fingerprint AND x.last_attempt>t-interval'45 minutes')
  AND EXISTS(SELECT 1 FROM public.attendance_workday a JOIN public.ta_attendance_calculations c USING(emp_code,work_date) WHERE a.emp_code=r.e AND a.work_date=r.d-1 AND a.first_in IS NOT NULL AND a.last_out IS NOT NULL AND a.source_in_date=a.work_date AND a.source_out_date=a.work_date AND a.locked_at IS NULL AND a.confirmed_at IS NULL AND c.expected_day=1 AND c.paid_work_minutes>0 AND c.calculation_status IN('NORMAL','EARLY_LEAVE','OVERTIME') AND coalesce(c.absence_minutes,0)=0)
  AND EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(r.e,r.d) z WHERE z.effective_shift_code='S043' AND NOT z.is_night_shift AND z.schedule_source='WORK_PATTERN_DEFAULT_SHIFT' AND z.employee_default_shift_code IS NULL AND z.pattern_code='TECH_6D')
  AND public._ta_expected_workday_v61448(r.e,r.d)=0
  ORDER BY r.d,r.e LIMIT 5
 LOOP
  EXIT WHEN clock_timestamp()-t>interval'12 seconds';
  BEGIN
   p:=ta_uta_prod_private.recover_recent_weekly_off_r137(k.e,k.d,true); v:=p;
   IF p->>'status'='PREVIEW_ROLLED_BACK' THEN
    IF p->>'independent_postcheck' IS DISTINCT FROM 'true' OR p->>'same_day_guard' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'R137_PREVIEW_PARITY';END IF;
    IF NOT p_preview THEN
     v:=ta_uta_prod_private.recover_recent_weekly_off_r137(k.e,k.d,false);
     IF v->>'status'='COMMITTED' AND (v-'status'-'punches') IS DISTINCT FROM (p-'status'-'punches') THEN RAISE EXCEPTION 'R137_COMMIT_PARITY';END IF;
    END IF;
   END IF;
  EXCEPTION WHEN OTHERS THEN GET STACKED DIAGNOSTICS err=MESSAGE_TEXT;v:=jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,150));END;
  route:=coalesce(v->>'status','UNKNOWN');attempted:=attempted+1;
  routes:=jsonb_set(routes,ARRAY[route],to_jsonb(coalesce((routes->>route)::int,0)+1),true);
  IF route='COMMITTED' THEN done:=done+1;
  ELSIF route='PREVIEW_ROLLED_BACK' THEN passed:=passed+1;
  ELSIF route IN('BUSY_NO_CHANGES','YIELD_CAPACITY','STOP_BASELINE_CHANGED','HOLD_SHARED_POSTCHECK') THEN RETURN v||jsonb_build_object('attempted',attempted,'recovered',done,'routes',routes);
  ELSE held:=held+1;
   IF NOT p_preview THEN
    INSERT INTO ta_uta_prod_private.r137_recent_off_retry(emp_code,work_date,source_fingerprint,detail) VALUES(k.e,k.d,k.fingerprint,v)
    ON CONFLICT(emp_code,work_date,source_fingerprint) DO UPDATE SET detail=excluded.detail,last_attempt=clock_timestamp();
   END IF;
  END IF;
 END LOOP;
 RETURN jsonb_build_object('status',CASE WHEN done>0 THEN 'BATCH_COMMITTED' WHEN p_preview THEN 'PREVIEW_COMPLETE' ELSE 'SCAN_COMPLETE' END,'attempted',attempted,'recovered',done,'preview_passed',passed,'held',held,'routes',routes);
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.run_recent_weekly_off_r137(boolean) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.tick_texttime_r137()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' SET statement_timeout TO '240s'
AS $fn$
DECLARE r jsonb;s jsonb;t timestamptz:=clock_timestamp();
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R137_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_r136()'::regprocedure)) IS DISTINCT FROM '16c9f92ecb9ea4a263e3dc9b466eab6c' THEN RETURN jsonb_build_object('status','STOP_R137_BASELINE');END IF;
 r:=ta_uta_prod_private.tick_texttime_r136();
 IF r->>'status'='IDLE' AND clock_timestamp()-t<interval'5 seconds' THEN
  s:=ta_uta_prod_private.run_recent_weekly_off_r137(false);
  RETURN r||jsonb_build_object('r137',s);
 END IF;
 RETURN r;
END;
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_texttime_r137() FROM PUBLIC,anon,authenticated,service_role;

DO $guard$
DECLARE j record;
BEGIN
 SELECT * INTO STRICT j FROM cron.job WHERE jobname='timeclock_texttime_gm06b_5min';
 IF NOT j.active OR j.schedule IS DISTINCT FROM '1,7,11,17,21,27,31,37,41,47,51,57 * * * *' OR j.command IS DISTINCT FROM 'select ta_uta_prod_private.tick_texttime_r136();' THEN RAISE EXCEPTION 'R137_CRON_BASELINE';END IF;
 PERFORM cron.alter_job(j.jobid,command:='select ta_uta_prod_private.tick_texttime_r137();');
END
$guard$;
