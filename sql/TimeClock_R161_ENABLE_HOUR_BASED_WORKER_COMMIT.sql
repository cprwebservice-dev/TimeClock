-- Production migration 20261221073617: r161_enable_hour_based_worker
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
DO $r161$ BEGIN
IF NOT EXISTS(SELECT 1 FROM cron.job WHERE jobid=21 AND jobname='timeclock_r140_night_intake_10min' AND active AND schedule='0,10,20,30,40,50 * * * *' AND command='SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT pg_sleep(12); SELECT ta_uta_prod_private.tick_night_r149();') THEN RAISE EXCEPTION 'R161_CRON_BASELINE_CHANGED'; END IF;
PERFORM cron.alter_job(21,command:='SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT pg_sleep(12); SELECT ta_uta_prod_private.tick_night_r161();');
END $r161$;
