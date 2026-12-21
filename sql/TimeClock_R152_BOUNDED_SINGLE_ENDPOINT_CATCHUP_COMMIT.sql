-- R152: bounded catch-up throughput for existing verified single endpoint writers.
-- Keep all data, source, period, audit and canonical postcheck guards unchanged.
DO $guard$
BEGIN
 IF EXISTS(SELECT 1 FROM (VALUES
 ('ta_uta_prod_private.run_single_in_r144(date,uuid,boolean)','75940778f3bf2236f872d72dbd59b6cf'),
 ('ta_uta_prod_private.run_single_out_r145(date,uuid,boolean)','1e7397a04e56d91537d981f7920a18a7'),
 ('ta_uta_prod_private.tick_single_in_r144()','d3c7ca3e6d9d1e2d63c6850592889d28'),
 ('ta_uta_prod_private.tick_single_out_r145()','0d4214fe8e14e2774fcf76517b475ca0'),
 ('ta_uta_prod_private.tick_latest_evaluation_r145()','821da4e9ae9ed5ecdbf30deb9b094d6a')
 ) x(sig,hash) WHERE md5(pg_get_functiondef(to_regprocedure(x.sig))) IS DISTINCT FROM x.hash)
 OR NOT EXISTS(SELECT 1 FROM cron.job WHERE jobid=19 AND active AND schedule='5,15,25,35,45,55 * * * *' AND command='SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT pg_sleep(8); SELECT ta_uta_prod_private.tick_latest_evaluation_r145();')
 THEN RAISE EXCEPTION 'R152_BASELINE_CHANGED'; END IF;
END $guard$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.run_single_in_r144(p_day date, p_batch uuid, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE t timestamptz:=clock_timestamp(); today date:=(t AT TIME ZONE 'Asia/Bangkok')::date; k record;r jsonb;n int:=0;applied int:=0; routes jsonb:='{}'; classes jsonb; matched int;pending int;held int;verified int;report jsonb; x jsonb;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR p_day IS NULL OR p_batch IS NULL OR p_day<greatest(date'2026-12-02',today-62) OR p_day>=today THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',p_day)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today) THEN RETURN jsonb_build_object('status','HOLD_PERIOD');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(p_day,p_day+1))<>2 OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r93_verified_exports(p_day,p_day) v WHERE v.batch=p_batch) THEN RETURN jsonb_build_object('status','HOLD_EXPORT');END IF;
 FOR k IN SELECT s.emp_code FROM ta_uta_prod_private.single_in_scope_r144(p_day,p_batch) s LEFT JOIN ta_uta_prod_private.r144_single_in_audit a ON a.batch_id=p_batch AND a.emp_code=s.emp_code AND a.work_date=p_day
 WHERE s.route='SINGLE_IN_PENDING' AND (a.emp_code IS NULL OR (a.status='HOLD' AND a.attempted_at<clock_timestamp()-interval'2 hours')) ORDER BY s.emp_code LIMIT 12
 LOOP
  EXIT WHEN clock_timestamp()-t>interval'14 seconds';
  r:=ta_uta_prod_private.apply_mature_single_in_r144(k.emp_code,p_day,p_batch,p_preview); n:=n+1;
  routes:=jsonb_set(routes,array[r->>'status'],to_jsonb(coalesce((routes->>(r->>'status'))::int,0)+1),true);
  IF r->>'status' IN('BUSY_NO_CHANGES','YIELD_GATE','STOP_R144_BASELINE') THEN EXIT;END IF;
  IF r->>'status' IN('COMMITTED','PREVIEW_ROLLED_BACK') THEN applied:=applied+1;
  ELSIF NOT p_preview AND r->>'status' LIKE 'HOLD%' THEN
   INSERT INTO ta_uta_prod_private.r144_single_in_audit(batch_id,emp_code,work_date,status,detail) VALUES(p_batch,k.emp_code,p_day,'HOLD',r)
   ON CONFLICT(batch_id,emp_code,work_date) DO UPDATE SET detail=excluded.detail,attempted_at=clock_timestamp() WHERE r144_single_in_audit.status='HOLD';
  END IF;
 END LOOP;
 SELECT coalesce(jsonb_object_agg(z.route,z.n),'{}'::jsonb),coalesce(sum(z.n) FILTER(WHERE z.route='MATCHED_SINGLE_IN'),0),coalesce(sum(z.n) FILTER(WHERE z.route='SINGLE_IN_PENDING'),0)
 INTO classes,matched,pending FROM(SELECT route,count(*) n FROM ta_uta_prod_private.single_in_scope_r144(p_day,p_batch) GROUP BY route) z;
 SELECT count(*) FILTER(WHERE status='HOLD'),count(*) FILTER(WHERE status='VERIFIED') INTO held,verified FROM ta_uta_prod_private.r144_single_in_audit WHERE batch_id=p_batch AND work_date=p_day;
 IF NOT p_preview AND applied>0 AND clock_timestamp()-t<interval'19 seconds' THEN x:=ta_uta_prod_private.refresh_latest_email_evaluation_r95(p_day);END IF;
 report:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ONLY' WHEN pending>0 THEN 'SINGLE_IN_PROCESSING_OR_REVIEW' ELSE 'SINGLE_IN_SCOPE_CHECKED' END,'work_date',p_day,'batch_id',p_batch,'classes',classes,'matched',matched,'pending',pending,'held',held,'verified_r144',verified,'routes',routes,'last_tick_attempted',n,'last_tick_verified',applied,'latest_evaluation_refresh',x,'full_attendance_completion_verified',false);
 IF NOT p_preview THEN INSERT INTO ta_uta_prod_private.r144_single_in_state(batch_id,work_date,detail,last_scan_at,next_scan_at) VALUES(p_batch,p_day,report,clock_timestamp(),clock_timestamp()+CASE WHEN n>0 OR pending>held THEN interval'0 seconds' ELSE interval'30 minutes' END)
 ON CONFLICT(batch_id,work_date) DO UPDATE SET detail=excluded.detail,last_scan_at=excluded.last_scan_at,next_scan_at=excluded.next_scan_at;END IF;
 RETURN report;
END $function$
;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.run_single_out_r145(p_day date, p_batch uuid, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE t timestamptz:=clock_timestamp(); today date:=(t AT TIME ZONE 'Asia/Bangkok')::date; k record;r jsonb;n int:=0;applied int:=0; routes jsonb:='{}'; classes jsonb; matched int;pending int;held int;verified int;report jsonb; x jsonb;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR p_day IS NULL OR p_batch IS NULL OR p_day<greatest(date'2026-12-02',today-62) OR p_day>=today THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',p_day)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today) THEN RETURN jsonb_build_object('status','HOLD_PERIOD');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(p_day,p_day+1))<>2 OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r93_verified_exports(p_day,p_day) v WHERE v.batch=p_batch) THEN RETURN jsonb_build_object('status','HOLD_EXPORT');END IF;
 FOR k IN SELECT s.emp_code FROM ta_uta_prod_private.single_out_scope_r145(p_day,p_batch) s LEFT JOIN ta_uta_prod_private.r145_single_out_audit a ON a.batch_id=p_batch AND a.emp_code=s.emp_code AND a.work_date=p_day
 WHERE s.route='SINGLE_OUT_PENDING' AND (a.emp_code IS NULL OR (a.status='HOLD' AND a.attempted_at<clock_timestamp()-interval'2 hours')) ORDER BY s.emp_code LIMIT 12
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
END $function$
;
CREATE FUNCTION ta_uta_prod_private.tick_latest_evaluation_r152()
RETURNS jsonb LANGUAGE plpgsql
SET search_path TO 'pg_catalog', 'public'
SET "TimeZone" TO 'UTC'
SET lock_timeout TO '1s'
AS $r152$
DECLARE t timestamp:=clock_timestamp() AT TIME ZONE 'Asia/Bangkok'; m int:=extract(minute FROM t)::int; r jsonb;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R152_OWNER'; END IF;
 -- Preserve all six pre-existing snapshot/endpoint slots unchanged.
 IF m%10=5 THEN RETURN ta_uta_prod_private.tick_latest_evaluation_r145(); END IF;
 -- Additional bounded catch-up slots, separated from GI/GF and night tick schedules.
 -- All existing endpoint import priority, ownership checks, locks, time caps and postchecks remain in force.
 IF t::time BETWEEN time'20:45' AND time'21:40' THEN RETURN jsonb_build_object('status','YIELD_IMPORT_PRIORITY'); END IF;
 IF m%10=3 OR m%20=8 THEN
   r:=ta_uta_prod_private.tick_single_in_r144();
 ELSIF m%20=18 THEN
   r:=ta_uta_prod_private.tick_single_out_r145();
 ELSE
   RETURN jsonb_build_object('status','R152_DEFERRED_SLOT');
 END IF;
 RETURN jsonb_build_object('stage','R152_ENDPOINT_CATCHUP','minute',m,'result',r);
END $r152$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_latest_evaluation_r152() FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION ta_uta_prod_private.run_single_in_r144(date,uuid,boolean),ta_uta_prod_private.run_single_out_r145(date,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;
SELECT cron.alter_job(19,schedule:='3,5,8,13,15,18,23,25,28,33,35,38,43,45,48,53,55,58 * * * *',command:='SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT pg_sleep(8); SELECT ta_uta_prod_private.tick_latest_evaluation_r152();');
