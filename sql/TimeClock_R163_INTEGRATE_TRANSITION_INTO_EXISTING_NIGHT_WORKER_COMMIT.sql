-- Production migration 20261221082529: r163_integrate_transition_into_existing_night_worker
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
CREATE FUNCTION ta_uta_prod_private.run_historical_night_pair_r163(p_day date, p_batch uuid, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE t timestamptz:=clock_timestamp(); today date:=(t AT TIME ZONE 'Asia/Bangkok')::date; k record;r jsonb; n integer:=0; applied integer:=0; routes jsonb:='{}'; classes jsonb; q integer; matched integer; pending integer; held integer; verified integer; report jsonb;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR p_day IS NULL OR p_batch IS NULL OR p_day<greatest(date'2026-12-02',today-62) OR p_day>today-1 THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_historical_night_pair_r147(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '0be61287dbe4dd8f5dd569c9a70bccbc' THEN RETURN jsonb_build_object('status','STOP_R147_BASELINE');END IF;
 IF NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',p_day)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today) THEN RETURN jsonb_build_object('status','HOLD_PERIOD');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r93_verified_exports(p_day+1,p_day+1) x WHERE x.batch=p_batch) THEN RETURN jsonb_build_object('status','HOLD_EXPORT');END IF;
 FOR k IN SELECT s.emp_code FROM ta_uta_prod_private.night_scope_r140(p_day) s LEFT JOIN ta_uta_prod_private.r140_night_audit a ON a.batch_id=p_batch AND a.emp_code=s.emp_code AND a.work_date=p_day
 WHERE s.route='NIGHT_PAIR_PENDING' AND (a.emp_code IS NULL OR (a.status='HOLD' AND a.attempted_at<clock_timestamp()-interval'2 hours')) ORDER BY s.emp_code LIMIT 6
 LOOP
   EXIT WHEN clock_timestamp()-t>interval'18 seconds';
   r:=ta_uta_prod_private.apply_historical_night_pair_r147(k.emp_code,p_day,p_batch,p_preview);
   IF r->>'status' IN('HOLD_PREVIOUS_OWNERSHIP','HOLD_NEXT_OWNERSHIP') THEN
    IF md5(pg_get_functiondef('ta_uta_prod_private.apply_historical_night_pair_r163(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'e71f0e6cd032c92aaa99e412284aee24' THEN RETURN jsonb_build_object('status','STOP_R163_WRITER_BASELINE');END IF;
    r:=ta_uta_prod_private.apply_historical_night_pair_r163(k.emp_code,p_day,p_batch,p_preview);
   END IF; n:=n+1;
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
END $function$;
CREATE FUNCTION ta_uta_prod_private.tick_night_pairs_r163()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE t timestamp:=clock_timestamp() AT TIME ZONE 'Asia/Bangkok';k record;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R140_OWNER';END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF t::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED')) OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN jsonb_build_object('status','YIELD_IMPORT_PRIORITY');END IF;
 WITH v AS MATERIALIZED(SELECT * FROM ta_uta_prod_private.r93_verified_exports(greatest(date'2026-12-02',t::date-62),t::date)) SELECT v.batch,v.export_day-1 AS work_date INTO k FROM v JOIN v prev ON prev.export_day=v.export_day-1 JOIN public.ta_system_periods p ON p.period_month=date_trunc('month',v.export_day-1)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=t::date AND p.attendance_certify_deadline>=t::date LEFT JOIN ta_uta_prod_private.r140_night_state s ON s.batch_id=v.batch AND s.work_date=v.export_day-1
 WHERE v.export_day-1>=date'2026-12-02' AND (s.batch_id IS NULL OR s.next_scan_at<=clock_timestamp()) ORDER BY CASE WHEN v.export_day>=t::date-2 AND (s.last_scan_at IS NULL OR s.last_scan_at<clock_timestamp()-interval'90 minutes') AND (s.batch_id IS NULL OR coalesce((s.detail->>'pending_pair')::int,0)>coalesce((s.detail->>'held')::int,0)) THEN 0 ELSE 1 END,coalesce(s.last_scan_at,'-infinity'::timestamptz),v.export_day DESC LIMIT 1;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','NO_PENDING_NIGHT_SCAN');END IF;
 RETURN ta_uta_prod_private.run_historical_night_pair_r163(k.work_date,k.batch,false);
END $function$;
CREATE FUNCTION ta_uta_prod_private.tick_night_intake_r163()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE t timestamptz:=clock_timestamp();today date:=(t AT TIME ZONE 'Asia/Bangkok')::date;k record;r jsonb;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R149_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_night_r147()'::regprocedure)) IS DISTINCT FROM '7b5e8fd18fa944c2e36d5b5d4c6c0c17' THEN RETURN jsonb_build_object('status','STOP_R149_BASELINE');END IF;
 IF extract(minute FROM t AT TIME ZONE 'Asia/Bangkok')::int%20=0 THEN RETURN ta_uta_prod_private.tick_night_pairs_r163();END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF (t AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED')) OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN jsonb_build_object('status','YIELD_IMPORT_PRIORITY');END IF;
 WITH v AS MATERIALIZED(SELECT * FROM ta_uta_prod_private.r93_verified_exports(greatest(date'2026-12-02',today-62),today)) SELECT v.batch,v.export_day-1 work_date INTO k FROM v JOIN v prev ON prev.export_day=v.export_day-1 JOIN public.ta_system_periods p ON p.period_month=date_trunc('month',v.export_day-1)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today LEFT JOIN ta_uta_prod_private.r149_night_in_state s ON s.batch_id=v.batch AND s.work_date=v.export_day-1
 WHERE v.export_day-1>=date'2026-12-02' AND (s.batch_id IS NULL OR s.next_scan_at<=clock_timestamp()) ORDER BY CASE WHEN v.export_day>=today-2 AND (s.last_scan_at IS NULL OR s.last_scan_at<clock_timestamp()-interval'90 minutes') AND (s.batch_id IS NULL OR coalesce((s.detail->>'actionable')::int,0)>0) THEN 0 ELSE 1 END,coalesce(s.last_scan_at,'-infinity'::timestamptz),v.export_day DESC LIMIT 1;
 IF NOT FOUND THEN RETURN ta_uta_prod_private.tick_night_pairs_r163();END IF;
 r:=ta_uta_prod_private.run_night_single_in_r149(k.work_date,k.batch,false);
 IF (r->>'status'='NIGHT_SINGLE_IN_SCOPE_CHECKED' OR r->>'status'='NIGHT_SINGLE_IN_REVIEW') AND coalesce((r->>'last_tick_attempted')::int,0)=0 AND clock_timestamp()-t<interval'5 seconds' THEN RETURN r||jsonb_build_object('r147_night_pair',ta_uta_prod_private.tick_night_pairs_r163());END IF;
 RETURN r;
END $function$;
CREATE FUNCTION ta_uta_prod_private.tick_night_r163()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE oldr jsonb; r jsonb; t timestamptz:=clock_timestamp();
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R161_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_night_r149()'::regprocedure)) IS DISTINCT FROM 'e4aba8d8930ab8a535fd587b44a9ac82' THEN RETURN jsonb_build_object('status','STOP_R161_NIGHT_BASELINE'); END IF;
 oldr:=ta_uta_prod_private.tick_night_intake_r163();
 IF clock_timestamp()-t>interval'10 seconds' OR coalesce(oldr->>'status','') ~ '^(STOP|YIELD|BUSY|WAITING)' THEN RETURN oldr; END IF;
 BEGIN r:=ta_uta_prod_private.tick_hour_off_intake_r161(); EXCEPTION WHEN OTHERS THEN r:=jsonb_build_object('status','R161_DEFERRED_ERROR','sqlstate',SQLSTATE);END;
 RETURN oldr||jsonb_build_object('r161_hour_intake',r);
END $function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.run_historical_night_pair_r163(date,uuid,boolean),ta_uta_prod_private.tick_night_pairs_r163(),ta_uta_prod_private.tick_night_intake_r163(),ta_uta_prod_private.tick_night_r163() FROM PUBLIC,anon,authenticated;
