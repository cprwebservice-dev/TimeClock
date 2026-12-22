-- R198: exact-live-source reserved capacity for the existing bounded finished-day worker.
-- No new cron, no permanent quota change, no bypass of GF, window, protected-context or parity checks.
SET LOCAL lock_timeout='2s';
DO $r198$ BEGIN
 IF current_user<>'postgres' OR md5(pg_get_functiondef('ta_uta_prod_private.tick_gi_scheduled_r197()'::regprocedure))<>'cb4379432f520d28d08d01aac31a8d18' OR
 md5(pg_get_functiondef('ta_uta_prod_private.gate_source_r166(uuid)'::regprocedure))<>'a1422675ff8ac5a12319a9e98db95e5d' OR
 md5(pg_get_functiondef('ta_uta_prod_private.tick_gi_r170(integer)'::regprocedure))<>'1914ee294d1b6932a4e93ccd7b50590c' OR
 (SELECT count(*) FROM cron.job WHERE jobname='timeclock_fix16gi_staging_5min' AND active AND command='SELECT ta_uta_prod_private.tick_gi_scheduled_r197();')<>1
 THEN RAISE EXCEPTION 'R198_BASELINE_CHANGED';END IF;
END $r198$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_gi_scheduled_r197()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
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
 OR r->>'r165_live_batch' IS NULL OR r->>'r170_exact_scope' IS DISTINCT FROM 'true'
 OR r->>'r165_reserved_limit' IS DISTINCT FROM '10000' OR clock_timestamp()-t>interval'60 seconds'
 OR NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601)
 THEN RETURN r;END IF;
 b:=(r->>'r165_live_batch')::uuid;
 IF NOT EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE batch_id=b AND status='WAITING_ATTENDANCE')
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND daily_limit=5000 AND bangkok_day=d AND 10000-day_handled>=100)
 OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.gate_source_r166(b))
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND max_total_steps=5000 AND max_total_steps-handled_steps>=20 AND expires_at>clock_timestamp())
 OR EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf p WHERE p.status='PENDING' AND p.work_date<d AND public._ta_missing_punch_hold_r28b(p.emp_code,p.work_date))
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf p WHERE p.status='PENDING' AND p.work_date=d)
 THEN RETURN r;END IF;
 BEGIN
 -- Borrow only the existing exact-live-source reservation under the same transaction locks.
 UPDATE public.ta_pattern_gi_control_v616gi SET daily_limit=10000
 WHERE id=1 AND is_enabled AND daily_limit=5000 AND bangkok_day=d AND 10000-day_handled>=100;
 IF NOT FOUND THEN RETURN r;END IF;
 s:=ta_uta_prod_private.run_finished_current_day_r169(b,false);
 UPDATE public.ta_pattern_gi_control_v616gi SET daily_limit=5000 WHERE id=1 AND daily_limit=10000;
 IF NOT FOUND THEN RAISE EXCEPTION 'R198_LIMIT_RESTORE_FAILED';END IF;
 EXCEPTION WHEN OTHERS THEN s:=jsonb_build_object('status','R198_DEFERRED_ERROR','sqlstate',SQLSTATE);END;
 INSERT INTO ta_uta_prod_private.r197_finished_day_tick_log(work_date,result)
 VALUES(d,jsonb_build_object('status',s->>'status','attempted',s->'attempted','recovered',s->'recovered','held',s->'held','routes',s->'routes'));
 RETURN r||jsonb_build_object('r197_finished_day',s);
END
$function$;
