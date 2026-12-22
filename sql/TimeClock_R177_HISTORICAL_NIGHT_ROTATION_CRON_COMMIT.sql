-- Production migration 20261222020853: timeclock_r177_historical_night_rotation_cron
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
DO $guard$BEGIN IF NOT EXISTS(SELECT 1 FROM cron.job WHERE jobid=7 AND active AND command='select ta_uta_prod_private.tick_texttime_scheduled_r175();') OR md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r175()'::regprocedure))<>'cf85c2374dbecc065545fc42516e20f0' OR md5(pg_get_functiondef('ta_uta_prod_private.run_night_r177(date,uuid,boolean)'::regprocedure))<>'135f99f792387c04b37ff9c21ba9dee0' THEN RAISE EXCEPTION 'R177_CRON_BASELINE';END IF;END$guard$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_texttime_scheduled_r177() RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET lock_timeout TO '1s' SET statement_timeout TO '240s' AS $f$
DECLARE t timestamptz:=clock_timestamp();today date:=(t at time zone 'Asia/Bangkok')::date;m int:=extract(minute from t at time zone 'Asia/Bangkok')::int;r jsonb;n jsonb;k record;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R177_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r175()'::regprocedure))<>'cf85c2374dbecc065545fc42516e20f0' OR md5(pg_get_functiondef('ta_uta_prod_private.run_night_r177(date,uuid,boolean)'::regprocedure))<>'135f99f792387c04b37ff9c21ba9dee0' THEN RETURN jsonb_build_object('status','STOP_R177_BASELINE');END IF;
 r:=ta_uta_prod_private.tick_texttime_scheduled_r175();
 IF m%10 NOT IN(1,7) OR clock_timestamp()-t>interval'12 seconds' OR r->>'status' IS DISTINCT FROM 'NO_LIVE_BATCH' THEN RETURN r;END IF;
 SELECT v.export_day,v.batch INTO k FROM (SELECT z.*,row_number() over(order by export_day)-1 rn,count(*) over() cnt FROM ta_uta_prod_private.r93_verified_exports(greatest(date'2026-12-02',today-61),today) z) v WHERE v.rn=mod(floor(extract(epoch from t)/300)::bigint,v.cnt);
 IF NOT FOUND THEN RETURN r;END IF;
 BEGIN n:=ta_uta_prod_private.run_night_r177(k.export_day-1,k.batch,false);EXCEPTION WHEN OTHERS THEN n:=jsonb_build_object('status','R177_DEFERRED_ERROR','sqlstate',SQLSTATE);END;
 RETURN r||jsonb_build_object('r177_historical_night',n);
END $f$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_texttime_scheduled_r177() FROM PUBLIC,anon,authenticated;
SELECT cron.alter_job(7,command:='select ta_uta_prod_private.tick_texttime_scheduled_r177();');
