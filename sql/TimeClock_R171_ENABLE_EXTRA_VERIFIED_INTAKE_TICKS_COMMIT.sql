-- Production migration 20261221171220: r171_enable_extra_verified_intake_ticks
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
DO $t$ BEGIN IF NOT EXISTS(SELECT 1 FROM cron.job WHERE jobid=7 AND active AND command='select ta_uta_prod_private.tick_texttime_r169();' AND schedule='1,7,11,17,21,27,31,37,41,47,51,57 * * * *') THEN RAISE EXCEPTION 'R171 unexpected cron baseline'; END IF; PERFORM cron.alter_job(7,command:='select ta_uta_prod_private.tick_texttime_scheduled_r171();',schedule:='1,4,7,9,11,14,17,19,21,24,27,29,31,34,37,39,41,44,47,49,51,54,57,59 * * * *'); END $t$;
