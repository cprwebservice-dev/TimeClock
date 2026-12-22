-- Production migration 20261221165413: r169_align_finished_day_guard_to_twenty_item_batch
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
DO $g$ BEGIN IF md5(pg_get_functiondef('ta_uta_prod_private.recover_finished_current_day_r136(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'b5db947f0b3064eafa6bfb031ccef4f6' OR md5(pg_get_functiondef('ta_uta_prod_private.run_finished_current_day_r166(uuid,boolean)'::regprocedure)) IS DISTINCT FROM '7985f297a6bea440cc8fbecca1c7c94d' OR md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_r168()'::regprocedure)) IS DISTINCT FROM '33ecd5325d33075de3c5dd5dad0a91b5' THEN RAISE EXCEPTION 'R169 baseline changed';END IF;END $g$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.recover_finished_current_day_r169(p_emp text, p_day date, p_batch uuid, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE e text:=public.normalize_emp_code(p_emp); d date:=p_day; t timestamp:=clock_timestamp() AT TIME ZONE 'Asia/Bangkok';
 q public.ta_pattern_gf_punch_days_v616gf%rowtype; z record; src jsonb; fi time; lo time; ps timestamp; pe timestamp;
 pre text; logs_hash text; rules_hash text; credits_hash text; v jsonb; report jsonb; c public.ta_attendance_calculations%rowtype; aw public.attendance_workday%rowtype;
 paid numeric; ot numeric; reg numeric; late numeric; expected_status text; err text;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR nullif(e,'') IS NULL OR p_batch IS NULL OR d IS DISTINCT FROM t::date
 THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF md5(pg_get_functiondef('public._ta_pattern_gf_punch_step_v616gf()'::regprocedure)) IS DISTINCT FROM '793d5d33af12bfa769ce2c942f855719'
 OR md5(pg_get_functiondef('public._ta_texttime_auto_tick_v616gm06b()'::regprocedure)) IS DISTINCT FROM '7c6634f22349774c4f75640369ec0419'
 OR md5(pg_get_functiondef('public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])'::regprocedure)) IS DISTINCT FROM '632a1a818928284ef31c0ee36d8bb4a7'
 OR md5(pg_get_functiondef('public._ta_pattern_ge_neighbor_hash_v616ge(text,date)'::regprocedure)) IS DISTINCT FROM '6feed5eb5bde25e6f67b065ed8cd37c4'
 OR md5(pg_get_functiondef('public._ta_resolve_effective_normal_shift_v61476(text,date)'::regprocedure)) IS DISTINCT FROM '11736f48874be26f99317aea947ed7ba'
 OR md5(pg_get_functiondef('public._ta_missing_punch_hold_r28b(text,date)'::regprocedure)) IS DISTINCT FROM '101beae960cca0340bbe00c03a2b4e18'
 OR md5(pg_get_functiondef('ta_uta_prod_private.export_evidence_r1(date)'::regprocedure)) IS DISTINCT FROM '1f698b01751ce6231093b8fa147970b9'
 THEN RETURN jsonb_build_object('status','STOP_R136_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM public.ta_texttime_auto_control_v616gm06b WHERE id=1 AND is_enabled AND arm_mode='LIVE')
 OR NOT EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE batch_id=p_batch AND status='WAITING_ATTENDANCE')
 OR NOT EXISTS(SELECT 1 FROM public.ta_texttime_settings_v616gm02 WHERE singleton AND auto_apply_enabled)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND daily_limit-day_handled>=100)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND max_total_steps=5000 AND max_total_steps-handled_steps>=20 AND expires_at>clock_timestamp())
 OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING')
 OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 THEN RETURN jsonb_build_object('status','YIELD_GATE');END IF;
 -- Lock the same source, attendance and scheduling tables used by guarded recovery before rechecking evidence.
 LOCK TABLE public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.r136_finished_day_audit IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 LOCK TABLE public.time_logs,public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,public.ta_time_csv_import_batches,ta_uta_prod_private.r90_csv_endpoint_receipts,public.ta_time_correction_requests IN SHARE MODE NOWAIT;
 SELECT * INTO q FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=e AND g.work_date=d AND g.status='PENDING' FOR UPDATE NOWAIT;
 IF NOT FOUND OR q.processed_source_at>=q.last_source_at THEN RETURN jsonb_build_object('status','HOLD_QUEUE');END IF;
 src:=ta_uta_prod_private.export_evidence_r1(d);
 IF src->>'exact_copy_match' IS DISTINCT FROM 'true' OR src->>'batch_id' IS DISTINCT FROM p_batch::text
 OR src->>'metadata_match' IS DISTINCT FROM 'true' OR (src->>'raw_mismatches')::int IS DISTINCT FROM 0
 OR (src->>'normalized_mismatches')::int IS DISTINCT FROM 0
 THEN RETURN jsonb_build_object('status','HOLD_EXPORT');END IF;
 SELECT * INTO z FROM public._ta_resolve_effective_normal_shift_v61476(e,d);
 IF NOT FOUND OR z.is_workday IS DISTINCT FROM true OR z.is_night_shift IS DISTINCT FROM false
 OR z.effective_shift_code NOT IN('S043','STD') OR z.shift_start_time IS DISTINCT FROM time '08:30'
 OR z.shift_end_time IS DISTINCT FROM (case when z.effective_shift_code='S043' then time '17:30' else time '18:00' end)
 OR public._ta_expected_workday_v61448(e,d) IS DISTINCT FROM 1
 OR public._ta_missing_punch_hold_r28b(e,d) IS DISTINCT FROM true OR public._ta_is_employee_suspended_v616az(e,d) IS DISTINCT FROM false
 THEN RETURN jsonb_build_object('status','HOLD_SHIFT');END IF;
 ps:=d+z.shift_start_time; pe:=d+z.shift_end_time;
 IF t<pe+interval '3 hours' THEN RETURN jsonb_build_object('status','HOLD_WINDOW_OPEN');END IF;
 IF (SELECT count(*) FROM public.employees x WHERE public.normalize_emp_code(x."EmployeeId")=e AND x.start_date<=d AND coalesce(x.resign_date,'infinity')>=d)<>1
 OR (SELECT count(*) FROM public.ta_resolve_employee_work_pattern_v651(e,d) p WHERE p.break_minutes=60)<>1
 OR EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(e,d) w WHERE w.previous_cross_midnight)
 OR EXISTS(SELECT 1 FROM public.ta_attendance_certifications WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_time_correction_requests WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_portal_partial_leave_overlays_v61511 WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 AND is_active)
 OR EXISTS(SELECT 1 FROM public.ta_leave_requests l JOIN public.ta_leave_request_days ld ON ld.request_id=l.id WHERE l.emp_code=e AND ld.leave_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments WHERE emp_code=e AND work_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_daily_work_plans WHERE emp_code=e AND work_date=d AND status<>'CANCELLED')
 OR EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date=d)
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts WHERE emp_code=e AND punch_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 AND dispatched_at IS NULL)
 OR EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 AND (locked_at IS NOT NULL OR confirmed_at IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_attendance_segment_results WHERE emp_code=e AND work_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE emp_code=e AND earned_from_date=d)
 THEN RETURN jsonb_build_object('status','HOLD_PROTECTED_CONTEXT');END IF;
 IF (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d)<>2
 OR (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d AND l.source_file IN('TEXTTIME_V3_AUTO_NORMAL','TEXTTIME_V3_PATTERN_S043') AND l.raw_data->>'batch_id'=p_batch::text AND l.raw_data->>'work_date'=d::text AND l.normalized_mode IN('IN','OUT'))<>2
 OR (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.punch_date=d AND r.parse_status='VALID')<>2
 OR (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.batch_id=p_batch AND public.normalize_emp_code(r.emp_code)=e AND r.punch_date=d AND r.parse_status='VALID' AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=r.punch_date+r.punch_time AND EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d AND l.inout_time=r.punch_time))<>2
 OR EXISTS(SELECT 1 FROM ta_uta_private.raw_rows_v1 r WHERE r.normalized_punch->>'emp'=e AND r.rejection_reason IS NULL AND r.source_kind<>'TEXTTIME' AND (r.normalized_punch->>'stamp')::timestamp::date BETWEEN d-1 AND d+1)
 THEN RETURN jsonb_build_object('status','HOLD_RAW_PAIR');END IF;
 SELECT min(l.inout_time) FILTER(WHERE l.normalized_mode='IN'),max(l.inout_time) FILTER(WHERE l.normalized_mode='OUT') INTO fi,lo FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d;
 IF fi IS NULL OR lo IS NULL OR d+fi NOT BETWEEN ps-interval '3 hours' AND ps+interval '3 hours'
 OR d+lo NOT BETWEEN pe AND pe+interval '3 hours' OR d+fi>=ps+interval '30 minutes'
 OR d+lo-greatest(d+fi,ps)<interval '5 hours' OR fi>=lo
 THEN RETURN jsonb_build_object('status','HOLD_PAIR_WINDOW');END IF;
 IF EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date IN(d-1,d+1) AND (a.source_in_date+a.first_in IN(d+fi,d+lo) OR a.source_out_date+a.last_out IN(d+fi,d+lo))) THEN RETURN jsonb_build_object('status','HOLD_PUNCH_OWNERSHIP');END IF;
 pre:=public._ta_pattern_ge_neighbor_hash_v616ge(e,d);
 SELECT md5(coalesce(jsonb_agg(to_jsonb(l) ORDER BY l.id)::text,'[]')) INTO logs_hash FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date BETWEEN d-1 AND d+1;
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO credits_hash FROM public.ta_comp_off_credits x;
 SELECT md5(coalesce(jsonb_agg(to_jsonb(a) ORDER BY a.work_date)::text,'[]')) INTO rules_hash FROM public.shift_calendar a WHERE a.emp_code=e AND a.work_date BETWEEN d-1 AND d+1;
 paid:=round(extract(epoch FROM(d+lo-greatest(d+fi,ps)))/60-60,2);
 ot:=round(greatest(0,extract(epoch FROM(d+lo-pe))/60),2); reg:=round(paid-ot,2);
 late:=round(greatest(0,extract(epoch FROM(d+fi-ps))/60),2);
 expected_status:=case when late>=1 then 'LATE' when ot>0 then 'OVERTIME' else 'NORMAL' end;
 BEGIN
  v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,array[e]);
  SELECT * INTO STRICT aw FROM public.attendance_workday WHERE emp_code=e AND work_date=d;
  SELECT * INTO STRICT c FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d;
  IF v->>'recalculated' IS DISTINCT FROM 'true' OR v->>'attendance_workday_rebuilt' IS DISTINCT FROM 'true'
  OR aw.first_in IS DISTINCT FROM fi OR aw.last_out IS DISTINCT FROM lo OR aw.source_in_date IS DISTINCT FROM d OR aw.source_out_date IS DISTINCT FROM d
  OR aw.is_night_shift IS DISTINCT FROM false OR aw.locked_at IS NOT NULL OR aw.confirmed_at IS NOT NULL
  OR c.expected_day IS DISTINCT FROM 1 OR c.day_type IS DISTINCT FROM 'WORKDAY' OR c.calculation_status IS DISTINCT FROM expected_status
  OR c.planned_start_at IS DISTINCT FROM ps OR c.planned_end_at IS DISTINCT FROM pe
  OR c.paid_work_minutes IS DISTINCT FROM paid OR abs(c.regular_minutes-reg)>0.01 OR abs(c.overtime_minutes-ot)>0.01
  OR c.late_minutes IS DISTINCT FROM late OR c.early_leave_minutes IS DISTINCT FROM 0 OR c.absence_minutes IS DISTINCT FROM 0 OR c.break_deducted_minutes IS DISTINCT FROM 60
  OR c.comp_off_earned IS DISTINCT FROM false OR c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL OR c.leave_request_id IS NOT NULL
  OR public._ta_pattern_ge_neighbor_hash_v616ge(e,d) IS DISTINCT FROM pre
  OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(l) ORDER BY l.id)::text,'[]')) FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date BETWEEN d-1 AND d+1) IS DISTINCT FROM logs_hash
  OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x) IS DISTINCT FROM credits_hash
  OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(a) ORDER BY a.work_date)::text,'[]')) FROM public.shift_calendar a WHERE a.emp_code=e AND a.work_date BETWEEN d-1 AND d+1) IS DISTINCT FROM rules_hash
  THEN RAISE EXCEPTION 'R136_CANONICAL_PARITY';END IF;
  UPDATE public.ta_pattern_gf_punch_days_v616gf SET status='PROCESSED',processed_source_at=q.last_source_at,updated_at=clock_timestamp()
  WHERE emp_code=e AND work_date=d AND status='PENDING' AND last_source_at=q.last_source_at;
  IF NOT FOUND THEN RAISE EXCEPTION 'R136_QUEUE_CHANGED';END IF;
  report:=jsonb_build_object('status',case when p_preview then 'PREVIEW_ROLLED_BACK' else 'COMMITTED' end,'work_date',d,'batch_id',p_batch,'in',fi,'out',lo,'paid',paid,'ot',ot,'calculation_status',c.calculation_status,'source_at',q.last_source_at,'neighbor_unchanged',true,'logs_unchanged',true,'calendar_unchanged',true,'credits_unchanged',true,'export_exact_copy',true,'finalization_authorized',false,'source_coverage_verified',false);
  INSERT INTO ta_uta_prod_private.r136_finished_day_audit(emp_code,work_date,batch_id,source_at,detail) VALUES(e,d,p_batch,q.last_source_at,report);
  IF p_preview THEN RAISE EXCEPTION USING ERRCODE='ZX136',MESSAGE='PREVIEW';END IF;
  RETURN report;
 EXCEPTION WHEN SQLSTATE 'ZX136' THEN RETURN report;
 WHEN OTHERS THEN GET STACKED DIAGNOSTICS err=MESSAGE_TEXT;RETURN jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,150),'sqlstate',SQLSTATE);
 END;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$function$
;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.run_finished_current_day_r169(p_batch uuid, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE k record; r jsonb; v jsonb; g jsonb; t timestamptz:=clock_timestamp(); d date:=(t AT TIME ZONE 'Asia/Bangkok')::date;
 attempted int:=0; recovered int:=0; passed int:=0; held int:=0; route text; routes jsonb:='{}'; err text;
BEGIN
 IF current_user<>'postgres' OR p_batch IS NULL OR p_preview IS NULL THEN RAISE EXCEPTION 'R136_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.recover_finished_current_day_r136(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'b5db947f0b3064eafa6bfb031ccef4f6' THEN RETURN jsonb_build_object('status','STOP_R136_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE batch_id=p_batch AND status='WAITING_ATTENDANCE')
 OR EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf p WHERE p.status='PENDING' AND p.work_date<d AND public._ta_missing_punch_hold_r28b(p.emp_code,p.work_date))
 THEN RETURN jsonb_build_object('status','YIELD_EXISTING_WORKER');END IF;
 g:=ta_uta_prod_private.shared_postcheck_r70(); IF g->>'status' IS DISTINCT FROM 'POSTCHECK_OK' THEN RETURN g;END IF;
 FOR k IN SELECT p.emp_code,p.work_date,p.last_source_at FROM public.ta_pattern_gf_punch_days_v616gf p
 CROSS JOIN LATERAL public._ta_resolve_effective_normal_shift_v61476(p.emp_code,p.work_date) z
 WHERE p.status='PENDING' AND p.work_date=d AND z.is_workday AND NOT z.is_night_shift AND z.effective_shift_code IN('S043','STD')
 AND (t AT TIME ZONE 'Asia/Bangkok')>=d+z.shift_end_time+interval '3 hours'
 AND public._ta_missing_punch_hold_r28b(p.emp_code,d)
 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=p.emp_code AND l.inout_date=d AND l.raw_data->>'batch_id'=p_batch::text AND l.raw_data->>'work_date'=d::text AND l.source_file IN('TEXTTIME_V3_AUTO_NORMAL','TEXTTIME_V3_PATTERN_S043'))=2
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=p.emp_code AND a.work_date=d)
 AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r136_finished_day_retry a WHERE a.emp_code=p.emp_code AND a.work_date=d AND a.source_at=p.last_source_at AND a.last_attempt>t-interval '30 minutes')
 ORDER BY p.last_source_at,p.emp_code LIMIT 20 LOOP
  EXIT WHEN clock_timestamp()-t>interval '20 seconds';
  BEGIN
   r:=ta_uta_prod_private.recover_finished_current_day_r169(k.emp_code,d,p_batch,true); v:=r;
   IF r->>'status'='PREVIEW_ROLLED_BACK' THEN
    IF r->>'neighbor_unchanged' IS DISTINCT FROM 'true' OR r->>'export_exact_copy' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'R136_PREVIEW_PARITY';END IF;
    IF NOT p_preview THEN
     v:=ta_uta_prod_private.recover_finished_current_day_r169(k.emp_code,d,p_batch,false);
     IF v->>'status'='COMMITTED' AND (v-'status') IS DISTINCT FROM (r-'status') THEN RAISE EXCEPTION 'R136_COMMIT_PARITY';END IF;
    END IF;
   END IF;
  EXCEPTION WHEN OTHERS THEN GET STACKED DIAGNOSTICS err=MESSAGE_TEXT;v:=jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,150));END;
  route:=coalesce(v->>'status','UNKNOWN');attempted:=attempted+1;
  routes:=jsonb_set(routes,ARRAY[route],to_jsonb(coalesce((routes->>route)::int,0)+1),true);
  IF route='COMMITTED' THEN recovered:=recovered+1;
  ELSIF route='PREVIEW_ROLLED_BACK' THEN passed:=passed+1;
  ELSIF route IN('BUSY_NO_CHANGES','YIELD_GATE','STOP_R136_BASELINE') THEN RETURN v||jsonb_build_object('attempted',attempted,'recovered',recovered,'routes',routes);
  ELSE
   held:=held+1;
   IF NOT p_preview THEN
    INSERT INTO ta_uta_prod_private.r136_finished_day_retry(emp_code,work_date,source_at,detail) VALUES(k.emp_code,d,k.last_source_at,v)
    ON CONFLICT(emp_code,work_date,source_at) DO UPDATE SET detail=excluded.detail,last_attempt=clock_timestamp();
   END IF;
  END IF;
 END LOOP;
 RETURN jsonb_build_object('status',case when recovered>0 then 'BATCH_COMMITTED' when p_preview then 'PREVIEW_COMPLETE' else 'SCAN_COMPLETE' end,'attempted',attempted,'recovered',recovered,'preview_passed',passed,'held',held,'routes',routes);
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$function$
;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_texttime_r169()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
 SET statement_timeout TO '240s'
AS $function$
DECLARE k record;src record;i public.ta_pattern_gi_control_v616gi%rowtype;r jsonb;s jsonb;t timestamptz:=clock_timestamp();
BEGIN
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_pattern_s043_scoped_r166(uuid,integer,boolean)'::regprocedure)) IS DISTINCT FROM '52c34330d8b3d985c99d0015598b08da' OR md5(pg_get_functiondef('ta_uta_prod_private.apply_safe_normal_scoped_r166(uuid,integer,boolean)'::regprocedure)) IS DISTINCT FROM 'f3937b8711d388171d7fdb183a149837' OR md5(pg_get_functiondef('ta_uta_prod_private.auto_tick_scoped_r166()'::regprocedure)) IS DISTINCT FROM '807f581fe5e91ceca80f8fa3335dee9d' OR md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_r166()'::regprocedure)) IS DISTINCT FROM '5f822a988b442449b97741989ab56053' THEN RETURN jsonb_build_object('status','STOP_R168_BASELINE');END IF;
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R166_OWNER';END IF;
 IF md5(pg_get_functiondef('public._ta_texttime_auto_tick_v616gm06b()'::regprocedure)) IS DISTINCT FROM '7c6634f22349774c4f75640369ec0419' OR md5(pg_get_functiondef('public.ta_texttime_apply_safe_normal_batch_v616gm06b(uuid,integer,boolean)'::regprocedure)) IS DISTINCT FROM '504d9c4fd442cf4b267fac4ad132b180' OR md5(pg_get_functiondef('public.ta_texttime_apply_pattern_s043_batch_v616gm06b(uuid,integer,boolean)'::regprocedure)) IS DISTINCT FROM 'b4bcc3d9b3931043791140aaea313b90' OR md5(pg_get_functiondef('public.ta_texttime_safe_normal_candidates_batch_v616gm06b(uuid,integer)'::regprocedure)) IS DISTINCT FROM '920ec39dc7cf533083557260a13f485a' OR md5(pg_get_functiondef('public.ta_texttime_safe_pattern_s043_candidates_batch_v616gm06b(uuid,integer)'::regprocedure)) IS DISTINCT FROM 'c0b675973daac81782e62fad166d3654' OR md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_r165()'::regprocedure)) IS DISTINCT FROM 'a13f02427d5ee7055538a744f61c3317' THEN RETURN jsonb_build_object('status','STOP_R166_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 SELECT * INTO k FROM ta_uta_prod_private.live_batch_r165();
 IF NOT FOUND THEN RETURN ta_uta_prod_private.tick_texttime_r165();END IF;
 SELECT * INTO src FROM ta_uta_prod_private.gate_source_r166(k.batch_id);
 IF NOT FOUND THEN RETURN ta_uta_prod_private.tick_texttime_r165();END IF;
 SELECT * INTO STRICT i FROM public.ta_pattern_gi_control_v616gi WHERE id=1 FOR UPDATE NOWAIT;
 IF i.is_enabled IS DISTINCT FROM true OR i.daily_limit IS DISTINCT FROM 5000 OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN ta_uta_prod_private.tick_texttime_r165();END IF;
 UPDATE public.ta_pattern_gi_control_v616gi SET daily_limit=10000 WHERE id=1;
 r:=ta_uta_prod_private.auto_tick_scoped_r168();
 IF r->>'status' IN('WAITING_ATTENDANCE','WAITING_ATTENDANCE_BEFORE_APPLY','APPLIED_CHUNK_WAITING_ATTENDANCE') AND r->>'batch_id' IS NOT NULL AND clock_timestamp()-t<interval'15 seconds' THEN
  s:=ta_uta_prod_private.run_finished_current_day_r169((r->>'batch_id')::uuid,false);
  r:=r||jsonb_build_object('r166_finished_day',s);
 ELSIF r->>'status'='COMPLETED_BATCH' AND r->>'batch_id' IS NOT NULL AND clock_timestamp()-t<interval'25 seconds' THEN
  s:=ta_uta_prod_private.run_intake_pair_r138((r->>'batch_id')::uuid,false);
  r:=r||jsonb_build_object('r138_intake',s);
 END IF;
 UPDATE public.ta_pattern_gi_control_v616gi SET daily_limit=5000 WHERE id=1 AND daily_limit=10000;
 IF NOT FOUND THEN RAISE EXCEPTION 'R166_LIMIT_RESTORE_FAILED';END IF;
 RETURN r||jsonb_build_object('r166_scoped_gate',true,'r168_review_isolation',true,'r169_bounded_gf_headroom',20,'r165_reserved_limit',10000);
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');
END $function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.recover_finished_current_day_r169(text,date,uuid,boolean),ta_uta_prod_private.run_finished_current_day_r169(uuid,boolean),ta_uta_prod_private.tick_texttime_r169() FROM PUBLIC,anon,authenticated,service_role;
