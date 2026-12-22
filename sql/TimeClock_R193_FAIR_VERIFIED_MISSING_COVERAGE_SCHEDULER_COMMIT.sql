-- Production migration: 20261222154126, r193_fair_verified_missing_coverage_scheduler.
-- Already installed on production. Apply once only; baseline guard prevents accidental replay.
-- R193: continuous verified-empty-workday scheduling. Existing canonical R159/GF guards stay unchanged.
-- Existing minute-4 reconciliation is retained. Independent opportunities double (6 -> 12/hour).
-- No direct writes to attendance, time logs, certification, closed periods, or Work Pattern.
DO $guard$
BEGIN
 IF current_user<>'postgres'
 OR md5(pg_get_functiondef('ta_uta_prod_private.tick_missing_coverage_r185()'::regprocedure))<>'b18e7af5c79350e630b07424127f9dec'
 OR md5(pg_get_functiondef('ta_uta_prod_private.tick_missing_coverage_r174()'::regprocedure))<>'a853538f4f42e0251ce62e829250d44c'
 OR md5(pg_get_functiondef('ta_uta_prod_private.queue_empty_verified_workdays_r159(date,integer,boolean)'::regprocedure))<>'d636df49e3692fbeee163aa20464e646'
 OR md5(pg_get_functiondef('ta_uta_prod_private.empty_verified_workdays_r159(date,integer)'::regprocedure))<>'da5e539a5738c3acca9116da1e9665b1'
 OR md5(pg_get_functiondef('ta_uta_prod_private.r93_verified_exports(date,date)'::regprocedure))<>'e54b4e49eb020a414164c0d99dcbb37a'
 OR md5(pg_get_functiondef('public._ta_pattern_gf_punch_step_v616gf()'::regprocedure))<>'793d5d33af12bfa769ce2c942f855719'
 OR md5(pg_get_functiondef('public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])'::regprocedure))<>'632a1a818928284ef31c0ee36d8bb4a7'
 THEN RAISE EXCEPTION 'R193_BASELINE_MISMATCH'; END IF;
 IF (SELECT count(*) FROM cron.job WHERE jobname='timeclock_missing_coverage_r33a'
 AND username='postgres' AND active AND schedule='2,4,12,14,22,24,32,34,42,44,52,54 * * * *'
 AND command='SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT ta_uta_prod_private.tick_missing_coverage_r185();')<>1
 THEN RAISE EXCEPTION 'R193_CRON_BASELINE_MISMATCH'; END IF;
END $guard$;
CREATE TABLE ta_uta_prod_private.r193_missing_coverage_scan_state(
 work_date date PRIMARY KEY,last_scan_at timestamptz NOT NULL,last_status text NOT NULL,
 last_queued integer NOT NULL CHECK(last_queued BETWEEN 0 AND 50),
 scan_count bigint NOT NULL CHECK(scan_count>=1),queued_total bigint NOT NULL CHECK(queued_total>=0)
);
CREATE TABLE ta_uta_prod_private.r193_missing_coverage_run_log(
 run_at timestamptz PRIMARY KEY,lane text NOT NULL CHECK(lane IN('LEGACY','INDEPENDENT')),
 work_date date,status text NOT NULL,queued integer NOT NULL CHECK(queued BETWEEN 0 AND 50),
 elapsed_ms bigint NOT NULL CHECK(elapsed_ms>=0)
);
ALTER TABLE ta_uta_prod_private.r193_missing_coverage_scan_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE ta_uta_prod_private.r193_missing_coverage_run_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ta_uta_prod_private.r193_missing_coverage_scan_state,ta_uta_prod_private.r193_missing_coverage_run_log FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.next_missing_coverage_day_r193(p_now timestamptz)
RETURNS date LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC'
AS $function$
WITH t AS MATERIALIZED (SELECT p_now AT TIME ZONE 'Asia/Bangkok' AS bkk),
v AS MATERIALIZED (
 SELECT x.export_day FROM t CROSS JOIN LATERAL ta_uta_prod_private.r93_verified_exports(greatest(date'2026-12-01',t.bkk::date-62),t.bkk::date) x
 WHERE current_user='postgres'
), days AS MATERIALIZED(
 SELECT a.export_day,max(a.export_day) OVER() AS latest
 FROM v a JOIN v b ON b.export_day=a.export_day+1
 JOIN public.ta_system_periods p ON p.period_month=date_trunc('month',a.export_day)::date
 CROSS JOIN t WHERE p.schedule_open AND p.certification_open
 AND p.schedule_edit_deadline>=t.bkk::date AND p.attendance_certify_deadline>=t.bkk::date
)
SELECT d.export_day FROM days d
LEFT JOIN ta_uta_prod_private.r193_missing_coverage_scan_state s ON s.work_date=d.export_day CROSS JOIN t
WHERE NOT(coalesce(s.last_status='VERIFIED_MISSING_WORKDAYS_QUEUED' AND s.last_queued=0,false) AND s.last_scan_at>p_now-interval'60 minutes')
ORDER BY CASE WHEN d.export_day=d.latest AND extract(minute FROM t.bkk)::int IN(2,32)
 AND (s.last_scan_at IS NULL OR s.last_scan_at<=p_now-interval'30 minutes') THEN 0 ELSE 1 END,
 s.last_scan_at ASC NULLS FIRST,d.export_day LIMIT 1
$function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.next_missing_coverage_day_r193(timestamptz) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION ta_uta_prod_private.tick_missing_coverage_r193(p_preview boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s'
AS $function$
DECLARE started timestamptz:=clock_timestamp(); t timestamp:=started AT TIME ZONE 'Asia/Bangkok';
 m int:=extract(minute FROM t)::int; d date; result jsonb; status_text text; q integer:=0; lane_text text:='INDEPENDENT';
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL THEN RAISE EXCEPTION 'R193_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_missing_coverage_r185()'::regprocedure)) IS DISTINCT FROM 'b18e7af5c79350e630b07424127f9dec'
 OR md5(pg_get_functiondef('ta_uta_prod_private.queue_empty_verified_workdays_r159(date,integer,boolean)'::regprocedure)) IS DISTINCT FROM 'd636df49e3692fbeee163aa20464e646'
 OR md5(pg_get_functiondef('ta_uta_prod_private.empty_verified_workdays_r159(date,integer)'::regprocedure)) IS DISTINCT FROM 'da5e539a5738c3acca9116da1e9665b1'
 OR md5(pg_get_functiondef('ta_uta_prod_private.r93_verified_exports(date,date)'::regprocedure)) IS DISTINCT FROM 'e54b4e49eb020a414164c0d99dcbb37a'
 THEN RETURN jsonb_build_object('status','STOP_R193_BASELINE');END IF;
 IF p_preview THEN RETURN jsonb_build_object('status','PREVIEW_ONLY','selected_day',ta_uta_prod_private.next_missing_coverage_day_r193(started),'limit',50,'attendance_direct_writes',0); END IF;
 IF m%10<>4 AND m%5<>2 THEN RETURN jsonb_build_object('status','OUTSIDE_R193_SCHEDULE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,193) THEN RETURN jsonb_build_object('status','BUSY_R193_CONTROLLER');END IF;
 IF m%10=4 THEN
   lane_text:='LEGACY'; result:=ta_uta_prod_private.tick_missing_coverage_r185();
   status_text:=coalesce(result->'r159'->'historical'->>'status',result->'r159'->>'status',result->>'status','UNKNOWN');
   q:=coalesce((result->'r159'->>'queued')::int,0)+coalesce((result->'r159'->'historical'->>'queued')::int,0);
   d:=coalesce(nullif(result->'r159'->'historical'->>'work_date','')::date,nullif(result->'r159'->>'work_date','')::date);
 ELSIF t::time BETWEEN time'20:45' AND time'21:40'
 OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status<>'COMPLETED')
 OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING')
 OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN status_text:='YIELD_IMPORT';
 ELSIF NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND daily_limit-day_handled>=200)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND max_total_steps-handled_steps>=100)
 OR (SELECT count(*) FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.status='PENDING' AND g.work_date<t::date AND public._ta_missing_punch_hold_r28b(g.emp_code,g.work_date))>30
 THEN status_text:='YIELD_CAPACITY';
 ELSE
   d:=ta_uta_prod_private.next_missing_coverage_day_r193(started);
   IF d IS NULL THEN status_text:='NO_VERIFIED_DAY_DUE';
   ELSE
     BEGIN
       result:=ta_uta_prod_private.queue_empty_verified_workdays_r159(d,50,false);
       status_text:=coalesce(result->>'status','UNKNOWN');q:=coalesce((result->>'queued')::int,0);
     EXCEPTION WHEN OTHERS THEN status_text:='R193_QUEUE_ERROR_'||SQLSTATE;q:=0;END;
     IF status_text='VERIFIED_MISSING_WORKDAYS_QUEUED' OR status_text LIKE 'R193_QUEUE_ERROR_%' THEN
       INSERT INTO ta_uta_prod_private.r193_missing_coverage_scan_state(work_date,last_scan_at,last_status,last_queued,scan_count,queued_total)
       VALUES(d,clock_timestamp(),status_text,q,1,q)
       ON CONFLICT(work_date) DO UPDATE SET last_scan_at=excluded.last_scan_at,last_status=excluded.last_status,last_queued=excluded.last_queued,
       scan_count=ta_uta_prod_private.r193_missing_coverage_scan_state.scan_count+1,queued_total=ta_uta_prod_private.r193_missing_coverage_scan_state.queued_total+excluded.last_queued;
     END IF;
   END IF;
 END IF;
 INSERT INTO ta_uta_prod_private.r193_missing_coverage_run_log(run_at,lane,work_date,status,queued,elapsed_ms)
 VALUES(started,lane_text,d,status_text,q,greatest(0,floor(extract(epoch FROM clock_timestamp()-started)*1000)::bigint));
 RETURN jsonb_build_object('status',status_text,'lane',lane_text,'work_date',d,'queued',q,'attendance_direct_writes',0);
END $function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_missing_coverage_r193(boolean) FROM PUBLIC,anon,authenticated,service_role;
DO $cron$
DECLARE jid bigint;
BEGIN
 SELECT jobid INTO STRICT jid FROM cron.job WHERE jobname='timeclock_missing_coverage_r33a' AND active AND username='postgres';
 PERFORM cron.alter_job(job_id=>jid,schedule=>'2,4,7,12,14,17,22,24,27,32,34,37,42,44,47,52,54,57 * * * *',
 command=>'SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT ta_uta_prod_private.tick_missing_coverage_r193(false);');
END $cron$;
