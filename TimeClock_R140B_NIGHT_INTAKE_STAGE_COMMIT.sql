CREATE TABLE ta_uta_prod_private.r140_night_state(batch_id uuid NOT NULL,work_date date NOT NULL,detail jsonb NOT NULL,last_scan_at timestamptz NOT NULL DEFAULT clock_timestamp(),next_scan_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(batch_id,work_date));
ALTER TABLE ta_uta_prod_private.r140_night_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE ta_uta_prod_private.r140_night_state FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.night_scope_r140(p_day date)
RETURNS TABLE(emp_code text,ci timestamp,co timestamp,route text) LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $fn$
WITH v AS MATERIALIZED (SELECT * FROM ta_uta_prod_private.r93_verified_exports(p_day,p_day+1)), r AS MATERIALIZED (SELECT public.normalize_emp_code(p.emp_code) emp_code, p.punch_date+p.punch_time stamp,p.id,p.batch_id FROM public.ta_texttime_raw_punches_v616gm02 p join v on v.batch=p.batch_id WHERE p.parse_status='VALID' AND p.punch_date BETWEEN p_day AND p_day+1), e AS MATERIALIZED (select distinct emp_code from r where stamp between p_day+time'16:30' and p_day+time'22:30'), s AS MATERIALIZED (select e.emp_code,z.effective_shift_code,z.is_night_shift,z.shift_start_time,z.shift_end_time,z.is_workday from e cross join lateral public._ta_resolve_effective_normal_shift_v61476(e.emp_code,p_day) z WHERE z.is_night_shift AND z.effective_shift_code in('S134','S135')), p AS MATERIALIZED (select s.*, i.n ni,i.ci,o.n no,o.co from s cross join lateral (select count(*) n,min(stamp) ci from r where r.emp_code=s.emp_code AND stamp between p_day+shift_start_time-interval'3 hour' and p_day+shift_start_time+interval'3 hour') i cross join lateral (select count(*) n,min(stamp) co from r where r.emp_code=s.emp_code AND stamp between p_day+1+shift_end_time-interval'3 hour' and p_day+1+shift_end_time+interval'3 hour') o ) 
SELECT p.emp_code,p.ci,p.co,CASE WHEN aw.first_in=p.ci::time AND aw.last_out=p.co::time AND aw.source_in_date+aw.first_in=p.ci AND aw.source_out_date+aw.last_out=p.co THEN 'MATCHED_NIGHT'
 WHEN ni<>1 OR no<>1 THEN 'ENDPOINT_REVIEW'
 WHEN aw.emp_code IS NOT NULL AND (aw.first_in IS NOT NULL OR aw.last_out IS NOT NULL OR aw.confirmed_at IS NOT NULL OR aw.locked_at IS NOT NULL OR c.calculation_status IS DISTINCT FROM 'COVERAGE_UNKNOWN') THEN 'EXISTING_RESULT_REVIEW'
 ELSE 'NIGHT_PAIR_PENDING' END
FROM p LEFT JOIN public.attendance_workday aw ON aw.emp_code=p.emp_code AND aw.work_date=p_day LEFT JOIN public.ta_attendance_calculations c ON c.emp_code=p.emp_code AND c.work_date=p_day
WHERE current_user='postgres' AND p.is_workday;
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.night_scope_r140(date) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.run_night_r140(p_day date,p_batch uuid,p_preview boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE t timestamptz:=clock_timestamp(); today date:=(t AT TIME ZONE 'Asia/Bangkok')::date; k record;r jsonb; n integer:=0; applied integer:=0; routes jsonb:='{}'; classes jsonb; q integer; matched integer; pending integer; held integer; verified integer; report jsonb;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR p_day IS NULL OR p_batch IS NULL OR p_day<greatest(date'2026-12-02',today-3) OR p_day>today-1 THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r93_verified_exports(p_day+1,p_day+1) x WHERE x.batch=p_batch) THEN RETURN jsonb_build_object('status','HOLD_EXPORT');END IF;
 FOR k IN SELECT s.emp_code FROM ta_uta_prod_private.night_scope_r140(p_day) s LEFT JOIN ta_uta_prod_private.r140_night_audit a ON a.batch_id=p_batch AND a.emp_code=s.emp_code AND a.work_date=p_day
 WHERE s.route='NIGHT_PAIR_PENDING' AND (a.emp_code IS NULL OR (a.status='HOLD' AND a.attempted_at<clock_timestamp()-interval'2 hours')) ORDER BY s.emp_code LIMIT 6
 LOOP
   EXIT WHEN clock_timestamp()-t>interval'18 seconds';
   r:=ta_uta_prod_private.apply_night_pair_r140(k.emp_code,p_day,p_batch,p_preview); n:=n+1;
   routes:=jsonb_set(routes,array[r->>'status'],to_jsonb(coalesce((routes->>(r->>'status'))::int,0)+1),true);
   IF r->>'status' IN('BUSY_NO_CHANGES','YIELD_GATE','STOP_R140_BASELINE') THEN EXIT;END IF;
   IF r->>'status' IN('COMMITTED','PREVIEW_ROLLED_BACK') THEN applied:=applied+1;
   ELSIF NOT p_preview AND r->>'status' LIKE 'HOLD%' THEN INSERT INTO ta_uta_prod_private.r140_night_audit(batch_id,emp_code,work_date,status,detail) VALUES(p_batch,k.emp_code,p_day,'HOLD',r) ON CONFLICT(batch_id,emp_code,work_date) DO UPDATE SET detail=excluded.detail,attempted_at=clock_timestamp() WHERE r140_night_audit.status='HOLD';END IF;
 END LOOP;
 SELECT coalesce(jsonb_object_agg(z.route,z.n),'{}'::jsonb),coalesce(sum(z.n),0),coalesce(sum(z.n) FILTER(WHERE z.route='MATCHED_NIGHT'),0),coalesce(sum(z.n) FILTER(WHERE z.route='NIGHT_PAIR_PENDING'),0) INTO classes,q,matched,pending FROM (SELECT s.route,count(*) n FROM ta_uta_prod_private.night_scope_r140(p_day) s GROUP BY s.route) z;
 SELECT count(*) FILTER(WHERE status='HOLD'),count(*) FILTER(WHERE status='VERIFIED') INTO held,verified FROM ta_uta_prod_private.r140_night_audit WHERE batch_id=p_batch AND work_date=p_day;
 report:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ONLY' WHEN pending>0 THEN 'NIGHT_PAIRS_PROCESSING_OR_REVIEW' WHEN q>matched THEN 'NIGHT_ENDPOINT_REVIEW' ELSE 'NIGHT_SCOPE_MATCHED' END,'work_date',p_day,'batch_id',p_batch,'night_scope',q,'matched',matched,'pending_pair',pending,'held',held,'verified_r140',verified,'routes',routes,'classes',classes,'last_tick_attempted',n,'last_tick_verified',applied,'full_attendance_completion_verified',false);
 IF NOT p_preview THEN
 INSERT INTO ta_uta_prod_private.r140_night_state(batch_id,work_date,detail,last_scan_at,next_scan_at) VALUES(p_batch,p_day,report,clock_timestamp(),clock_timestamp()+CASE WHEN n>0 OR pending>held THEN interval'0 seconds' ELSE interval'30 minutes' END)
 ON CONFLICT(batch_id,work_date) DO UPDATE SET detail=excluded.detail,last_scan_at=excluded.last_scan_at,next_scan_at=excluded.next_scan_at;
 END IF;
 RETURN report;
END $fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.run_night_r140(date,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.tick_night_r140()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE t timestamp:=clock_timestamp() AT TIME ZONE 'Asia/Bangkok';k record;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R140_OWNER';END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF t::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED')) OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN jsonb_build_object('status','YIELD_IMPORT_PRIORITY');END IF;
 SELECT v.batch,v.export_day-1 AS work_date INTO k FROM ta_uta_prod_private.r93_verified_exports(t::date-2,t::date) v LEFT JOIN ta_uta_prod_private.r140_night_state s ON s.batch_id=v.batch AND s.work_date=v.export_day-1
 WHERE v.export_day-1>=date'2026-12-02' AND (s.batch_id IS NULL OR s.next_scan_at<=clock_timestamp()) ORDER BY coalesce(s.last_scan_at,'-infinity'::timestamptz),v.export_day DESC LIMIT 1;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','NO_PENDING_NIGHT_SCAN');END IF;
 RETURN ta_uta_prod_private.run_night_r140(k.work_date,k.batch,false);
END $fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_night_r140() FROM PUBLIC,anon,authenticated,service_role;

DO $guard$
BEGIN
 IF EXISTS(SELECT 1 FROM cron.job WHERE jobname='timeclock_r140_night_intake_10min') THEN RAISE EXCEPTION 'R140_CRON_ALREADY_EXISTS';END IF;
 IF (SELECT count(*) FROM ta_uta_prod_private.r140_night_audit WHERE status='VERIFIED')<3 THEN RAISE EXCEPTION 'R140_COMMIT_TEST_REQUIRED';END IF;
 PERFORM cron.schedule('timeclock_r140_night_intake_10min','0,10,20,30,40,50 * * * *','SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT pg_sleep(12); SELECT ta_uta_prod_private.tick_night_r140();');
END
$guard$;