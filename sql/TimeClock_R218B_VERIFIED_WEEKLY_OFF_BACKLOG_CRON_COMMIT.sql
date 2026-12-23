-- R218B: bounded, resumable December verified empty weekly-off backlog drain.
BEGIN;
DO $guard$ BEGIN IF md5(pg_get_functiondef('ta_uta_prod_private.reconcile_empty_weekly_off_r218(date,integer,boolean,text[])'::regprocedure)) IS DISTINCT FROM '92c6a3a9df829989f2bccc46de8d6dbf' THEN RAISE EXCEPTION 'R218B_BASELINE';END IF;END $guard$;
CREATE TABLE IF NOT EXISTS ta_uta_prod_private.r218b_backlog_state (
 work_date date PRIMARY KEY CHECK(work_date BETWEEN date'2026-12-01' AND date'2026-12-21'),
 next_retry_at timestamptz NOT NULL DEFAULT now(),
 last_run_at timestamptz,
 last_status text,
 committed_count integer NOT NULL DEFAULT 0 CHECK(committed_count>=0)
);
ALTER TABLE ta_uta_prod_private.r218b_backlog_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ta_uta_prod_private.r218b_backlog_state FROM PUBLIC,anon,authenticated,service_role;
INSERT INTO ta_uta_prod_private.r218b_backlog_state(work_date)
SELECT d::date FROM generate_series(date'2026-12-01',date'2026-12-21',interval'1 day') d WHERE extract(isodow from d) IN(6,7)
ON CONFLICT DO NOTHING;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_empty_weekly_off_r218b() RETURNS jsonb
LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET lock_timeout TO '1s' AS $f$
DECLARE d date; r jsonb; s text; n int;
BEGIN
 IF current_user<>'postgres' OR md5(pg_get_functiondef('ta_uta_prod_private.reconcile_empty_weekly_off_r218(date,integer,boolean,text[])'::regprocedure)) IS DISTINCT FROM '92c6a3a9df829989f2bccc46de8d6dbf' THEN RETURN jsonb_build_object('status','STOP_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(218,218) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 SELECT work_date INTO d FROM ta_uta_prod_private.r218b_backlog_state WHERE next_retry_at<=clock_timestamp() ORDER BY last_run_at NULLS FIRST,work_date FOR UPDATE SKIP LOCKED LIMIT 1;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','WAIT_BACKLOG_RETRY');END IF;
 r:=ta_uta_prod_private.reconcile_empty_weekly_off_r218(d,80,false,NULL);
 s:=r->>'status';n:=CASE WHEN s='COMMITTED' AND r->>'target_verified'='true' THEN (r->>'count')::int ELSE 0 END;
 UPDATE ta_uta_prod_private.r218b_backlog_state SET last_run_at=clock_timestamp(),last_status=s,committed_count=committed_count+n,next_retry_at=clock_timestamp()+CASE WHEN s='NO_ELIGIBLE_EMPTY_OFFDAY' THEN interval'2 hours' WHEN s='COMMITTED' THEN interval'0 seconds' WHEN s IN('BUSY_NO_CHANGES','YIELD_IMPORT') THEN interval'1 minute' ELSE interval'15 minutes' END WHERE work_date=d;
 RETURN r;
END $f$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_empty_weekly_off_r218b() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION ta_uta_prod_private.tick_empty_weekly_off_r218b() TO postgres;
SELECT cron.schedule('timeclock_r218b_verified_weekly_off_backlog','1,4,6,9,11,14,16,19,21,24,26,29,31,34,36,39,41,44,46,49,51,54,56,59 * * * *',$cmd$SET statement_timeout='55s'; SET lock_timeout='1s'; SELECT pg_sleep(greatest(0,28-extract(second from clock_timestamp()))::double precision); SELECT ta_uta_prod_private.tick_empty_weekly_off_r218b();$cmd$);
COMMIT;