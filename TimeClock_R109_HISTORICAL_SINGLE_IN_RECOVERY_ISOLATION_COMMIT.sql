-- R109: guarded historical single-IN recovery, preserving unrelated nightly queue and R64 postchecks.
-- Installation only; call private function with preview=true first. No schedule/role/attendance data modified by installation.
DO $guard$ BEGIN
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_single_in_workday_r64(text,date,boolean)'::regprocedure)) IS DISTINCT FROM 'c59d0f19d5e63b860356be0ba85804bb' OR ta_uta_prod_private.assert_baseline_r1()<>14 THEN RAISE EXCEPTION 'R109_BASELINE_CHANGED'; END IF;
 IF to_regprocedure('ta_uta_prod_private.r109_unrelated_waiting_batch(date)') IS NOT NULL OR to_regprocedure('ta_uta_prod_private.apply_single_in_workday_r109(text,date,boolean)') IS NOT NULL THEN RAISE EXCEPTION 'R109_ALREADY_EXISTS'; END IF;
END $guard$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.r109_unrelated_waiting_batch(p_day date)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO 'public','pg_catalog' AS $r109$
SELECT current_user='postgres'
AND p_day BETWEEN date '2026-12-02' AND (statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-3
AND NOT EXISTS (
 SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b q
 LEFT JOIN public.ta_texttime_import_batches_v616gm02 b ON b.id=q.batch_id
 WHERE q.status IS DISTINCT FROM 'COMPLETED'
 AND (
 q.status IS DISTINCT FROM 'WAITING_ATTENDANCE'
 OR b.id IS NULL OR b.source IS DISTINCT FROM 'EMAIL' OR b.status IS DISTINCT FROM 'SHADOW_READY'
 OR b.min_punch_at IS NULL OR b.max_punch_at IS NULL
 OR (b.min_punch_at AT TIME ZONE 'Asia/Bangkok')::date<=p_day+1
 OR b.raw_rows IS NULL OR b.raw_rows<=0 OR b.valid_rows IS DISTINCT FROM b.raw_rows OR b.invalid_rows IS DISTINCT FROM 0
 OR (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.batch_id=q.batch_id) IS DISTINCT FROM b.raw_rows::bigint
 OR EXISTS(SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.batch_id=q.batch_id AND (r.parse_status IS DISTINCT FROM 'VALID' OR r.punch_date IS NULL OR r.punch_at IS NULL OR r.punch_date<=p_day+1 OR r.punch_date IS DISTINCT FROM (r.punch_at AT TIME ZONE 'Asia/Bangkok')::date))
 ));
$r109$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.r109_unrelated_waiting_batch(date) FROM PUBLIC, anon, authenticated, service_role;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.apply_single_in_workday_r109(p_emp text, p_day date, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
 SET "TimeZone" TO 'UTC'
AS $function$
declare e text:=public.normalize_emp_code(p_emp); d date:=p_day; k record; v jsonb; rep jsonb; n int; prev jsonb; nxt jsonb; credits text; err text; prior_rebuild jsonb; after_rebuild jsonb; prior_empty boolean; prior_ok boolean; zshift text; zend time; side text;
begin
if md5(pg_get_functiondef('ta_uta_prod_private.apply_single_in_workday_r64(text,date,boolean)'::regprocedure)) is distinct from 'c59d0f19d5e63b860356be0ba85804bb' then return jsonb_build_object('status','STOP_R109_BASELINE_CHANGED');end if;
if current_user<>'postgres' or p_preview is null or nullif(e,'') is null or d is null or d<date '2026-12-02' or d>least(date '2026-12-30',(statement_timestamp() at time zone 'Asia/Bangkok')::date-2) then return jsonb_build_object('status','HOLD_TARGET');end if;
if not pg_try_advisory_xact_lock(616,1606) or not pg_try_advisory_xact_lock(616,1601) then return jsonb_build_object('status','BUSY_NO_CHANGES');end if;
if ta_uta_prod_private.assert_baseline_r1()<>14 or md5(pg_get_functiondef('public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])'::regprocedure))<>'632a1a818928284ef31c0ee36d8bb4a7' or md5(pg_get_functiondef('public.rebuild_attendance_workday(date,date,text[])'::regprocedure))<>'e4044b9fa4ed2c983177ffed191831de' then return jsonb_build_object('status','STOP_BASELINE_CHANGED');end if;
if not exists(select 1 from ta_uta_prod_private.r44b4_control where singleton and enabled) or not exists(select 1 from public.ta_pattern_gi_control_v616gi where id=1 and is_enabled and daily_limit-day_handled>=100) or not exists(select 1 from public.ta_pattern_gf_control_v616gf where id=1 and is_enabled and max_total_steps-handled_steps>=100) or exists(select 1 from public.ta_comp_off_credits where status in('AVAILABLE','PARTIAL') and expires_on<current_date) or NOT ta_uta_prod_private.r109_unrelated_waiting_batch(d) or exists(select 1 from public.ta_time_csv_import_batches where status='PROCESSING') or exists(select 1 from public.ta_attendance_rebuild_tasks where status='RUNNING') or (clock_timestamp() at time zone 'Asia/Bangkok')::time between time '20:45' and time '21:40' then return jsonb_build_object('status','YIELD_WORKER');end if;
lock table public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits in share row exclusive mode nowait;
lock table public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,public.ta_time_csv_import_batches,ta_uta_prod_private.r90_csv_endpoint_receipts in share mode nowait;
-- R109: re-check source/date isolation under the same table locks before any write.
if not ta_uta_prod_private.r109_unrelated_waiting_batch(d) or exists(select 1 from public.ta_time_csv_import_batches where status='PROCESSING') or exists(select 1 from ta_uta_prod_private.r90_csv_endpoint_receipts where emp_code=e and punch_date between d-1 and d+1) then return jsonb_build_object('status','HOLD_R109_SOURCE_ISOLATION');end if;
if (select count(*) from ta_uta_prod_private.r93_verified_exports(d,d+1))<>2 or ta_uta_prod_private.export_evidence_r1(d+1)->>'exact_copy_match' is distinct from 'true' then return jsonb_build_object('status','HOLD_R109_NEXT_EXPORT');end if;
select z.effective_shift_code,z.shift_end_time into zshift,zend from public._ta_resolve_effective_normal_shift_v61476(e,d) z where z.effective_shift_code in('STD','S043') and z.is_night_shift=false and z.shift_start_time=time '08:30' and z.shift_end_time=case when z.effective_shift_code='STD' then time '18:00' else time '17:30' end;
if not found then return jsonb_build_object('status','HOLD_SHIFT');end if;
if public._ta_expected_workday_v61448(e,d) is distinct from 1 or public._ta_expected_workday_v61448(e,d-1) is distinct from 1
or not exists(select 1 from public.attendance_workday a join public.ta_attendance_calculations c using(emp_code,work_date) where a.emp_code=e and a.work_date=d-1 and a.first_in is not null and a.last_out is not null and a.source_in_date=d-1 and a.source_out_date=d-1 and not a.is_night_shift and a.locked_at is null and c.expected_day=1 and c.calculation_status in('NORMAL','OVERTIME','EARLY_LEAVE','LATE','LATE_AND_EARLY_LEAVE') and c.certificate_id is null and c.time_correction_request_id is null and (select count(*) from public.time_logs l where l.emp_code=e and l.inout_date=d-1)=2 and exists(select 1 from public.time_logs l where l.emp_code=e and l.inout_date=d-1 and l.inout_time=a.first_in and l.normalized_mode='IN') and exists(select 1 from public.time_logs l where l.emp_code=e and l.inout_date=d-1 and l.inout_time=a.last_out and l.normalized_mode='OUT'))
or exists(select 1 from generate_series(-1,1)g(x) where public._ta_missing_punch_hold_r28b(e,d+x) is distinct from true or public._ta_is_employee_suspended_v616az(e,d+x) is distinct from false or not exists(select 1 from public._ta_resolve_effective_normal_shift_v61476(e,d+x) z where z.effective_shift_code=zshift and z.is_night_shift=false and z.shift_start_time='08:30' and z.shift_end_time=zend) or exists(select 1 from public._ta_previous_cross_midnight_context_v61450(e,d+x) z where z.previous_cross_midnight))
or exists(select 1 from public.shift_calendar s where s.emp_code=e and s.work_date between d-1 and d+1)
or exists(select 1 from public.holidays where holiday_date between d-1 and d+1)
or exists(select 1 from public.ta_attendance_certifications where emp_code=e and work_date between d-1 and d+1)
or exists(select 1 from public.ta_daily_work_plans where emp_code=e and work_date between d-1 and d+1 and status<>'CANCELLED')
or exists(select 1 from public.ta_schedule_rule_assignments where emp_code=e and work_date between d-1 and d+1)
or exists(select 1 from public.ta_leave_requests l join public.ta_leave_request_days ld on ld.request_id=l.id where l.emp_code=e and ld.leave_date between d-1 and d+1)
or exists(select 1 from public.ta_portal_partial_leave_overlays_v61511 where emp_code=e and work_date between d-1 and d+1 and is_active)
or exists(select 1 from public.ta_attendance_calculations c where c.emp_code=e and c.work_date between d-1 and d+1 and (c.certificate_id is not null or c.time_correction_request_id is not null or c.leave_request_id is not null))
or exists(select 1 from public.attendance_workday a where a.emp_code=e and a.work_date between d-1 and d+1 and a.locked_at is not null)
or exists(select 1 from public.ta_master_schedule_outbox_m02j where emp_code=e and work_date between d-1 and d+1 and dispatched_at is null)
or exists(select 1 from public.ta_pattern_gf_punch_days_v616gf where emp_code=e and work_date between d-1 and d+1 and (status<>'PROCESSED' or processed_source_at is null or processed_source_at<last_source_at))
or exists(select 1 from public.attendance_workday where emp_code=e and work_date=d)
or exists(select 1 from public.ta_attendance_calculations where emp_code=e and work_date=d)
or exists(select 1 from public.ta_attendance_segment_results where emp_code=e and work_date=d)
or exists(select 1 from public.time_logs where emp_code=e and inout_date=d)
or exists(select 1 from public.ta_comp_off_credits where emp_code=e and earned_from_date=d)
or exists(select 1 from ta_uta_private.raw_rows_v1 r where r.source_kind<>'TEXTTIME' and r.rejection_reason is null and r.normalized_punch->>'emp'=e and (r.normalized_punch->>'stamp')::timestamp>=d-1 and (r.normalized_punch->>'stamp')::timestamp<d+2)
then return jsonb_build_object('status','HOLD_STRICT_CONTEXT');end if;
if (select count(*) from public.ta_texttime_raw_punches_v616gm02 r where public.normalize_emp_code(r.emp_code)=e and r.punch_date=d and r.parse_status='VALID')<>1 then return jsonb_build_object('status','HOLD_SINGLE_COUNT');end if;
select r.id,r.batch_id,r.line_no,r.punch_time into k from public.ta_texttime_raw_punches_v616gm02 r join public.ta_texttime_import_batches_v616gm02 b on b.id=r.batch_id and b.source='EMAIL' join public.ta_texttime_auto_queue_v616gm06b q on q.batch_id=b.id and q.status='COMPLETED' join ta_uta_prod_private.intake_receipts_r1 i on i.batch_id=b.id and i.source_kind='TEXTTIME' where public.normalize_emp_code(r.emp_code)=e and r.punch_date=d and r.parse_status='VALID' and (r.punch_time between time '05:30' and time '08:30' or r.punch_time between zend-interval '3 hours' and zend+interval '3 hours') and i.export_date=d and (b.received_at at time zone 'Asia/Bangkok')>=d+zend+interval '3 hours' and ta_uta_prod_private.export_evidence_r1(i.export_date)->>'exact_copy_match'='true' and ta_uta_prod_private.export_evidence_r1(i.export_date)->>'batch_id'=r.batch_id::text;
if not found then return jsonb_build_object('status','HOLD_SOURCE_EVIDENCE');end if;
side:=case when k.punch_time between time '05:30' and time '08:30' then 'IN' else 'OUT' end;
if side<>'IN' then return jsonb_build_object('status','HOLD_OUT_UNSUPPORTED');end if;
prev:=ta_uta_prod_private.business_snapshot_r46(e,d-1);prior_empty:=jsonb_array_length(prev->'workday')=0 and jsonb_array_length(prev->'calc')=0 and jsonb_array_length(prev->'segments')=0 and jsonb_array_length(prev->'logs')=0;nxt:=ta_uta_prod_private.business_snapshot_r46(e,d+1);
select md5(coalesce(jsonb_agg(to_jsonb(c) order by c.id)::text,'[]')) into credits from public.ta_comp_off_credits c;
begin
insert into public.time_logs(emp_code,inout_date,inout_time,inout_mode,verify_mode,reader_name,remarks,source_sheet,source_file,source_row_no,raw_data,source_hash) values(e,d,k.punch_time,side,'TEXTTIME_R64','TEXTTIME_EMAIL','Guarded single endpoint; source coverage unverified','TEXTTIME','TEXTTIME_R64_SINGLE',k.line_no,jsonb_build_object('batch_id',k.batch_id,'raw_punch_id',k.id,'work_date',d,'source_coverage_verified',false,'recovery_version','R64_SINGLE_WORKDAY'),'TEXTTIME_R64:'||md5(e||'|'||d||'|'||side||'|'||k.id));
v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,array[e]);
prior_rebuild:=public._ta_rebuild_recalculate_schedule_v616ba(d-1,d-1,array[e]);
after_rebuild:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,array[e]);
prior_ok:=prev=ta_uta_prod_private.business_snapshot_r46(e,d-1) or (prior_empty and public._ta_expected_workday_v61448(e,d-1)=1 and not exists(select 1 from public.ta_texttime_raw_punches_v616gm02 r where public.normalize_emp_code(r.emp_code)=e and r.punch_date=d-1 and r.parse_status='VALID') and exists(select 1 from public.attendance_workday a join public.ta_attendance_calculations c using(emp_code,work_date) where a.emp_code=e and a.work_date=d-1 and a.first_in is null and a.last_out is null and c.expected_day=1 and c.calculation_status='COVERAGE_UNKNOWN' and c.paid_work_minutes=0 and c.absence_minutes=0));
select jsonb_build_object('status','PREVIEW_ROLLED_BACK','recalculated',v->>'recalculated','aw',(select jsonb_agg(jsonb_build_object('first_in',a.first_in,'last_out',a.last_out,'actual_in_at',a.actual_in_at,'actual_out_at',a.actual_out_at,'expected_day',a.expected_day,'calculation_status',a.calculation_status,'attendance_result',a.attendance_result)) from public.attendance_workday a where a.emp_code=e and a.work_date=d),'calc',(select jsonb_agg(jsonb_build_object('day_type',c.day_type,'status',c.calculation_status,'paid',c.paid_work_minutes,'regular',c.regular_minutes,'ot',c.overtime_minutes,'offday',c.offday_work_minutes,'absence',c.absence_minutes,'comp_off',c.comp_off_earned,'payable',c.payable_minutes)) from public.ta_attendance_calculations c where c.emp_code=e and c.work_date=d),'previous_equal',prev=ta_uta_prod_private.business_snapshot_r46(e,d-1),'previous_rebuild_ok',prior_ok,'previous_recalculated',prior_rebuild->>'recalculated','target_recalculated_again',after_rebuild->>'recalculated','next_equal',nxt=ta_uta_prod_private.business_snapshot_r46(e,d+1),'credits_equal',credits=(select md5(coalesce(jsonb_agg(to_jsonb(c) order by c.id)::text,'[]')) from public.ta_comp_off_credits c),'committed_changes',0) into rep;
rep:=rep||jsonb_build_object('side',side,'shift',zshift,'previous_equal',prev=ta_uta_prod_private.business_snapshot_r46(e,d-1),'strict_target_pass',(select count(*)=1 from public.attendance_workday a join public.ta_attendance_calculations c using(emp_code,work_date) where a.emp_code=e and a.work_date=d and ((side='IN' and a.first_in=k.punch_time and a.source_in_date=d and a.last_out is null and a.actual_out_at is null and a.source_out_date is null) or (side='OUT' and a.last_out=k.punch_time and a.source_out_date=d and a.first_in is null and a.actual_in_at is null and a.source_in_date is null)) and a.expected_day=1 and a.locked_at is null and c.expected_day=1 and c.day_type='WORKDAY' and c.calculation_status='COVERAGE_UNKNOWN' and c.paid_work_minutes=0 and c.payable_minutes=0 and c.regular_minutes=0 and c.overtime_minutes=0 and c.offday_work_minutes=0 and c.absence_minutes=0 and c.comp_off_earned=false and c.certificate_id is null and c.time_correction_request_id is null),'single_log_exact',(select count(*)=1 from public.time_logs l where l.emp_code=e and l.inout_date=d) and exists(select 1 from public.time_logs l where l.emp_code=e and l.inout_date=d and l.inout_time=k.punch_time and l.normalized_mode=side and l.source_file='TEXTTIME_R64_SINGLE'));
if rep->>'strict_target_pass' is distinct from 'true' or rep->>'single_log_exact' is distinct from 'true' or rep->>'previous_equal' is distinct from 'true' or rep->>'next_equal' is distinct from 'true' or rep->>'credits_equal' is distinct from 'true' or rep->>'recalculated' is distinct from 'true' or rep->>'previous_recalculated' is distinct from 'true' or rep->>'target_recalculated_again' is distinct from 'true' then raise exception 'R64_PARITY';end if;
if p_preview then raise exception using errcode='ZX060',message='PREVIEW_ROLLBACK';end if;
rep:=rep||jsonb_build_object('status','COMMITTED','committed_changes',1,'punches',1,'previous_hash',jsonb_hash_extended(ta_uta_prod_private.business_snapshot_r46(e,d-1),0)::text,'next_hash',jsonb_hash_extended(ta_uta_prod_private.business_snapshot_r46(e,d+1),0)::text,'credit_hash',(select md5(coalesce(jsonb_agg(to_jsonb(c) order by c.id)::text,'[]')) from public.ta_comp_off_credits c where c.emp_code=e),'source_coverage_verified',false,'finalization_authorized',false);
rep:=rep||jsonb_build_object('recovery_lane','R109_HISTORICAL_SINGLE_IN');
insert into ta_uta_prod_private.r64_workday_single_audit(emp_code,work_date,status,detail) values(e,d,'PENDING_POSTCHECK',rep);
exception when sqlstate 'ZX060' then null;when others then get stacked diagnostics err=message_text;rep:=jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,150));end;
return rep;
exception when lock_not_available then return jsonb_build_object('status','BUSY_NO_CHANGES');end $function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.apply_single_in_workday_r109(text,date,boolean) FROM PUBLIC, anon, authenticated, service_role;
