-- Production migration 20261222001341: timeclock_r174_verified_empty_workday_batch_50
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_missing_coverage_r174()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE old_result jsonb; r jsonb; t timestamp:=clock_timestamp() AT TIME ZONE 'Asia/Bangkok'; start_at timestamptz:=clock_timestamp(); d date; latest date; rotated date; days date[];
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R159_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.queue_empty_verified_workdays_r159(date,integer,boolean)'::regprocedure)) IS DISTINCT FROM 'd636df49e3692fbeee163aa20464e646' OR md5(pg_get_functiondef('ta_uta_prod_private.reconcile_missing_coverage_r33a(integer,boolean)'::regprocedure)) IS DISTINCT FROM '92bd0e9d7a06e58a41b68d7910a51b2b' THEN RETURN jsonb_build_object('status','STOP_R159_R33_BASELINE');END IF;
 old_result:=ta_uta_prod_private.reconcile_missing_coverage_r33a(500,false);
 IF old_result->>'status' IS DISTINCT FROM 'COVERAGE_RECONCILED' OR clock_timestamp()-start_at>interval '12 seconds' OR t::time BETWEEN time'20:45' AND time'21:40' THEN RETURN old_result;END IF;
 WITH v AS MATERIALIZED(SELECT * FROM ta_uta_prod_private.r93_verified_exports(greatest(date'2026-12-01',t::date-62),t::date))
 SELECT array_agg(a.export_day ORDER BY a.export_day) INTO days FROM v a JOIN v b ON b.export_day=a.export_day+1 JOIN public.ta_system_periods p ON p.period_month=date_trunc('month',a.export_day)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=t::date AND p.attendance_certify_deadline>=t::date;
 IF coalesce(cardinality(days),0)=0 THEN RETURN old_result||jsonb_build_object('r159',jsonb_build_object('status','WAIT_VERIFIED_EXPORTS'));END IF;
 latest:=days[cardinality(days)];
 rotated:=days[1+mod(floor(extract(epoch FROM t)/1200)::bigint,cardinality(days))::int];
 d:=CASE WHEN extract(minute FROM t)::int%20=4 THEN latest ELSE rotated END;
 BEGIN
 r:=ta_uta_prod_private.queue_empty_verified_workdays_r159(d,50,false);
 IF d=latest AND latest<>rotated AND r->>'status'='VERIFIED_MISSING_WORKDAYS_QUEUED' AND r->>'queued'='0' AND clock_timestamp()-start_at<interval'10 seconds' THEN r:=r||jsonb_build_object('historical',ta_uta_prod_private.queue_empty_verified_workdays_r159(rotated,50,false));END IF;
 EXCEPTION WHEN OTHERS THEN r:=jsonb_build_object('status','R159_DEFERRED_ERROR','sqlstate',SQLSTATE); END;
 RETURN old_result||jsonb_build_object('r159',r,'r174_batch_size',50);
END $function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_missing_coverage_r174() FROM PUBLIC,anon,authenticated,service_role;
DO $$ BEGIN IF NOT EXISTS(SELECT 1 FROM cron.job WHERE jobid=16 AND active AND command='SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT ta_uta_prod_private.tick_missing_coverage_r159();') THEN RAISE EXCEPTION 'R174_CRON_BASELINE';END IF; PERFORM cron.alter_job(16,command:='SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT ta_uta_prod_private.tick_missing_coverage_r174();'); END $$;
