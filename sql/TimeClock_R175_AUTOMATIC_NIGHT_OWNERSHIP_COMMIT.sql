-- Production migration 20261222015206: timeclock_r175_automatic_night_ownership
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_texttime_scheduled_r175()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET lock_timeout TO '1s' SET statement_timeout TO '240s'
AS $$
DECLARE r jsonb;n jsonb;t timestamptz:=clock_timestamp();
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R175_OWNER'; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r173()'::regprocedure)) IS DISTINCT FROM 'a51fcf9ad16d388ed253b64ae59ce6b6' OR md5(pg_get_functiondef('ta_uta_prod_private.run_night_r175(date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'e98a43e81706391c743a38296a41fbf9' THEN RETURN jsonb_build_object('status','STOP_R175_BASELINE'); END IF;
 r:=ta_uta_prod_private.tick_texttime_scheduled_r173();
 IF r->>'status' NOT IN('R172_DAY_SCOPE_CHECKED','R172_DAY_REVIEW_REQUIRED') OR clock_timestamp()-t>interval'20 seconds' OR r->>'batch_id' IS NULL OR r->>'work_date' IS NULL THEN RETURN r;END IF;
 BEGIN n:=ta_uta_prod_private.run_night_r175((r->>'work_date')::date-1,(r->>'batch_id')::uuid,false);
 EXCEPTION WHEN OTHERS THEN n:=jsonb_build_object('status','R175_DEFERRED_ERROR','sqlstate',SQLSTATE);END;
 RETURN r||jsonb_build_object('r175_night',n);
END $$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_texttime_scheduled_r175() FROM PUBLIC,anon,authenticated,service_role;
DO $$ BEGIN IF NOT EXISTS(SELECT 1 FROM cron.job WHERE jobid=7 AND active AND command='select ta_uta_prod_private.tick_texttime_scheduled_r173();') THEN RAISE EXCEPTION 'R175_CRON_BASELINE';END IF; PERFORM cron.alter_job(7,command:='select ta_uta_prod_private.tick_texttime_scheduled_r175();');END $$;
