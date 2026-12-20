-- R135A: retry only targeted R124 HOLDs whose next day is a simple Dynamic Off.
-- Reuse idle existing cron opportunities; no new parallel worker.
CREATE FUNCTION ta_uta_prod_private.discover_adjacent_dynamic_off_r135(p_limit integer DEFAULT 2)
RETURNS TABLE(emp_code text,work_date date) LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $fn$
SELECT a.emp_code,a.work_date
FROM ta_uta_prod_private.r46_context_recovery_audit a
JOIN public.ta_schedule_rule_assignments x ON x.emp_code=a.emp_code AND x.work_date=a.work_date+1
WHERE current_user='postgres' AND p_limit BETWEEN 1 AND 2 AND a.status='HOLD'
AND a.detail->>'recovery_lane'='R124_AUTO_REVIEW' AND a.detail->'r124_attempt'->'result'->>'status'='HOLD_GUARD'
AND a.work_date BETWEEN greatest(date '2026-12-02',(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-62) AND (statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-2
AND x.work_mode_code='DYNAMIC_OFF' AND x.base_shift_code='S043' AND x.off_basis_shift_code='S043' AND x.off_window_start=time '08:30' AND x.off_window_end=time '17:30' AND x.planned_minutes=0
AND (SELECT count(*) FROM public.ta_schedule_rule_assignments s WHERE s.emp_code=a.emp_code AND s.work_date BETWEEN a.work_date-1 AND a.work_date+2)=1
AND public._ta_expected_workday_v61448(a.emp_code,a.work_date)=1 AND public._ta_expected_workday_v61448(a.emp_code,a.work_date+1)=0
AND NOT EXISTS(SELECT 1 FROM public.attendance_workday w WHERE w.emp_code=a.emp_code AND w.work_date=a.work_date)
AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_calculations c WHERE c.emp_code=a.emp_code AND c.work_date=a.work_date)
AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=a.emp_code AND l.inout_date=a.work_date)
AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_certifications c WHERE c.emp_code=a.emp_code AND c.work_date BETWEEN a.work_date-2 AND a.work_date+2)
AND (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(a.work_date-1,a.work_date+2))=4
AND coalesce((a.detail->'r135_attempt'->>'at')::timestamptz,'-infinity')<statement_timestamp()-interval '6 hours'
ORDER BY a.work_date,a.emp_code LIMIT greatest(0,least(coalesce(p_limit,0),2))
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.discover_adjacent_dynamic_off_r135(integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION ta_uta_prod_private.run_adjacent_dynamic_off_r135(p_preview boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE k record; r jsonb; v jsonb; g jsonb; t timestamptz:=clock_timestamp(); lt timestamp:=t AT TIME ZONE 'Asia/Bangkok'; tried int:=0; recovered int:=0; passed int:=0; held int:=0; route text; err text;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL THEN RAISE EXCEPTION 'R135_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.recover_s043_adjacent_dynamic_off_r135(text,date,boolean)'::regprocedure)) IS DISTINCT FROM 'dc556d227837e405d67fdfc8fc6bb12a' THEN RETURN jsonb_build_object('status','STOP_R135_BASELINE');END IF;
 IF lt::time BETWEEN time '20:45' AND time '21:40' OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND enabled) THEN RETURN jsonb_build_object('status','YIELD_GATE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 g:=ta_uta_prod_private.shared_postcheck_r70(); IF g->>'status' IS DISTINCT FROM 'POSTCHECK_OK' THEN RETURN g;END IF;
 FOR k IN SELECT * FROM ta_uta_prod_private.discover_adjacent_dynamic_off_r135(2) LOOP
  EXIT WHEN clock_timestamp()-t>interval '16 seconds';
  BEGIN
   r:=ta_uta_prod_private.recover_s043_adjacent_dynamic_off_r135(k.emp_code,k.work_date,true); v:=r;
   IF r->>'status'='PREVIEW_ROLLED_BACK' THEN
    IF r->>'independent_postcheck' IS DISTINCT FROM 'true' OR r->>'r135_adjacent_dynamic_off' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'R135_PREVIEW_PARITY';END IF;
    IF NOT p_preview THEN
     v:=ta_uta_prod_private.recover_s043_adjacent_dynamic_off_r135(k.emp_code,k.work_date,false);
     IF v->>'status'='COMMITTED' AND (v->>'independent_postcheck' IS DISTINCT FROM 'true' OR v->>'rule_hash' IS DISTINCT FROM r->>'rule_hash' OR v->>'calendar_hash' IS DISTINCT FROM r->>'calendar_hash' OR v->>'adjacent_logs_hash' IS DISTINCT FROM r->>'adjacent_logs_hash' OR v->>'raw_in_id' IS DISTINCT FROM r->>'raw_in_id' OR v->>'raw_out_id' IS DISTINCT FROM r->>'raw_out_id') THEN RAISE EXCEPTION 'R135_COMMIT_PARITY';END IF;
    END IF;
   END IF;
  EXCEPTION WHEN OTHERS THEN GET STACKED DIAGNOSTICS err=MESSAGE_TEXT; v:=jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,150));END;
  route:=coalesce(v->>'status','UNKNOWN'); tried:=tried+1;
  IF route='COMMITTED' THEN recovered:=recovered+1;
  ELSIF route='PREVIEW_ROLLED_BACK' THEN passed:=passed+1;
  ELSIF route IN('BUSY','BUSY_NO_CHANGES','HOLD_SHARED_POSTCHECK','STOP_BASELINE','STOP_R135_BASELINE','HOLD_IMPORT_WINDOW') THEN RETURN v||jsonb_build_object('attempted',tried,'recovered',recovered);
  ELSE
   held:=held+1;
   IF NOT p_preview THEN UPDATE ta_uta_prod_private.r46_context_recovery_audit a SET detail=a.detail||jsonb_build_object('r135_attempt',jsonb_build_object('at',clock_timestamp(),'result',v)) WHERE a.emp_code=k.emp_code AND a.work_date=k.work_date AND a.status='HOLD';END IF;
  END IF;
 END LOOP;
 RETURN jsonb_build_object('status',case when recovered>0 then 'BATCH_COMMITTED' when p_preview then 'PREVIEW_COMPLETE' else 'SCAN_COMPLETE' end,'attempted',tried,'recovered',recovered,'preview_passed',passed,'held',held,'punches',2*recovered);
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.run_adjacent_dynamic_off_r135(boolean) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION ta_uta_prod_private.tick_recovery_r135()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE t timestamptz:=clock_timestamp(); lt timestamp:=t AT TIME ZONE 'Asia/Bangkok'; r jsonb; s jsonb;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R135_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_recovery_r134()'::regprocedure)) IS DISTINCT FROM '1e71b92c94e737abc8952e22a129c8a8' THEN RETURN jsonb_build_object('status','STOP_R135_BASELINE');END IF;
 r:=ta_uta_prod_private.tick_recovery_r134();
 IF extract(minute FROM lt)::int NOT IN(19,39) OR lt::time BETWEEN time '20:45' AND time '21:40' OR lt::date NOT BETWEEN date '2026-12-20' AND date '2027-01-02'
 OR r->>'status' IS DISTINCT FROM 'SCAN_COMPLETE' OR coalesce((r->>'recovered')::int,0)<>0 OR coalesce((r->>'punches')::int,0)<>0 OR clock_timestamp()-t>interval '7 seconds'
 OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.discover_adjacent_dynamic_off_r135(1)) THEN RETURN r;END IF;
 s:=ta_uta_prod_private.run_adjacent_dynamic_off_r135(false);
 RETURN s||jsonb_build_object('router','R135_ADJACENT_DYNAMIC_OFF','prior_tick',r);
END
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_recovery_r135() FROM PUBLIC,anon,authenticated,service_role;
DO $guard$
DECLARE j record;
BEGIN
 SELECT * INTO STRICT j FROM cron.job WHERE jobname='timeclock_r44b4_guarded_missing_recovery';
 IF NOT j.active OR j.schedule IS DISTINCT FROM '6,9,16,19,26,29,36,39,46,49,56,59 * * * *' OR j.command IS DISTINCT FROM 'SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(2); SELECT ta_uta_prod_private.tick_recovery_r134();' THEN RAISE EXCEPTION 'R135_CRON_BASELINE';END IF;
 PERFORM cron.alter_job(j.jobid,command:='SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(2); SELECT ta_uta_prod_private.tick_recovery_r135();');
END
$guard$;