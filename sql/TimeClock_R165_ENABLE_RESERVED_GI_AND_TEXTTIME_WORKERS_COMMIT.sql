-- Production migration 20261221164230: r165_enable_reserved_gi_and_texttime_workers
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
DO $$ BEGIN IF (SELECT count(*) FROM cron.job WHERE jobid=6 AND active AND command='SELECT ta_uta_prod_private.tick_gi_r143();')<>1 OR (SELECT count(*) FROM cron.job WHERE jobid=7 AND active AND command='select ta_uta_prod_private.tick_texttime_r164();')<>1 THEN RAISE EXCEPTION 'R165_CRON_BASELINE';END IF;PERFORM cron.alter_job(6,command:='SELECT ta_uta_prod_private.tick_gi_r165();');PERFORM cron.alter_job(7,command:='select ta_uta_prod_private.tick_texttime_r165();');END $$;
