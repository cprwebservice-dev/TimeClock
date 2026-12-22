-- R197: finish exact current-day pairs in idle slots of the existing GI cron.
-- R169 retains its owner, exact-source, ±3 hour, protected-context, neighbor,
-- rollback-preview and postcheck gates. No additional worker or time-window relaxation.
SET LOCAL lock_timeout='2s';
DO $r197$
BEGIN
 IF current_user<>'postgres' OR
 md5(pg_get_functiondef('ta_uta_prod_private.tick_gi_scheduled_r176()'::regprocedure))<>'2bfd24ddac762dd7b08ca1c1401b78ee' OR
 md5(pg_get_functiondef('ta_uta_prod_private.run_finished_current_day_r169(uuid,boolean)'::regprocedure))<>'a72f6de717819a992e983d854e2ef951' OR
 md5(pg_get_functiondef('ta_uta_prod_private.live_batch_r165()'::regprocedure))<>'9dec9c9f0407be14c167ff297cd3d9fd' OR
 md5(pg_get_functiondef('ta_uta_prod_private.gate_source_r166(uuid)'::regprocedure))<>'a1422675ff8ac5a12319a9e98db95e5d' OR
 (SELECT count(*) FROM cron.job WHERE jobname='timeclock_fix16gi_staging_5min' AND active AND command='SELECT ta_uta_prod_private.tick_gi_scheduled_r176();')<>1
 THEN RAISE EXCEPTION 'R197_BASELINE_CHANGED';END IF;
END $r197$;
CREATE TABLE ta_uta_prod_private.r197_finished_day_tick_log(
 run_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 work_date date NOT NULL,
 result jsonb NOT NULL
);
REVOKE ALL ON ta_uta_prod_private.r197_finished_day_tick_log FROM PUBLIC, anon, authenticated;
CREATE FUNCTION ta_uta_prod_private.tick_gi_scheduled_r197()
 RETURNS jsonb LANGUAGE plpgsql
 SET search_path TO 'pg_catalog','public'
 SET lock_timeout TO '1s'
 SET statement_timeout TO '240s'
 AS $function$
DECLARE t timestamptz:=clock_timestamp();d date:=(t AT TIME ZONE 'Asia/Bangkok')::date;
 r jsonb;s jsonb;b uuid;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R197_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_gi_scheduled_r176()'::regprocedure))<>'2bfd24ddac762dd7b08ca1c1401b78ee' OR
 md5(pg_get_functiondef('ta_uta_prod_private.run_finished_current_day_r169(uuid,boolean)'::regprocedure))<>'a72f6de717819a992e983d854e2ef951'
 THEN RETURN jsonb_build_object('status','STOP_R197_BASELINE');END IF;
 r:=ta_uta_prod_private.tick_gi_scheduled_r176();
 IF r->>'status' NOT IN('WAITING_FOR_CHANGE_OR_DAY_END','PROCESSED_BATCH')
 OR r->>'r165_live_batch' IS NULL OR clock_timestamp()-t>interval'10 seconds'
 OR NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601)
 THEN RETURN r;END IF;
 b:=(r->>'r165_live_batch')::uuid;
 IF NOT EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE batch_id=b AND status='WAITING_ATTENDANCE')
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND daily_limit=5000 AND daily_limit-day_handled>=100)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND max_total_steps=5000 AND max_total_steps-handled_steps>=20 AND expires_at>clock_timestamp())
 OR EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf p WHERE p.status='PENDING' AND p.work_date<d AND public._ta_missing_punch_hold_r28b(p.emp_code,p.work_date))
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf p WHERE p.status='PENDING' AND p.work_date=d)
 THEN RETURN r;END IF;
 BEGIN
 s:=ta_uta_prod_private.run_finished_current_day_r169(b,false);
 EXCEPTION WHEN OTHERS THEN s:=jsonb_build_object('status','R197_DEFERRED_ERROR','sqlstate',SQLSTATE);END;
 INSERT INTO ta_uta_prod_private.r197_finished_day_tick_log(work_date,result)
 VALUES(d,jsonb_build_object('status',s->>'status','attempted',s->'attempted','recovered',s->'recovered','held',s->'held','routes',s->'routes'));
 RETURN r||jsonb_build_object('r197_finished_day',s);
END
$function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_gi_scheduled_r197() FROM PUBLIC, anon, authenticated;
DO $r197$
DECLARE j bigint;
BEGIN
 SELECT jobid INTO STRICT j FROM cron.job WHERE jobname='timeclock_fix16gi_staging_5min' AND active AND command='SELECT ta_uta_prod_private.tick_gi_scheduled_r176();';
 PERFORM cron.alter_job(j,command=>'SELECT ta_uta_prod_private.tick_gi_scheduled_r197();');
 IF (SELECT count(*) FROM cron.job WHERE jobid=j AND active AND command='SELECT ta_uta_prod_private.tick_gi_scheduled_r197();')<>1
 THEN RAISE EXCEPTION 'R197_CRON_POSTCHECK_FAILED';END IF;
END $r197$;
