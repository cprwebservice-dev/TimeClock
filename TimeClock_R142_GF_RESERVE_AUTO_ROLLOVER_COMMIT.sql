CREATE TABLE ta_uta_prod_private.r142_gf_window_rollover_audit(
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 rolled_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 previous_window jsonb NOT NULL, new_window jsonb NOT NULL,
 gi_bangkok_day date NOT NULL, gi_day_handled integer NOT NULL, gi_all_time_handled bigint NOT NULL,
 reason text NOT NULL CHECK(reason='IDLE_WINDOW_BELOW_SHARED_RESERVE')
);
ALTER TABLE ta_uta_prod_private.r142_gf_window_rollover_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE ta_uta_prod_private.r142_gf_window_rollover_audit FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.rollover_gf_reserve_r142(p_preview boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s'
AS $function$
DECLARE g public.ta_pattern_gf_control_v616gf%rowtype;i public.ta_pattern_gi_control_v616gi%rowtype;g_after public.ta_pattern_gf_control_v616gf%rowtype; i_after public.ta_pattern_gi_control_v616gi%rowtype; t timestamptz:=clock_timestamp();today date:=(t AT TIME ZONE 'Asia/Bangkok')::date;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL THEN RAISE EXCEPTION 'R142_OWNER';END IF;
 IF md5(pg_get_functiondef('public._ta_pattern_gi_tick_v616gi()'::regprocedure)) IS DISTINCT FROM '25473708c26daac1f2c8b2a67c0a9f01'
 OR md5(pg_get_functiondef('public._ta_pattern_gf_tick_v616gf()'::regprocedure)) IS DISTINCT FROM 'c59d61964c1de40ab0fa6063e8a5697e'
 OR md5(pg_get_functiondef('public._ta_pattern_ge_final_tick_v616ge()'::regprocedure)) IS DISTINCT FROM 'cee48b0feba97b4e56e2a2f0805b36ee'
 OR ta_uta_prod_private.assert_baseline_r1()<>14 THEN RETURN jsonb_build_object('status','STOP_R142_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 SELECT * INTO STRICT i FROM public.ta_pattern_gi_control_v616gi WHERE id=1 FOR UPDATE NOWAIT;
 SELECT * INTO STRICT g FROM public.ta_pattern_gf_control_v616gf WHERE id=1 FOR UPDATE NOWAIT;
 IF g.is_enabled IS DISTINCT FROM true OR i.is_enabled IS DISTINCT FROM true OR i.daily_limit IS DISTINCT FROM 5000
 OR g.max_total_steps IS DISTINCT FROM 5000 OR g.handled_steps<0 OR g.handled_steps>=g.max_total_steps
 OR g.expires_at<=t OR i.bangkok_day IS DISTINCT FROM today OR i.daily_limit-i.day_handled<100
 THEN RETURN jsonb_build_object('status','NO_ROLLOVER_PROTECTED_CONTROL','gf_enabled',g.is_enabled,'gi_enabled',i.is_enabled,'remaining',g.max_total_steps-g.handled_steps);END IF;
 IF g.max_total_steps-g.handled_steps>=100 THEN RETURN jsonb_build_object('status','RESERVE_SUFFICIENT','remaining',g.max_total_steps-g.handled_steps);END IF;
 -- Require a fresh successful GI idle tick. Never treat STOP, MANUAL, expiry or a disabled worker as a completed window.
 IF g.last_status IS DISTINCT FROM 'WAITING_FOR_CHANGE_OR_DAY_END' OR i.last_status IS DISTINCT FROM 'WAITING_FOR_CHANGE_OR_DAY_END'
 OR i.last_result->>'status' IS DISTINCT FROM 'WAITING_FOR_CHANGE_OR_DAY_END'
 OR i.last_result->>'processed_in_tick' IS DISTINCT FROM '0' OR i.last_tick_at IS NULL OR i.last_tick_at<t-interval'8 minutes'
 OR i.last_tick_at>clock_timestamp()
 OR (t AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time'20:45' AND time'21:40'
 OR NOT EXISTS(SELECT 1 FROM cron.job WHERE jobname='timeclock_fix16gi_staging_5min' AND active AND schedule='*/5 * * * *')
 OR EXISTS(SELECT 1 FROM cron.job WHERE jobname='timeclock_fix16gf_staging_5min' AND active)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_ge_final_control_v616ge WHERE id=1 AND NOT is_enabled)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gc_control_v616gc WHERE id=1 AND NOT is_enabled)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gc_sept_finish_v616gc WHERE id=1 AND NOT is_active)
 OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED'))
 OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING')
 OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 THEN RETURN jsonb_build_object('status','YIELD_NOT_SAFE_IDLE','remaining',g.max_total_steps-g.handled_steps);END IF;
 IF p_preview THEN RETURN jsonb_build_object('status','PREVIEW_SAFE_ROLLOVER','old_handled',g.handled_steps,'old_remaining',g.max_total_steps-g.handled_steps,'new_remaining',5000,'gi_day_handled',i.day_handled,'gi_all_time_handled',i.all_time_handled,'attendance_changes',0);END IF;
 UPDATE public.ta_pattern_gf_control_v616gf
 SET handled_steps=0,expires_at=clock_timestamp()+interval'20 minutes',last_status='GI_REARMED_BEFORE_RESERVE_EXHAUSTION',updated_at=clock_timestamp()
 WHERE id=1 AND is_enabled AND handled_steps=g.handled_steps AND max_total_steps=g.max_total_steps AND last_status=g.last_status
 RETURNING * INTO STRICT g_after;
 SELECT * INTO STRICT i_after FROM public.ta_pattern_gi_control_v616gi WHERE id=1;
 IF to_jsonb(i_after) IS DISTINCT FROM to_jsonb(i) OR g_after.is_enabled IS DISTINCT FROM true OR g_after.handled_steps<>0 OR g_after.max_total_steps<>g.max_total_steps
 OR g_after.last_lane IS DISTINCT FROM g.last_lane OR g_after.expires_at<=clock_timestamp()
 THEN RAISE EXCEPTION 'R142_CONTROL_PARITY_ROLLBACK';END IF;
 INSERT INTO ta_uta_prod_private.r142_gf_window_rollover_audit(previous_window,new_window,gi_bangkok_day,gi_day_handled,gi_all_time_handled,reason)
 VALUES(to_jsonb(g),to_jsonb(g_after),i.bangkok_day,i.day_handled,i.all_time_handled,'IDLE_WINDOW_BELOW_SHARED_RESERVE');
 RETURN jsonb_build_object('status','ROLLED_SAFE_IDLE_WINDOW','old_handled',g.handled_steps,'old_remaining',g.max_total_steps-g.handled_steps,'new_remaining',g_after.max_total_steps-g_after.handled_steps,'gi_day_handled',i.day_handled,'gi_all_time_handled',i.all_time_handled,'attendance_changes',0);
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.rollover_gf_reserve_r142(boolean) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.tick_gi_r142()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC'
AS $function$
DECLARE r jsonb;w jsonb;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R142_OWNER';END IF;
 r:=public._ta_pattern_gi_tick_v616gi();
 IF r->>'status'='WAITING_FOR_CHANGE_OR_DAY_END' AND r->>'processed_in_tick'='0' THEN
   -- The original GI tick has the same advisory locks; isolate rollover errors from its existing work.
   BEGIN w:=ta_uta_prod_private.rollover_gf_reserve_r142(false);
   EXCEPTION WHEN OTHERS THEN w:=jsonb_build_object('status','ROLLOVER_DEFERRED_ERROR','sqlstate',SQLSTATE);END;
 END IF;
 RETURN r||jsonb_build_object('r142_reserve',w);
END;
$function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_gi_r142() FROM PUBLIC,anon,authenticated,service_role;

-- First verify and commit a safe idle rollover using the function with true then false.
DO $guard$
DECLARE j record;
BEGIN
 SELECT * INTO STRICT j FROM cron.job WHERE jobname='timeclock_fix16gi_staging_5min';
 IF NOT j.active OR j.schedule IS DISTINCT FROM '*/5 * * * *' OR j.command IS DISTINCT FROM 'SELECT public._ta_pattern_gi_tick_v616gi();'
 THEN RAISE EXCEPTION 'R142_CRON_BASELINE';END IF;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r142_gf_window_rollover_audit WHERE new_window->>'handled_steps'='0' AND previous_window->>'is_enabled'='true' AND new_window->>'is_enabled'='true' AND (previous_window->>'max_total_steps')::int-(previous_window->>'handled_steps')::int BETWEEN 1 AND 99) THEN RAISE EXCEPTION 'R142_VERIFIED_ROLLOVER_REQUIRED';END IF;
 PERFORM cron.alter_job(j.jobid,command:='SELECT ta_uta_prod_private.tick_gi_r142();');
END;
$guard$;