CREATE TABLE ta_uta_prod_private.r139_csv_boundary_state(
 csv_batch_id uuid NOT NULL,work_date date NOT NULL,attendance_status text NOT NULL,
 detail jsonb NOT NULL DEFAULT '{}'::jsonb,last_scan_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 next_scan_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(csv_batch_id,work_date)
);
ALTER TABLE ta_uta_prod_private.r139_csv_boundary_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE ta_uta_prod_private.r139_csv_boundary_state FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION ta_uta_prod_private.csv_boundary_scope_r139(p_batch uuid,p_day date)
RETURNS TABLE(emp_code text,classification text,actionable boolean)
LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC'
AS $fn$
WITH csv AS MATERIALIZED (
 SELECT r.emp_code e,min(r.punch_time) FILTER(WHERE r.mode='IN') ci,max(r.punch_time) FILTER(WHERE r.mode='OUT') co
 FROM ta_uta_prod_private.r90_csv_endpoint_receipts r WHERE r.batch_id=p_batch AND r.punch_date=p_day
 GROUP BY 1 HAVING count(*)=2 AND count(*) FILTER(WHERE r.status='HOLD_PROTECTED' AND r.mode='IN')=1 AND count(*) FILTER(WHERE r.status='HOLD_PROTECTED' AND r.mode='OUT')=1
), raw AS MATERIALIZED (
 SELECT public.normalize_emp_code(r.emp_code) e,count(*) n,count(DISTINCT r.batch_id) batches,min(r.punch_time) ci,max(r.punch_time) co
 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.punch_date=p_day AND r.parse_status='VALID'
 AND public.normalize_emp_code(r.emp_code) IN(SELECT e FROM csv)
 GROUP BY 1
), classified AS MATERIALIZED (
 SELECT x.e,CASE
 WHEN aw.first_in IS NOT NULL AND aw.last_out IS NOT NULL
  AND (aw.source_in_date+aw.first_in=p_day+x.ci OR (extract(second FROM x.ci)=0 AND date_trunc('minute',aw.source_in_date+aw.first_in)=p_day+x.ci))
  AND (aw.source_out_date+aw.last_out=p_day+x.co OR (extract(second FROM x.co)=0 AND date_trunc('minute',aw.source_out_date+aw.last_out)=p_day+x.co))
  THEN 'MATCHED_CSV'
 WHEN aw.first_in IS NOT NULL OR aw.last_out IS NOT NULL OR aw.actual_in_at IS NOT NULL OR aw.actual_out_at IS NOT NULL THEN 'EXISTING_ATTENDANCE_REVIEW'
 WHEN EXISTS(SELECT 1 FROM public.ta_attendance_certifications c WHERE c.emp_code=x.e AND c.work_date BETWEEN p_day-2 AND p_day+1)
 OR EXISTS(SELECT 1 FROM public.attendance_workday w WHERE w.emp_code=x.e AND w.work_date BETWEEN p_day-2 AND p_day+1 AND (w.locked_at IS NOT NULL OR w.confirmed_at IS NOT NULL)) THEN 'PROTECTED'
 WHEN r.n IS DISTINCT FROM 2 OR r.batches IS DISTINCT FROM 1 OR NOT coalesce((r.ci=x.ci OR (extract(second FROM x.ci)=0 AND date_trunc('minute',p_day+r.ci)=p_day+x.ci)) AND (r.co=x.co OR (extract(second FROM x.co)=0 AND date_trunc('minute',p_day+r.co)=p_day+x.co)),false) THEN 'SOURCE_REVIEW'
 WHEN z.effective_shift_code IS NULL OR z.effective_shift_code NOT IN('S043','STD') OR z.is_night_shift IS DISTINCT FROM false OR z.is_workday IS DISTINCT FROM true OR public._ta_expected_workday_v61448(x.e,p_day) IS DISTINCT FROM 1 THEN 'OTHER_SHIFT_CONTEXT_REVIEW'
 WHEN z.shift_start_time IS DISTINCT FROM time'08:30' OR z.shift_end_time NOT IN(time'17:30',time'18:00') OR (p_day+r.ci) NOT BETWEEN (p_day+z.shift_start_time-interval'3 hours') AND (p_day+z.shift_start_time+interval'3 hours')
  OR (p_day+r.co) NOT BETWEEN (p_day+z.shift_end_time-interval'3 hours') AND (p_day+z.shift_end_time+interval'3 hours')
  OR r.co-greatest(r.ci,z.shift_start_time)<interval'5 hours' OR r.ci>=z.shift_start_time+interval'30 minutes'
  OR (r.ci>=z.shift_start_time+interval'1 minute' AND r.co<z.shift_end_time) THEN 'CAPTURE_WINDOW_REVIEW'
 WHEN EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=x.e AND l.inout_date=p_day) THEN 'EXISTING_LOGS_REVIEW'
 ELSE 'NORMAL_PAIR_PENDING' END cls
 FROM csv x LEFT JOIN raw r ON r.e=x.e
 LEFT JOIN public.attendance_workday aw ON aw.emp_code=x.e AND aw.work_date=p_day
 LEFT JOIN LATERAL public._ta_resolve_effective_normal_shift_v61476(x.e,p_day) z ON true
)
SELECT x.e,x.cls,x.cls='NORMAL_PAIR_PENDING' AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r139_csv_boundary_audit a WHERE a.csv_batch_id=p_batch AND a.emp_code=x.e AND a.work_date=p_day AND (a.status='VERIFIED' OR a.attempted_at>statement_timestamp()-interval'45 minutes'))
FROM classified x;
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.csv_boundary_scope_r139(uuid,date) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION ta_uta_prod_private.run_csv_boundary_r139(p_batch uuid,p_day date,p_preview boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s'
AS $fn$
DECLARE t timestamptz:=clock_timestamp();today date:=(t AT TIME ZONE 'Asia/Bangkok')::date; d date:=p_day; k record; v jsonb; gate jsonb; route text; routes jsonb:='{}'; counts jsonb;
 attempted int:=0;recovered int:=0;passed int:=0;held int:=0; scope_n int;matched_n int;actionable_n int;verified_n int;review_n int; stage text;report jsonb;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR p_batch IS NULL OR d IS NULL OR d<date'2026-12-01' OR d>today OR extract(day FROM d)<>1 THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_csv_boundary_pair_r139(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '311450b3afc4b865ee7879a91730373f' THEN RETURN jsonb_build_object('status','STOP_R139_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches b JOIN ta_uta_prod_private.r90_csv_finish_receipts f ON f.batch_id=b.id WHERE b.id=p_batch AND b.status='COMPLETED' AND f.detail->>'r90_version'='R90A')
 OR NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=d AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today)
 OR NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',d-1)::date AND (NOT p.schedule_open OR p.schedule_edit_deadline<today) AND (NOT p.certification_open OR p.attendance_certify_deadline<today))
 THEN RETURN jsonb_build_object('status','HOLD_BATCH_OR_PERIOD');END IF;
 IF EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED')) THEN RETURN jsonb_build_object('status','YIELD_GATE');END IF;
 gate:=ta_uta_prod_private.shared_postcheck_r70();IF gate->>'status' IS DISTINCT FROM 'POSTCHECK_OK' THEN RETURN gate;END IF;
 FOR k IN SELECT * FROM ta_uta_prod_private.csv_boundary_scope_r139(p_batch,d) x WHERE x.actionable ORDER BY x.emp_code LIMIT 10 LOOP
  EXIT WHEN attempted>0 AND clock_timestamp()-t>interval'13 seconds';
  v:=ta_uta_prod_private.apply_csv_boundary_pair_r139(k.emp_code,d,p_batch,p_preview);
  route:=coalesce(v->>'status','UNKNOWN');attempted:=attempted+1;
  routes:=jsonb_set(routes,ARRAY[route],to_jsonb(coalesce((routes->>route)::int,0)+1),true);
  IF route='COMMITTED' THEN recovered:=recovered+1;
  ELSIF route='PREVIEW_ROLLED_BACK' THEN passed:=passed+1;
  ELSIF route IN('BUSY_NO_CHANGES','YIELD_GATE','STOP_R139_BASELINE') THEN EXIT;
  ELSE held:=held+1;
   IF NOT p_preview THEN
    INSERT INTO ta_uta_prod_private.r139_csv_boundary_audit(csv_batch_id,emp_code,work_date,status,detail) VALUES(p_batch,k.emp_code,d,'HOLD',v)
    ON CONFLICT(csv_batch_id,emp_code,work_date) DO UPDATE SET detail=excluded.detail,attempted_at=clock_timestamp() WHERE r139_csv_boundary_audit.status='HOLD';
   END IF;
  END IF;
 END LOOP;
 IF p_preview THEN RETURN jsonb_build_object('status','PREVIEW_COMPLETE','attempted',attempted,'preview_passed',passed,'held',held,'routes',routes);END IF;
 WITH sc AS MATERIALIZED(SELECT * FROM ta_uta_prod_private.csv_boundary_scope_r139(p_batch,d)), g AS (SELECT classification,count(*) n FROM sc GROUP BY 1)
 SELECT (SELECT count(*) FROM sc),(SELECT count(*) FROM sc WHERE classification='MATCHED_CSV'),(SELECT count(*) FROM sc WHERE actionable),(SELECT coalesce(jsonb_object_agg(classification,n),'{}'::jsonb) FROM g)
 INTO scope_n,matched_n,actionable_n,counts;
 SELECT count(*) FILTER(WHERE status='VERIFIED'),count(*) FILTER(WHERE status='HOLD') INTO verified_n,review_n FROM ta_uta_prod_private.r139_csv_boundary_audit WHERE csv_batch_id=p_batch AND work_date=d;
 stage:=CASE WHEN actionable_n>0 THEN 'PROCESSING_BOUNDARY_PAIRS' WHEN scope_n=matched_n THEN 'BOUNDARY_PAIR_SCOPE_MATCHED' ELSE 'BOUNDARY_REVIEW_REQUIRED' END;
 report:=jsonb_build_object('status',stage,'work_date',d,'csv_batch_id',p_batch,'source_import_completed',true,'held_csv_pair_scope',scope_n,'matched_csv_pairs',matched_n,'boundary_pairs_unmatched',scope_n-matched_n,'normal_pairs_actionable',actionable_n,'classifications',counts,'verified_r139',verified_n,'hold_r139',review_n,'last_tick_attempted',attempted,'last_tick_recovered',recovered,'routes',routes,'closed_period_reopen',false,'full_attendance_completion_verified',false);
 INSERT INTO ta_uta_prod_private.r139_csv_boundary_state(csv_batch_id,work_date,attendance_status,detail,next_scan_at) VALUES(p_batch,d,stage,report,clock_timestamp()+CASE WHEN actionable_n>0 THEN interval'0' ELSE interval'30 minutes' END)
 ON CONFLICT(csv_batch_id,work_date) DO UPDATE SET attendance_status=excluded.attendance_status,detail=excluded.detail,last_scan_at=clock_timestamp(),next_scan_at=excluded.next_scan_at;
 -- Preserve immutable source receipt status and add separate output assessment to the existing finish receipt.
 UPDATE ta_uta_prod_private.r90_csv_finish_receipts SET detail=detail||jsonb_build_object('r139_boundary_assessment',coalesce(detail->'r139_boundary_assessment','{}'::jsonb)||jsonb_build_object(d::text,report)) WHERE batch_id=p_batch;
 RETURN report;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.run_csv_boundary_r139(uuid,date,boolean) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION ta_uta_prod_private.tick_post_import_r139()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s'
AS $fn$
DECLARE r jsonb;s jsonb;k record;t timestamptz:=clock_timestamp();today date:=(t AT TIME ZONE 'Asia/Bangkok')::date;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R139_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_post_import_r30o()'::regprocedure)) IS DISTINCT FROM 'e81fa64b8a95ed4de3d6c6c6f77d1071' THEN RETURN jsonb_build_object('status','STOP_R139_POST_IMPORT_BASELINE');END IF;
 r:=ta_uta_prod_private.tick_post_import_r30o();
 IF r->>'status' IS DISTINCT FROM 'NO_PENDING_RECEIPT_AUDIT' OR clock_timestamp()-t>interval'4 seconds' THEN RETURN r;END IF;
 SELECT x.batch_id,x.punch_date INTO k
 FROM (
  SELECT DISTINCT r.batch_id,r.punch_date FROM ta_uta_prod_private.r90_csv_endpoint_receipts r
  JOIN public.ta_time_csv_import_batches b ON b.id=r.batch_id AND b.status='COMPLETED'
  JOIN ta_uta_prod_private.r90_csv_finish_receipts f ON f.batch_id=b.id AND f.detail->>'r90_version'='R90A'
  JOIN public.ta_system_periods p ON p.period_month=r.punch_date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today
  JOIN public.ta_system_periods pp ON pp.period_month=date_trunc('month',r.punch_date-1)::date AND (NOT pp.schedule_open OR pp.schedule_edit_deadline<today) AND (NOT pp.certification_open OR pp.attendance_certify_deadline<today)
  WHERE r.status='HOLD_PROTECTED' AND r.punch_date>=date'2026-12-01' AND r.punch_date<=today AND extract(day FROM r.punch_date)=1
 ) x LEFT JOIN ta_uta_prod_private.r139_csv_boundary_state a ON a.csv_batch_id=x.batch_id AND a.work_date=x.punch_date
 WHERE a.csv_batch_id IS NULL OR a.next_scan_at<=clock_timestamp()
 ORDER BY x.punch_date DESC,x.batch_id LIMIT 1;
 IF NOT FOUND THEN RETURN r;END IF;
 s:=ta_uta_prod_private.run_csv_boundary_r139(k.batch_id,k.punch_date,false);
 RETURN r||jsonb_build_object('r139_csv_intake',s);
END;
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_post_import_r139() FROM PUBLIC,anon,authenticated,service_role;

DO $guard$
DECLARE j record;
BEGIN
 SELECT * INTO STRICT j FROM cron.job WHERE jobname='timeclock_uta_post_import_r30o';
 IF NOT j.active OR j.schedule IS DISTINCT FROM '6,16,26,36,46,56 * * * *' OR j.command IS DISTINCT FROM 'SET statement_timeout=''30s''; SET lock_timeout=''1s''; SELECT ta_uta_prod_private.tick_post_import_r30o();' THEN RAISE EXCEPTION 'R139_POST_IMPORT_CRON_BASELINE';END IF;
 PERFORM cron.alter_job(j.jobid,command:='SET statement_timeout=''30s''; SET lock_timeout=''1s''; SELECT ta_uta_prod_private.tick_post_import_r139();');
END
$guard$;
