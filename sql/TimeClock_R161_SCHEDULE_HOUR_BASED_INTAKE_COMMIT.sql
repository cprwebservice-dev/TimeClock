-- Production migration 20261221073559: r161_schedule_hour_based_intake
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_hour_off_intake_r161()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $function$
DECLARE k record; g jsonb; r jsonb; t timestamp:=clock_timestamp() AT TIME ZONE 'Asia/Bangkok'; st text;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R161_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_hour_off_neighbor_r161(text,date,boolean)'::regprocedure)) IS DISTINCT FROM 'f799f575407fc6972da6118b4f381a79' OR md5(pg_get_functiondef('ta_uta_prod_private.shared_postcheck_r70()'::regprocedure)) IS DISTINCT FROM 'e9cf61bb910c38bd8fbe2f4d371fdf93' THEN RETURN jsonb_build_object('status','STOP_R161_BASELINE');END IF;
 IF t::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status<>'COMPLETED') OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN jsonb_build_object('status','YIELD_IMPORT');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 g:=ta_uta_prod_private.shared_postcheck_r70(); IF g->>'status' IS DISTINCT FROM 'POSTCHECK_OK' THEN RETURN g; END IF;
 WITH verified AS MATERIALIZED (SELECT * FROM ta_uta_prod_private.r93_verified_exports(greatest(date'2026-12-02',t::date-62),t::date))
 SELECT s.emp_code,s.work_date INTO k FROM public.ta_schedule_rule_assignments s
 JOIN public.attendance_workday aw USING(emp_code,work_date) JOIN public.ta_attendance_calculations c USING(emp_code,work_date)
 JOIN verified v ON v.export_day=s.work_date JOIN verified v2 ON v2.export_day=s.work_date+1
 JOIN public.ta_system_periods per ON per.period_month=date_trunc('month',s.work_date)::date
 WHERE s.work_date BETWEEN greatest(date'2026-12-02',t::date-62) AND t::date-2 AND per.schedule_open AND per.certification_open AND per.schedule_edit_deadline>=t::date AND per.attendance_certify_deadline>=t::date
 AND s.work_mode_code='HOUR_BASED' AND s.generated_shift_code='H61500' AND s.custom_start_time=time'15:00' AND s.custom_end_time=time'00:00' AND s.planned_minutes=540
 AND aw.first_in IS NULL AND aw.last_out IS NULL AND aw.actual_in_at IS NULL AND aw.actual_out_at IS NULL AND aw.locked_at IS NULL AND aw.confirmed_at IS NULL
 AND c.expected_day=1 AND c.day_type='WORKDAY' AND c.calculation_status='COVERAGE_UNKNOWN' AND c.paid_work_minutes=0 AND c.absence_minutes=0 AND c.certificate_id IS NULL AND c.time_correction_request_id IS NULL AND c.leave_request_id IS NULL AND c.segment_count=1
 AND EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=s.emp_code AND x.work_date IN(s.work_date-1,s.work_date+1) AND x.work_mode_code='DYNAMIC_OFF')
 AND NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf f WHERE f.emp_code=s.emp_code AND f.work_date BETWEEN s.work_date-1 AND s.work_date+2 AND (f.status<>'PROCESSED' OR f.processed_source_at IS NULL OR f.processed_source_at<f.last_source_at))
 AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r75b_night_audit x WHERE x.emp_code=s.emp_code AND x.work_date=s.work_date AND (x.status<>'HOLD' OR x.attempted_at>clock_timestamp()-interval'30 minutes'))
 ORDER BY s.work_date DESC,s.emp_code LIMIT 1;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','R161_NO_ELIGIBLE_HOUR_PAIR','attempted',0); END IF;
 r:=ta_uta_prod_private.apply_hour_off_neighbor_r161(k.emp_code,k.work_date,false); st:=r->>'status';
 IF st='COMMITTED' THEN RETURN jsonb_build_object('status','R161_HOUR_PAIR_INTAKE_COMMITTED','work_date',k.work_date,'attempted',1,'processed',1); END IF;
 IF st IN('BUSY_NO_CHANGES','YIELD_WORKER','STOP_BASELINE_CHANGED') THEN RETURN r;END IF;
 INSERT INTO ta_uta_prod_private.r75b_night_audit(emp_code,work_date,status,detail) VALUES(k.emp_code,k.work_date,'HOLD',r||jsonb_build_object('recovery_lane','R161_HOUR_OFF_NEIGHBOR')) ON CONFLICT(emp_code,work_date) DO UPDATE SET detail=excluded.detail,attempted_at=clock_timestamp() WHERE r75b_night_audit.status='HOLD';
 RETURN jsonb_build_object('status','R161_HOUR_CONTEXT_HELD','work_date',k.work_date,'attempted',1,'reason',st);
 EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');
END $function$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_night_r161() RETURNS jsonb
LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $function$
DECLARE oldr jsonb; r jsonb; t timestamptz:=clock_timestamp();
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R161_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_night_r149()'::regprocedure)) IS DISTINCT FROM 'e4aba8d8930ab8a535fd587b44a9ac82' THEN RETURN jsonb_build_object('status','STOP_R161_NIGHT_BASELINE'); END IF;
 oldr:=ta_uta_prod_private.tick_night_r149();
 IF clock_timestamp()-t>interval'10 seconds' OR coalesce(oldr->>'status','') ~ '^(STOP|YIELD|BUSY|WAITING)' THEN RETURN oldr; END IF;
 BEGIN r:=ta_uta_prod_private.tick_hour_off_intake_r161(); EXCEPTION WHEN OTHERS THEN r:=jsonb_build_object('status','R161_DEFERRED_ERROR','sqlstate',SQLSTATE);END;
 RETURN oldr||jsonb_build_object('r161_hour_intake',r);
END $function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_hour_off_intake_r161(),ta_uta_prod_private.tick_night_r161() FROM PUBLIC,anon,authenticated;
