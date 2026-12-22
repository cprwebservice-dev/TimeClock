-- Production migration 20261222020132: timeclock_r176_adjacent_gf_auto_cron
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
DO $guard$ BEGIN IF NOT EXISTS(SELECT 1 FROM cron.job WHERE jobid=6 AND active AND command='SELECT ta_uta_prod_private.tick_gi_scheduled_r170();') OR md5(pg_get_functiondef('ta_uta_prod_private.tick_gi_scheduled_r170()'::regprocedure))<>'a9971ab77147be28928aa3ffa00b6e11' OR md5(pg_get_functiondef('ta_uta_prod_private.run_adjacent_gf_r176(integer,boolean)'::regprocedure))<>'90d4c5c04625a12814d52647edec84fb' THEN RAISE EXCEPTION 'R176_CRON_BASELINE';END IF;END $guard$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_gi_scheduled_r176() RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET lock_timeout TO '1s' AS $f$
DECLARE m integer:=extract(minute from clock_timestamp() at time zone 'Asia/Bangkok')::int;v jsonb;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R176_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_gi_scheduled_r170()'::regprocedure))<>'a9971ab77147be28928aa3ffa00b6e11' OR md5(pg_get_functiondef('ta_uta_prod_private.run_adjacent_gf_r176(integer,boolean)'::regprocedure))<>'90d4c5c04625a12814d52647edec84fb' THEN RETURN jsonb_build_object('status','STOP_R176_CRON_BASELINE');END IF;
 v:=ta_uta_prod_private.tick_gi_scheduled_r170();
 IF m%5=3 AND v->>'status' IN('NO_LIVE_BATCH','NO_EXACT_LIVE_BATCH') THEN RETURN v||jsonb_build_object('r176_adjacent',ta_uta_prod_private.run_adjacent_gf_r176(12,false));END IF;
 RETURN v;
END $f$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_gi_scheduled_r176() FROM PUBLIC,anon,authenticated;
SELECT cron.alter_job(6,command:='SELECT ta_uta_prod_private.tick_gi_scheduled_r176();');

