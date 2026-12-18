-- TimeClock R126: guarded natural weekly-off IN-only recovery.
-- No fabricated OUT, no payable/OT/comp-off/absence, no certification changes.
-- Evidence: R125 verified EMAIL/export matcher; exactly two source events;
-- earliest IN within planned window, extra raw preserved; same-side <=60 s or outside.
-- Each actual candidate uses rollback preview, scoped worker and independent parity.
-- HOLD cases remain unchanged; this is not final attendance certification.
-- Deployment order: writer (owner only), discovery/runner, guarded existing cron.
-- Manual Production data recovery is NOT part of the migration.
-- Cron: existing 10-min recovery job, one alternate slot/hour for R126, all other slots unchanged.
CREATE OR REPLACE FUNCTION ta_uta_prod_private.recover_offday_in_r126(p_emp text, p_day date, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
declare e text:=public.normalize_emp_code(p_emp); d date:=p_day; k record; v jsonb; rep jsonb; n int; prev jsonb; nxt jsonb; credits text; err text; prior_rebuild jsonb; after_rebuild jsonb; prior_empty boolean; prior_ok boolean; outside record; ev jsonb; ps timestamp; pe timestamp; zshift text; nxt2 jsonb; target jsonb; pre_after jsonb; g jsonb;
begin
if current_user<>'postgres' or p_preview is null or nullif(e,'') is null or d is null or d<greatest(date '2026-12-02',(statement_timestamp() at time zone 'Asia/Bangkok')::date-62) or d>(statement_timestamp() at time zone 'Asia/Bangkok')::date-2 then return jsonb_build_object('status','HOLD_TARGET');end if;
if not pg_try_advisory_xact_lock(616,1606) or not pg_try_advisory_xact_lock(616,1601) then return jsonb_build_object('status','BUSY_NO_CHANGES');end if;
if md5(pg_get_functiondef('ta_uta_prod_private.apply_offday_in_outside_window_r80(text,date,boolean)'::regprocedure)) is distinct from '43aa9b7ba4e8f74e75c699df7fe4e50b' or md5(pg_get_functiondef('ta_uta_prod_private.single_window_evidence_r125(text,date,timestamp,timestamp)'::regprocedure)) is distinct from '1107ff9ecb04ac4814dfadb2a70eec8d' or md5(pg_get_functiondef('public._ta_pattern_gi_tick_v616gi()'::regprocedure)) is distinct from '25473708c26daac1f2c8b2a67c0a9f01' or md5(pg_get_functiondef('ta_uta_prod_private.shared_postcheck_r70()'::regprocedure)) is distinct from 'e9cf61bb910c38bd8fbe2f4d371fdf93' or md5(pg_get_functiondef('ta_uta_prod_private.business_snapshot_r46(text,date)'::regprocedure)) is distinct from 'bfa6280fb1cad12863dd6fe5a7e32610' or md5(pg_get_functiondef('ta_uta_prod_private.r93_verified_exports(date,date)'::regprocedure)) is distinct from 'e54b4e49eb020a414164c0d99dcbb37a' or md5(pg_get_functiondef('public._ta_resolve_effective_normal_shift_v61476(text,date)'::regprocedure)) is distinct from '11736f48874be26f99317aea947ed7ba' then return jsonb_build_object('status','STOP_R126_BASELINE');end if;
if ta_uta_prod_private.assert_baseline_r1()<>14 or md5(pg_get_functiondef('public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])'::regprocedure))<>'632a1a818928284ef31c0ee36d8bb4a7' or md5(pg_get_functiondef('public.rebuild_attendance_workday(date,date,text[])'::regprocedure))<>'e4044b9fa4ed2c983177ffed191831de' then return jsonb_build_object('status','STOP_BASELINE_CHANGED');end if;
if not exists(select 1 from ta_uta_prod_private.r44b4_control where singleton and enabled) or not exists(select 1 from public.ta_pattern_gi_control_v616gi where id=1 and is_enabled and daily_limit-day_handled>=100) or not exists(select 1 from public.ta_pattern_gf_control_v616gf where id=1 and is_enabled and max_total_steps-handled_steps>=100) or exists(select 1 from public.ta_comp_off_credits where status in('AVAILABLE','PARTIAL') and expires_on<current_date) or exists(select 1 from public.ta_texttime_auto_queue_v616gm06b where status<>'COMPLETED') or exists(select 1 from public.ta_attendance_rebuild_tasks where status='RUNNING') or (clock_timestamp() at time zone 'Asia/Bangkok')::time between time '20:45' and time '21:40' then return jsonb_build_object('status','YIELD_WORKER');end if;
g:=ta_uta_prod_private.shared_postcheck_r70();
if g->>'status' is distinct from 'POSTCHECK_OK' then return jsonb_build_object('status','HOLD_SHARED_POSTCHECK');end if;
lock table ta_uta_prod_private.r46_natural_off_audit in share row exclusive mode nowait;
lock table ta_uta_prod_private.r60_single_in_audit,ta_uta_prod_private.reprocessing_worklist_r1,public.ta_time_csv_import_batches,ta_uta_prod_private.r90_csv_endpoint_receipts,public.ta_time_correction_requests in share mode nowait;
lock table public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits in share row exclusive mode nowait;
lock table public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1 in share mode nowait;
select z.effective_shift_code,d+z.shift_start_time,d+z.shift_end_time into zshift,ps,pe from public._ta_resolve_effective_normal_shift_v61476(e,d) z where z.effective_shift_code in ('S043','STD') and not z.is_night_shift and z.shift_start_time=time '08:30' and z.shift_end_time=case when z.effective_shift_code='S043' then time '17:30' else time '18:00' end and z.pattern_code in('TECH_5D','TECH_6D') and z.schedule_source in('EMPLOYEE_DEFAULT_SHIFT','WORK_PATTERN_DEFAULT_SHIFT');
if not found or (select count(*) from public.employees x where public.normalize_emp_code(x."EmployeeId")=e and x.start_date<=d-1 and coalesce(x.resign_date,'infinity')>=d+2)<>1
or exists(select 1 from ta_uta_prod_private.r46_natural_off_audit where emp_code=e and work_date=d and status<>'HOLD')
or exists(select 1 from ta_uta_prod_private.r60_single_in_audit where emp_code=e and work_date=d)
or exists(select 1 from public.ta_time_csv_import_batches where status='PROCESSING')
or exists(select 1 from ta_uta_prod_private.r90_csv_endpoint_receipts where emp_code=e and punch_date between d-1 and d+2)
or exists(select 1 from public.ta_time_correction_requests where emp_code=e and work_date between d-2 and d+2)
or exists(select 1 from public.ta_attendance_certifications where emp_code=e and work_date between d-2 and d+2)
or exists(select 1 from public.attendance_workday where emp_code=e and work_date between d-1 and d+2 and confirmed_at is not null)
or (select count(*) from ta_uta_prod_private.r93_verified_exports(d-1,d+2))<>4
or exists(select 1 from public.time_logs l where l.emp_code=e and l.inout_date+l.inout_time between ps-interval '6 hours' and pe+interval '8 hours')
then return jsonb_build_object('status','HOLD_R126_GUARD');end if;
if public._ta_expected_workday_v61448(e,d) is distinct from 0
or not exists(select 1 from public.ta_resolve_employee_work_pattern_v651(e,d) p where extract(dow from d)::int=any(p.weekly_off_dows))
or exists(select 1 from generate_series(-1,2)g(x) where public._ta_missing_punch_hold_r28b(e,d+x) is distinct from true or public._ta_is_employee_suspended_v616az(e,d+x) is distinct from false or not exists(select 1 from public._ta_resolve_effective_normal_shift_v61476(e,d+x) z where z.effective_shift_code=zshift and z.is_night_shift=false and z.shift_start_time='08:30' and z.shift_end_time=pe::time) or exists(select 1 from public._ta_previous_cross_midnight_context_v61450(e,d+x) z where z.previous_cross_midnight))
or exists(select 1 from public.shift_calendar s where s.emp_code=e and s.work_date between d-1 and d+2)
or exists(select 1 from public.holidays where holiday_date=d)
or exists(select 1 from public.ta_attendance_certifications where emp_code=e and work_date between d-1 and d+2)
or exists(select 1 from public.ta_daily_work_plans where emp_code=e and work_date between d-1 and d+2 and status<>'CANCELLED')
or exists(select 1 from public.ta_schedule_rule_assignments where emp_code=e and work_date between d-1 and d+2)
or exists(select 1 from public.ta_leave_requests l join public.ta_leave_request_days ld on ld.request_id=l.id where l.emp_code=e and ld.leave_date between d-1 and d+2)
or exists(select 1 from public.ta_portal_partial_leave_overlays_v61511 where emp_code=e and work_date between d-1 and d+2 and is_active)
or exists(select 1 from public.ta_attendance_calculations c where c.emp_code=e and c.work_date between d-1 and d+2 and (c.certificate_id is not null or c.time_correction_request_id is not null or c.leave_request_id is not null))
or exists(select 1 from public.attendance_workday a where a.emp_code=e and a.work_date between d-1 and d+2 and a.locked_at is not null)
or exists(select 1 from public.ta_master_schedule_outbox_m02j where emp_code=e and work_date between d-1 and d+2 and dispatched_at is null)
or exists(select 1 from public.ta_pattern_gf_punch_days_v616gf where emp_code=e and work_date between d-1 and d+2 and (status<>'PROCESSED' or processed_source_at is null or processed_source_at<last_source_at))
or exists(select 1 from public.attendance_workday where emp_code=e and work_date=d)
or exists(select 1 from public.ta_attendance_calculations where emp_code=e and work_date=d)
or exists(select 1 from public.ta_attendance_segment_results where emp_code=e and work_date=d)
or exists(select 1 from public.time_logs where emp_code=e and inout_date=d)
or exists(select 1 from public.ta_comp_off_credits where emp_code=e and earned_from_date=d)
or exists(select 1 from ta_uta_private.raw_rows_v1 r where r.source_kind<>'TEXTTIME' and r.rejection_reason is null and r.normalized_punch->>'emp'=e and (r.normalized_punch->>'stamp')::timestamp>=d-1 and (r.normalized_punch->>'stamp')::timestamp<d+2)
then return jsonb_build_object('status','HOLD_STRICT_CONTEXT');end if;
if not exists(select 1 from ta_uta_prod_private.reprocessing_worklist_r1 w where w.emp_code=e and w.work_date=d and w.event_evidence->'texttime_reconcile_r30c'->>'discovery_version'='R45_RAW_FIRST' and w.event_evidence->'texttime_reconcile_r30c'->>'expected_day'='0' and w.event_evidence->'texttime_reconcile_r30c'->>'effective_shift'=zshift and w.event_evidence->'texttime_reconcile_r30c'->>'observed_punch_count'='2') then return jsonb_build_object('status','HOLD_WORKLIST');end if;
ev:=ta_uta_prod_private.single_window_evidence_r125(e,d,ps,pe);
if ev is null or ev->>'side' is distinct from 'IN' then return jsonb_build_object('status','HOLD_SOURCE_EVIDENCE');end if;
select (ev->>'raw_id')::bigint id,(ev->>'batch_id')::uuid batch_id,(ev->>'line_no')::int line_no,(ev->>'stamp')::timestamp::time punch_time into k;
select (ev->>'excluded_raw_id')::bigint id,(ev->>'excluded_batch_id')::uuid batch_id,(ev->>'excluded_stamp')::timestamp::time punch_time into outside;
nxt2:=ta_uta_prod_private.business_snapshot_r46(e,d+2);
prev:=ta_uta_prod_private.business_snapshot_r46(e,d-1);prior_empty:=jsonb_array_length(prev->'workday')=0 and jsonb_array_length(prev->'calc')=0 and jsonb_array_length(prev->'segments')=0 and jsonb_array_length(prev->'logs')=0;nxt:=ta_uta_prod_private.business_snapshot_r46(e,d+1);
select md5(coalesce(jsonb_agg(to_jsonb(c) order by c.id)::text,'[]')) into credits from public.ta_comp_off_credits c;
begin
insert into public.time_logs(emp_code,inout_date,inout_time,inout_mode,verify_mode,reader_name,remarks,source_sheet,source_file,source_row_no,raw_data,source_hash) values(e,d,k.punch_time,'IN','TEXTTIME_R60','TEXTTIME_EMAIL','Guarded single IN; source coverage unverified','TEXTTIME','TEXTTIME_R60_SINGLE_IN',k.line_no,jsonb_build_object('batch_id',k.batch_id,'raw_punch_id',k.id,'work_date',d,'source_coverage_verified',false,'recovery_version','R126_OFFDAY_IN_ONLY','excluded_raw_punch_id',outside.id,'excluded_raw_batch_id',outside.batch_id,'excluded_raw_time',outside.punch_time,'excluded_reason',ev->>'excluded_reason'),'TEXTTIME_R60:'||md5(e||'|'||d||'|IN|'||k.id));
v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,array[e]);
prior_rebuild:=public._ta_rebuild_recalculate_schedule_v616ba(d-1,d-1,array[e]);
after_rebuild:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,array[e]);
prior_ok:=prev=ta_uta_prod_private.business_snapshot_r46(e,d-1) or (prior_empty and public._ta_expected_workday_v61448(e,d-1)=1 and not exists(select 1 from public.ta_texttime_raw_punches_v616gm02 r where public.normalize_emp_code(r.emp_code)=e and r.punch_date=d-1 and r.parse_status='VALID') and exists(select 1 from public.attendance_workday a join public.ta_attendance_calculations c using(emp_code,work_date) where a.emp_code=e and a.work_date=d-1 and a.first_in is null and a.last_out is null and c.expected_day=1 and c.calculation_status='COVERAGE_UNKNOWN' and c.paid_work_minutes=0 and c.absence_minutes=0));
select jsonb_build_object('status','PREVIEW_ROLLED_BACK','recalculated',v->>'recalculated','aw',(select jsonb_agg(jsonb_build_object('first_in',a.first_in,'last_out',a.last_out,'actual_in_at',a.actual_in_at,'actual_out_at',a.actual_out_at,'expected_day',a.expected_day,'calculation_status',a.calculation_status,'attendance_result',a.attendance_result)) from public.attendance_workday a where a.emp_code=e and a.work_date=d),'calc',(select jsonb_agg(jsonb_build_object('day_type',c.day_type,'status',c.calculation_status,'paid',c.paid_work_minutes,'regular',c.regular_minutes,'ot',c.overtime_minutes,'offday',c.offday_work_minutes,'absence',c.absence_minutes,'comp_off',c.comp_off_earned,'payable',c.payable_minutes)) from public.ta_attendance_calculations c where c.emp_code=e and c.work_date=d),'previous_equal',prev=ta_uta_prod_private.business_snapshot_r46(e,d-1),'previous_rebuild_ok',prior_ok,'previous_recalculated',prior_rebuild->>'recalculated','target_recalculated_again',after_rebuild->>'recalculated','next_equal',nxt=ta_uta_prod_private.business_snapshot_r46(e,d+1),'credits_equal',credits=(select md5(coalesce(jsonb_agg(to_jsonb(c) order by c.id)::text,'[]')) from public.ta_comp_off_credits c),'committed_changes',0) into rep;
if v->>'recalculated' is distinct from 'true' or prior_rebuild->>'recalculated' is distinct from 'true' or after_rebuild->>'recalculated' is distinct from 'true' or prior_ok is distinct from true or nxt is distinct from ta_uta_prod_private.business_snapshot_r46(e,d+1) or credits is distinct from (select md5(coalesce(jsonb_agg(to_jsonb(c) order by c.id)::text,'[]')) from public.ta_comp_off_credits c)
or (select count(*) from public.attendance_workday a join public.ta_attendance_calculations c using(emp_code,work_date) where a.emp_code=e and a.work_date=d and a.first_in=k.punch_time and a.source_in_date=d and a.last_out is null and a.actual_out_at is null and a.source_out_date is null and a.expected_day=0 and a.locked_at is null and c.expected_day=0 and c.day_type='WEEKLY_OFF' and c.calculation_status='MISSING_OUT' and c.paid_work_minutes=0 and c.payable_minutes=0 and c.regular_minutes=0 and c.overtime_minutes=0 and c.offday_work_minutes=0 and c.absence_minutes=0 and c.comp_off_earned=false and c.certificate_id is null and c.time_correction_request_id is null)<>1
or (select count(*) from public.time_logs l where l.emp_code=e and l.inout_date=d)<>1
or (select count(*) from public.time_logs l where l.emp_code=e and l.inout_date=d and l.inout_time=k.punch_time and l.normalized_mode='IN' and l.source_file='TEXTTIME_R60_SINGLE_IN')<>1
or exists(select 1 from public.ta_comp_off_credits c where c.emp_code=e and c.earned_from_date=d)
then raise exception 'R60_PARTIAL_OR_NEIGHBOR_PARITY';end if;
rep:=rep||jsonb_build_object('recovery_lane','R126_OFFDAY_IN_ONLY','excluded_raw_punch_id',outside.id,'excluded_raw_batch_id',outside.batch_id,'excluded_raw_time',outside.punch_time,'excluded_reason',ev->>'excluded_reason');
pre_after:=ta_uta_prod_private.business_snapshot_r46(e,d-1);
target:=ta_uta_prod_private.business_snapshot_r46(e,d)-'logs';
g:=public._ta_pattern_gi_tick_v616gi();
if g->>'status' is distinct from 'PROCESSED_BATCH' or (g->>'processed_in_tick')::int is distinct from 2 or (g->'schedule_dispatch'->>'dispatched')::int is distinct from 0 or (g->'schedule_dispatch'->>'pattern_dispatched')::int is distinct from 0 then raise exception 'R126_WORKER_SCOPE %/%',g->>'status',g->>'processed_in_tick';end if;
if target is distinct from ta_uta_prod_private.business_snapshot_r46(e,d)-'logs' or pre_after is distinct from ta_uta_prod_private.business_snapshot_r46(e,d-1) or nxt is distinct from ta_uta_prod_private.business_snapshot_r46(e,d+1) or nxt2 is distinct from ta_uta_prod_private.business_snapshot_r46(e,d+2)
or credits is distinct from (select md5(coalesce(jsonb_agg(to_jsonb(c) order by c.id)::text,'[]')) from public.ta_comp_off_credits c)
or ev is distinct from ta_uta_prod_private.single_window_evidence_r125(e,d,ps,pe)
or (select count(*) from public.time_logs l where l.emp_code=e and l.inout_date=d)<>1
or (select count(*) from public.time_logs l where l.emp_code=e and l.inout_date=d and l.normalized_mode='IN' and l.inout_time=k.punch_time and l.raw_data->>'raw_punch_id'=ev->>'raw_id' and l.raw_data->>'batch_id'=ev->>'batch_id' and l.source_file='TEXTTIME_R60_SINGLE_IN')<>1
or (select count(*) from public.ta_pattern_gf_punch_days_v616gf gf where gf.emp_code=e and gf.work_date in(d-1,d) and gf.status='PROCESSED' and gf.processed_source_at>=gf.last_source_at)<>2
then raise exception 'R126_INDEPENDENT_POSTCHECK';end if;
rep:=rep||jsonb_build_object('partial_only',true,'evidence',ev,'planned_start',ps,'planned_end',pe,'independent_postcheck',true,'worker_keys',2,'source_coverage_verified',false,'finalization_authorized',false,'previous_hash',md5(pre_after::text),'next_hash',md5(nxt::text),'next2_hash',md5(nxt2::text),'target_hash',md5(target::text),'credit_hash',credits);
if p_preview then raise exception using errcode='ZX060',message='PREVIEW_ROLLBACK';end if;
rep:=rep||jsonb_build_object('status','COMMITTED','committed_changes',1,'punches',1);
insert into ta_uta_prod_private.r46_natural_off_audit(emp_code,work_date,status,detail,verified_at) values(e,d,'VERIFIED',rep,clock_timestamp()) on conflict(emp_code,work_date) do update set status=excluded.status,detail=excluded.detail,attempted_at=clock_timestamp(),verified_at=clock_timestamp() where r46_natural_off_audit.status='HOLD';
if not found then raise exception 'R126_AUDIT_CONFLICT';end if;
exception when sqlstate 'ZX060' then null;when others then get stacked diagnostics err=message_text;rep:=jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,150));end;
return rep;
exception when lock_not_available then return jsonb_build_object('status','BUSY_NO_CHANGES');end $function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.recover_offday_in_r126(text,date,boolean) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION ta_uta_prod_private.discover_offday_in_r126(p_limit integer DEFAULT 2,p_shape text DEFAULT 'ALL') RETURNS TABLE(emp_code text,work_date date,side text,shape text,ci timestamp,co timestamp) LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $function$
WITH p AS MATERIALIZED (SELECT (statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date today),
 verified AS MATERIALIZED (SELECT v.* FROM p CROSS JOIN LATERAL ta_uta_prod_private.r93_verified_exports(greatest(date '2026-12-02',p.today-62)-1,p.today-1) v),
 days AS MATERIALIZED (SELECT g.d::date d FROM p CROSS JOIN LATERAL generate_series(greatest(date '2026-12-02',p.today-62),p.today-2,interval '1 day') g(d)
 JOIN public.ta_system_periods sp ON sp.period_month=date_trunc('month',g.d)::date AND sp.schedule_open AND sp.certification_open AND sp.schedule_edit_deadline>=p.today AND sp.attendance_certify_deadline>=p.today
 WHERE (SELECT count(*) FROM verified v WHERE v.export_day BETWEEN g.d::date-1 AND g.d::date+2)=4),
 w AS MATERIALIZED (SELECT w.emp_code,w.work_date,w.last_changed_capture_at,(w.event_evidence->'texttime_reconcile_r30c'->>'observed_first')::timestamp ci,(w.event_evidence->'texttime_reconcile_r30c'->>'observed_last')::timestamp co,w.work_date+time '08:30' ps,w.work_date+CASE WHEN w.event_evidence->'texttime_reconcile_r30c'->>'effective_shift'='STD' THEN time '18:00' ELSE time '17:30' END pe
 FROM ta_uta_prod_private.reprocessing_worklist_r1 w JOIN days dy ON dy.d=w.work_date
 WHERE w.event_evidence->'texttime_reconcile_r30c'->>'discovery_version'='R45_RAW_FIRST' AND w.event_evidence->'texttime_reconcile_r30c'->>'effective_shift' IN('S043','STD') AND w.event_evidence->'texttime_reconcile_r30c'->>'expected_day'='0' AND w.event_evidence->'texttime_reconcile_r30c'->>'observed_punch_count'='2'),
 h AS MATERIALIZED (SELECT w.*,CASE WHEN ci BETWEEN ps-interval '3 hours' AND ps+interval '3 hours' AND (co>pe+interval '3 hours' OR (co BETWEEN ps-interval '3 hours' AND ps+interval '3 hours' AND co-ci<=interval '60 seconds')) THEN 'IN' WHEN co BETWEEN pe-interval '3 hours' AND pe+interval '3 hours' AND (ci<ps-interval '3 hours' OR (ci BETWEEN pe-interval '3 hours' AND pe+interval '3 hours' AND co-ci<=interval '60 seconds')) THEN 'OUT' END side,
 case when ci BETWEEN ps-interval '3 hours' AND ps+interval '3 hours' AND co BETWEEN ps-interval '3 hours' AND ps+interval '3 hours' OR ci BETWEEN pe-interval '3 hours' AND pe+interval '3 hours' AND co BETWEEN pe-interval '3 hours' AND pe+interval '3 hours' THEN 'SAME_SIDE' ELSE 'OUTSIDE' END shape FROM w WHERE ci<co AND ci::date=work_date AND co::date=work_date)
 SELECT h.emp_code,h.work_date,h.side,h.shape,h.ci,h.co FROM h
 WHERE h.side='IN'
 AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r46_natural_off_audit a WHERE a.emp_code=h.emp_code AND a.work_date=h.work_date AND (a.status<>'HOLD' OR (coalesce((a.detail->'r126_attempt'->>'at')::timestamptz,'-infinity')>statement_timestamp()-interval '6 hours' AND h.last_changed_capture_at<=coalesce((a.detail->'r126_attempt'->>'at')::timestamptz,'-infinity'))))
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=h.emp_code AND a.work_date=h.work_date AND (a.locked_at IS NOT NULL OR a.confirmed_at IS NOT NULL OR (a.first_in IS NOT NULL AND a.last_out IS NOT NULL)))
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_certifications r WHERE r.emp_code=h.emp_code AND r.work_date BETWEEN h.work_date-2 AND h.work_date+2)
 AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts r WHERE r.emp_code=h.emp_code AND r.punch_date BETWEEN h.work_date-1 AND h.work_date+2)
 AND NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=h.emp_code AND g.work_date BETWEEN h.work_date-1 AND h.work_date+2 AND g.status IS DISTINCT FROM 'PROCESSED')
 AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=h.emp_code AND l.inout_date=h.work_date) AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r60_single_in_audit a WHERE a.emp_code=h.emp_code AND a.work_date=h.work_date) AND exists(select 1 from public.ta_resolve_employee_work_pattern_v651(h.emp_code,h.work_date) p where extract(dow from h.work_date)::int=any(p.weekly_off_dows)) AND NOT EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date=h.work_date) AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=h.emp_code AND a.work_date=h.work_date) AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_calculations a WHERE a.emp_code=h.emp_code AND a.work_date=h.work_date) AND current_user='postgres' AND p_limit between 1 and 4 AND p_shape IN('ALL',h.shape)
 ORDER BY (EXISTS(SELECT 1 FROM ta_uta_prod_private.r46_natural_off_audit a WHERE a.emp_code=h.emp_code AND a.work_date=h.work_date AND a.status='HOLD')) DESC,h.work_date DESC,h.emp_code LIMIT greatest(0,least(coalesce(p_limit,0),4))
$function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.discover_offday_in_r126(integer,text) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.run_offday_in_r126(p_limit integer DEFAULT 2,p_preview boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $function$
DECLARE k record;r jsonb;v jsonb;g jsonb;t timestamptz:=clock_timestamp();n int:=0;attempted int:=0;held int:=0;passed int:=0;stats jsonb:='{}';s text;
BEGIN
IF current_user<>'postgres' OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 2 OR p_preview IS NULL THEN RAISE EXCEPTION 'R126_OWNER_LIMIT';END IF;
IF (t AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time '20:45' AND time '21:40' THEN RETURN jsonb_build_object('status','YIELD_IMPORT_WINDOW');END IF;
IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.recover_offday_in_r126(text,date,boolean)'::regprocedure)) IS DISTINCT FROM '3fd4e77140cc6cceb0a9c6d02defd39c' OR ta_uta_prod_private.assert_baseline_r1()<>14 THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
FOR k IN SELECT * FROM ta_uta_prod_private.discover_offday_in_r126(p_limit,'ALL') LOOP
 EXIT WHEN clock_timestamp()-t>interval '18 seconds';
 BEGIN
 r:=ta_uta_prod_private.recover_offday_in_r126(k.emp_code,k.work_date,true);v:=r;
 IF r->>'status'='PREVIEW_ROLLED_BACK' THEN
 IF r->>'independent_postcheck' IS DISTINCT FROM 'true' OR r->'evidence'->>'side' IS DISTINCT FROM 'IN' OR (r->'evidence'->>'stamp')::timestamp IS DISTINCT FROM k.ci OR (r->'evidence'->>'excluded_stamp')::timestamp IS DISTINCT FROM k.co THEN RAISE EXCEPTION 'R126_PREVIEW_PARITY';END IF;
 IF NOT p_preview THEN
 v:=ta_uta_prod_private.recover_offday_in_r126(k.emp_code,k.work_date,false);
 IF v->>'status'='COMMITTED' AND (v->>'independent_postcheck' IS DISTINCT FROM 'true' OR v->'evidence' IS DISTINCT FROM r->'evidence' OR v->>'target_hash' IS DISTINCT FROM r->>'target_hash') THEN RAISE EXCEPTION 'R126_COMMIT_PARITY';END IF;
 END IF;END IF;
 EXCEPTION WHEN OTHERS THEN v:=jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(SQLERRM,140),'sqlstate',SQLSTATE);END;
 s:=coalesce(v->>'status','UNKNOWN');attempted:=attempted+1;
 stats:=jsonb_set(stats,ARRAY[s],to_jsonb(coalesce((stats->>s)::int,0)+1),true);
 IF s='COMMITTED' THEN n:=n+1;ELSIF s='PREVIEW_ROLLED_BACK' THEN passed:=passed+1;
 ELSIF s IN('BUSY','BUSY_NO_CHANGES','YIELD_WORKER','HOLD_SHARED_POSTCHECK','STOP_R126_BASELINE','STOP_BASELINE_CHANGED') THEN RETURN v||jsonb_build_object('attempted',attempted,'recovered',n,'routes',stats);
 ELSE held:=held+1;
 IF NOT p_preview THEN
 INSERT INTO ta_uta_prod_private.r46_natural_off_audit(emp_code,work_date,status,detail) VALUES(k.emp_code,k.work_date,'HOLD',jsonb_build_object('status','HOLD_R126_REVIEW','recovery_lane','R126_AUTO_REVIEW','r126_attempt',jsonb_build_object('at',clock_timestamp(),'result',v)))
 ON CONFLICT(emp_code,work_date) DO UPDATE SET detail=r46_natural_off_audit.detail||jsonb_build_object('r126_attempt',jsonb_build_object('at',clock_timestamp(),'result',v)) WHERE r46_natural_off_audit.status='HOLD';END IF;
 END IF;
END LOOP;
RETURN jsonb_build_object('status',case when n>0 then 'BATCH_COMMITTED' when p_preview then 'PREVIEW_COMPLETE' else 'SCAN_COMPLETE' end,'attempted',attempted,'recovered',n,'held',held,'preview_passed',passed,'routes',stats,'runtime_ms',round(extract(epoch from clock_timestamp()-t)*1000,1));
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END
$function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.run_offday_in_r126(integer,boolean) FROM PUBLIC,anon,authenticated,service_role;


CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_supplemental_recovery_r126()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $function$
DECLARE t timestamptz:=clock_timestamp(); lt timestamp:=t AT TIME ZONE 'Asia/Bangkok'; m int:=extract(minute from lt); h int:=extract(hour from lt); r jsonb;
BEGIN
IF current_user<>'postgres' THEN RAISE EXCEPTION 'R126_OWNER';END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r125()'::regprocedure)) IS DISTINCT FROM '5af13158c6f08674644464f1dcec523e' OR md5(pg_get_functiondef('ta_uta_prod_private.run_offday_in_r126(integer,boolean)'::regprocedure)) IS DISTINCT FROM 'fbe1303ca403677987b90589cc8ee573' OR md5(pg_get_functiondef('ta_uta_prod_private.discover_offday_in_r126(integer,text)'::regprocedure)) IS DISTINCT FROM 'ed1716d7910df5e556eae9fe72ec1090' THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
-- Rotate a single slot per hour; preserve R124/R125 all other slots. Idle fallback.
IF NOT ((m=21 AND h%2=1) OR (m=51 AND h%2=0)) THEN RETURN ta_uta_prod_private.tick_supplemental_recovery_r125();END IF;
r:=ta_uta_prod_private.run_offday_in_r126(2,false);
IF r->>'status'='SCAN_COMPLETE' AND r->>'attempted'='0' AND clock_timestamp()-t<interval '5 seconds' THEN RETURN ta_uta_prod_private.tick_supplemental_recovery_r125()||jsonb_build_object('r126_idle',r);END IF;
RETURN r||jsonb_build_object('router','R126');
END
$function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_supplemental_recovery_r126() FROM PUBLIC,anon,authenticated,service_role;
DO $block$
DECLARE j record;
BEGIN
SELECT jobid,schedule,command,active,username INTO STRICT j FROM cron.job WHERE jobname='timeclock_r99_verified_raw_workday_10min';
IF j.schedule IS DISTINCT FROM '1,11,21,31,41,51 * * * *' OR j.command IS DISTINCT FROM 'SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(4); SELECT ta_uta_prod_private.tick_supplemental_recovery_r125();' OR j.active IS DISTINCT FROM true OR j.username IS DISTINCT FROM 'postgres' THEN RAISE EXCEPTION 'R126_CRON_BASELINE_CHANGED';END IF;
PERFORM cron.alter_job(j.jobid,command:='SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(4); SELECT ta_uta_prod_private.tick_supplemental_recovery_r126();');
END $block$;
