-- Production migration 20261221235835: timeclock_r172_guarded_exact_day_worker
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
CREATE OR REPLACE FUNCTION ta_uta_prod_private.run_day_r172(p_day date, p_batch uuid, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE t timestamptz:=clock_timestamp();today date:=(t AT TIME ZONE 'Asia/Bangkok')::date;k record;v jsonb;routes jsonb:='{}';route text;n int:=0;ok int:=0;pending int;actionable int;report jsonb;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR p_day IS NULL OR p_batch IS NULL OR p_day<greatest(date'2026-12-01',today-62) OR p_day>today OR (t AT TIME ZONE 'Asia/Bangkok')<p_day+time'21:00' THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_day_pair_r172(uuid,text,date,boolean)'::regprocedure)) IS DISTINCT FROM '6a69ea8bcc65971ecfd11812d82d8b56' OR md5(pg_get_functiondef('ta_uta_prod_private.day_scope_r172(uuid,date)'::regprocedure)) IS DISTINCT FROM '4cb8f8078fe34fe553a0e44fbda3759c' THEN RETURN jsonb_build_object('status','STOP_R172_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r93_verified_exports(p_day,p_day) v WHERE v.batch=p_batch)
 OR NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',p_day)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today) THEN RETURN jsonb_build_object('status','HOLD_EXPORT_OR_PERIOD');END IF;
 IF (t AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED')) OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN jsonb_build_object('status','YIELD_IMPORT_PRIORITY');END IF;
 IF (ta_uta_prod_private.shared_postcheck_r70()->>'status') IS DISTINCT FROM 'POSTCHECK_OK' THEN RETURN jsonb_build_object('status','YIELD_SHARED_POSTCHECK');END IF;
 FOR k IN SELECT * FROM ta_uta_prod_private.day_scope_r172(p_batch,p_day) s WHERE s.actionable ORDER BY s.target DESC,s.emp_code LIMIT 12 LOOP
 EXIT WHEN n>0 AND clock_timestamp()-t>interval'16 seconds';
 v:=ta_uta_prod_private.apply_day_pair_r172(p_batch,k.emp_code,p_day,p_preview);route:=v->>'status';n:=n+1;
 routes:=jsonb_set(routes,array[route],to_jsonb(coalesce((routes->>route)::int,0)+1),true);
 IF route IN('COMMITTED','PREVIEW_ROLLED_BACK') THEN ok:=ok+1;ELSIF route IN('BUSY_NO_CHANGES','YIELD_GATE','STOP_R138_BASELINE') THEN EXIT;
 ELSIF NOT p_preview AND route LIKE 'HOLD%' THEN
 INSERT INTO ta_uta_prod_private.r138_intake_pair_audit(batch_id,emp_code,work_date,raw_in_id,raw_out_id,status,detail) VALUES(p_batch,k.emp_code,p_day,k.raw_in_id,k.raw_out_id,'HOLD',v||jsonb_build_object('r172_exact_day_pair',true))
 ON CONFLICT(batch_id,emp_code,work_date) DO UPDATE SET detail=excluded.detail,attempted_at=clock_timestamp() WHERE r138_intake_pair_audit.status='HOLD';
 END IF;
 END LOOP;
 SELECT count(*),count(*) FILTER(WHERE s.actionable) INTO pending,actionable FROM ta_uta_prod_private.day_scope_r172(p_batch,p_day) s;
 report:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ONLY' WHEN actionable>0 THEN 'PROCESSING_R172_DAY_PAIRS' WHEN pending>0 THEN 'R172_DAY_REVIEW_REQUIRED' ELSE 'R172_DAY_SCOPE_CHECKED' END,'batch_id',p_batch,'work_date',p_day,'pending',pending,'actionable',actionable,'last_tick_attempted',n,'last_tick_verified',ok,'routes',routes,'full_attendance_completion_verified',false);
 RETURN report;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.run_day_r172(date,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;
