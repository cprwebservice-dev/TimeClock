-- Production migration 20261221082553: r163_enable_transition_worker
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
DO $$ BEGIN IF (SELECT count(*) FROM cron.job WHERE jobid=21 AND active AND jobname='timeclock_r140_night_intake_10min' AND command=$c$SET statement_timeout='40s'; SET lock_timeout='1s'; SELECT pg_sleep(12); SELECT ta_uta_prod_private.tick_night_r161();$c$)<>1 THEN RAISE EXCEPTION 'R163_CRON_BASELINE'; END IF; PERFORM cron.alter_job(21,command:=$c$SET statement_timeout='40s'; SET lock_timeout='1s'; SELECT pg_sleep(12); SELECT ta_uta_prod_private.tick_night_r163();$c$); END $$;
