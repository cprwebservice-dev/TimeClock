-- R204 route verified historical adjacent-certified contexts automatically.
CREATE TABLE IF NOT EXISTS ta_uta_prod_private.r204_route_state(
 emp_code text NOT NULL, work_date date NOT NULL, source_at timestamptz NOT NULL,
 route text NOT NULL, result jsonb NOT NULL, checked_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(emp_code,work_date));
ALTER TABLE ta_uta_prod_private.r204_route_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ta_uta_prod_private.r204_route_state FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_verified_adjacent_context_r204(p_preview boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET lock_timeout TO '1s' SET statement_timeout TO '35s' AS $function$
DECLARE t timestamp:=clock_timestamp() AT TIME ZONE 'Asia/Bangkok';d date:=t::date;k record;r jsonb;s text;n int:=0;committed int:=0;routes jsonb:='{}'::jsonb;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF EXISTS(SELECT 1 FROM (VALUES
 ('ta_uta_prod_private.single_window_evidence_r200(text,date,timestamp,timestamp)','77bbb89ebd6ab34bd1cd37ff7d18fdf5'),
 ('ta_uta_prod_private.apply_adjacent_single_in_r200(text,date,uuid,boolean)','6f2e9e7db268522ed4dc3ac5b035f02d'),
 ('ta_uta_prod_private.apply_adjacent_single_out_r200(text,date,uuid,boolean)','662700ae014d567760dce58732dde330'),
 ('ta_uta_prod_private.apply_assigned_off_night_r201(text,date,uuid,boolean)','d9b080dbea2ca252dced2f107c23cd8f'),
 ('ta_uta_prod_private.apply_off_window_r203(text,date,boolean)','237d7c5230f47086d4dd1f20aea42195'),
 ('ta_uta_prod_private.restore_mature_single_out_r202()','aa5a8a5759aeec08862c6d0a6024667e')
 ) a(sig,hash) WHERE md5(pg_get_functiondef(to_regprocedure(a.sig))) IS DISTINCT FROM a.hash) THEN RETURN jsonb_build_object('status','STOP_R204_BASELINE');END IF;
 IF t::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','FAILED') OR (status='WAITING_ATTENDANCE' AND (explicit_candidates_remaining IS DISTINCT FROM 0 OR pattern_candidates_remaining IS DISTINCT FROM 0 OR last_error IS NOT NULL))) OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND bangkok_day=d AND daily_limit-day_handled>=100)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND expires_at>clock_timestamp() AND max_total_steps-handled_steps>=100)
 THEN RETURN jsonb_build_object('status','YIELD_GATE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 FOR k IN WITH p AS MATERIALIZED(
 SELECT g.emp_code,g.work_date,g.last_source_at
 FROM public.ta_pattern_gf_punch_days_v616gf g LEFT JOIN ta_uta_prod_private.r204_route_state a USING(emp_code,work_date)
 WHERE g.status='PENDING' AND g.work_date BETWEEN greatest(date'2026-12-02',d-62) AND d-2
 AND EXISTS(SELECT 1 FROM public.ta_attendance_certifications c WHERE c.emp_code=g.emp_code AND c.work_date IN(g.work_date-1,g.work_date+1) AND c.status='CERTIFIED')
 AND (a.emp_code IS NULL OR a.source_at IS DISTINCT FROM g.last_source_at OR a.checked_at<clock_timestamp()-interval'30 minutes')
 ), z AS MATERIALIZED(
 SELECT p.*,s.effective_shift_code,CASE WHEN s.effective_shift_code IN('STD','S043') AND s.is_night_shift IS FALSE THEN ta_uta_prod_private.single_window_evidence_r200(p.emp_code,p.work_date,p.work_date+s.shift_start_time,p.work_date+s.shift_end_time) END ev
 FROM p CROSS JOIN LATERAL public._ta_resolve_effective_normal_shift_v61476(p.emp_code,p.work_date) s
 ), q AS MATERIALIZED(
 SELECT z.*,CASE WHEN ev->>'side'='IN' THEN 'SINGLE_IN' WHEN ev->>'side'='OUT' THEN 'SINGLE_OUT' WHEN effective_shift_code IN('OS134','OS135') THEN 'ASSIGNED_OFF_NIGHT' WHEN effective_shift_code IN('OS043','OSTD') THEN 'OFF_OUTSIDE_WINDOW' END route
 FROM z)
 SELECT q.*,CASE WHEN route='ASSIGNED_OFF_NIGHT' THEN (SELECT v.batch FROM ta_uta_prod_private.r93_verified_exports(q.work_date+1,q.work_date+1) v) WHEN route IN('SINGLE_IN','SINGLE_OUT') THEN (ev->>'batch_id')::uuid END batch
 FROM q WHERE route IS NOT NULL ORDER BY work_date,emp_code LIMIT 2
 LOOP
   BEGIN
    r:=CASE k.route WHEN 'SINGLE_IN' THEN ta_uta_prod_private.apply_adjacent_single_in_r200(k.emp_code,k.work_date,k.batch,true)
      WHEN 'SINGLE_OUT' THEN ta_uta_prod_private.apply_adjacent_single_out_r200(k.emp_code,k.work_date,k.batch,true)
      WHEN 'ASSIGNED_OFF_NIGHT' THEN ta_uta_prod_private.apply_assigned_off_night_r201(k.emp_code,k.work_date,k.batch,true)
      ELSE ta_uta_prod_private.apply_off_window_r203(k.emp_code,k.work_date,true) END;
    IF NOT p_preview AND r->>'status'='PREVIEW_ROLLED_BACK' THEN
      r:=CASE k.route WHEN 'SINGLE_IN' THEN ta_uta_prod_private.apply_adjacent_single_in_r200(k.emp_code,k.work_date,k.batch,false)
       WHEN 'SINGLE_OUT' THEN ta_uta_prod_private.apply_adjacent_single_out_r200(k.emp_code,k.work_date,k.batch,false)
       WHEN 'ASSIGNED_OFF_NIGHT' THEN ta_uta_prod_private.apply_assigned_off_night_r201(k.emp_code,k.work_date,k.batch,false)
       ELSE ta_uta_prod_private.apply_off_window_r203(k.emp_code,k.work_date,false) END;
    END IF;
   EXCEPTION WHEN OTHERS THEN r:=jsonb_build_object('status','DEFERRED_ERROR','sqlstate',SQLSTATE);END;
   n:=n+1;s:=coalesce(r->>'status','HOLD_UNKNOWN');routes:=jsonb_set(routes,ARRAY[k.route||':'||s],to_jsonb(coalesce((routes->>(k.route||':'||s))::int,0)+1),true);
   IF s IN('COMMITTED','COMMITTED_NO_ELIGIBLE_PUNCH') THEN committed:=committed+1;END IF;
   IF NOT p_preview AND s NOT IN('BUSY_NO_CHANGES','YIELD_GATE') THEN
    INSERT INTO ta_uta_prod_private.r204_route_state(emp_code,work_date,source_at,route,result,checked_at)
    VALUES(k.emp_code,k.work_date,k.last_source_at,k.route,jsonb_build_object('status',s,'reason',r->'reason','target_verified',r->'target_verified','neighbor_unchanged',r->'neighbor_unchanged'),clock_timestamp())
    ON CONFLICT(emp_code,work_date) DO UPDATE SET source_at=excluded.source_at,route=excluded.route,result=excluded.result,checked_at=excluded.checked_at;
   END IF;
   IF s IN('BUSY_NO_CHANGES','YIELD_GATE') OR s LIKE 'STOP_%' THEN EXIT;END IF;
 END LOOP;
 RETURN jsonb_build_object('status',CASE WHEN n=0 THEN 'NO_ACTIONABLE_ROUTE' ELSE 'ROUTES_CHECKED' END,'attempted',n,'committed',committed,'routes',routes);
END $function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_verified_adjacent_context_r204(boolean) FROM PUBLIC,anon,authenticated,service_role;
SELECT cron.schedule('timeclock_r204_verified_adjacent_context_10min','2,12,22,32,42,52 * * * *','SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT ta_uta_prod_private.tick_verified_adjacent_context_r204(false);');