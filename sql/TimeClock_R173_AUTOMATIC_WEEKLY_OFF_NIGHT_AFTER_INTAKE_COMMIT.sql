-- Production migration 20261222000801: timeclock_r173_automatic_weekly_off_night_after_intake
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_texttime_scheduled_r173()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET lock_timeout TO '1s' SET statement_timeout TO '240s'
AS $$
DECLARE r jsonb;n jsonb;t timestamptz:=clock_timestamp();
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R173_OWNER'; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r172()'::regprocedure)) IS DISTINCT FROM '528ccf93bbaf6ed8d6b2f76bd58309ef' OR md5(pg_get_functiondef('ta_uta_prod_private.run_weekly_off_night_r173(date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '44b9d9b26cf3f1a1eff2a938623401fb' THEN RETURN jsonb_build_object('status','STOP_R173_BASELINE'); END IF;
 r:=ta_uta_prod_private.tick_texttime_scheduled_r172();
 IF r->>'status' NOT IN('R172_DAY_SCOPE_CHECKED','R172_DAY_REVIEW_REQUIRED') OR clock_timestamp()-t>interval'12 seconds' THEN RETURN r;END IF;
 IF r->>'batch_id' IS NULL OR r->>'work_date' IS NULL THEN RETURN r;END IF;
 BEGIN n:=ta_uta_prod_private.run_weekly_off_night_r173((r->>'work_date')::date-1,(r->>'batch_id')::uuid,false);
 EXCEPTION WHEN OTHERS THEN n:=jsonb_build_object('status','R173_DEFERRED_ERROR','sqlstate',SQLSTATE);END;
 RETURN r||jsonb_build_object('r173_night',n);
END $$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_texttime_scheduled_r173() FROM PUBLIC,anon,authenticated,service_role;
DO $$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM cron.job WHERE jobid=7 AND jobname='timeclock_texttime_gm06b_5min' AND active AND command='select ta_uta_prod_private.tick_texttime_scheduled_r172();') THEN RAISE EXCEPTION 'R173_CRON_BASELINE';END IF;
 PERFORM cron.alter_job(7,command:='select ta_uta_prod_private.tick_texttime_scheduled_r173();');
END $$;
