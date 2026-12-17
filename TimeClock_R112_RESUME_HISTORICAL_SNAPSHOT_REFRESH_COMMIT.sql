-- R112: allow existing R95 cron to select one isolated historical day while current batch waits.
-- No change to canonical payroll/attendance rows or closed periods.
DO $$ BEGIN IF ta_uta_prod_private.assert_baseline_r1()<>14 OR md5(pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_evaluation_r95(date)'::regprocedure)) IS DISTINCT FROM '66ca134fbb4ed9902a7f304679ff860d' OR md5(pg_get_functiondef('ta_uta_prod_private.preview_email_evaluation_r91h(date,date,text[])'::regprocedure)) IS DISTINCT FROM '4f5ad6f4a7ebbdd997eb38a5052124d5' OR md5(pg_get_functiondef('ta_uta_prod_private.r109_unrelated_waiting_batch(date)'::regprocedure)) IS DISTINCT FROM 'a99d457a02acd7ec5e3a7065dda6c6a3' THEN RAISE EXCEPTION 'R112_BASELINE_CHANGED';END IF;END $$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.refresh_latest_email_evaluation_r95(p_day date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET lock_timeout TO '750ms'
AS $function$
DECLARE d date:=p_day; local_now timestamp:=statement_timestamp() AT TIME ZONE 'Asia/Bangkok'; b1 uuid; b2 uuid; n integer; gone integer;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R95_OWNER';END IF;
 IF p_day IS NOT NULL AND (NOT isfinite(p_day) OR p_day<date '2026-12-01' OR p_day>=local_now::date) THEN RAISE EXCEPTION 'R95_DATE';END IF;
 IF local_now::time BETWEEN time '20:45' AND time '21:40'
 OR (EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IS DISTINCT FROM 'COMPLETED') AND (d IS NOT NULL AND ta_uta_prod_private.r109_unrelated_waiting_batch(d) IS DISTINCT FROM true))
 OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING')
 OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 THEN RETURN jsonb_build_object('status','YIELD_WORKER');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF ta_uta_prod_private.assert_baseline_r1() IS DISTINCT FROM 14
 OR md5(pg_get_functiondef('ta_uta_prod_private.preview_email_evaluation_r91h(date,date,text[])'::regprocedure)) IS DISTINCT FROM '4f5ad6f4a7ebbdd997eb38a5052124d5'
 OR md5(pg_get_functiondef('ta_uta_prod_private.r93_verified_exports(date,date)'::regprocedure)) IS DISTINCT FROM 'e54b4e49eb020a414164c0d99dcbb37a'
 THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
 LOCK TABLE public.ta_texttime_auto_queue_v616gm06b,public.ta_time_csv_import_batches,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_raw_punches_v616gm02,ta_uta_prod_private.intake_receipts_r1,ta_uta_private.raw_batches_v1 IN SHARE MODE NOWAIT;
 IF EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') THEN RETURN jsonb_build_object('status','YIELD_WORKER'); END IF;
 IF d IS NULL THEN
 WITH verified AS MATERIALIZED (SELECT * FROM ta_uta_prod_private.r93_verified_exports(greatest(date '2026-12-01',local_now::date-62),local_now::date-1))
 SELECT g.dd::date INTO d FROM generate_series(greatest(date '2026-12-01',local_now::date-62),local_now::date-2,interval '1 day') g(dd)
 JOIN verified v1 ON v1.export_day=g.dd::date JOIN verified v2 ON v2.export_day=g.dd::date+1
 JOIN public.ta_system_periods sp ON sp.period_month=date_trunc('month',g.dd)::date AND sp.schedule_open AND sp.certification_open AND sp.schedule_edit_deadline>=local_now::date AND sp.attendance_certify_deadline>=local_now::date
 LEFT JOIN ta_uta_prod_private.latest_email_evaluation_day_r95 j ON j.work_date=g.dd::date
 WHERE NOT EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IS DISTINCT FROM 'COMPLETED') OR ta_uta_prod_private.r109_unrelated_waiting_batch(g.dd::date)
 ORDER BY j.checked_at NULLS FIRST,g.dd LIMIT 1;
 END IF;
 IF d IS NULL OR NOT EXISTS(SELECT 1 FROM public.ta_system_periods sp WHERE sp.period_month=date_trunc('month',d)::date AND sp.schedule_open AND sp.certification_open AND sp.schedule_edit_deadline>=local_now::date AND sp.attendance_certify_deadline>=local_now::date)
 THEN RETURN jsonb_build_object('status','NO_OPEN_DATE');END IF;
 IF EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IS DISTINCT FROM 'COMPLETED') AND ta_uta_prod_private.r109_unrelated_waiting_batch(d) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','YIELD_WORKER'); END IF;
 SELECT batch INTO b1 FROM ta_uta_prod_private.r93_verified_exports(d,d);
 SELECT batch INTO b2 FROM ta_uta_prod_private.r93_verified_exports(d+1,d+1);
 IF b1 IS NULL OR b2 IS NULL THEN RETURN jsonb_build_object('status','WAIT_VERIFIED_EXPORT','work_date',d);END IF;
 WITH live AS MATERIALIZED (SELECT * FROM ta_uta_prod_private.preview_email_evaluation_r91h(d,d,NULL::text[])),
 changed AS (
 INSERT INTO ta_uta_prod_private.latest_email_evaluation_r95(emp_code,work_date,evaluation,export_day_batch,next_day_batch,checked_at,active)
 SELECT emp_code,work_date,evaluation,b1,b2,statement_timestamp(),true FROM live
 ON CONFLICT(emp_code,work_date) DO UPDATE SET evaluation=excluded.evaluation,export_day_batch=excluded.export_day_batch,next_day_batch=excluded.next_day_batch,checked_at=excluded.checked_at,active=true RETURNING 1
 ), withdrawn AS (
 UPDATE ta_uta_prod_private.latest_email_evaluation_r95 r SET active=false,checked_at=statement_timestamp()
 WHERE r.work_date=d AND r.active AND NOT EXISTS(SELECT 1 FROM live l WHERE l.emp_code=r.emp_code AND l.work_date=r.work_date) RETURNING 1
 ) SELECT (SELECT count(*) FROM changed),(SELECT count(*) FROM withdrawn) INTO n,gone;
 INSERT INTO ta_uta_prod_private.latest_email_evaluation_day_r95 VALUES(d,statement_timestamp(),n)
 ON CONFLICT(work_date) DO UPDATE SET checked_at=excluded.checked_at,active_count=excluded.active_count;
 RETURN jsonb_build_object('status','SNAPSHOT_REFRESHED','work_date',d,'active',n,'withdrawn',gone);
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');
END $function$
;
