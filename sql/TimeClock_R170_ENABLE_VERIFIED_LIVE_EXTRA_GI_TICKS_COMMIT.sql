-- Production migration 20261221170944: r170_enable_verified_live_extra_gi_ticks
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
DO $t$ BEGIN IF NOT EXISTS(SELECT 1 FROM cron.job WHERE jobid=6 AND active AND command='SELECT ta_uta_prod_private.tick_gi_r165();' AND schedule='*/5 * * * *') THEN RAISE EXCEPTION 'R170 unexpected cron baseline'; END IF; PERFORM cron.alter_job(6,command:='SELECT ta_uta_prod_private.tick_gi_scheduled_r170();',schedule:='0,3,5,8,10,13,15,18,20,23,25,28,30,33,35,38,40,43,45,48,50,53,55,58 * * * *'); END $t$;
