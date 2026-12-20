-- R134: reuse idle recovery ticks, preserving R133 priorities and all existing writer guards.
-- No additional cron, no parallel workers, no changes to punch pairing or calculation rules.
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_recovery_r134()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s'
AS $fn$
DECLARE t timestamptz:=clock_timestamp(); lt timestamp:=t AT TIME ZONE 'Asia/Bangkok'; m int:=extract(minute FROM lt); r jsonb; s jsonb; g jsonb; k record; preferred text; lane text; snapshots jsonb:='[]'::jsonb;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R134_OWNER'; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_recovery_r133()'::regprocedure)) IS DISTINCT FROM 'a7bfa978dcc0d710435f1ac69f425ad5'
 OR md5(pg_get_functiondef('ta_uta_prod_private.run_s043_recovery_r124(text,integer,boolean)'::regprocedure)) IS DISTINCT FROM 'b2a0f66c596ba812f2b8abbf5f7c0a50'
 OR md5(pg_get_functiondef('ta_uta_prod_private.run_single_window_r125(text,integer,boolean)'::regprocedure)) IS DISTINCT FROM '6a88f0f91f2c14e7f39791bd82c364ed'
 OR md5(pg_get_functiondef('ta_uta_prod_private.discover_s043_pairs_r124(integer,text)'::regprocedure)) IS DISTINCT FROM '0fde9782d065e8ab3fb52c82ee8f2832'
 OR md5(pg_get_functiondef('ta_uta_prod_private.discover_single_window_r125(integer,text)'::regprocedure)) IS DISTINCT FROM 'ecf8e61b2b970567b74cee842de701da'
 OR md5(pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_evaluation_r95(date)'::regprocedure)) IS DISTINCT FROM '3241fef541348d88eb584b0ef262d652'
 THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED'); END IF;
 r:=ta_uta_prod_private.tick_recovery_r133();
 IF m NOT IN (9,19,39,49) OR lt::date NOT BETWEEN date '2026-12-20' AND date '2027-01-02'
 OR lt::time BETWEEN time '20:45' AND time '21:40'
 OR r->>'status' IS DISTINCT FROM 'SCAN_COMPLETE' OR r->>'attempted' IS DISTINCT FROM '0'
 OR clock_timestamp()-t>interval '5 seconds'
 OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND enabled)
 OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status<>'COMPLETED')
 OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING')
 OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 THEN RETURN r; END IF;
 -- Keep original R133 outcome unless this genuinely idle slot has a supplemental candidate.
 -- Preference alternates; both lanes use their installed bounded, source-verified writers.
 preferred:=case when m in(9,39) then 'WORKDAY' else 'OUTSIDE' end;
 IF preferred='WORKDAY' AND EXISTS(SELECT 1 FROM ta_uta_prod_private.discover_s043_pairs_r124(1,'WORKDAY')) THEN lane:='WORKDAY';
 ELSIF EXISTS(SELECT 1 FROM ta_uta_prod_private.discover_single_window_r125(1,'OUTSIDE')) THEN lane:='OUTSIDE';
 ELSIF EXISTS(SELECT 1 FROM ta_uta_prod_private.discover_s043_pairs_r124(1,'WORKDAY')) THEN lane:='WORKDAY';
 END IF;
 IF lane IS NULL OR clock_timestamp()-t>interval '8 seconds' THEN RETURN r; END IF;
 IF lane='WORKDAY' THEN s:=ta_uta_prod_private.run_s043_recovery_r124('WORKDAY',2,false);
 ELSE
  s:=ta_uta_prod_private.run_single_window_r125('OUTSIDE',2,false);
  IF coalesce((s->>'recovered')::int,0)>0 THEN
   FOR k IN SELECT DISTINCT a.work_date FROM ta_uta_prod_private.r46_context_recovery_audit a WHERE a.status='VERIFIED' AND a.detail->>'recovery_lane'='R125_SINGLE_WINDOW' AND a.verified_at>=t ORDER BY 1 LIMIT 2 LOOP
    EXIT WHEN clock_timestamp()-t>interval '22 seconds';
    BEGIN g:=ta_uta_prod_private.refresh_latest_email_evaluation_r95(k.work_date);snapshots:=snapshots||jsonb_build_array(g);
    EXCEPTION WHEN OTHERS THEN snapshots:=snapshots||jsonb_build_array(jsonb_build_object('status','SNAPSHOT_DEFERRED','sqlstate',SQLSTATE));END;
   END LOOP;
  END IF;
 END IF;
 RETURN s||jsonb_build_object('router','R134_IDLE_'||lane,'prior_tick',r,'snapshots',snapshots);
END
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_recovery_r134() FROM PUBLIC,anon,authenticated,service_role;
DO $guard$
DECLARE j record;
BEGIN
 SELECT * INTO STRICT j FROM cron.job WHERE jobname='timeclock_r44b4_guarded_missing_recovery';
 IF NOT j.active OR j.schedule IS DISTINCT FROM '6,9,16,19,26,29,36,39,46,49,56,59 * * * *' OR j.command IS DISTINCT FROM 'SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(2); SELECT ta_uta_prod_private.tick_recovery_r133();' THEN RAISE EXCEPTION 'R134_CRON_BASELINE';END IF;
 PERFORM cron.alter_job(j.jobid,command:='SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(2); SELECT ta_uta_prod_private.tick_recovery_r134();');
END
$guard$;