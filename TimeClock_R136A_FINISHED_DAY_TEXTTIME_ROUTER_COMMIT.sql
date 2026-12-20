-- R136A: use the existing TextTime cron only; run after a WAITING_ATTENDANCE result.
-- Protected, overnight, unfinished, ambiguous and unverified keys remain for the canonical worker.
CREATE TABLE ta_uta_prod_private.r136_finished_day_retry (
 emp_code text NOT NULL,work_date date NOT NULL,source_at timestamptz NOT NULL,
 last_attempt timestamptz NOT NULL DEFAULT clock_timestamp(),detail jsonb NOT NULL,
 PRIMARY KEY(emp_code,work_date,source_at)
);
ALTER TABLE ta_uta_prod_private.r136_finished_day_retry ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE ta_uta_prod_private.r136_finished_day_retry FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION ta_uta_prod_private.run_finished_current_day_r136(p_batch uuid,p_preview boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s'
AS $fn$
DECLARE k record; r jsonb; v jsonb; g jsonb; t timestamptz:=clock_timestamp(); d date:=(t AT TIME ZONE 'Asia/Bangkok')::date;
 attempted int:=0; recovered int:=0; passed int:=0; held int:=0; route text; routes jsonb:='{}'; err text;
BEGIN
 IF current_user<>'postgres' OR p_batch IS NULL OR p_preview IS NULL THEN RAISE EXCEPTION 'R136_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.recover_finished_current_day_r136(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'b5db947f0b3064eafa6bfb031ccef4f6' THEN RETURN jsonb_build_object('status','STOP_R136_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE batch_id=p_batch AND status='WAITING_ATTENDANCE')
 OR EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf p WHERE p.status='PENDING' AND p.work_date<d AND public._ta_missing_punch_hold_r28b(p.emp_code,p.work_date))
 THEN RETURN jsonb_build_object('status','YIELD_EXISTING_WORKER');END IF;
 g:=ta_uta_prod_private.shared_postcheck_r70(); IF g->>'status' IS DISTINCT FROM 'POSTCHECK_OK' THEN RETURN g;END IF;
 FOR k IN SELECT p.emp_code,p.work_date,p.last_source_at FROM public.ta_pattern_gf_punch_days_v616gf p
 CROSS JOIN LATERAL public._ta_resolve_effective_normal_shift_v61476(p.emp_code,p.work_date) z
 WHERE p.status='PENDING' AND p.work_date=d AND z.is_workday AND NOT z.is_night_shift AND z.effective_shift_code IN('S043','STD')
 AND (t AT TIME ZONE 'Asia/Bangkok')>=d+z.shift_end_time+interval '3 hours'
 AND public._ta_missing_punch_hold_r28b(p.emp_code,d)
 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=p.emp_code AND l.inout_date=d AND l.raw_data->>'batch_id'=p_batch::text AND l.raw_data->>'work_date'=d::text AND l.source_file IN('TEXTTIME_V3_AUTO_NORMAL','TEXTTIME_V3_PATTERN_S043'))=2
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=p.emp_code AND a.work_date=d)
 AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r136_finished_day_retry a WHERE a.emp_code=p.emp_code AND a.work_date=d AND a.source_at=p.last_source_at AND a.last_attempt>t-interval '30 minutes')
 ORDER BY p.last_source_at,p.emp_code LIMIT 5 LOOP
  EXIT WHEN clock_timestamp()-t>interval '20 seconds';
  BEGIN
   r:=ta_uta_prod_private.recover_finished_current_day_r136(k.emp_code,d,p_batch,true); v:=r;
   IF r->>'status'='PREVIEW_ROLLED_BACK' THEN
    IF r->>'neighbor_unchanged' IS DISTINCT FROM 'true' OR r->>'export_exact_copy' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'R136_PREVIEW_PARITY';END IF;
    IF NOT p_preview THEN
     v:=ta_uta_prod_private.recover_finished_current_day_r136(k.emp_code,d,p_batch,false);
     IF v->>'status'='COMMITTED' AND (v-'status') IS DISTINCT FROM (r-'status') THEN RAISE EXCEPTION 'R136_COMMIT_PARITY';END IF;
    END IF;
   END IF;
  EXCEPTION WHEN OTHERS THEN GET STACKED DIAGNOSTICS err=MESSAGE_TEXT;v:=jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,150));END;
  route:=coalesce(v->>'status','UNKNOWN');attempted:=attempted+1;
  routes:=jsonb_set(routes,ARRAY[route],to_jsonb(coalesce((routes->>route)::int,0)+1),true);
  IF route='COMMITTED' THEN recovered:=recovered+1;
  ELSIF route='PREVIEW_ROLLED_BACK' THEN passed:=passed+1;
  ELSIF route IN('BUSY_NO_CHANGES','YIELD_GATE','STOP_R136_BASELINE') THEN RETURN v||jsonb_build_object('attempted',attempted,'recovered',recovered,'routes',routes);
  ELSE
   held:=held+1;
   IF NOT p_preview THEN
    INSERT INTO ta_uta_prod_private.r136_finished_day_retry(emp_code,work_date,source_at,detail) VALUES(k.emp_code,d,k.last_source_at,v)
    ON CONFLICT(emp_code,work_date,source_at) DO UPDATE SET detail=excluded.detail,last_attempt=clock_timestamp();
   END IF;
  END IF;
 END LOOP;
 RETURN jsonb_build_object('status',case when recovered>0 then 'BATCH_COMMITTED' when p_preview then 'PREVIEW_COMPLETE' else 'SCAN_COMPLETE' end,'attempted',attempted,'recovered',recovered,'preview_passed',passed,'held',held,'routes',routes);
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.run_finished_current_day_r136(uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION ta_uta_prod_private.tick_texttime_r136()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' SET statement_timeout TO '240s'
AS $fn$
DECLARE r jsonb; s jsonb; t timestamptz:=clock_timestamp();
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R136_OWNER';END IF;
 IF md5(pg_get_functiondef('public._ta_texttime_auto_tick_v616gm06b()'::regprocedure)) IS DISTINCT FROM '7c6634f22349774c4f75640369ec0419' THEN RETURN jsonb_build_object('status','STOP_R136_BASELINE');END IF;
 r:=public._ta_texttime_auto_tick_v616gm06b();
 IF r->>'status' IN('WAITING_ATTENDANCE','WAITING_ATTENDANCE_BEFORE_APPLY') AND r->>'batch_id' IS NOT NULL AND clock_timestamp()-t<interval '15 seconds' THEN
  s:=ta_uta_prod_private.run_finished_current_day_r136((r->>'batch_id')::uuid,false);
  RETURN r||jsonb_build_object('r136',s);
 END IF;
 RETURN r;
END;
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_texttime_r136() FROM PUBLIC,anon,authenticated,service_role;
DO $guard$
DECLARE j record;
BEGIN
 SELECT * INTO STRICT j FROM cron.job WHERE jobname='timeclock_texttime_gm06b_5min';
 IF NOT j.active OR j.schedule IS DISTINCT FROM '1,7,11,17,21,27,31,37,41,47,51,57 * * * *' OR j.command IS DISTINCT FROM 'select public._ta_texttime_auto_tick_v616gm06b();' THEN RAISE EXCEPTION 'R136_CRON_BASELINE';END IF;
 PERFORM cron.alter_job(j.jobid,command:='select ta_uta_prod_private.tick_texttime_r136();');
END
$guard$;