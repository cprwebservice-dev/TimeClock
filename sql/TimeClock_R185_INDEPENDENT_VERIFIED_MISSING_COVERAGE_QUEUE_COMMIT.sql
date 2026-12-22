-- Production migration 20261222065259: r185_independent_verified_missing_coverage_queue
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
SET LOCAL lock_timeout='2s';
DO $pre$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM cron.job WHERE jobid=16 AND active AND username='postgres' AND schedule='4,14,24,34,44,54 * * * *' AND command='SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT ta_uta_prod_private.tick_missing_coverage_r174();') OR to_regprocedure('ta_uta_prod_private.tick_missing_coverage_r185()') IS NOT NULL THEN RAISE EXCEPTION 'R185_CRON_BASELINE';END IF;
END $pre$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_missing_coverage_r185()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $function$
DECLARE t timestamp:=clock_timestamp() AT TIME ZONE 'Asia/Bangkok'; started timestamptz:=clock_timestamp(); m int:=extract(minute from t)::int; days date[]; ix int; d date; r jsonb;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R185_OWNER'; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_missing_coverage_r174()'::regprocedure)) IS DISTINCT FROM 'a853538f4f42e0251ce62e829250d44c'
 OR md5(pg_get_functiondef('ta_uta_prod_private.queue_empty_verified_workdays_r159(date,integer,boolean)'::regprocedure)) IS DISTINCT FROM 'd636df49e3692fbeee163aa20464e646'
 OR md5(pg_get_functiondef('ta_uta_prod_private.empty_verified_workdays_r159(date,integer)'::regprocedure)) IS DISTINCT FROM 'da5e539a5738c3acca9116da1e9665b1'
 OR md5(pg_get_functiondef('ta_uta_prod_private.r93_verified_exports(date,date)'::regprocedure)) IS DISTINCT FROM 'e54b4e49eb020a414164c0d99dcbb37a' THEN RETURN jsonb_build_object('status','STOP_R185_BASELINE');END IF;
 IF m%10=4 THEN RETURN ta_uta_prod_private.tick_missing_coverage_r174();END IF;
 IF m%10<>2 THEN RETURN jsonb_build_object('status','OUTSIDE_R185_SCHEDULE');END IF;
 IF t::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status<>'COMPLETED') OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN jsonb_build_object('status','YIELD_IMPORT');END IF;
 WITH v AS MATERIALIZED (SELECT * FROM ta_uta_prod_private.r93_verified_exports(greatest(date'2026-12-01',t::date-62),t::date))
 SELECT array_agg(a.export_day ORDER BY a.export_day) INTO days FROM v a JOIN v b ON b.export_day=a.export_day+1 JOIN public.ta_system_periods p ON p.period_month=date_trunc('month',a.export_day)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=t::date AND p.attendance_certify_deadline>=t::date;
 IF coalesce(cardinality(days),0)=0 THEN RETURN jsonb_build_object('status','WAIT_VERIFIED_EXPORTS');END IF;
 ix:=1+mod(floor(extract(epoch from t)/600)::bigint,cardinality(days))::int;d:=days[ix];
 r:=ta_uta_prod_private.queue_empty_verified_workdays_r159(d,50,false);
 IF r->>'status'='VERIFIED_MISSING_WORKDAYS_QUEUED' AND r->>'queued'='0' AND cardinality(days)>1 AND clock_timestamp()-started<interval'8 seconds' THEN r:=r||jsonb_build_object('next_day',ta_uta_prod_private.queue_empty_verified_workdays_r159(days[1+mod(ix,cardinality(days))],50,false));END IF;
 RETURN r||jsonb_build_object('r185_independent_empty_queue',true,'r185_selected_day',d);
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END $function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_missing_coverage_r185() FROM PUBLIC,anon,authenticated,service_role;
SELECT cron.alter_job(16,schedule:='2,4,12,14,22,24,32,34,42,44,52,54 * * * *',command:='SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT ta_uta_prod_private.tick_missing_coverage_r185();');
DO $post$ BEGIN
IF NOT EXISTS(SELECT 1 FROM cron.job WHERE jobid=16 AND active AND schedule='2,4,12,14,22,24,32,34,42,44,52,54 * * * *' AND command LIKE '%tick_missing_coverage_r185()%') OR has_function_privilege('anon','ta_uta_prod_private.tick_missing_coverage_r185()','execute') OR has_function_privilege('authenticated','ta_uta_prod_private.tick_missing_coverage_r185()','execute') THEN RAISE EXCEPTION 'R185_POSTCHECK';END IF; END $post$;
