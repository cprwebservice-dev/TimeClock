-- Production migration 20261221083332: r164_integrate_offday_source_worker
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
CREATE TABLE ta_uta_prod_private.r164_offday_state (batch_id uuid PRIMARY KEY,work_date date NOT NULL,detail jsonb NOT NULL,last_scan_at timestamptz NOT NULL,next_scan_at timestamptz NOT NULL);
ALTER TABLE ta_uta_prod_private.r164_offday_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE ta_uta_prod_private.r164_offday_state FROM PUBLIC,anon,authenticated;
CREATE FUNCTION ta_uta_prod_private.run_offday_r164(p_day date, p_batch uuid, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE t timestamptz:=clock_timestamp();today date:=(t AT TIME ZONE 'Asia/Bangkok')::date;k record;v jsonb;routes jsonb:='{}';route text;n int:=0;ok int:=0;pending int;actionable int;report jsonb;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR p_day IS NULL OR p_batch IS NULL OR p_day<greatest(date'2026-12-02',today-62) OR p_day>today OR (t AT TIME ZONE 'Asia/Bangkok')<p_day+time'21:00' THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_offday_intake_r164(uuid,text,date,boolean)'::regprocedure)) IS DISTINCT FROM '91458ab1cb5d762b24a01d23fc4ee0da' OR md5(pg_get_functiondef('ta_uta_prod_private.offday_scope_r164(uuid,date)'::regprocedure)) IS DISTINCT FROM '88071c6a544b3e61a5a191abe4d3eeb4' THEN RETURN jsonb_build_object('status','STOP_R164_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r93_verified_exports(p_day,p_day) v WHERE v.batch=p_batch)
 OR NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',p_day)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today) THEN RETURN jsonb_build_object('status','HOLD_EXPORT_OR_PERIOD');END IF;
 IF (t AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED')) OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN jsonb_build_object('status','YIELD_IMPORT_PRIORITY');END IF;
 FOR k IN SELECT * FROM ta_uta_prod_private.offday_scope_r164(p_batch,p_day) s WHERE s.actionable ORDER BY s.target DESC,s.emp_code LIMIT 10 LOOP
 EXIT WHEN n>0 AND clock_timestamp()-t>interval'15 seconds';
 v:=ta_uta_prod_private.apply_offday_intake_r164(p_batch,k.emp_code,p_day,p_preview);route:=v->>'status';n:=n+1;
 routes:=jsonb_set(routes,array[route],to_jsonb(coalesce((routes->>route)::int,0)+1),true);
 IF route IN('COMMITTED','PREVIEW_ROLLED_BACK') THEN ok:=ok+1;ELSIF route IN('BUSY_NO_CHANGES','YIELD_GATE','STOP_R138_BASELINE') THEN EXIT;
 ELSIF NOT p_preview AND route LIKE 'HOLD%' THEN
 INSERT INTO ta_uta_prod_private.r138_intake_pair_audit(batch_id,emp_code,work_date,raw_in_id,raw_out_id,status,detail) VALUES(p_batch,k.emp_code,p_day,k.raw_in_id,k.raw_out_id,'HOLD',v||jsonb_build_object('r164_offday_pair',true))
 ON CONFLICT(batch_id,emp_code,work_date) DO UPDATE SET detail=excluded.detail,attempted_at=clock_timestamp() WHERE r138_intake_pair_audit.status='HOLD';
 END IF;
 END LOOP;
 SELECT count(*),count(*) FILTER(WHERE s.actionable) INTO pending,actionable FROM ta_uta_prod_private.offday_scope_r164(p_batch,p_day) s;
 report:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ONLY' WHEN actionable>0 THEN 'PROCESSING_OFFDAY_PAIRS' WHEN pending>0 THEN 'OFFDAY_REVIEW_REQUIRED' ELSE 'OFFDAY_SCOPE_CHECKED' END,'batch_id',p_batch,'work_date',p_day,'pending',pending,'actionable',actionable,'last_tick_attempted',n,'last_tick_verified',ok,'routes',routes,'full_attendance_completion_verified',false);
 IF NOT p_preview THEN
 INSERT INTO ta_uta_prod_private.r164_offday_state(batch_id,work_date,detail,last_scan_at,next_scan_at) VALUES(p_batch,p_day,report,clock_timestamp(),clock_timestamp()+CASE WHEN actionable>0 THEN interval'0 seconds' ELSE interval'30 minutes' END)
 ON CONFLICT(batch_id) DO UPDATE SET detail=excluded.detail,last_scan_at=excluded.last_scan_at,next_scan_at=excluded.next_scan_at;
 END IF;
 RETURN report;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$function$;
CREATE FUNCTION ta_uta_prod_private.tick_texttime_r164()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
 SET statement_timeout TO '240s'
AS $function$
DECLARE r jsonb;s jsonb;k record;t timestamptz:=clock_timestamp();today date:=(t AT TIME ZONE 'Asia/Bangkok')::date;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R148_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_r147()'::regprocedure)) IS DISTINCT FROM '92a6793a4f9bfb5370ae54906db63c47' THEN RETURN jsonb_build_object('status','STOP_R148_BASELINE');END IF;
 IF extract(minute FROM t AT TIME ZONE 'Asia/Bangkok')::int%20<>7 THEN RETURN ta_uta_prod_private.tick_texttime_r148();END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_r148()'::regprocedure)) IS DISTINCT FROM 'cef2355512880f6e133cc1ca267b34c1' THEN RETURN jsonb_build_object('status','STOP_R164_BASELINE');END IF;
 r:=ta_uta_prod_private.tick_texttime_r138();
 IF r->>'status' IS DISTINCT FROM 'IDLE' OR clock_timestamp()-t>interval'7 seconds' OR (t AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time'20:45' AND time'21:40' OR coalesce((r->'r138_intake'->>'normal_pairs_actionable')::int,0)>0 THEN RETURN r;END IF;
 SELECT v.batch,v.export_day INTO k FROM ta_uta_prod_private.r93_verified_exports(greatest(date'2026-12-02',today-62),today) v JOIN public.ta_system_periods p ON p.period_month=date_trunc('month',v.export_day)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today
 LEFT JOIN ta_uta_prod_private.r164_offday_state s ON s.batch_id=v.batch WHERE s.batch_id IS NULL OR s.next_scan_at<=clock_timestamp()
 ORDER BY CASE WHEN v.export_day>=today-2 AND (s.last_scan_at IS NULL OR s.last_scan_at<clock_timestamp()-interval'90 minutes') AND (s.batch_id IS NULL OR coalesce((s.detail->>'actionable')::int,0)>0) THEN 0 ELSE 1 END,CASE WHEN s.last_scan_at IS NULL AND EXISTS(SELECT 1 FROM public.holidays h WHERE h.holiday_date=v.export_day) THEN 0 ELSE 1 END,coalesce(s.last_scan_at,'-infinity'::timestamptz),v.export_day DESC LIMIT 1;
 IF NOT FOUND THEN RETURN r;END IF;
 s:=ta_uta_prod_private.run_offday_r164(k.export_day,k.batch,false);
 RETURN r||jsonb_build_object('r164_offday_intake',s);
END $function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.run_offday_r164(date,uuid,boolean),ta_uta_prod_private.tick_texttime_r164() FROM PUBLIC,anon,authenticated;
