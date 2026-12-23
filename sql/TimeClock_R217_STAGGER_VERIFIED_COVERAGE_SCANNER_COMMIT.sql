-- R217: separate the verified missing-coverage scanner from competing cron locks.
-- Keep job name/schedule, legacy lane and existing import/protection gates.
-- Independent lanes start at second 26 (:02/:12...) or second 36 (:07/:17...).
DO $r217$
DECLARE j cron.job%rowtype;
 oldcmd constant text:='SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT ta_uta_prod_private.tick_missing_coverage_r193(false);';
 newcmd constant text:=$cmd$SET statement_timeout='40s'; SET lock_timeout='1s'; SELECT pg_sleep(CASE WHEN extract(minute FROM clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::int % 5 = 2 THEN greatest(0, (CASE WHEN extract(minute FROM clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::int % 10 = 2 THEN 26 ELSE 36 END) - extract(second FROM clock_timestamp() AT TIME ZONE 'Asia/Bangkok'))::double precision ELSE 0 END); SELECT ta_uta_prod_private.tick_missing_coverage_r193(false);$cmd$;
BEGIN
 SELECT * INTO STRICT j FROM cron.job WHERE jobname='timeclock_missing_coverage_r33a';
 IF current_user<>'postgres' OR j.username<>'postgres' OR NOT j.active OR j.schedule<>'2,4,7,12,14,17,22,24,27,32,34,37,42,44,47,52,54,57 * * * *' OR j.command<>oldcmd THEN RAISE EXCEPTION 'R217_CRON_BASELINE_MISMATCH';END IF;
 IF to_regprocedure('ta_uta_prod_private.tick_missing_coverage_r193(boolean)') IS NULL THEN RAISE EXCEPTION 'R217_MISSING_SCANNER';END IF;
 PERFORM cron.alter_job(j.jobid,command:=newcmd);
 IF NOT EXISTS(SELECT 1 FROM cron.job a WHERE a.jobid=j.jobid AND a.jobname=j.jobname AND a.schedule=j.schedule AND a.active AND a.username=j.username AND a.command=newcmd) THEN RAISE EXCEPTION 'R217_POSTCHECK_FAILED';END IF;
END
$r217$;