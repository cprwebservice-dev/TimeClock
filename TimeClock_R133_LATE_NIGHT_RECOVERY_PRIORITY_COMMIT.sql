-- Apply after R132. Reuse two existing slots only while a guarded R130C candidate exists; fall back to the existing router when idle.
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_recovery_r133() RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $fn$
DECLARE t timestamptz:=clock_timestamp();lt timestamp:=t AT TIME ZONE 'Asia/Bangkok';r jsonb;
BEGIN
IF current_user<>'postgres' THEN RAISE EXCEPTION 'R133_OWNER';END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.tick_recovery_r132()'::regprocedure)) IS DISTINCT FROM 'cd23008cd36de47b20e8af3eeb949b79' OR md5(pg_get_functiondef('ta_uta_prod_private.run_late_night_r130c(boolean)'::regprocedure)) IS DISTINCT FROM '3e28ca85d469bdc6d0c1bace146f4d06' THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
-- Reuse two existing slots only while the late-review lane has eligible candidates.
-- No new cron; no extra parallel worker; R130A remains responsible for timeout reconciliation.
IF extract(minute FROM lt)::int IN(9,49) AND lt::time NOT BETWEEN time '20:45' AND time '21:40' AND EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND enabled)
AND EXISTS(SELECT 1 FROM ta_uta_prod_private.discover_late_night_r130c(1)) THEN
 r:=ta_uta_prod_private.run_late_night_r130c(false);
 IF r->>'status' IS DISTINCT FROM 'SCAN_COMPLETE' OR r->>'attempted' IS DISTINCT FROM '0' OR clock_timestamp()-t>interval '5 seconds' THEN RETURN r||jsonb_build_object('router','R133_LATE_NIGHT_PRIORITY');END IF;
END IF;
RETURN ta_uta_prod_private.tick_recovery_r132();
END
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_recovery_r133() FROM PUBLIC,anon,authenticated,service_role;
DO $guard$
DECLARE j record;
BEGIN
SELECT * INTO STRICT j FROM cron.job WHERE jobname='timeclock_r44b4_guarded_missing_recovery';
IF NOT j.active OR j.schedule IS DISTINCT FROM '6,9,16,19,26,29,36,39,46,49,56,59 * * * *' OR j.command IS DISTINCT FROM 'SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(2); SELECT ta_uta_prod_private.tick_recovery_r132();' THEN RAISE EXCEPTION 'R133_CRON_BASELINE';END IF;
PERFORM cron.alter_job(j.jobid,command:='SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(2); SELECT ta_uta_prod_private.tick_recovery_r133();');
END
$guard$;