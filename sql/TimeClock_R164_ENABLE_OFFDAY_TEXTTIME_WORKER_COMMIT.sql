-- Production migration 20261221083401: r164_enable_offday_texttime_worker
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
DO $$ BEGIN IF (SELECT count(*) FROM cron.job WHERE jobid=7 AND active AND jobname='timeclock_texttime_gm06b_5min' AND command='select ta_uta_prod_private.tick_texttime_r148();')<>1 THEN RAISE EXCEPTION 'R164_CRON_BASELINE';END IF;PERFORM cron.alter_job(7,command:='select ta_uta_prod_private.tick_texttime_r164();');END $$;
