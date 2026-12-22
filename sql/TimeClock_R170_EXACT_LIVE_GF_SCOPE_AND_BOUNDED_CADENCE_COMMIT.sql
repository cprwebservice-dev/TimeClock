-- Production migration 20261221170932: r170_exact_live_gf_scope_and_bounded_cadence
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
DO $g$ BEGIN IF md5(pg_get_functiondef('ta_uta_prod_private.gate_source_r166(uuid)'::regprocedure)) IS DISTINCT FROM 'a1422675ff8ac5a12319a9e98db95e5d' OR md5(pg_get_functiondef('ta_uta_prod_private.gf_priority_r165(date,date,text[])'::regprocedure)) IS DISTINCT FROM '2dea75fb786cc8eb11a5bbb8fb6b9d4e' OR md5(pg_get_functiondef('ta_uta_prod_private.gi_priority_r165(date,date,text[],integer)'::regprocedure)) IS DISTINCT FROM 'f991a446ff33f307781af7ab5c601d58' OR md5(pg_get_functiondef('ta_uta_prod_private.live_batch_r165()'::regprocedure)) IS DISTINCT FROM '9dec9c9f0407be14c167ff297cd3d9fd' OR md5(pg_get_functiondef('ta_uta_prod_private.punch_priority_r165(date,date,text[])'::regprocedure)) IS DISTINCT FROM 'b763da8cab36c58a7a6d34785dd5a5fe' OR md5(pg_get_functiondef('ta_uta_prod_private.tick_gi_r165(integer)'::regprocedure)) IS DISTINCT FROM 'b4ad94abd3f2d0c512e4990481665f8b' THEN RAISE EXCEPTION 'R170 baseline changed';END IF;END $g$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.gf_priority_r170(p_min date, p_max date, p_codes text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
DECLARE
  v_ctl public.ta_pattern_gf_control_v616gf%ROWTYPE;
  v_ge jsonb;
  v_punch jsonb;
  v_status text;
  v_lane text;
  v_result jsonb;
  v_changed boolean;
  v_steps int;
  v_max int;
BEGIN
  IF NOT pg_try_advisory_xact_lock(616,1601) THEN
    RETURN jsonb_build_object('status','ALREADY_RUNNING','changed',false);
  END IF;
  SELECT * INTO v_ctl FROM public.ta_pattern_gf_control_v616gf
  WHERE id=1 FOR UPDATE;
  IF NOT FOUND OR v_ctl.is_enabled IS DISTINCT FROM TRUE THEN
    RETURN jsonb_build_object('status','PAUSED','changed',false);
  END IF;
  IF clock_timestamp()>=v_ctl.expires_at
     OR v_ctl.handled_steps>=v_ctl.max_total_steps THEN
    UPDATE public.ta_pattern_gf_control_v616gf
    SET is_enabled=false,last_status='PAUSED_CAPPED_OR_EXPIRED',updated_at=now()
    WHERE id=1;
    RETURN jsonb_build_object('status','PAUSED_CAPPED_OR_EXPIRED','changed',false);
  END IF;
  IF EXISTS(SELECT 1 FROM public.ta_pattern_gc_control_v616gc
            WHERE id=1 AND is_enabled=true)
     OR EXISTS(SELECT 1 FROM public.ta_pattern_gc_sept_finish_v616gc
               WHERE id=1 AND is_active=true)
     OR EXISTS(SELECT 1 FROM public.ta_pattern_ge_final_control_v616ge
               WHERE id=1 AND is_enabled=true) THEN
    UPDATE public.ta_pattern_gf_control_v616gf
    SET is_enabled=false,last_status='STOP_OTHER_WORKER_ENABLED',updated_at=now()
    WHERE id=1;
    RETURN jsonb_build_object('status','STOP_OTHER_WORKER_ENABLED','changed',false);
  END IF;
  IF position('FIX16GB-R3' IN pg_get_functiondef(
       'public._ta_resolve_work_context_v630(text,date)'::regprocedure))=0
     OR md5(pg_get_functiondef(
       'public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])'::regprocedure))
        <> '632a1a818928284ef31c0ee36d8bb4a7' THEN
    UPDATE public.ta_pattern_gf_control_v616gf
    SET is_enabled=false,last_status='STOP_SOURCE_CHANGED',updated_at=now()
    WHERE id=1;
    RETURN jsonb_build_object('status','STOP_SOURCE_CHANGED','changed',false);
  END IF;

  -- R165: live reservation is exclusively for punch processing, not pattern backlog.
  v_punch:=ta_uta_prod_private.punch_priority_r170(p_min,p_max,p_codes);
  v_status:=coalesce(v_punch->>'status','UNKNOWN');v_lane:='PUNCH';
  IF v_status IN ('PROCESSED','SKIPPED_CERTIFIED',
                  'ALREADY_REFRESHED_AFTER_PUNCH') THEN
    UPDATE public.ta_pattern_gf_control_v616gf
    SET handled_steps=handled_steps+1,last_lane=v_lane,
        is_enabled=(handled_steps+1<max_total_steps),
        last_status=CASE WHEN handled_steps+1>=max_total_steps
                        THEN 'PAUSED_COMPLETED_CAPPED_PILOT' ELSE v_status END,
        updated_at=now()
    WHERE id=1;
  ELSIF v_status IN ('PAUSED_NO_ELIGIBLE_HISTORICAL_WORK',
                     'NO_FINISHED_PUNCH_DAY') THEN
    UPDATE public.ta_pattern_gf_control_v616gf
    SET last_status='WAITING_FOR_CHANGE_OR_DAY_END',updated_at=now() WHERE id=1;
    v_status:='WAITING_FOR_CHANGE_OR_DAY_END';
  ELSE
    UPDATE public.ta_pattern_gf_control_v616gf
    SET is_enabled=false,last_status='STOP_'||v_status,updated_at=now()
    WHERE id=1;
  END IF;
  IF v_status<>'WAITING_FOR_CHANGE_OR_DAY_END' THEN
    INSERT INTO public.ta_pattern_gf_log_v616gf(lane,emp_code,work_date,status,detail)
    VALUES (v_lane,coalesce(v_ge->>'emp_code',v_punch->>'emp_code'),
      CASE WHEN v_lane='PATTERN' THEN nullif(v_ge->>'work_date','')::date
           ELSE nullif(v_punch->>'work_date','')::date END,
      v_status,coalesce(CASE WHEN v_lane='PATTERN' THEN v_ge ELSE v_punch END,'{}'::jsonb));
  END IF;
  RETURN jsonb_build_object('version','FIX16GF','lane',v_lane,'status',v_status,
    'ge_result',v_ge,'punch_result',v_punch,
    'pilot_handled_steps',(SELECT handled_steps FROM public.ta_pattern_gf_control_v616gf WHERE id=1),
    'pilot_enabled_after_step',(SELECT is_enabled FROM public.ta_pattern_gf_control_v616gf WHERE id=1));
EXCEPTION WHEN OTHERS THEN
  UPDATE public.ta_pattern_gf_control_v616gf
  SET is_enabled=false,last_status='STOP_UNEXPECTED_ERROR',updated_at=now()
  WHERE id=1;
  RETURN jsonb_build_object('version','FIX16GF','status','STOP_UNEXPECTED_ERROR',
    'sqlstate',SQLSTATE,'message',left(SQLERRM,300));
END;
$function$
;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.gi_priority_r170(p_min date, p_max date, p_codes text[], p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
 SET statement_timeout TO '220s'
AS $function$
DECLARE
  v_ctl public.ta_pattern_gi_control_v616gi%ROWTYPE;
  v_gf public.ta_pattern_gf_control_v616gf%ROWTYPE;
  v_today date := (clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::date;
  v_daily integer;
  v_result jsonb;
  v_status text;
  v_code text;
  v_err text;
  v_batch_limit integer := greatest(1,least(p_limit,200));
  v_done integer := 0;
  v_attempted integer := 0;
  v_started timestamptz := clock_timestamp();
  v_final_status text := 'WAITING_FOR_CHANGE_OR_DAY_END';
  v_stop boolean := false;
  -- TT_TURBO_R1: one bounded incident; constants injected at installation.
  v_turbo_until constant timestamptz := '2026-11-27 10:43:11.551462+00'::timestamptz;
  v_turbo_end_total constant bigint := 71684;
  v_turbo_job constant bigint := 6;
  v_turbo boolean := false;
  v_pending boolean;
  v_boundary jsonb;
  v_defer_oct31 boolean := false;
  v_schedule_dispatch jsonb := '{}'::jsonb;
  v_master_reconcile jsonb := '{}'::jsonb;
BEGIN
  -- MASTER M02I: obtain both shared locks before touching worker controls.
  -- A busy live import is a normal deferral, not a pipeline STOP.
  IF NOT pg_try_advisory_xact_lock(616,1606) THEN
    RETURN jsonb_build_object('status','YIELD_LIVE_TEXTTIME','changed',false);
  END IF;
  IF NOT pg_try_advisory_xact_lock(616,1601) THEN
    RETURN jsonb_build_object('status','ANOTHER_WORKER_RUNNING','changed',false);
  END IF;
  SELECT * INTO v_ctl FROM public.ta_pattern_gi_control_v616gi
   WHERE id=1 FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','GI_CONTROL_MISSING','changed',false);
  END IF;
  v_turbo := v_ctl.daily_limit=45000;
  IF v_turbo THEN
    v_boundary:=public.ta_get_employee_pattern_effective_guard_v61417(DATE '2026-10-31');
    v_defer_oct31:=coalesce((v_boundary->>'configured')::boolean,false)
      AND NOT coalesce((v_boundary->>'allowed')::boolean,false)
      AND coalesce((v_boundary->>'schedule_closed')::boolean,false)
      AND coalesce((v_boundary->>'certification_closed')::boolean,false);
    SELECT EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf p
      WHERE p.status='PENDING' AND p.work_date<v_today
      AND NOT (p.work_date=DATE '2026-10-31' AND v_defer_oct31)
      -- TT_ADJ_CERT_DEFER_R1: end Turbo if only deferred keys remain.
      AND NOT (
      p.work_date >= DATE '2026-11-01' AND p.work_date < DATE '2026-12-01'
      AND EXISTS (
        SELECT 1 FROM public.ta_attendance_certifications c
        WHERE c.work_date IN (p.work_date-1,p.work_date+1)
          AND upper(btrim(coalesce(c.status,'')))='CERTIFIED'
          AND public.normalize_emp_code(c.emp_code)=p.emp_code
      )
    )) INTO v_pending;
    IF clock_timestamp()>=v_turbo_until OR v_ctl.all_time_handled>=v_turbo_end_total
      OR NOT v_pending OR v_ctl.is_enabled IS DISTINCT FROM true THEN
      -- Return to normal, including after a STOP. Never re-enable a stopped worker.
      UPDATE public.ta_pattern_gi_control_v616gi SET daily_limit=5000,updated_at=now() WHERE id=1;
      PERFORM cron.alter_job(v_turbo_job,schedule => '*/5 * * * *');
      v_ctl.daily_limit:=5000;
      v_turbo:=false;
    ELSE
      v_batch_limit:=least(v_batch_limit,(v_turbo_end_total-v_ctl.all_time_handled)::integer);
      -- Quiet window protects new attachment import from bulk recovery load.
      IF (clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::time >= time '20:50'
        AND (clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::time < time '21:35' THEN
        RETURN jsonb_build_object('status','TURBO_IMPORT_QUIET_WINDOW','changed',false);
      END IF;
      -- Yield to an actively running TextTime automation tick. No second worker.
      IF NOT pg_try_advisory_xact_lock(616,1606) THEN
        RETURN jsonb_build_object('status','TURBO_YIELD_LIVE_TEXTTIME','changed',false);
      END IF;
    END IF;
  END IF;
  IF v_ctl.is_enabled IS DISTINCT FROM true THEN
    RETURN jsonb_build_object('status','GI_PAUSED','changed',false);
  END IF;

  -- If another job is reintroduced, fail closed: never double-run the GF cron.
  IF EXISTS (SELECT 1 FROM cron.job
    WHERE jobname='timeclock_fix16gf_staging_5min' AND active=true)
    OR NOT EXISTS (SELECT 1 FROM cron.job
      WHERE jobname='timeclock_fix16gi_staging_5min' AND active=true)
    OR NOT EXISTS (SELECT 1 FROM public.ta_pattern_ge_final_control_v616ge
      WHERE id=1 AND is_enabled=false)
    OR NOT EXISTS (SELECT 1 FROM public.ta_pattern_gc_control_v616gc
      WHERE id=1 AND is_enabled=false)
    OR NOT EXISTS (SELECT 1 FROM public.ta_pattern_gc_sept_finish_v616gc
      WHERE id=1 AND is_active=false)
  THEN
    UPDATE public.ta_pattern_gi_control_v616gi
    SET is_enabled=false,last_status='STOP_OTHER_WORKER_OR_CRON_CHANGED',
        last_tick_at=clock_timestamp(),updated_at=now() WHERE id=1;
    UPDATE public.ta_pattern_gf_control_v616gf
    SET is_enabled=false,last_status='GI_STOP_OTHER_WORKER_OR_CRON_CHANGED',updated_at=now()
    WHERE id=1;
    RETURN jsonb_build_object('status','STOP_OTHER_WORKER_OR_CRON_CHANGED','changed',false);
  END IF;

  IF v_ctl.bangkok_day IS DISTINCT FROM v_today THEN
    UPDATE public.ta_pattern_gi_control_v616gi
    SET bangkok_day=v_today,day_handled=0,updated_at=now() WHERE id=1;
    v_daily:=0;
  ELSE
    v_daily:=v_ctl.day_handled;
  END IF;

  IF v_daily>=v_ctl.daily_limit THEN
    UPDATE public.ta_pattern_gi_control_v616gi
    SET last_status='WAITING_DAILY_LIMIT',last_tick_at=clock_timestamp(),
        updated_at=now() WHERE id=1;
    RETURN jsonb_build_object('status','WAITING_DAILY_LIMIT','changed',false,
       'today_count',v_daily,'daily_limit',v_ctl.daily_limit);
  END IF;

  SELECT * INTO v_gf FROM public.ta_pattern_gf_control_v616gf
  WHERE id=1 FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'GI_GF_CONTROL_MISSING'; END IF;
  IF v_gf.last_status LIKE 'STOP_%'
     OR v_gf.last_status LIKE 'GI_STOP_%'
     OR v_gf.last_status LIKE 'MANUAL_%' THEN
    RAISE EXCEPTION 'GI_GF_PREVIOUSLY_STOPPED_REVIEW_REQUIRED: %',v_gf.last_status;
  END IF;
  IF v_gf.is_enabled=false THEN
    -- Re-arm ONLY after the old counted window has completed normally.
    -- Never re-arm a manually paused/error state.
    IF v_gf.handled_steps<>v_gf.max_total_steps
       OR v_gf.last_status<>'PAUSED_COMPLETED_CAPPED_PILOT' THEN
      RAISE EXCEPTION 'GI_GF_PAUSED_UNEXPECTEDLY_REVIEW_REQUIRED: %',v_gf.last_status;
    END IF;
    UPDATE public.ta_pattern_gf_control_v616gf
    SET is_enabled=true,handled_steps=0,max_total_steps=5000,
        expires_at=clock_timestamp()+interval '20 minutes',
        last_status='GI_REARMED_AFTER_SAFE_CAP',updated_at=now()
    WHERE id=1;
  ELSE
    UPDATE public.ta_pattern_gf_control_v616gf
    SET expires_at=clock_timestamp()+interval '20 minutes',updated_at=now()
    WHERE id=1;
  END IF;

  -- M02J: transfer only committed schedule events; existing GI locks already held.
  -- A dispatch failure rolls back this subtransaction, not the normal punch worker.
  BEGIN
    v_schedule_dispatch:=public._ta_master_dispatch_schedule_m02j(
      least(40,v_ctl.daily_limit-v_daily));
  EXCEPTION WHEN OTHERS THEN
    v_schedule_dispatch:=jsonb_build_object('status','DISPATCH_DEFERRED_ERROR',
      'sqlstate',SQLSTATE,'message',left(SQLERRM,300));
    RAISE WARNING 'M02J schedule dispatch deferred: %',v_schedule_dispatch;
  END;

  -- PERF07 production multi-item worker.
  -- Repeats the already-tested GF/GE safety pipeline within strict bounds.
  LOOP
    EXIT WHEN v_done >= v_batch_limit;
    EXIT WHEN (v_daily + v_done) >= v_ctl.daily_limit;
    EXIT WHEN clock_timestamp() >= v_started + interval '180 seconds';
    EXIT WHEN v_turbo AND clock_timestamp() >= v_turbo_until;

    v_result:=ta_uta_prod_private.gf_priority_r170(p_min,p_max,p_codes);
    v_status:=coalesce(v_result->>'status','UNKNOWN');
    v_attempted:=v_attempted+1;

    IF v_status IN ('PROCESSED','SKIPPED_CERTIFIED','ALREADY_REFRESHED_AFTER_PUNCH') THEN
      v_done:=v_done+1;
      v_final_status:=v_status;
      -- TT GF CAP BOUNDARY FIX: a successful final step may disable GF.
      -- End this tick normally; the next GI tick re-arms the normal capped window.
      EXIT WHEN EXISTS (
        SELECT 1 FROM public.ta_pattern_gf_control_v616gf
        WHERE id=1 AND is_enabled=false
          AND handled_steps=max_total_steps
          AND last_status='PAUSED_COMPLETED_CAPPED_PILOT'
      );
    ELSIF v_status='WAITING_FOR_CHANGE_OR_DAY_END' THEN
      v_final_status:=v_status;
      EXIT;
    ELSE
      v_final_status:=v_status;
      v_stop:=true;
      EXIT;
    END IF;
  END LOOP;

  IF v_stop THEN
    UPDATE public.ta_pattern_gi_control_v616gi
    SET is_enabled=false,
        day_handled=day_handled+v_done,
        all_time_handled=all_time_handled+v_done,
        last_status=CASE WHEN v_final_status LIKE 'STOP_%'
                         THEN v_final_status ELSE 'STOP_'||v_final_status END,
        last_result=jsonb_build_object(
          'version','R170_EXACT_LIVE_ONLY',
          'status',v_final_status,
          'processed_in_tick',v_done,
          'attempted_in_tick',v_attempted,
          'runtime_ms',round(extract(epoch from (clock_timestamp()-v_started))*1000),
          'last_worker',coalesce(v_result,'{}'::jsonb),
          'schedule_dispatch',v_schedule_dispatch
        ),
        last_tick_at=clock_timestamp(),updated_at=now()
    WHERE id=1;
    UPDATE public.ta_pattern_gf_control_v616gf
    SET is_enabled=false,
        last_status=CASE WHEN v_final_status LIKE 'STOP_%'
                         THEN 'GI_'||v_final_status ELSE 'GI_STOP_'||v_final_status END,
        updated_at=now()
    WHERE id=1;
  ELSIF v_done>0 THEN
    UPDATE public.ta_pattern_gi_control_v616gi
    SET day_handled=day_handled+v_done,
        all_time_handled=all_time_handled+v_done,
        last_status='PROCESSED',
        last_result=jsonb_build_object(
          'version','R170_EXACT_LIVE_ONLY',
          'status','PROCESSED_BATCH',
          'processed_in_tick',v_done,
          'attempted_in_tick',v_attempted,
          'batch_limit',v_batch_limit,
          'runtime_ms',round(extract(epoch from (clock_timestamp()-v_started))*1000),
          'last_worker',coalesce(v_result,'{}'::jsonb),
          'schedule_dispatch',v_schedule_dispatch
        ),
        last_tick_at=clock_timestamp(),updated_at=now()
    WHERE id=1;
  ELSIF (v_daily + v_done) >= v_ctl.daily_limit THEN
    UPDATE public.ta_pattern_gi_control_v616gi
    SET last_status='WAITING_DAILY_LIMIT',
        last_result=jsonb_build_object(
          'version','R170_EXACT_LIVE_ONLY',
          'status','WAITING_DAILY_LIMIT',
          'processed_in_tick',0,
          'daily_limit',v_ctl.daily_limit
        ),
        last_tick_at=clock_timestamp(),updated_at=now()
    WHERE id=1;
  ELSE
    UPDATE public.ta_pattern_gi_control_v616gi
    SET last_status=v_final_status,
        last_result=jsonb_build_object(
          'version','R170_EXACT_LIVE_ONLY',
          'status',v_final_status,
          'processed_in_tick',0,
          'attempted_in_tick',v_attempted,
          'runtime_ms',round(extract(epoch from (clock_timestamp()-v_started))*1000),
          'last_worker',coalesce(v_result,'{}'::jsonb),
          'schedule_dispatch',v_schedule_dispatch
        ),
        last_tick_at=clock_timestamp(),updated_at=now()
    WHERE id=1;
  END IF;

  -- MASTER RC1: run bounded reconciliation only when existing GI is idle.
  -- Any reconciliation failure is isolated; never stop the original GI/GF pipeline.
  IF false AND NOT v_stop AND v_done=0 AND v_final_status='WAITING_FOR_CHANGE_OR_DAY_END'
     AND clock_timestamp()<v_started+interval '15 seconds' THEN
    BEGIN
      v_master_reconcile:=public._ta_master_reconcile_idle_cycle_rc1();
    EXCEPTION WHEN query_canceled OR OTHERS THEN
      v_master_reconcile:=jsonb_build_object('status','RECONCILE_DEFERRED','sqlstate',SQLSTATE,'message',left(SQLERRM,300));
    END;
  END IF;

  RETURN jsonb_build_object(
    'version','R170_EXACT_LIVE_ONLY',
    'status',CASE
      WHEN v_stop THEN
        CASE WHEN v_final_status LIKE 'STOP_%'
             THEN v_final_status ELSE 'STOP_'||v_final_status END
      WHEN v_done>0 THEN 'PROCESSED_BATCH'
      ELSE v_final_status
    END,
    'processed_in_tick',v_done,
    'attempted_in_tick',v_attempted,
    'batch_limit',v_batch_limit,
    'runtime_ms',round(extract(epoch from (clock_timestamp()-v_started))*1000),
    'gi_enabled_after_tick',
      (SELECT is_enabled FROM public.ta_pattern_gi_control_v616gi WHERE id=1),
    'daily_handled',
      (SELECT day_handled FROM public.ta_pattern_gi_control_v616gi WHERE id=1),
    'daily_limit',
      (SELECT daily_limit FROM public.ta_pattern_gi_control_v616gi WHERE id=1),
    'worker',coalesce(v_result,'{}'::jsonb),
    'schedule_dispatch',v_schedule_dispatch,
    'master_reconcile',v_master_reconcile
  );
EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_code=RETURNED_SQLSTATE,v_err=MESSAGE_TEXT;
  UPDATE public.ta_pattern_gi_control_v616gi
  SET is_enabled=false,last_status='STOP_UNEXPECTED_ERROR',
      last_result=jsonb_build_object('sqlstate',v_code,'message',left(v_err,500)),
      last_tick_at=clock_timestamp(),updated_at=now() WHERE id=1;
  UPDATE public.ta_pattern_gf_control_v616gf
  SET is_enabled=false,last_status='GI_STOP_UNEXPECTED_ERROR',updated_at=now() WHERE id=1;
  RETURN jsonb_build_object('status','STOP_UNEXPECTED_ERROR',
     'sqlstate',v_code,'message',left(v_err,500));
END;
$function$
;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.punch_priority_r170(p_min date, p_max date, p_codes text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
DECLARE
  v_row public.ta_pattern_gf_punch_days_v616gf%ROWTYPE;
  v_guard jsonb;
  v_month date;
  v_today date:=(now() AT TIME ZONE 'Asia/Bangkok')::date;
  v_now_bangkok timestamp:=(now() AT TIME ZONE 'Asia/Bangkok');
  v_cert boolean;
  v_neighbor boolean;
  v_pre text;
  v_post text;
  v_recalc jsonb;
  v_ctx record;
  v_planned timestamp;
  v_state text;
  v_err text;
  v_code text;
BEGIN
  -- CSV_PERIOD_BOUNDARY_R1: preserve closed-day queue for explicit review.
  -- TT_R11_DYNAMIC_BOUNDARY: protect closed periods and adjacent certification.
  SELECT * INTO v_row FROM public.ta_pattern_gf_punch_days_v616gf p
  WHERE p.status='PENDING' AND p.work_date < v_today
    AND p.work_date BETWEEN p_min-1 AND p_max+1 AND p.emp_code=ANY(p_codes)
    AND NOT (date_trunc('month',p.work_date)::date <> DATE '2026-09-01'
            AND EXISTS (SELECT 1 FROM public.ta_system_periods sp
              WHERE sp.period_month=date_trunc('month',p.work_date)::date
                AND (sp.schedule_open IS NOT TRUE OR v_today>sp.schedule_edit_deadline) IS TRUE
                AND (sp.certification_open IS NOT TRUE OR v_today>sp.attendance_certify_deadline) IS TRUE))
    -- TT_ADJ_CERT_DEFER_R1: protected keys remain PENDING, never marked processed.
    AND NOT (
      date_trunc('month',p.work_date)::date <> DATE '2026-09-01'
            AND EXISTS (SELECT 1 FROM public.ta_system_periods sp
              WHERE sp.period_month=date_trunc('month',p.work_date)::date
                AND sp.schedule_open IS TRUE AND sp.certification_open IS TRUE
                AND v_today<=sp.schedule_edit_deadline AND v_today<=sp.attendance_certify_deadline)
      AND EXISTS (
        SELECT 1 FROM public.ta_attendance_certifications c
        WHERE c.work_date IN (p.work_date-1,p.work_date+1)
          AND upper(btrim(coalesce(c.status,'')))='CERTIFIED'
          AND public.normalize_emp_code(c.emp_code)=p.emp_code
      )
    )
    -- D6R: defer only an unfinished night key before LIMIT, not the entire lane.
    AND CASE WHEN p.work_date=v_today-1
                   AND v_now_bangkok < ((p.work_date+1)+TIME '12:30')
      THEN NOT EXISTS (
        SELECT 1 FROM public._ta_resolve_work_context_v630(p.emp_code,p.work_date) ctx
        WHERE ctx.expected_day=1
          AND ctx.effective_start_time IS NOT NULL
          AND ctx.effective_end_time IS NOT NULL
          AND ctx.effective_end_time<=ctx.effective_start_time
      ) ELSE true END
  ORDER BY CASE WHEN p.work_date BETWEEN p_min-1 AND p_max+1 AND p.emp_code=ANY(p_codes) THEN 0 ELSE 1 END,
           CASE WHEN v_now_bangkok::time<TIME '12:30' AND p.work_date=v_today-1
                THEN 1 ELSE 0 END,
           p.last_source_at DESC,p.work_date DESC,p.emp_code
  LIMIT 1 FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','NO_FINISHED_PUNCH_DAY','changed',false);
  END IF;
  -- The previous date may still have an unfinished night shift: the
  -- next-morning OUT punch can arrive until 12:30 (the existing Rebuild
  -- search window). Do not generate a premature MISSING_OUT calculation.
  SELECT * INTO v_ctx
  FROM public._ta_resolve_work_context_v630(v_row.emp_code,v_row.work_date);
  IF FOUND AND v_ctx.expected_day=1
     AND v_ctx.effective_start_time IS NOT NULL
     AND v_ctx.effective_end_time IS NOT NULL
     AND v_ctx.effective_end_time<=v_ctx.effective_start_time
     AND v_now_bangkok < ((v_row.work_date+1)+TIME '12:30') THEN
    RETURN jsonb_build_object('status','NO_FINISHED_PUNCH_DAY',
      'reason','NIGHT_OUT_WINDOW_STILL_OPEN',
      'work_date',v_row.work_date,'changed',false);
  END IF;
  v_month:=date_trunc('month',v_row.work_date)::date;
  IF v_month=DATE '2026-09-01' THEN
    IF NOT EXISTS(SELECT 1 FROM public.ta_system_periods
       WHERE period_month=v_month AND schedule_open=false AND certification_open=false)
       OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_worker_month_allow_v616gbr1
       WHERE period_month=v_month AND is_enabled=true) THEN
      RETURN jsonb_build_object('status','STOP_SEPT_WORKER_ONLY_POLICY',
        'work_date',v_row.work_date,'emp_code',v_row.emp_code,'changed',false);
    END IF;
  ELSE
    v_guard:=public.ta_get_employee_pattern_effective_guard_v61417(v_row.work_date);
    IF NOT coalesce((v_guard->>'configured')::boolean,false)
       OR NOT coalesce((v_guard->>'allowed')::boolean,false) THEN
      RETURN jsonb_build_object('status','STOP_PERIOD_NOT_ALLOWED',
        'work_date',v_row.work_date,'emp_code',v_row.emp_code,'changed',false,
        'guard',coalesce(v_guard,'{}'::jsonb));
    END IF;
  END IF;

  SELECT EXISTS(SELECT 1 FROM public.ta_attendance_certifications c
    WHERE public.normalize_emp_code(c.emp_code)=v_row.emp_code
      AND c.work_date=v_row.work_date
      AND upper(btrim(coalesce(c.status,'')))='CERTIFIED') INTO v_cert;
  SELECT EXISTS(SELECT 1 FROM public.ta_attendance_certifications c
    WHERE public.normalize_emp_code(c.emp_code)=v_row.emp_code
      AND c.work_date IN (v_row.work_date-1,v_row.work_date+1)
      AND upper(btrim(coalesce(c.status,'')))='CERTIFIED') INTO v_neighbor;
  IF v_neighbor THEN
    RETURN jsonb_build_object('status','STOP_ADJACENT_CERTIFIED',
      'work_date',v_row.work_date,'emp_code',v_row.emp_code,'changed',false);
  END IF;

  IF v_cert THEN
    UPDATE public.ta_pattern_gf_punch_days_v616gf
    SET status='SKIPPED_CERTIFIED',
        processed_source_at=v_row.last_source_at,updated_at=now()
    WHERE emp_code=v_row.emp_code AND work_date=v_row.work_date;
    RETURN jsonb_build_object('status','SKIPPED_CERTIFIED',
      'work_date',v_row.work_date,'emp_code',v_row.emp_code,'changed',false);
  END IF;

  -- If an existing GE audit already recalculated AFTER this punch arrived,
  -- do not recalculate the same employee-day redundantly.
  IF EXISTS(SELECT 1 FROM public.ta_pattern_worker_day_audit_v616gbr1 a
    WHERE public.normalize_emp_code(a.emp_code)=v_row.emp_code
      AND a.work_date=v_row.work_date
      AND a.outcome='PROCESSED' AND a.created_at>=v_row.last_source_at)
  THEN
    UPDATE public.ta_pattern_gf_punch_days_v616gf
    SET status='PROCESSED',processed_source_at=v_row.last_source_at,
        updated_at=now()
    WHERE emp_code=v_row.emp_code AND work_date=v_row.work_date;
    RETURN jsonb_build_object('status','ALREADY_REFRESHED_AFTER_PUNCH',
      'work_date',v_row.work_date,'emp_code',v_row.emp_code,'changed',false);
  END IF;

  BEGIN
    v_pre:=public._ta_pattern_ge_neighbor_hash_v616ge(v_row.emp_code,v_row.work_date);
    v_recalc:=public._ta_rebuild_recalculate_schedule_v616ba(
       v_row.work_date,v_row.work_date,ARRAY[v_row.emp_code]::text[]);
    IF NOT coalesce((v_recalc->>'recalculated')::boolean,false)
       OR NOT coalesce((v_recalc->>'attendance_workday_rebuilt')::boolean,false) THEN
      RAISE EXCEPTION 'GF_INCOMPLETE_CANONICAL_REBUILD';
    END IF;
    SELECT * INTO v_ctx
    FROM public._ta_resolve_work_context_v630(v_row.emp_code,v_row.work_date);
    IF FOUND AND v_ctx.expected_day=1 AND v_ctx.effective_start_time IS NOT NULL THEN
      SELECT c.planned_start_at INTO v_planned
      FROM public.ta_attendance_calculations c
      WHERE public.normalize_emp_code(c.emp_code)=v_row.emp_code
        AND c.work_date=v_row.work_date LIMIT 1;
      IF NOT FOUND OR v_planned IS DISTINCT FROM
             (v_row.work_date+v_ctx.effective_start_time) THEN
        RAISE EXCEPTION 'GF_SHIFT_START_VALIDATION_FAILED';
      END IF;
    END IF;
    v_post:=public._ta_pattern_ge_neighbor_hash_v616ge(v_row.emp_code,v_row.work_date);
    IF v_pre IS DISTINCT FROM v_post THEN
      RAISE EXCEPTION 'GF_CERTIFICATION_OR_ADJACENT_ATTENDANCE_CHANGED';
    END IF;
    UPDATE public.ta_pattern_gf_punch_days_v616gf
    SET status='PROCESSED',processed_source_at=v_row.last_source_at,
        updated_at=now()
    WHERE emp_code=v_row.emp_code AND work_date=v_row.work_date;
    RETURN jsonb_build_object('status','PROCESSED','work_date',v_row.work_date,
      'emp_code',v_row.emp_code,'changed',true);
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_code=RETURNED_SQLSTATE,v_err=MESSAGE_TEXT;
    RETURN jsonb_build_object('status','STOP_PUNCH_PIPELINE_ERROR',
      'work_date',v_row.work_date,'emp_code',v_row.emp_code,'changed',false,
      'sqlstate',v_code,'message',left(v_err,300));
  END;
END;
$function$
;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_gi_r170(p_limit integer DEFAULT 200)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE k record;v_src record;i public.ta_pattern_gi_control_v616gi%rowtype;g public.ta_pattern_gf_control_v616gf%rowtype;r jsonb;x jsonb;
BEGIN
 IF md5(pg_get_functiondef('ta_uta_prod_private.gate_source_r166(uuid)'::regprocedure)) IS DISTINCT FROM 'a1422675ff8ac5a12319a9e98db95e5d' OR md5(pg_get_functiondef('ta_uta_prod_private.gf_priority_r165(date,date,text[])'::regprocedure)) IS DISTINCT FROM '2dea75fb786cc8eb11a5bbb8fb6b9d4e' OR md5(pg_get_functiondef('ta_uta_prod_private.gi_priority_r165(date,date,text[],integer)'::regprocedure)) IS DISTINCT FROM 'f991a446ff33f307781af7ab5c601d58' OR md5(pg_get_functiondef('ta_uta_prod_private.live_batch_r165()'::regprocedure)) IS DISTINCT FROM '9dec9c9f0407be14c167ff297cd3d9fd' OR md5(pg_get_functiondef('ta_uta_prod_private.punch_priority_r165(date,date,text[])'::regprocedure)) IS DISTINCT FROM 'b763da8cab36c58a7a6d34785dd5a5fe' OR md5(pg_get_functiondef('ta_uta_prod_private.tick_gi_r165(integer)'::regprocedure)) IS DISTINCT FROM 'b4ad94abd3f2d0c512e4990481665f8b' THEN RETURN jsonb_build_object('status','STOP_R170_BASELINE');END IF;
 IF current_user<>'postgres' OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 200 THEN RAISE EXCEPTION 'R165_OWNER_OR_LIMIT';END IF;
 IF md5(pg_get_functiondef('public._ta_pattern_gi_tick_v616gi()'::regprocedure)) IS DISTINCT FROM '25473708c26daac1f2c8b2a67c0a9f01' OR md5(pg_get_functiondef('public._ta_pattern_gf_tick_v616gf()'::regprocedure)) IS DISTINCT FROM 'c59d61964c1de40ab0fa6063e8a5697e' OR md5(pg_get_functiondef('public._ta_pattern_gf_punch_step_v616gf()'::regprocedure)) IS DISTINCT FROM '793d5d33af12bfa769ce2c942f855719' OR md5(pg_get_functiondef('ta_uta_prod_private.tick_gi_r143()'::regprocedure)) IS DISTINCT FROM '1f7f94684ce77be95cbdae9cc39aeacd' THEN RETURN jsonb_build_object('status','STOP_R165_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 SELECT * INTO k FROM ta_uta_prod_private.live_batch_r165();
 IF NOT FOUND THEN IF p_limit<>200 THEN RETURN jsonb_build_object('status','NO_LIVE_BATCH');END IF;RETURN ta_uta_prod_private.tick_gi_r143();END IF;
 SELECT * INTO v_src FROM ta_uta_prod_private.gate_source_r166(k.batch_id);
 IF NOT FOUND THEN IF p_limit<>200 THEN RETURN jsonb_build_object('status','NO_EXACT_LIVE_BATCH');END IF;RETURN ta_uta_prod_private.tick_gi_r165();END IF;
 SELECT * INTO STRICT i FROM public.ta_pattern_gi_control_v616gi WHERE id=1 FOR UPDATE NOWAIT;
 SELECT * INTO STRICT g FROM public.ta_pattern_gf_control_v616gf WHERE id=1 FOR UPDATE NOWAIT;
 IF i.is_enabled IS DISTINCT FROM true OR i.daily_limit IS DISTINCT FROM 5000 OR g.last_status~'^(STOP_|GI_STOP_|MANUAL_)' OR (NOT g.is_enabled AND (g.last_status IS DISTINCT FROM 'PAUSED_COMPLETED_CAPPED_PILOT' OR g.handled_steps<>g.max_total_steps)) OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN jsonb_build_object('status','YIELD_R165_CONTROL');END IF;
 BEGIN x:=ta_uta_prod_private.expire_mature_comp_off_r143(false,1000); EXCEPTION WHEN OTHERS THEN x:=jsonb_build_object('status','EXPIRY_DEFERRED_ERROR','sqlstate',SQLSTATE);END;
 UPDATE public.ta_pattern_gi_control_v616gi SET daily_limit=10000 WHERE id=1;
 r:=ta_uta_prod_private.gi_priority_r170(k.min_day,k.max_day,k.emp_codes,p_limit);
 UPDATE public.ta_pattern_gi_control_v616gi SET daily_limit=5000 WHERE id=1 AND daily_limit=10000;
 IF NOT FOUND THEN RAISE EXCEPTION 'R165_LIMIT_RESTORE_FAILED';END IF;
 RETURN r||jsonb_build_object('r165_live_batch',k.batch_id,'r165_base_limit',5000,'r165_reserved_limit',10000,'r170_exact_scope',true,'r143_expiry',x);
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');
END $function$
;
CREATE FUNCTION ta_uta_prod_private.tick_gi_scheduled_r170() RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog,public SET lock_timeout='1s' AS $f$
DECLARE m integer:=extract(minute from clock_timestamp() at time zone 'Asia/Bangkok')::integer;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R170_OWNER';END IF;
 IF m%5=0 THEN RETURN ta_uta_prod_private.tick_gi_r170(200); END IF;
 IF m%5=3 THEN RETURN ta_uta_prod_private.tick_gi_r170(100); END IF;
 RETURN jsonb_build_object('status','OUTSIDE_R170_SCHEDULE');
END $f$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.punch_priority_r170(date,date,text[]) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION ta_uta_prod_private.gf_priority_r170(date,date,text[]) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION ta_uta_prod_private.gi_priority_r170(date,date,text[],integer) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_gi_r170(integer) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_gi_scheduled_r170() FROM PUBLIC,anon,authenticated,service_role;
