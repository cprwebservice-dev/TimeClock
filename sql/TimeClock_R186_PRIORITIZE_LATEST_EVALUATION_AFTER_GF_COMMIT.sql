-- Production migration 20261222071026: r186_prioritize_latest_evaluation_after_gf
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
DO $g$ BEGIN IF NOT EXISTS(SELECT 1 FROM cron.job WHERE jobid=19 AND active AND schedule='3,5,8,13,15,18,23,25,28,33,35,38,43,45,48,53,55,58 * * * *' AND command='SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT pg_sleep(8); SELECT ta_uta_prod_private.tick_latest_evaluation_r152();') THEN RAISE EXCEPTION 'R186_CRON_CHANGED'; END IF; IF to_regprocedure('ta_uta_prod_private.refresh_after_gf_r186(boolean)') IS NOT NULL OR to_regprocedure('ta_uta_prod_private.tick_latest_evaluation_r186()') IS NOT NULL THEN RAISE EXCEPTION 'R186_ALREADY_EXISTS';END IF; END $g$;CREATE OR REPLACE FUNCTION ta_uta_prod_private.refresh_after_gf_r186(p_preview boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '750ms' AS $fn$
DECLARE t timestamptz:=clock_timestamp(); today date:=(t AT TIME ZONE 'Asia/Bangkok')::date; d date; n int; r jsonb;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL THEN RAISE EXCEPTION 'R186_OWNER'; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_evaluation_r95(date)'::regprocedure)) IS DISTINCT FROM '3241fef541348d88eb584b0ef262d652'
 OR md5(pg_get_functiondef('ta_uta_prod_private.r93_verified_exports(date,date)'::regprocedure)) IS DISTINCT FROM 'e54b4e49eb020a414164c0d99dcbb37a'
 OR md5(pg_get_functiondef('ta_uta_prod_private.preview_email_evaluation_r91h(date,date,text[])'::regprocedure)) IS DISTINCT FROM '0f1acdd580acc5d9b482b370afcbb65d' THEN RETURN jsonb_build_object('status','STOP_R186_BASELINE'); END IF;
 IF (t AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time'20:45' AND time'21:40' THEN RETURN jsonb_build_object('status','YIELD_IMPORT_PRIORITY');END IF;
 -- Leave the newest verified day to R141 as soon as its snapshot is due.
 IF today-1>=date'2026-12-01' AND (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(today-1,today))=2 AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.latest_email_evaluation_day_r95 j WHERE j.work_date=today-1 AND j.checked_at>t-interval'15 minutes') THEN RETURN jsonb_build_object('status','YIELD_LATEST_VERIFIED_DAY');END IF;
 WITH v AS MATERIALIZED(SELECT * FROM ta_uta_prod_private.r93_verified_exports(greatest(date'2026-12-01',today-62),today)),
 stale AS MATERIALIZED(
 SELECT g.work_date,count(*)::int n,min(g.last_source_at) oldest
 FROM public.ta_pattern_gf_punch_days_v616gf g JOIN v a ON a.export_day=g.work_date JOIN v b ON b.export_day=g.work_date+1
 JOIN public.ta_system_periods p ON p.period_month=date_trunc('month',g.work_date)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today
 JOIN public.ta_attendance_calculations c ON c.emp_code=g.emp_code AND c.work_date=g.work_date
 LEFT JOIN ta_uta_prod_private.latest_email_evaluation_day_r95 j ON j.work_date=g.work_date
 WHERE g.status='PROCESSED' AND g.processed_source_at>=g.last_source_at AND g.last_source_at>t-interval'2 hours' AND g.work_date<today
 AND c.calculation_status='COVERAGE_UNKNOWN' AND (j.checked_at IS NULL OR j.checked_at<g.last_source_at)
 GROUP BY g.work_date)
 SELECT work_date,stale.n INTO d,n FROM stale ORDER BY stale.n DESC,oldest,work_date LIMIT 1;
 IF d IS NULL THEN RETURN jsonb_build_object('status','NO_STALE_GF_SNAPSHOT');END IF;
 IF p_preview THEN RETURN jsonb_build_object('status','R186_PREVIEW_ONLY','work_date',d,'stale_processed',n); END IF;
 r:=ta_uta_prod_private.refresh_latest_email_evaluation_r95(d);
 RETURN r||jsonb_build_object('r186_priority_after_gf',true,'stale_processed',n,'attendance_direct_writes',0);
END $fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.refresh_after_gf_r186(boolean) FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_latest_evaluation_r186()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE t timestamptz:=clock_timestamp(); m int:=extract(minute FROM t AT TIME ZONE 'Asia/Bangkok')::int; r jsonb; x jsonb; y jsonb;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R186_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_latest_evaluation_r152()'::regprocedure)) IS DISTINCT FROM 'e2cbe0848e1f0587474c20c27b61021e'
 OR md5(pg_get_functiondef('ta_uta_prod_private.tick_single_out_r145()'::regprocedure)) IS DISTINCT FROM '0d4214fe8e14e2774fcf76517b475ca0'
 OR md5(pg_get_functiondef('ta_uta_prod_private.tick_single_in_r144()'::regprocedure)) IS DISTINCT FROM 'd3c7ca3e6d9d1e2d63c6850592889d28' THEN RETURN jsonb_build_object('status','STOP_R186_BASELINE');END IF;
 -- Preserve every endpoint-only slot, and half of all historical snapshot slots.
 IF m%20<>15 THEN RETURN ta_uta_prod_private.tick_latest_evaluation_r152();END IF;
 r:=ta_uta_prod_private.refresh_after_gf_r186(false);
 IF r->>'status' IN('NO_STALE_GF_SNAPSHOT','YIELD_LATEST_VERIFIED_DAY','YIELD_IMPORT_PRIORITY') THEN RETURN ta_uta_prod_private.tick_latest_evaluation_r152(); END IF;
 -- Same single-out and fallback single-in routing and six-second rule as R145 at these minutes.
 IF clock_timestamp()-t<interval'6 seconds' AND r->>'status' NOT LIKE 'STOP%' THEN
 BEGIN y:=ta_uta_prod_private.tick_single_out_r145();EXCEPTION WHEN OTHERS THEN y:=jsonb_build_object('status','R145_SCAN_DEFERRED','sqlstate',SQLSTATE);END;
 IF y->>'status'='NO_PENDING_SINGLE_OUT_SCAN' AND clock_timestamp()-t<interval'6 seconds' THEN
 BEGIN x:=ta_uta_prod_private.tick_single_in_r144();EXCEPTION WHEN OTHERS THEN x:=jsonb_build_object('status','R144_SCAN_DEFERRED','sqlstate',SQLSTATE);END;
 END IF;END IF;
 RETURN r||jsonb_build_object('r144_single_in',x,'r145_single_out',y);
END $fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_latest_evaluation_r186() FROM PUBLIC,anon,authenticated;SELECT cron.alter_job(19, command:='SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT pg_sleep(8); SELECT ta_uta_prod_private.tick_latest_evaluation_r186();');
