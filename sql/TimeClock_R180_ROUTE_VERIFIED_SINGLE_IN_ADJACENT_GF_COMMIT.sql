-- Production migration 20261222023457: timeclock_r180_route_verified_single_in_adjacent_gf
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
DO $guard$ BEGIN IF md5(pg_get_functiondef('ta_uta_prod_private.run_adjacent_gf_r176(integer,boolean)'::regprocedure))<>'90d4c5c04625a12814d52647edec84fb' OR md5(pg_get_functiondef('ta_uta_prod_private.tick_gi_scheduled_r176()'::regprocedure))<>'cffe2692548f4320b4c22c3c352189d3' THEN RAISE EXCEPTION 'R180_BASELINE';END IF;END $guard$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.run_adjacent_gf_r176(p_limit integer DEFAULT 12, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE t timestamptz:=clock_timestamp();today date:=(t at time zone 'Asia/Bangkok')::date;k record;r jsonb;s text;routes jsonb:='{}';n int:=0;ok int:=0;cnt int;gate jsonb;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 12 THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_adjacent_gf_r176(text,date,boolean)'::regprocedure))<>'6e061c7e342b581eb3edb83c9a1fc67e' OR md5(pg_get_functiondef('ta_uta_prod_private.apply_adjacent_single_in_r180(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'c0445e461a9708f2907bbe45d39036f6' THEN RETURN jsonb_build_object('status','STOP_R176_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF (t at time zone 'Asia/Bangkok')::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED')) OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN jsonb_build_object('status','YIELD_IMPORT_PRIORITY');END IF;
 gate:=ta_uta_prod_private.shared_postcheck_r70();IF gate->>'status' IS DISTINCT FROM 'POSTCHECK_OK' THEN RETURN gate||jsonb_build_object('r176_yield',true);END IF;
 PERFORM 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND bangkok_day=today AND daily_limit-day_handled>=100 FOR UPDATE NOWAIT;IF NOT FOUND THEN RETURN jsonb_build_object('status','YIELD_GI');END IF;
 PERFORM 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND expires_at>clock_timestamp() AND max_total_steps-handled_steps>=100 AND last_status!~'^(STOP_|GI_STOP_|MANUAL_)' FOR UPDATE NOWAIT;IF NOT FOUND THEN RETURN jsonb_build_object('status','YIELD_GF');END IF;
 FOR k IN SELECT q.emp_code,q.work_date,q.last_source_at FROM public.ta_pattern_gf_punch_days_v616gf q LEFT JOIN ta_uta_prod_private.r176_adjacent_gf_audit a USING(emp_code,work_date)
 WHERE q.status='PENDING' AND q.work_date BETWEEN greatest(date'2026-12-01',today-62) AND today-1 AND EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',q.work_date)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today)
 AND EXISTS(SELECT 1 FROM public.ta_attendance_certifications c WHERE c.emp_code=q.emp_code AND c.work_date IN(q.work_date-1,q.work_date+1) AND upper(btrim(c.status))='CERTIFIED')
 AND (p_preview OR a.emp_code IS NULL OR a.last_source_at IS DISTINCT FROM q.last_source_at OR a.attempted_at<clock_timestamp()-interval'2 hours' OR a.detail->>'r180_route' IS DISTINCT FROM 'true') ORDER BY q.work_date,q.emp_code LIMIT p_limit LOOP
 EXIT WHEN n>0 AND clock_timestamp()-t>interval'18 seconds';
 r:=ta_uta_prod_private.apply_adjacent_gf_r176(k.emp_code,k.work_date,p_preview);IF r->>'status'='HOLD_WINDOW' THEN r:=ta_uta_prod_private.apply_adjacent_single_in_r180(k.emp_code,k.work_date,(SELECT v.batch FROM ta_uta_prod_private.r93_verified_exports(k.work_date,k.work_date) v),p_preview);END IF;r:=r||jsonb_build_object('r180_route',true);s:=r->>'status';n:=n+1;routes:=jsonb_set(routes,ARRAY[s],to_jsonb(coalesce((routes->>s)::int,0)+1),true);
 IF s IN('BUSY_NO_CHANGES','YIELD_GATE','STOP_R176_BASELINE','STOP_R138_BASELINE','STOP_R144_BASELINE') THEN EXIT;END IF;
 IF s IN('COMMITTED','PROCESSED_EMPTY_VERIFIED','SKIPPED_CERTIFIED','PREVIEW_ROLLED_BACK','PREVIEW_EMPTY_ROLLED_BACK','PREVIEW_SKIP_CERTIFIED') THEN ok:=ok+1;END IF;
 IF NOT p_preview THEN
 INSERT INTO ta_uta_prod_private.r176_adjacent_gf_audit(emp_code,work_date,last_source_at,status,detail) VALUES(k.emp_code,k.work_date,k.last_source_at,s,r) ON CONFLICT(emp_code,work_date) DO UPDATE SET last_source_at=excluded.last_source_at,status=excluded.status,detail=excluded.detail,attempted_at=clock_timestamp();
 IF s IN('COMMITTED','PROCESSED_EMPTY_VERIFIED','SKIPPED_CERTIFIED') THEN
 UPDATE public.ta_pattern_gi_control_v616gi SET day_handled=day_handled+1,all_time_handled=all_time_handled+1,updated_at=now() WHERE id=1 AND day_handled<daily_limit AND bangkok_day=today;IF NOT FOUND THEN RAISE EXCEPTION 'R176_GI_CAPACITY';END IF;
 UPDATE public.ta_pattern_gf_control_v616gf SET handled_steps=handled_steps+1,updated_at=now() WHERE id=1 AND handled_steps<max_total_steps;IF NOT FOUND THEN RAISE EXCEPTION 'R176_GF_CAPACITY';END IF;
 INSERT INTO public.ta_pattern_gf_log_v616gf(lane,emp_code,work_date,status,detail) VALUES('PUNCH',k.emp_code,k.work_date,CASE WHEN s='SKIPPED_CERTIFIED' THEN s ELSE 'PROCESSED' END,r||jsonb_build_object('r176_adjacent',true));
 END IF;END IF;
 END LOOP;
 SELECT count(*) INTO cnt FROM public.ta_pattern_gf_punch_days_v616gf q WHERE q.status='PENDING' AND q.work_date BETWEEN greatest(date'2026-12-01',today-62) AND today-1 AND EXISTS(SELECT 1 FROM public.ta_attendance_certifications c WHERE c.emp_code=q.emp_code AND c.work_date IN(q.work_date-1,q.work_date+1) AND upper(btrim(c.status))='CERTIFIED');
 RETURN jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ONLY' ELSE 'R176_CHECKED' END,'attempted',n,'verified_or_preserved',ok,'pending_adjacent',cnt,'routes',routes);
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END
$function$
;
DO $cascade$ DECLARE d text:=pg_get_functiondef('ta_uta_prod_private.tick_gi_scheduled_r176()'::regprocedure);BEGIN IF position('90d4c5c04625a12814d52647edec84fb' in d)=0 THEN RAISE EXCEPTION 'R180_CRON_BASELINE';END IF;EXECUTE replace(d,'90d4c5c04625a12814d52647edec84fb',md5(pg_get_functiondef('ta_uta_prod_private.run_adjacent_gf_r176(integer,boolean)'::regprocedure)));END $cascade$;
