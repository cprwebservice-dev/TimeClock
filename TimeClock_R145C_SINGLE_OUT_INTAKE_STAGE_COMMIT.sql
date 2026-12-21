CREATE TABLE ta_uta_prod_private.r145_single_out_state(batch_id uuid NOT NULL,work_date date NOT NULL,detail jsonb NOT NULL,last_scan_at timestamptz NOT NULL DEFAULT clock_timestamp(),next_scan_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(batch_id,work_date));
ALTER TABLE ta_uta_prod_private.r145_single_out_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE ta_uta_prod_private.r145_single_out_state FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.single_out_scope_r145(p_day date,p_batch uuid)
RETURNS TABLE(emp_code text,ci timestamp without time zone,route text) LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC'
AS $fn$
WITH raw AS MATERIALIZED(
 SELECT public.normalize_emp_code(r.emp_code) e,min(r.punch_time) ci,min(r.batch_id::text) b
 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.punch_date=p_day AND r.parse_status='VALID' GROUP BY 1 HAVING count(*)=1 AND min(r.punch_time) BETWEEN time'17:30' AND time'21:00'
), eligible AS MATERIALIZED(
 SELECT r.e,r.ci FROM raw r CROSS JOIN LATERAL public._ta_resolve_effective_normal_shift_v61476(r.e,p_day) z
 WHERE r.b=p_batch::text AND r.ci BETWEEN z.shift_end_time AND z.shift_end_time+interval'3 hours'
 AND NOT z.is_night_shift AND z.is_workday AND z.effective_shift_code IN('S043','STD') AND z.shift_start_time=time'08:30' AND public._ta_expected_workday_v61448(r.e,p_day)=1
)
SELECT r.e,p_day+r.ci,CASE
 WHEN a.source_out_date+a.last_out=p_day+r.ci AND a.first_in IS NULL THEN 'MATCHED_SINGLE_OUT'
 WHEN a.first_in IS NOT NULL AND a.last_out IS NOT NULL THEN 'EXISTING_COMPLETE'
 WHEN a.emp_code IS NOT NULL AND (a.confirmed_at IS NOT NULL OR a.locked_at IS NOT NULL OR a.first_in IS NOT NULL OR a.last_out IS NOT NULL OR c.calculation_status IS DISTINCT FROM 'COVERAGE_UNKNOWN') THEN 'EXISTING_RESULT_REVIEW'
 ELSE 'SINGLE_OUT_PENDING' END
FROM eligible r LEFT JOIN public.attendance_workday a ON a.emp_code=r.e AND a.work_date=p_day LEFT JOIN public.ta_attendance_calculations c ON c.emp_code=r.e AND c.work_date=p_day
WHERE current_user='postgres';
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.single_out_scope_r145(date,uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.run_single_out_r145(p_day date,p_batch uuid,p_preview boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE t timestamptz:=clock_timestamp(); today date:=(t AT TIME ZONE 'Asia/Bangkok')::date; k record;r jsonb;n int:=0;applied int:=0; routes jsonb:='{}'; classes jsonb; matched int;pending int;held int;verified int;report jsonb; x jsonb;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR p_day IS NULL OR p_batch IS NULL OR p_day<greatest(date'2026-12-02',today-4) OR p_day>=today THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(p_day,p_day+1))<>2 OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r93_verified_exports(p_day,p_day) v WHERE v.batch=p_batch) THEN RETURN jsonb_build_object('status','HOLD_EXPORT');END IF;
 FOR k IN SELECT s.emp_code FROM ta_uta_prod_private.single_out_scope_r145(p_day,p_batch) s LEFT JOIN ta_uta_prod_private.r145_single_out_audit a ON a.batch_id=p_batch AND a.emp_code=s.emp_code AND a.work_date=p_day
 WHERE s.route='SINGLE_OUT_PENDING' AND (a.emp_code IS NULL OR (a.status='HOLD' AND a.attempted_at<clock_timestamp()-interval'2 hours')) ORDER BY s.emp_code LIMIT 6
 LOOP
  EXIT WHEN clock_timestamp()-t>interval'14 seconds';
  r:=ta_uta_prod_private.apply_mature_single_out_r145(k.emp_code,p_day,p_batch,p_preview); n:=n+1;
  routes:=jsonb_set(routes,array[r->>'status'],to_jsonb(coalesce((routes->>(r->>'status'))::int,0)+1),true);
  IF r->>'status' IN('BUSY_NO_CHANGES','YIELD_GATE','STOP_R145_BASELINE') THEN EXIT;END IF;
  IF r->>'status' IN('COMMITTED','PREVIEW_ROLLED_BACK') THEN applied:=applied+1;
  ELSIF NOT p_preview AND r->>'status' LIKE 'HOLD%' THEN
   INSERT INTO ta_uta_prod_private.r145_single_out_audit(batch_id,emp_code,work_date,status,detail) VALUES(p_batch,k.emp_code,p_day,'HOLD',r)
   ON CONFLICT(batch_id,emp_code,work_date) DO UPDATE SET detail=excluded.detail,attempted_at=clock_timestamp() WHERE r145_single_out_audit.status='HOLD';
  END IF;
 END LOOP;
 SELECT coalesce(jsonb_object_agg(z.route,z.n),'{}'::jsonb),coalesce(sum(z.n) FILTER(WHERE z.route='MATCHED_SINGLE_OUT'),0),coalesce(sum(z.n) FILTER(WHERE z.route='SINGLE_OUT_PENDING'),0)
 INTO classes,matched,pending FROM(SELECT route,count(*) n FROM ta_uta_prod_private.single_out_scope_r145(p_day,p_batch) GROUP BY route) z;
 SELECT count(*) FILTER(WHERE status='HOLD'),count(*) FILTER(WHERE status='VERIFIED') INTO held,verified FROM ta_uta_prod_private.r145_single_out_audit WHERE batch_id=p_batch AND work_date=p_day;
 IF NOT p_preview AND applied>0 AND clock_timestamp()-t<interval'19 seconds' THEN x:=ta_uta_prod_private.refresh_latest_email_evaluation_r95(p_day);END IF;
 report:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ONLY' WHEN pending>0 THEN 'SINGLE_OUT_PROCESSING_OR_REVIEW' ELSE 'SINGLE_OUT_SCOPE_CHECKED' END,'work_date',p_day,'batch_id',p_batch,'classes',classes,'matched',matched,'pending',pending,'held',held,'verified_r145',verified,'routes',routes,'last_tick_attempted',n,'last_tick_verified',applied,'latest_evaluation_refresh',x,'full_attendance_completion_verified',false);
 IF NOT p_preview THEN INSERT INTO ta_uta_prod_private.r145_single_out_state(batch_id,work_date,detail,last_scan_at,next_scan_at) VALUES(p_batch,p_day,report,clock_timestamp(),clock_timestamp()+CASE WHEN n>0 OR pending>held THEN interval'0 seconds' ELSE interval'30 minutes' END)
 ON CONFLICT(batch_id,work_date) DO UPDATE SET detail=excluded.detail,last_scan_at=excluded.last_scan_at,next_scan_at=excluded.next_scan_at;END IF;
 RETURN report;
END $fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.run_single_out_r145(date,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.tick_single_out_r145()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE t timestamp:=clock_timestamp() AT TIME ZONE 'Asia/Bangkok';k record;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R145_OWNER';END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF t::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED')) OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN jsonb_build_object('status','YIELD_IMPORT_PRIORITY');END IF;
 WITH v AS MATERIALIZED(SELECT * FROM ta_uta_prod_private.r93_verified_exports(t::date-4,t::date)) SELECT v.batch,v.export_day work_date INTO k FROM v JOIN v v2 ON v2.export_day=v.export_day+1 LEFT JOIN ta_uta_prod_private.r145_single_out_state a ON a.batch_id=v.batch AND a.work_date=v.export_day
 WHERE v.export_day>=date'2026-12-02' AND (a.batch_id IS NULL OR a.next_scan_at<=clock_timestamp()) ORDER BY coalesce(a.last_scan_at,'-infinity'::timestamptz),v.export_day DESC LIMIT 1;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','NO_PENDING_SINGLE_OUT_SCAN');END IF;
 RETURN ta_uta_prod_private.run_single_out_r145(k.work_date,k.batch,false);
END $fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_single_out_r145() FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.tick_latest_evaluation_r145()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE t timestamptz:=clock_timestamp();r jsonb;x jsonb;y jsonb; in_due timestamptz;out_due timestamptz;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R145_OWNER';END IF;
 r:=ta_uta_prod_private.refresh_latest_email_batch_r141(false);
 IF clock_timestamp()-t<interval'6 seconds' AND r->>'status' NOT LIKE 'STOP%' THEN
  -- Six slots per hour, alternating the two endpoint stages. A completed lane may lend its slot.
  IF extract(minute FROM t AT TIME ZONE 'Asia/Bangkok')::int%20=5 THEN
   BEGIN x:=ta_uta_prod_private.tick_single_in_r144();EXCEPTION WHEN OTHERS THEN x:=jsonb_build_object('status','R144_SCAN_DEFERRED','sqlstate',SQLSTATE);END;
   IF x->>'status'='NO_PENDING_SINGLE_IN_SCAN' AND clock_timestamp()-t<interval'6 seconds' THEN
    BEGIN y:=ta_uta_prod_private.tick_single_out_r145();EXCEPTION WHEN OTHERS THEN y:=jsonb_build_object('status','R145_SCAN_DEFERRED','sqlstate',SQLSTATE);END;
   END IF;
  ELSE
   BEGIN y:=ta_uta_prod_private.tick_single_out_r145();EXCEPTION WHEN OTHERS THEN y:=jsonb_build_object('status','R145_SCAN_DEFERRED','sqlstate',SQLSTATE);END;
   IF y->>'status'='NO_PENDING_SINGLE_OUT_SCAN' AND clock_timestamp()-t<interval'6 seconds' THEN
    BEGIN x:=ta_uta_prod_private.tick_single_in_r144();EXCEPTION WHEN OTHERS THEN x:=jsonb_build_object('status','R144_SCAN_DEFERRED','sqlstate',SQLSTATE);END;
   END IF;
  END IF;
 END IF;
 RETURN r||jsonb_build_object('r144_single_in',x,'r145_single_out',y);
END $fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_latest_evaluation_r145() FROM PUBLIC,anon,authenticated,service_role;

DO $r145$
DECLARE j record;
BEGIN
 SELECT * INTO STRICT j FROM cron.job WHERE jobid=19;
 IF j.schedule<>'5,15,25,35,45,55 * * * *' OR NOT j.active OR j.command<>'SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT pg_sleep(8); SELECT ta_uta_prod_private.tick_latest_evaluation_r144();' THEN RAISE EXCEPTION 'R145_CRON_BASELINE_CHANGED'; END IF;
 IF (SELECT count(*) FROM ta_uta_prod_private.r145_single_out_audit WHERE status='VERIFIED')<6 OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r145_single_out_state WHERE (detail->>'last_tick_verified')::int>0 AND detail->'latest_evaluation_refresh'->>'status'='SNAPSHOT_REFRESHED') THEN RAISE EXCEPTION 'R145_TEST_NOT_VERIFIED'; END IF;
 PERFORM cron.alter_job(j.jobid,command:='SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT pg_sleep(8); SELECT ta_uta_prod_private.tick_latest_evaluation_r145();');
END $r145$;