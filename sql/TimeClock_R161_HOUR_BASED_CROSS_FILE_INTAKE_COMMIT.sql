-- Production migration 20261221073409: r161_hour_based_cross_file_intake
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
CREATE OR REPLACE FUNCTION ta_uta_prod_private.apply_hour_off_neighbor_r161(p_emp text, p_day date, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE e text:=public.normalize_emp_code(p_emp);d date:=p_day;today date:=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date;ps timestamp;pe timestamp;ci timestamp;co timestamp;raw_n int;in_id bigint;out_id bigint;in_batch uuid;out_batch uuid;ev1 jsonb;ev2 jsonb;prev jsonb;nxt jsonb;prev_after jsonb;nxt_after jsonb;h text;ch text;v jsonb;r jsonb;n int;paid numeric;reg numeric;ot numeric;nd date;err text;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL THEN RAISE EXCEPTION 'R91E_OWNER';END IF;
 IF e IS NULL OR d IS NULL OR d<date '2026-12-02' OR d>today-2 OR d<today-62 THEN RETURN jsonb_build_object('status','HOLD_DATE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF ta_uta_prod_private.assert_baseline_r1()<>14 OR EXISTS(SELECT 1 FROM (VALUES
 ('public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])','632a1a818928284ef31c0ee36d8bb4a7'),
 ('public._ta_pattern_ge_neighbor_hash_v616ge(text,date)','6feed5eb5bde25e6f67b065ed8cd37c4'),
 ('public._ta_work_mode_punch_meta_v61449(text,date)','ddb6f740d5523da0be2688151b6c4457'),
 ('public._ta_compute_worktime_metrics_v61449(text,text,numeric,numeric,timestamp,timestamp,timestamp,timestamp,timestamp,timestamp,timestamp,timestamp,numeric,numeric,numeric,numeric,numeric,numeric)','147108ead61422802d687762bb06d0b8'),
 ('public._ta_apply_work_mode_metrics_v61449()','8ac8909f2b96372bfbde67476c6af308'),
 ('ta_uta_prod_private.export_evidence_r1(date)','1f698b01751ce6231093b8fa147970b9')
 ) x(sig,hash) WHERE md5(pg_get_functiondef(to_regprocedure(x.sig))) IS DISTINCT FROM x.hash) THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
 IF (clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time '20:45' AND time '21:40'
 OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND enabled)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND daily_limit-day_handled>=100)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND max_total_steps-handled_steps>=100)
 OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status<>'COMPLETED')
 OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING')
 OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 OR EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE status IN('AVAILABLE','PARTIAL') AND expires_on<today)
 THEN RETURN jsonb_build_object('status','YIELD_WORKER');END IF;
 LOCK TABLE public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.r75b_night_audit IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 LOCK TABLE public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,ta_uta_prod_private.r90_csv_endpoint_receipts,public.ta_time_correction_requests IN SHARE MODE NOWAIT;
 IF NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',d)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today)
 OR EXISTS(SELECT 1 FROM public.ta_time_correction_requests x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2)
 OR (SELECT count(*) FROM public.employees x WHERE public.normalize_emp_code(x."EmployeeId")=e AND x.start_date<=d-2 AND coalesce(x.resign_date,'infinity')>=d+2)<>1
 OR EXISTS(SELECT 1 FROM generate_series(-1,2) z(i) WHERE public._ta_missing_punch_hold_r28b(e,d+z.i) IS DISTINCT FROM true OR public._ta_is_employee_suspended_v616az(e,d+z.i) IS DISTINCT FROM false)
 OR EXISTS(SELECT 1 FROM generate_series(-1,1) z(i) WHERE NOT EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments s JOIN public.shift_calendar sc ON sc.emp_code=s.emp_code AND sc.work_date=s.work_date AND sc.shift_code=s.generated_shift_code CROSS JOIN LATERAL public._ta_resolve_work_context_v630(e,d+z.i) x CROSS JOIN LATERAL public._ta_resolve_effective_normal_shift_v61476(e,d+z.i) f WHERE s.emp_code=e AND s.work_date=d+z.i AND s.work_mode_code='HOUR_BASED' AND s.generated_shift_code='H61500' AND s.custom_start_time=time '15:00' AND s.custom_end_time=time '00:00' AND s.planned_minutes=540 AND x.expected_day=1 AND x.day_type='WORKDAY' AND x.pattern_code='TECH_6D' AND x.template_code='ST6' AND x.effective_start_time=time '15:00' AND x.effective_end_time=time '00:00' AND x.standard_work_minutes=480 AND x.break_minutes=60 AND x.custom_segments IS NULL AND x.day_override_type IS NULL AND x.customer_window_start IS NULL AND x.customer_window_end IS NULL AND f.effective_shift_code=s.generated_shift_code AND f.is_night_shift)
 AND NOT (z.i<>0 AND EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments s
 JOIN public.attendance_workday a USING(emp_code,work_date)
 JOIN public.ta_attendance_calculations c USING(emp_code,work_date)
 CROSS JOIN LATERAL public._ta_resolve_work_context_v630(e,d+z.i) x
 WHERE s.emp_code=e AND s.work_date=d+z.i AND s.work_mode_code='DYNAMIC_OFF'
 AND x.day_type='WEEKLY_OFF' AND x.expected_day=0 AND x.pattern_code='TECH_6D'
 AND a.first_in IS NULL AND a.last_out IS NULL AND a.actual_in_at IS NULL AND a.actual_out_at IS NULL
 AND c.expected_day=0 AND c.day_type='WEEKLY_OFF' AND c.paid_work_minutes=0 AND c.offday_work_minutes=0 AND c.comp_off_earned=false AND c.absence_minutes=0
 AND (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.punch_date=d+z.i AND r.parse_status='VALID')=1
 AND (z.i=1 OR EXISTS(SELECT 1 FROM public.attendance_workday prior JOIN public.time_logs l ON l.emp_code=prior.emp_code AND l.inout_date=prior.source_out_date AND l.inout_time=prior.last_out AND l.normalized_mode='OUT'
 JOIN public.ta_texttime_raw_punches_v616gm02 r ON public.normalize_emp_code(r.emp_code)=prior.emp_code AND r.punch_date=l.inout_date AND r.punch_time=l.inout_time AND r.parse_status='VALID'
 WHERE prior.emp_code=e AND prior.work_date=d-2 AND prior.first_in IS NOT NULL AND prior.source_out_date=d-1 AND prior.is_night_shift)))))
 OR EXISTS(SELECT 1 FROM public.ta_attendance_certifications x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2)
 OR EXISTS(SELECT 1 FROM public.attendance_workday x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2 AND (x.locked_at IS NOT NULL OR x.confirmed_at IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_attendance_calculations x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2 AND (x.certificate_id IS NOT NULL OR x.time_correction_request_id IS NOT NULL OR x.leave_request_id IS NOT NULL OR coalesce(x.leave_units,0)>0))
 OR EXISTS(SELECT 1 FROM public.ta_leave_requests x JOIN public.ta_leave_request_days ld ON ld.request_id=x.id WHERE x.emp_code=e AND ld.leave_date BETWEEN d-1 AND d+2)
 OR EXISTS(SELECT 1 FROM public.ta_portal_partial_leave_overlays_v61511 x WHERE x.emp_code=e AND x.work_date BETWEEN d-1 AND d+2 AND x.is_active)
 OR EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j x WHERE x.emp_code=e AND x.work_date BETWEEN d-1 AND d+2 AND x.dispatched_at IS NULL)
 OR EXISTS(SELECT 1 FROM public.ta_comp_off_credits x WHERE x.emp_code=e AND x.earned_from_date BETWEEN d-1 AND d+2)
 OR EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf x WHERE x.emp_code=e AND x.work_date BETWEEN d-1 AND d+2 AND (x.status<>'PROCESSED' OR x.processed_source_at IS NULL OR x.processed_source_at<x.last_source_at))
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r75b_night_audit x WHERE x.emp_code=e AND x.work_date=d AND x.status<>'HOLD')
 THEN RETURN jsonb_build_object('status','HOLD_STRICT_CONTEXT');END IF;
 ps:=d+time '15:00';pe:=d+1+time '00:00';
 IF (SELECT count(*) FROM public.attendance_workday a JOIN public.ta_attendance_calculations c USING(emp_code,work_date) WHERE a.emp_code=e AND a.work_date=d AND a.shift_code='H61500' AND a.is_night_shift AND a.first_in IS NULL AND a.last_out IS NULL AND a.actual_in_at IS NULL AND a.actual_out_at IS NULL AND a.source_in_date IS NULL AND a.source_out_date IS NULL AND c.expected_day=1 AND c.day_type='WORKDAY' AND c.calculation_status='COVERAGE_UNKNOWN' AND c.paid_work_minutes=0 AND c.actual_elapsed_minutes=0 AND c.absence_minutes=0 AND c.absence_reason IS NULL AND c.segment_count=1 AND c.planned_start_at=ps AND c.planned_end_at=pe)<>1
 OR (SELECT count(*) FROM public.ta_attendance_segment_results s WHERE s.emp_code=e AND s.work_date=d AND s.segment_type='WORK' AND s.actual_start_at IS NULL AND s.actual_end_at IS NULL AND s.actual_overlap_minutes=0)<>1
 OR (SELECT count(*) FROM public.ta_attendance_segment_results s WHERE s.emp_code=e AND s.work_date=d)<>1
 OR EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=e AND l.inout_date BETWEEN d AND d+1 AND l.inout_date+l.inout_time BETWEEN ps-interval '3 hours' AND pe+interval '3 hours')
 THEN RETURN jsonb_build_object('status','HOLD_TARGET');END IF;
 SELECT count(*),min(r.punch_date+r.punch_time),max(r.punch_date+r.punch_time) INTO raw_n,ci,co
 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.punch_date IN(d,d+1) AND r.parse_status='VALID' AND r.punch_date+r.punch_time BETWEEN ps-interval '3 hours' AND pe+interval '3 hours';
 IF raw_n<>2 OR ci NOT BETWEEN ps-interval '3 hours' AND ps+interval '59 seconds' OR co NOT BETWEEN pe AND pe+interval '3 hours' OR ci::date<>d OR co::date<>d+1 THEN RETURN jsonb_build_object('status','HOLD_RAW_PAIR');END IF;
 IF NOT EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments s WHERE s.emp_code=e AND s.work_date IN(d-1,d+1) AND s.work_mode_code='DYNAMIC_OFF') OR EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments s JOIN public.ta_texttime_raw_punches_v616gm02 r ON public.normalize_emp_code(r.emp_code)=s.emp_code AND r.punch_date=s.work_date AND r.parse_status='VALID' WHERE s.emp_code=e AND s.work_date=d+1 AND s.work_mode_code='DYNAMIC_OFF' AND r.punch_date+r.punch_time IS DISTINCT FROM co) THEN RETURN jsonb_build_object('status','HOLD_OFF_OWNERSHIP');END IF;
 ev1:=ta_uta_prod_private.export_evidence_r1(d);ev2:=ta_uta_prod_private.export_evidence_r1(d+1);
 IF ev1->>'exact_copy_match' IS DISTINCT FROM 'true' OR ev2->>'exact_copy_match' IS DISTINCT FROM 'true' THEN RETURN jsonb_build_object('status','HOLD_EXPORT');END IF;
 SELECT r.id,r.batch_id INTO in_id,in_batch FROM public.ta_texttime_raw_punches_v616gm02 r JOIN public.ta_texttime_import_batches_v616gm02 b ON b.id=r.batch_id AND b.source='EMAIL' JOIN public.ta_texttime_auto_queue_v616gm06b q ON q.batch_id=b.id AND q.status='COMPLETED' JOIN ta_uta_prod_private.intake_receipts_r1 i ON i.batch_id=b.id AND i.source_kind='TEXTTIME' AND i.export_date=d WHERE public.normalize_emp_code(r.emp_code)=e AND r.punch_date=d AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=ci AND r.parse_status='VALID' AND r.batch_id::text=ev1->>'batch_id';
 SELECT r.id,r.batch_id INTO out_id,out_batch FROM public.ta_texttime_raw_punches_v616gm02 r JOIN public.ta_texttime_import_batches_v616gm02 b ON b.id=r.batch_id AND b.source='EMAIL' JOIN public.ta_texttime_auto_queue_v616gm06b q ON q.batch_id=b.id AND q.status='COMPLETED' JOIN ta_uta_prod_private.intake_receipts_r1 i ON i.batch_id=b.id AND i.source_kind='TEXTTIME' AND i.export_date=d+1 WHERE public.normalize_emp_code(r.emp_code)=e AND r.punch_date=d+1 AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=co AND r.parse_status='VALID' AND r.batch_id::text=ev2->>'batch_id';
 IF in_id IS NULL OR out_id IS NULL OR in_id=out_id OR EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date BETWEEN d-2 AND d+2 AND a.work_date<>d AND (a.source_in_date+a.first_in IN(ci,co) OR a.source_out_date+a.last_out IN(ci,co) OR a.actual_in_at IN(ci,co) OR a.actual_out_at IN(ci,co)))
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts x WHERE x.emp_code=e AND x.punch_date IN(d,d+1) AND x.punch_date+x.punch_time BETWEEN ps-interval '3 hours' AND pe+interval '3 hours')
 THEN RETURN jsonb_build_object('status','HOLD_SOURCE_OR_OWNERSHIP');END IF;
 h:=public._ta_pattern_ge_neighbor_hash_v616ge(e,d);
 prev:=ta_uta_prod_private.business_snapshot_r46(e,d-1)-'logs';nxt:=ta_uta_prod_private.business_snapshot_r46(e,d+1)-'logs';
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO ch FROM public.ta_comp_off_credits x;
 paid:=round(extract(epoch FROM(co-greatest(ps,ci)))/60-60,2);ot:=round(extract(epoch FROM(co-pe))/60,2);reg:=round(paid-ot,2);
 BEGIN
 INSERT INTO public.time_logs(emp_code,inout_date,inout_time,inout_mode,verify_mode,reader_name,remarks,source_sheet,source_file,source_row_no,raw_data,source_hash)
 SELECT e,x.ts::date,x.ts::time,x.mode,'TEXTTIME_R30F','TEXTTIME_EMAIL','Guarded hourly shift pair recovery','TEXTTIME','TEXTTIME_R30F_RECOVERY',r.line_no,jsonb_build_object('integration_stage','R161_HOUR_OFF_NEIGHBOR','batch_id',r.batch_id,'raw_punch_id',r.id,'work_date',d,'source_coverage_verified',false,'recovery_version','R161_HOUR_OFF_NEIGHBOR'),'TEXTTIME_R30F:'||md5(e||'|'||d::text||'|'||x.mode||'|'||r.id::text)
 FROM (VALUES(in_id,ci,'IN'),(out_id,co,'OUT')) x(id,ts,mode) JOIN public.ta_texttime_raw_punches_v616gm02 r ON r.id=x.id;
 GET DIAGNOSTICS n=ROW_COUNT;IF n<>2 THEN RAISE EXCEPTION 'R91E_INSERT_PARITY';END IF;
 IF (SELECT count(*) FROM public.ta_pattern_gf_punch_days_v616gf x WHERE x.emp_code=e AND x.work_date BETWEEN d-1 AND d+1 AND x.status='PENDING')<>3 THEN RAISE EXCEPTION 'R91E_QUEUE_PARITY';END IF;
 FOREACH nd IN ARRAY ARRAY[d,d-1,d+1,d] LOOP
 v:=public._ta_rebuild_recalculate_schedule_v616ba(nd,nd,ARRAY[e]);
 IF v->>'recalculated' IS DISTINCT FROM 'true' OR v->>'attendance_workday_rebuilt' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'R91E_REBUILD';END IF;
 IF nd=d AND prev_after IS NULL THEN
   IF public._ta_pattern_ge_neighbor_hash_v616ge(e,d) IS DISTINCT FROM h THEN RAISE EXCEPTION 'R91E_INITIAL_TARGET_CHANGED_NEIGHBOR';END IF;
   prev_after:=prev;
 END IF;
 END LOOP;
 prev_after:=ta_uta_prod_private.business_snapshot_r46(e,d-1)-'logs';nxt_after:=ta_uta_prod_private.business_snapshot_r46(e,d+1)-'logs';
 IF prev_after IS DISTINCT FROM prev OR nxt_after IS DISTINCT FROM nxt OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x) IS DISTINCT FROM ch
 OR NOT EXISTS(SELECT 1 FROM public.attendance_workday a JOIN public.ta_attendance_calculations c USING(emp_code,work_date) WHERE a.emp_code=e AND a.work_date=d AND a.is_night_shift AND a.source_in_date+a.first_in=ci AND a.source_out_date+a.last_out=co AND c.expected_day=1 AND c.day_type='WORKDAY' AND c.planned_start_at=ps AND c.planned_end_at=pe AND abs(c.paid_work_minutes-paid)<=0.01 AND abs(c.regular_minutes-reg)<=0.01 AND abs(c.overtime_minutes-ot)<=0.01 AND c.break_deducted_minutes=60 AND abs(c.late_minutes-round(greatest(0,extract(epoch FROM(ci-ps))/60),2))<=0.01 AND c.early_leave_minutes=0 AND c.absence_minutes=0 AND c.absence_reason IS NULL AND c.calculation_status=CASE WHEN ot>0 THEN 'OVERTIME' ELSE 'NORMAL' END)
 OR NOT EXISTS(SELECT 1 FROM public.ta_attendance_detail_view a WHERE a.emp_code=e AND a.work_date=d AND a.first_in=ci::time AND a.last_out=co::time)
 THEN
 SELECT jsonb_build_object('status','HOLD_TARGET_OR_NEIGHBOR_PARITY','prior_same',prev_after=prev,'next_same',nxt_after=nxt,'calc',(SELECT jsonb_build_object('status',c.calculation_status,'paid',c.paid_work_minutes,'regular',c.regular_minutes,'ot',c.overtime_minutes,'early',c.early_leave_minutes) FROM public.ta_attendance_calculations c WHERE c.emp_code=e AND c.work_date=d),'expected_paid',paid,'expected_ot',ot,'neighbor_hash_ok',public._ta_pattern_ge_neighbor_hash_v616ge(e,d)=h,'credits_ok',(SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x)=ch,'aw',(SELECT jsonb_build_object('night',a.is_night_shift,'in',a.source_in_date+a.first_in,'out',a.source_out_date+a.last_out,'shift',a.shift_code) FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date=d),'view_ok',EXISTS(SELECT 1 FROM public.ta_attendance_detail_view a WHERE a.emp_code=e AND a.work_date=d AND a.first_in=ci::time AND a.last_out=co::time),'calc_extra',(SELECT jsonb_build_object('break',c.break_deducted_minutes,'late',c.late_minutes,'absence',c.absence_minutes,'reason',c.absence_reason,'start',c.planned_start_at,'end',c.planned_end_at,'expected',c.expected_day,'day_type',c.day_type) FROM public.ta_attendance_calculations c WHERE c.emp_code=e AND c.work_date=d)) INTO r;
 RAISE EXCEPTION USING ERRCODE='ZX091',MESSAGE='ROLLBACK';END IF;
 SELECT jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ROLLED_BACK' ELSE 'COMMITTED' END,'recovery_lane','R161_HOUR_OFF_NEIGHBOR','in',ci,'out',co,'writer',jsonb_build_object('regular_minutes',c.regular_minutes,'overtime_minutes',c.overtime_minutes),'paid_minutes',c.paid_work_minutes,'previous_hash',jsonb_hash_extended(prev_after,0)::text,'next_hash',jsonb_hash_extended(nxt_after,0)::text,'target_hash',jsonb_hash_extended(ta_uta_prod_private.business_snapshot_r46(e,d)-'logs',0)::text,'credit_hash',(SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x WHERE x.emp_code=e),'source_coverage_verified',false,'finalization_authorized',false,'neighbor_parity',true,'committed_changes',CASE WHEN p_preview THEN 0 ELSE 1 END) INTO STRICT r FROM public.ta_attendance_calculations c WHERE c.emp_code=e AND c.work_date=d;
 IF p_preview THEN RAISE EXCEPTION USING ERRCODE='ZX091',MESSAGE='PREVIEW';END IF;
 INSERT INTO ta_uta_prod_private.r75b_night_audit(emp_code,work_date,status,detail) VALUES(e,d,'PENDING_POSTCHECK',r) ON CONFLICT(emp_code,work_date) DO UPDATE SET status=excluded.status,detail=excluded.detail,attempted_at=clock_timestamp(),verified_at=NULL WHERE r75b_night_audit.status='HOLD';
 IF NOT FOUND THEN RAISE EXCEPTION 'R91E_AUDIT_CONFLICT';END IF;
 EXCEPTION WHEN SQLSTATE 'ZX091' THEN NULL;WHEN OTHERS THEN GET STACKED DIAGNOSTICS err=MESSAGE_TEXT;r:=jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,200));END;
 RETURN r;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');
END $function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.apply_hour_off_neighbor_r161(text,date,boolean) FROM PUBLIC,anon,authenticated;
