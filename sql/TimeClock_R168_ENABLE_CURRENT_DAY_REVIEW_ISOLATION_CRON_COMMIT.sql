-- Production migration 20261221165152: r168_enable_current_day_review_isolation_cron
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
DO $t$ BEGIN IF NOT EXISTS(SELECT 1 FROM cron.job WHERE jobid=7 AND active AND command='select ta_uta_prod_private.tick_texttime_r166();') THEN RAISE EXCEPTION 'R168 unexpected cron baseline'; END IF; PERFORM cron.alter_job(7,command:='select ta_uta_prod_private.tick_texttime_r168();'); END $t$;
