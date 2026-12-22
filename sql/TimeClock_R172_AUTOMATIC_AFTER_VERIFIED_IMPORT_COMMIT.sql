-- Production migration 20261221235930: timeclock_r172_automatic_after_verified_import
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_texttime_scheduled_r172()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET lock_timeout TO '1s' SET statement_timeout TO '240s'
AS $$
DECLARE t timestamp:=clock_timestamp() at time zone 'Asia/Bangkok'; m int:=extract(minute from t)::int; r jsonb;k record;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R172_OWNER'; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r171()'::regprocedure)) IS DISTINCT FROM '7548ac715bceb1971eab41cf1ae4afe8' OR md5(pg_get_functiondef('ta_uta_prod_private.run_day_r172(date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '92458c0987fdce8fea71946625420e8f' THEN RETURN jsonb_build_object('status','STOP_R172_BASELINE'); END IF;
 r:=ta_uta_prod_private.tick_texttime_scheduled_r171();
 IF m%10 NOT IN(4,9) OR r->>'status' IS DISTINCT FROM 'NO_LIVE_BATCH' THEN RETURN r;END IF;
 IF m%10=4 THEN
 SELECT * INTO k FROM ta_uta_prod_private.r93_verified_exports(t::date-2,t::date) ORDER BY export_day DESC LIMIT 1;
 ELSE
 SELECT v.export_day,v.batch INTO k FROM (SELECT z.*,row_number() over(order by export_day desc)-1 as rn,count(*) over() as cnt FROM ta_uta_prod_private.r93_verified_exports(greatest(date'2026-12-01',t::date-62),t::date-2) z) v
 WHERE v.rn=mod(floor(extract(epoch from t)/600)::bigint,v.cnt);
 END IF;
 IF NOT FOUND THEN RETURN r; END IF;
 RETURN ta_uta_prod_private.run_day_r172(k.export_day,k.batch,false)||jsonb_build_object('r172_scheduled',true);
END $$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_texttime_scheduled_r172() FROM PUBLIC,anon,authenticated,service_role;
DO $$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM cron.job WHERE jobid=7 AND jobname='timeclock_texttime_gm06b_5min' AND active AND command='select ta_uta_prod_private.tick_texttime_scheduled_r171();') THEN RAISE EXCEPTION 'R172_CRON_BASELINE';END IF;
 PERFORM cron.alter_job(7,command:='select ta_uta_prod_private.tick_texttime_scheduled_r172();');
END $$;
