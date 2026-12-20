-- R130B: refresh changed late source review tokens in bounded batches; no Attendance writes.
CREATE OR REPLACE FUNCTION ta_uta_prod_private.review_late_changed_r130b(p_limit integer DEFAULT 20) RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE d date;ids text[];r jsonb;now_bkk timestamp:=statement_timestamp() AT TIME ZONE 'Asia/Bangkok';
BEGIN
IF current_user<>'postgres' OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 20 THEN RAISE EXCEPTION 'R130B_OWNER_LIMIT';END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.review_batch_r30h(text[],date)'::regprocedure)) IS DISTINCT FROM 'd9be9e69b9b6d6d2b3119b2d8c51089e' OR ta_uta_prod_private.assert_baseline_r1()<>14 THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
IF now_bkk::time BETWEEN time '20:45' AND time '21:40' THEN RETURN jsonb_build_object('status','YIELD_IMPORT_WINDOW');END IF;
IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
IF EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status<>'COMPLETED') OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') THEN RETURN jsonb_build_object('status','YIELD_IMPORT');END IF;
LOCK TABLE ta_uta_prod_private.reprocessing_worklist_r1 IN SHARE MODE NOWAIT;
WITH target AS MATERIALIZED (
 SELECT w.emp_code,w.work_date,w.last_changed_capture_at
 FROM ta_uta_prod_private.reprocessing_worklist_r1 w LEFT JOIN ta_uta_prod_private.reprocessing_review_r1 v USING(emp_code,work_date)
 WHERE w.work_date BETWEEN greatest(date '2026-12-01',now_bkk::date-62) AND now_bkk::date-1 AND w.event_evidence->'texttime_reconcile_r30c'->>'refresh_version'='R76_LATE_RAW_REFRESH'
 AND w.event_capture_token IS DISTINCT FROM v.event_capture_token
), day AS (SELECT work_date FROM target ORDER BY last_changed_capture_at DESC,work_date DESC LIMIT 1)
SELECT min(work_date),array_agg(emp_code ORDER BY emp_code) INTO d,ids FROM (SELECT t.* FROM target t JOIN day USING(work_date) ORDER BY emp_code LIMIT p_limit) x;
IF coalesce(cardinality(ids),0)=0 THEN RETURN jsonb_build_object('status','NO_STALE_LATE_REVIEW','saved',0,'attendance_writes',0);END IF;
r:=ta_uta_prod_private.review_batch_r30h(ids,d);
IF r->>'attendance_writes' IS DISTINCT FROM '0' OR r->>'production_dispatch_authorized' IS DISTINCT FROM 'false' OR (r->>'saved')::int IS DISTINCT FROM cardinality(ids) OR EXISTS(SELECT 1 FROM ta_uta_prod_private.reprocessing_worklist_r1 w LEFT JOIN ta_uta_prod_private.reprocessing_review_r1 v USING(emp_code,work_date) WHERE w.work_date=d AND w.emp_code=ANY(ids) AND w.event_capture_token IS DISTINCT FROM v.event_capture_token) THEN RAISE EXCEPTION 'R130B_REVIEW_PARITY';END IF;
RETURN r||jsonb_build_object('status','LATE_REVIEW_REFRESHED','review_only',true);
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES','attendance_writes',0);END
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.review_late_changed_r130b(integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_late_review_r130b() RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $fn$
DECLARE t timestamptz:=clock_timestamp();lt timestamp:=t AT TIME ZONE 'Asia/Bangkok';r jsonb;
BEGIN
IF current_user<>'postgres' THEN RAISE EXCEPTION 'R130B_OWNER';END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.tick_late_raw_review_r76()'::regprocedure)) IS DISTINCT FROM 'f432aa431ef96d9c01705e3e62cd0add' OR md5(pg_get_functiondef('ta_uta_prod_private.review_late_changed_r130b(integer)'::regprocedure)) IS DISTINCT FROM '4a651ed29882ebcdf7249191a059f1c4' THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
IF extract(minute FROM lt)::int IN(13,43) AND lt::time NOT BETWEEN time '20:45' AND time '21:40' THEN
 r:=ta_uta_prod_private.review_late_changed_r130b(20);
 IF r->>'status' IS DISTINCT FROM 'NO_STALE_LATE_REVIEW' OR clock_timestamp()-t>interval '4 seconds' THEN RETURN r||jsonb_build_object('router','R130B');END IF;
END IF;
RETURN ta_uta_prod_private.tick_late_raw_review_r76();
END
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_late_review_r130b() FROM PUBLIC,anon,authenticated,service_role;
DO $guard$
DECLARE j record;
BEGIN
SELECT * INTO STRICT j FROM cron.job WHERE jobname='timeclock_uta_private_review_r1';
IF NOT j.active OR j.schedule IS DISTINCT FROM '3,13,23,33,43,53 * * * *' OR j.command IS DISTINCT FROM 'SET statement_timeout=''20s''; SET lock_timeout=''1s''; SELECT ta_uta_prod_private.tick_late_raw_review_r76();' THEN RAISE EXCEPTION 'R130B_CRON_BASELINE';END IF;
PERFORM cron.alter_job(j.jobid,command:='SET statement_timeout=''20s''; SET lock_timeout=''1s''; SELECT ta_uta_prod_private.tick_late_review_r130b();');
END
$guard$;