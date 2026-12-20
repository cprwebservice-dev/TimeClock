CREATE FUNCTION ta_uta_prod_private.refresh_latest_email_batch_r141(p_force_latest boolean DEFAULT false)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE t timestamptz:=clock_timestamp(); today date:=(t AT TIME ZONE 'Asia/Bangkok')::date; d date:=today-1; latest jsonb; historical jsonb;
BEGIN
 IF current_user<>'postgres' OR p_force_latest IS NULL THEN RAISE EXCEPTION 'R141_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_batch_r125b(integer)'::regprocedure)) IS DISTINCT FROM 'eba96b8358803f4f80633a81a594c762' OR md5(pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_evaluation_r95(date)'::regprocedure)) IS DISTINCT FROM '3241fef541348d88eb584b0ef262d652' THEN RETURN jsonb_build_object('status','STOP_R141_BASELINE');END IF;
 -- A day is eligible immediately after its next verified export, not an extra calendar day later.
 IF d>=date'2026-12-01' AND (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(d,today))=2
 AND (p_force_latest OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.latest_email_evaluation_day_r95 j WHERE j.work_date=d AND j.checked_at>t-interval'15 minutes')) THEN
  latest:=ta_uta_prod_private.refresh_latest_email_evaluation_r95(d);
  IF latest->>'status' NOT IN('SNAPSHOT_REFRESHED','NO_OPEN_DATE') THEN RETURN jsonb_build_object('status',latest->>'status','latest_mature_day',latest);END IF;
 END IF;
 -- Preserve the historical round-robin, with enough headroom for the original timeout.
 IF clock_timestamp()-t<interval'6 seconds' THEN historical:=ta_uta_prod_private.refresh_latest_email_batch_r125b(3);END IF;
 RETURN jsonb_build_object('status','R141_LATEST_AND_HISTORICAL','latest_mature_day',latest,'historical',historical,'source_import_only',false,'final_certification_authorized',false);
END $fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.refresh_latest_email_batch_r141(boolean) FROM PUBLIC,anon,authenticated,service_role;
DO $guard$
DECLARE j record;
BEGIN
 SELECT * INTO STRICT j FROM cron.job WHERE jobname='timeclock_r95_latest_email_evaluation';
 IF NOT j.active OR j.schedule IS DISTINCT FROM '5,15,25,35,45,55 * * * *' OR j.command IS DISTINCT FROM 'SET statement_timeout=''25s''; SET lock_timeout=''1s''; SELECT pg_sleep(8); SELECT ta_uta_prod_private.refresh_latest_email_batch_r125b(3);' THEN RAISE EXCEPTION 'R141_CRON_BASELINE';END IF;
 PERFORM cron.alter_job(j.jobid,command:='SET statement_timeout=''25s''; SET lock_timeout=''1s''; SELECT pg_sleep(8); SELECT ta_uta_prod_private.refresh_latest_email_batch_r141(false);');
END $guard$;