-- R209: fix starved historical night dispatch without changing attendance matching rules or creating a cron job.
BEGIN;
SET LOCAL lock_timeout='2s';
DO $guard$ BEGIN
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r177()'::regprocedure)) IS DISTINCT FROM 'd427317ce49b9937e734787e1f71b201' THEN RAISE EXCEPTION 'R209_BASELINE_CHANGED';END IF;
 IF NOT EXISTS(SELECT 1 FROM cron.job WHERE jobid=7 AND active AND command='select ta_uta_prod_private.tick_texttime_scheduled_r177();') THEN RAISE EXCEPTION 'R209_CRON_BASELINE_CHANGED';END IF;
END $guard$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_texttime_scheduled_r177()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET lock_timeout TO '1s'
 SET statement_timeout TO '240s'
AS $function$
DECLARE t timestamptz:=clock_timestamp();today date:=(t at time zone 'Asia/Bangkok')::date;m int:=extract(minute from t at time zone 'Asia/Bangkok')::int;r jsonb;n jsonb;k record;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R177_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.select_pair_export_r208(text,timestamp with time zone)'::regprocedure)) IS DISTINCT FROM 'a4cefe365a4f7db1a5bd992ef4765733' OR md5(pg_get_functiondef('ta_uta_prod_private.record_pair_scan_r208(text,date,uuid,jsonb)'::regprocedure)) IS DISTINCT FROM 'f9b6b3369c00446b625004b6155effce' THEN RETURN jsonb_build_object('status','STOP_R208_BASELINE'); END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r175()'::regprocedure))<>'2e582666fc4e5be3446d2b31012fe8f0' OR md5(pg_get_functiondef('ta_uta_prod_private.run_night_r177(date,uuid,boolean)'::regprocedure))<>'c51dd8df270cbb7c5dbbb8e4efddd469' OR md5(pg_get_functiondef('ta_uta_prod_private.run_mixed_offday_r182(integer,boolean)'::regprocedure)) IS DISTINCT FROM '33914cc0cac237c04b4e93298f9c2277' THEN RETURN jsonb_build_object('status','STOP_R177_BASELINE');END IF;
 -- R209: reserve three existing idle-import slots per hour for night dispatch.
 -- The previous scheduler demanded NO_LIVE_BATCH, but the 1/7-minute intake path returns IDLE.
 -- Never preempt a live import or rebuild; all source, period, lock and postcheck gates
 -- remain in the existing R177 writer.
 IF m%20=1 AND (t at time zone 'Asia/Bangkok')::time NOT BETWEEN time'20:45' AND time'21:40'
    AND NOT EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status<>'COMPLETED')
    AND NOT EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING')
    AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN
  SELECT * INTO k FROM ta_uta_prod_private.select_pair_export_r208('NIGHT',clock_timestamp());
  IF FOUND THEN
   BEGIN n:=ta_uta_prod_private.run_night_r177(k.export_day-1,k.batch,false);
   EXCEPTION WHEN OTHERS THEN n:=jsonb_build_object('status','R177_DEFERRED_ERROR','sqlstate',SQLSTATE);END;
   PERFORM ta_uta_prod_private.record_pair_scan_r208('NIGHT',k.export_day,k.batch,n);
   RETURN n||jsonb_build_object('r209_reserved_night_slot',true,'r208_fair_dispatch',true);
  END IF;
 END IF;
 r:=ta_uta_prod_private.tick_texttime_scheduled_r175();
 IF m%10=4 AND clock_timestamp()-t<interval'5 seconds' AND r->>'status'='NO_LIVE_BATCH' THEN BEGIN n:=ta_uta_prod_private.run_mixed_offday_r182(3,false);EXCEPTION WHEN OTHERS THEN n:=jsonb_build_object('status','R182_DEFERRED_ERROR','sqlstate',SQLSTATE);END;RETURN r||jsonb_build_object('r182_mixed_offday',n);END IF;
 IF m%10 NOT IN(1,7) OR clock_timestamp()-t>interval'12 seconds' OR coalesce(r->>'status','') NOT IN('NO_LIVE_BATCH','IDLE') THEN RETURN r;END IF;
 SELECT * INTO k FROM ta_uta_prod_private.select_pair_export_r208('NIGHT',clock_timestamp());
 IF NOT FOUND THEN RETURN r;END IF;
 BEGIN n:=ta_uta_prod_private.run_night_r177(k.export_day-1,k.batch,false);EXCEPTION WHEN OTHERS THEN n:=jsonb_build_object('status','R177_DEFERRED_ERROR','sqlstate',SQLSTATE);END;
 PERFORM ta_uta_prod_private.record_pair_scan_r208('NIGHT',k.export_day,k.batch,n);
 RETURN r||jsonb_build_object('r177_historical_night',n,'r208_fair_dispatch',true);
END $function$
;
DO $post$ BEGIN
 IF has_function_privilege('anon','ta_uta_prod_private.tick_texttime_scheduled_r177()','EXECUTE') OR has_function_privilege('authenticated','ta_uta_prod_private.tick_texttime_scheduled_r177()','EXECUTE') THEN RAISE EXCEPTION 'R209_ACL_CHANGED';END IF;
END $post$;
COMMIT;