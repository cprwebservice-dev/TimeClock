-- R131: canonical R30I pair recovery for ABSENT due to >=30 min lateness, retaining actual time and metrics.
-- Preview rolls back all changes, including worker activity. Actual writes require enabled Recovery and shared gate.
-- Four Production preview cases passed on 2026-12-20. No final certification or protected data overrides.
CREATE OR REPLACE FUNCTION ta_uta_prod_private.recover_absent_night_r131(p_emp text, p_day date, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
declare e text:=public.normalize_emp_code(p_emp);d date:=p_day;r jsonb;j jsonb;v jsonb;rep jsonb;h text;ch text;ps timestamp;pe timestamp;st text;msg text; prev jsonb;nxt jsonb;prev_after jsonb;nxt_after jsonb; ci timestamp;co timestamp; nd date; old_state jsonb; new_state jsonb; third jsonb; target jsonb; g jsonb; late numeric; paid numeric; ot numeric; reg numeric;
begin
if current_user<>'postgres' or p_preview is null then raise exception 'R75_OWNER';end if;
if d is null or d<date '2026-12-02' or d>least(date '2026-12-30',(now() at time zone 'Asia/Bangkok')::date-3) then return jsonb_build_object('status','HOLD_DATE');end if;
if not pg_try_advisory_xact_lock(616,1606) or not pg_try_advisory_xact_lock(616,1601) then return jsonb_build_object('status','BUSY_NO_CHANGES');end if;
if ta_uta_prod_private.assert_baseline_r1()<>14 or md5(pg_get_functiondef('ta_uta_prod_private.recover_night_pair_r30i(text,date)'::regprocedure))<>'6d13cdeb9dd64167574993bba75ab115' or md5(pg_get_functiondef('ta_uta_prod_private.review_batch_r30h(text[],date)'::regprocedure))<>'d9be9e69b9b6d6d2b3119b2d8c51089e' then return jsonb_build_object('status','STOP_BASELINE_CHANGED','baseline',ta_uta_prod_private.assert_baseline_r1(),'night_hash',md5(pg_get_functiondef('ta_uta_prod_private.recover_night_pair_r30i(text,date)'::regprocedure)),'review_hash',md5(pg_get_functiondef('ta_uta_prod_private.review_batch_r30h(text[],date)'::regprocedure)),'search_path',current_setting('search_path'));end if;
if (clock_timestamp() at time zone 'Asia/Bangkok')::time between time '20:45' and time '21:40' or exists(select 1 from ta_uta_prod_private.r75b_night_audit a where a.emp_code=e and a.work_date=d and a.status<>'HOLD') or not exists(select 1 from public.ta_pattern_gi_control_v616gi where id=1 and is_enabled and daily_limit-day_handled>=100) or not exists(select 1 from public.ta_pattern_gf_control_v616gf where id=1 and is_enabled and max_total_steps-handled_steps>=100) or (not p_preview and not exists(select 1 from ta_uta_prod_private.r44b4_control where singleton and enabled)) or exists(select 1 from public.ta_texttime_auto_queue_v616gm06b where status<>'COMPLETED') or exists(select 1 from public.ta_attendance_rebuild_tasks where status='RUNNING') then return jsonb_build_object('status','YIELD_WORKER');end if;
lock table public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.reprocessing_review_r1,ta_uta_prod_private.r75b_night_audit in share row exclusive mode nowait;
lock table public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,ta_uta_prod_private.reprocessing_worklist_r1,ta_uta_prod_private.r90_csv_endpoint_receipts in share mode nowait;
if md5(pg_get_functiondef('public._ta_pattern_gi_tick_v616gi()'::regprocedure)) is distinct from '25473708c26daac1f2c8b2a67c0a9f01' or md5(pg_get_functiondef('ta_uta_prod_private.shared_postcheck_r70()'::regprocedure)) is distinct from 'e9cf61bb910c38bd8fbe2f4d371fdf93' or md5(pg_get_functiondef('ta_uta_prod_private.business_snapshot_r46(text,date)'::regprocedure)) is distinct from 'bfa6280fb1cad12863dd6fe5a7e32610' then return jsonb_build_object('status','STOP_BASELINE_CHANGED');end if;
if not p_preview then g:=ta_uta_prod_private.shared_postcheck_r70();if g->>'status' is distinct from 'POSTCHECK_OK' then return g;end if;end if;
if not exists (select 1 from ta_uta_prod_private.reprocessing_worklist_r1 w join ta_uta_prod_private.reprocessing_review_r1 rr using(emp_code,work_date) where w.emp_code=e and w.work_date=d and w.event_evidence->'texttime_reconcile_r30c'->>'refresh_version'='R76_LATE_RAW_REFRESH' and w.event_capture_token=rr.event_capture_token and rr.review_route='REVIEW_PAIR_MISSING_LOGS' and rr.evidence->'route_result'->'evaluation'->>'candidate_status'='ABSENT') then return jsonb_build_object('status','HOLD_NOT_LATE_ABSENT');end if;
if exists(select 1 from ta_uta_prod_private.r90_csv_endpoint_receipts csv where csv.emp_code=e and csv.punch_date between d-1 and d+2) or exists(select 1 from public.ta_attendance_certifications a where a.emp_code=e and a.work_date between d-1 and d+2) or exists(select 1 from public.ta_time_correction_requests a where a.emp_code=e and a.work_date between d-1 and d+2) or exists(select 1 from generate_series(-1,2) g(i) where public._ta_missing_punch_hold_r28b(e,d+g.i) is distinct from true) or (not (not exists(select 1 from public.attendance_workday a where a.emp_code=e and a.work_date=d) and not exists(select 1 from public.ta_attendance_calculations a where a.emp_code=e and a.work_date=d) and not exists(select 1 from public.ta_attendance_segment_results a where a.emp_code=e and a.work_date=d)) and ((select count(*) from public.attendance_workday a join public.ta_attendance_calculations c using(emp_code,work_date) where a.emp_code=e and a.work_date=d and a.first_in is null and a.last_out is null and a.actual_in_at is null and a.actual_out_at is null and a.source_in_date is null and a.source_out_date is null and a.locked_at is null and a.confirmed_at is null and c.expected_day=1 and c.day_type='WORKDAY' and c.calculation_status='COVERAGE_UNKNOWN' and c.paid_work_minutes=0 and c.payable_minutes=0 and c.actual_elapsed_minutes=0 and c.absence_minutes=0 and c.absence_reason is null and c.certificate_id is null and c.time_correction_request_id is null and c.leave_request_id is null and c.segment_count=1 and c.planned_start_at=d+time '19:30' and c.planned_end_at in(d+1+time '04:30',d+1+time '05:00'))<>1
or (select count(*) from public.ta_attendance_segment_results s where s.emp_code=e and s.work_date=d)<>1
or not exists(select 1 from public.ta_attendance_segment_results s where s.emp_code=e and s.work_date=d and s.segment_type='WORK' and s.actual_start_at is null and s.actual_end_at is null and s.actual_overlap_minutes=0)))
or exists(select 1 from public.attendance_workday a where a.emp_code=e and a.work_date between d-1 and d+2 and (a.confirmed_at is not null or a.locked_at is not null))
or exists(select 1 from public.ta_attendance_calculations c where c.emp_code=e and c.work_date between d-1 and d+2 and (c.certificate_id is not null or c.time_correction_request_id is not null or c.leave_request_id is not null))
or exists(select 1 from public.ta_leave_requests l join public.ta_leave_request_days ld on ld.request_id=l.id where l.emp_code=e and ld.leave_date between d-1 and d+2)
or exists(select 1 from public.ta_master_schedule_outbox_m02j m where m.emp_code=e and m.work_date between d-1 and d+2 and m.dispatched_at is null)
or exists(select 1 from public.ta_time_csv_import_batches b where b.status='PROCESSING') or exists(select 1 from public.ta_comp_off_credits a where a.emp_code=e and a.earned_from_date between d-1 and d+2) or exists(select 1 from public.ta_pattern_gf_punch_days_v616gf a where a.emp_code=e and a.work_date between d-1 and d+2 and (a.status<>'PROCESSED' or a.processed_source_at<a.last_source_at or a.processed_source_at is null)) then return jsonb_build_object('status','HOLD_CONTEXT');end if;
begin
r:=ta_uta_prod_private.review_batch_r30h(array[e],d);
if r->'routes'->>'REVIEW_PAIR_MISSING_LOGS' is distinct from '1' then rep:=jsonb_build_object('status','HOLD_REVIEW','review',r);raise exception using errcode='ZX075',message='ROLLBACK';end if;
select evidence into strict j from ta_uta_prod_private.reprocessing_review_r1 where emp_code=e and work_date=d;
if j->'route_result'->'evaluation'->>'candidate_status' is distinct from 'ABSENT' then raise exception 'R131_FRESH_REVIEW_CHANGED';end if;
ps:=(j->'matcher_target'->>'starts')::timestamp;pe:=(j->'matcher_target'->>'ends')::timestamp;
if j->'context'->1->>'shift_code' not in('S134','S135') or ps::time<>time '19:30' or pe::time not in(time '04:30',time '05:00') or exists(select 1 from public.time_logs l where public.normalize_emp_code(l.emp_code)=e and l.inout_date+l.inout_time between ps-interval '6 hours' and pe+interval '8 hours') then rep:=jsonb_build_object('status','HOLD_NIGHT_CONTEXT');raise exception using errcode='ZX075',message='ROLLBACK';end if;
prev:=ta_uta_prod_private.business_snapshot_r46(e,d-1)-'logs';nxt:=ta_uta_prod_private.business_snapshot_r46(e,d+1)-'logs';
ci:=(j->'matcher_target'->>'actual_in')::timestamp;co:=(j->'matcher_target'->>'actual_out')::timestamp;
late:=round(extract(epoch from(ci-ps))/60,2);ot:=round(extract(epoch from(co-pe))/60,2);paid:=round(extract(epoch from(co-ci))/60-60,2);reg:=round(paid-greatest(0,extract(epoch from(co-pe))/60),2);if late<30 or co<pe or ci>ps+interval '3 hours' or co>pe+interval '3 hours' or co-ci<interval '5 hours' or reg<=0 then raise exception 'R131_UNSUPPORTED_TIMES';end if;
third:=ta_uta_prod_private.business_snapshot_r46(e,d+2);
h:=public._ta_pattern_ge_neighbor_hash_v616ge(e,d);
select md5(coalesce(jsonb_agg(to_jsonb(c) order by c.id)::text,'[]')) into ch from public.ta_comp_off_credits c;
v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,array[e]);
if v->>'recalculated' is distinct from 'true' or not exists(select 1 from public.attendance_workday a join public.ta_attendance_calculations c using(emp_code,work_date) where a.emp_code=e and a.work_date=d and a.first_in is null and a.last_out is null and a.locked_at is null and c.expected_day=1 and c.calculation_status='COVERAGE_UNKNOWN' and c.paid_work_minutes=0 and c.absence_minutes=0 and c.planned_start_at=ps and c.planned_end_at=pe) or public._ta_pattern_ge_neighbor_hash_v616ge(e,d) is distinct from h or (select md5(coalesce(jsonb_agg(to_jsonb(c) order by c.id)::text,'[]')) from public.ta_comp_off_credits c) is distinct from ch then
rep:=jsonb_build_object('status','HOLD_SEED_PARITY','rebuild',v->>'recalculated','planned_start',ps,'planned_end',pe,'calc',(select jsonb_build_object('status',c.calculation_status,'start',c.planned_start_at,'end',c.planned_end_at,'expected',c.expected_day,'paid',c.paid_work_minutes,'absence',c.absence_minutes) from public.ta_attendance_calculations c where c.emp_code=e and c.work_date=d));raise exception using errcode='ZX075',message='ROLLBACK';end if;
r:=ta_uta_prod_private.recover_night_pair_r30i(e,d);
if r->>'status' is distinct from 'RECOVERED' then rep:=jsonb_build_object('status','HOLD_WRITER','writer',r);raise exception using errcode='ZX075',message='ROLLBACK';end if;
foreach nd in array array[d-1,d+1] loop
old_state:=case when nd=d-1 then prev else nxt end;
v:=public._ta_rebuild_recalculate_schedule_v616ba(nd,nd,array[e]);
new_state:=ta_uta_prod_private.business_snapshot_r46(e,nd)-'logs';
if v->>'recalculated' is distinct from 'true' or (old_state is distinct from new_state and not (old_state=jsonb_build_object('workday','[]'::jsonb,'calc','[]'::jsonb,'segments','[]'::jsonb) and exists(select 1 from public.attendance_workday a join public.ta_attendance_calculations c using(emp_code,work_date) where a.emp_code=e and a.work_date=nd and a.first_in is null and a.last_out is null and a.actual_in_at is null and a.actual_out_at is null and a.locked_at is null and c.expected_day=1 and c.calculation_status='COVERAGE_UNKNOWN' and c.paid_work_minutes=0 and c.absence_minutes=0 and c.comp_off_earned=false))) then rep:=jsonb_build_object('status','HOLD_NEIGHBOR_PARITY','neighbor',nd,'recalculated',v->>'recalculated','new_calc',(select jsonb_build_object('status',c.calculation_status,'paid',c.paid_work_minutes,'absence',c.absence_minutes) from public.ta_attendance_calculations c where c.emp_code=e and c.work_date=nd));raise exception using errcode='ZX075',message='ROLLBACK';end if;
end loop;
v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,array[e]);
if v->>'recalculated' is distinct from 'true' or not exists(select 1 from public.attendance_workday a join public.ta_attendance_calculations c using(emp_code,work_date) where a.emp_code=e and a.work_date=d and a.source_in_date+a.first_in=ci and a.source_out_date+a.last_out=co and c.expected_day=1 and c.regular_minutes=(r->>'regular_minutes')::numeric and c.overtime_minutes=(r->>'overtime_minutes')::numeric and c.calculation_status='ABSENT' and c.absence_minutes=late and c.late_minutes=late and c.absence_reason is null and abs(c.regular_minutes-reg)<=0.01 and abs(c.overtime_minutes-ot)<=0.01 and c.paid_work_minutes=paid) or (select md5(coalesce(jsonb_agg(to_jsonb(c) order by c.id)::text,'[]')) from public.ta_comp_off_credits c) is distinct from ch then rep:=jsonb_build_object('status','HOLD_FINAL_TARGET_PARITY');raise exception using errcode='ZX075',message='ROLLBACK';end if;
prev_after:=ta_uta_prod_private.business_snapshot_r46(e,d-1);nxt_after:=ta_uta_prod_private.business_snapshot_r46(e,d+1);target:=ta_uta_prod_private.business_snapshot_r46(e,d);
g:=public._ta_pattern_gi_tick_v616gi();
if g->>'status' is distinct from 'PROCESSED_BATCH' or (g->>'processed_in_tick')::int is distinct from 3 or (g->'schedule_dispatch'->>'dispatched')::int is distinct from 0 or (g->'schedule_dispatch'->>'pattern_dispatched')::int is distinct from 0 then raise exception 'R131_WORKER_SCOPE %/%',g->>'status',g->>'processed_in_tick';end if;
if target is distinct from ta_uta_prod_private.business_snapshot_r46(e,d) or prev_after is distinct from ta_uta_prod_private.business_snapshot_r46(e,d-1) or nxt_after is distinct from ta_uta_prod_private.business_snapshot_r46(e,d+1) or third is distinct from ta_uta_prod_private.business_snapshot_r46(e,d+2) or (select md5(coalesce(jsonb_agg(to_jsonb(c) order by c.id)::text,'[]')) from public.ta_comp_off_credits c) is distinct from ch
or (select count(*) from public.ta_pattern_gf_punch_days_v616gf g2 where g2.emp_code=e and g2.work_date between d-1 and d+1 and g2.status='PROCESSED' and g2.processed_source_at>=g2.last_source_at)<>3
or (select count(*) from public.time_logs l where l.emp_code=e and l.raw_data->>'work_date'=d::text and l.source_file='TEXTTIME_R30F_RECOVERY' and ((l.normalized_mode='IN' and l.inout_date+l.inout_time=ci and 'TEXTTIME:'||(l.raw_data->>'batch_id')||':'||(l.raw_data->>'raw_punch_id')=j->'matcher_target'->'in_source_ids'->>0) or (l.normalized_mode='OUT' and l.inout_date+l.inout_time=co and 'TEXTTIME:'||(l.raw_data->>'batch_id')||':'||(l.raw_data->>'raw_punch_id')=j->'matcher_target'->'out_source_ids'->>0)))<>2
then raise exception 'R131_INDEPENDENT_POSTCHECK';end if;
rep:=jsonb_build_object('independent_postcheck',true,'worker_keys',3,'absence_minutes',late,'paid_minutes',paid,'regular_minutes',reg,'overtime_minutes',ot,'calculation_status','ABSENT','source_coverage_verified',false,'finalization_authorized',false,'status',case when p_preview then 'PREVIEW_ROLLED_BACK' else 'COMMITTED' end,'seed_pass',true,'recovery_lane','R131_ABSENT_NIGHT','writer',r,'in',ci,'out',co,'neighbor_parity',true,'previous_hash',jsonb_hash_extended(ta_uta_prod_private.business_snapshot_r46(e,d-1)-'logs',0)::text,'next_hash',jsonb_hash_extended(ta_uta_prod_private.business_snapshot_r46(e,d+1)-'logs',0)::text,'committed_changes',case when p_preview then 0 else 1 end,'target_hash',jsonb_hash_extended(ta_uta_prod_private.business_snapshot_r46(e,d)-'logs',0)::text,'credit_hash',(select md5(coalesce(jsonb_agg(to_jsonb(c) order by c.id)::text,'[]')) from public.ta_comp_off_credits c where c.emp_code=e));
if p_preview then raise exception using errcode='ZX075',message='ROLLBACK';end if;
insert into ta_uta_prod_private.r75b_night_audit(emp_code,work_date,status,detail,verified_at) values(e,d,'VERIFIED',rep,clock_timestamp()) on conflict(emp_code,work_date) do update set status=excluded.status,detail=excluded.detail,attempted_at=clock_timestamp(),verified_at=excluded.verified_at where r75b_night_audit.status='HOLD';
if not found then raise exception 'R75B_AUDIT_CONFLICT';end if;return rep;
exception when sqlstate 'ZX075' then return rep;when others then get stacked diagnostics st=returned_sqlstate,msg=message_text;return jsonb_build_object('status','HOLD_ROLLED_BACK','sqlstate',st,'reason',left(msg,150),'committed_changes',0);end;
exception when lock_not_available then return jsonb_build_object('status','BUSY_NO_CHANGES');
end $function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.recover_absent_night_r131(text,date,boolean) FROM PUBLIC,anon,authenticated,service_role;


CREATE OR REPLACE FUNCTION ta_uta_prod_private.discover_absent_night_r131(p_limit integer DEFAULT 1)
 RETURNS TABLE(emp_code text, work_date date, ci timestamp without time zone, co timestamp without time zone, has_blank boolean)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
SELECT w.emp_code,w.work_date,(r.evidence->'matcher_target'->>'actual_in')::timestamp,(r.evidence->'matcher_target'->>'actual_out')::timestamp,a.emp_code IS NOT NULL
FROM ta_uta_prod_private.reprocessing_worklist_r1 w JOIN ta_uta_prod_private.reprocessing_review_r1 r USING(emp_code,work_date)
LEFT JOIN public.attendance_workday a USING(emp_code,work_date) LEFT JOIN public.ta_attendance_calculations c USING(emp_code,work_date)
WHERE w.work_date BETWEEN greatest(date '2026-12-02',(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-62) AND (statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-3
AND w.event_evidence->'texttime_reconcile_r30c'->>'refresh_version'='R76_LATE_RAW_REFRESH'
AND w.event_evidence->'texttime_reconcile_r30c'->>'effective_shift' IN('S134','S135')
AND w.event_capture_token=r.event_capture_token AND r.review_route='REVIEW_PAIR_MISSING_LOGS'
AND r.evidence->'route_result'->'evaluation'->>'candidate_status' ='ABSENT'
AND r.evidence->'matcher_target'->>'endpoint_shape'='PAIR' AND r.evidence->'matcher_target'->'review_reasons'='[]'::jsonb
AND r.evidence->>'in_n'='1' AND r.evidence->>'out_n'='1' AND r.evidence->>'window_log_n'='0'
AND r.evidence->>'write_authorized'='false'
AND coalesce((r.evidence->'matcher_target'->>'actual_in')::timestamp,(w.work_date-1)::timestamp)>=w.work_date+time '20:00'
AND (r.evidence->'matcher_target'->>'actual_in')::timestamp <=w.work_date+time '22:30'
AND (r.evidence->'matcher_target'->>'actual_out')::timestamp BETWEEN w.work_date+1+CASE WHEN w.event_evidence->'texttime_reconcile_r30c'->>'effective_shift'='S135' THEN time '04:30' ELSE time '05:00' END AND w.work_date+1+CASE WHEN w.event_evidence->'texttime_reconcile_r30c'->>'effective_shift'='S135' THEN time '07:30' ELSE time '08:00' END
AND ((a.emp_code IS NULL AND c.emp_code IS NULL) OR (a.shift_code IN('S134','S135') AND a.first_in IS NULL AND a.last_out IS NULL AND a.actual_in_at IS NULL AND a.actual_out_at IS NULL AND a.confirmed_at IS NULL AND a.locked_at IS NULL AND c.calculation_status='COVERAGE_UNKNOWN' AND c.paid_work_minutes=0 AND c.absence_minutes=0 AND c.segment_count=1))
AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r75b_night_audit x WHERE x.emp_code=w.emp_code AND x.work_date=w.work_date AND (x.status<>'HOLD' OR x.attempted_at>statement_timestamp()-interval '6 hours'))
AND NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=w.emp_code AND g.work_date BETWEEN w.work_date-1 AND w.work_date+2 AND (g.status<>'PROCESSED' OR g.processed_source_at IS NULL OR g.processed_source_at<g.last_source_at))
AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts x WHERE x.emp_code=w.emp_code AND x.punch_date BETWEEN w.work_date-1 AND w.work_date+2)
ORDER BY w.work_date DESC,w.emp_code LIMIT greatest(0,least(p_limit,20))
$function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.discover_absent_night_r131(integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION ta_uta_prod_private.run_absent_night_r131(p_preview boolean DEFAULT true) RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE k record; r jsonb; v jsonb; st text;
BEGIN
IF current_user<>'postgres' OR p_preview IS NULL THEN RAISE EXCEPTION 'R131_OWNER';END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.discover_absent_night_r131(integer)'::regprocedure)) IS DISTINCT FROM '3f05938a21b9a3a7be2ecbc95dc9eec8' OR md5(pg_get_functiondef('ta_uta_prod_private.recover_absent_night_r131(text,date,boolean)'::regprocedure)) IS DISTINCT FROM '300dd39223dd9293a3d3ce2781d79ab5' OR ta_uta_prod_private.assert_baseline_r1()<>14 THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
IF (clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time '20:45' AND time '21:40' THEN RETURN jsonb_build_object('status','YIELD_IMPORT_WINDOW');END IF;
IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
IF NOT p_preview AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND enabled) THEN RETURN jsonb_build_object('status','YIELD_WORKER','attempted',0);END IF;
SELECT * INTO k FROM ta_uta_prod_private.discover_absent_night_r131(1);
IF NOT FOUND THEN RETURN jsonb_build_object('status','SCAN_COMPLETE','attempted',0,'recovered',0);END IF;
BEGIN
r:=ta_uta_prod_private.recover_absent_night_r131(k.emp_code,k.work_date,true);v:=r;
IF r->>'status'='PREVIEW_ROLLED_BACK' THEN
 IF (r->>'in')::timestamp IS DISTINCT FROM k.ci OR (r->>'out')::timestamp IS DISTINCT FROM k.co OR r->>'calculation_status' IS DISTINCT FROM 'ABSENT' OR (r->>'absence_minutes')::numeric<30 OR r->>'independent_postcheck' IS DISTINCT FROM 'true' OR r->>'worker_keys' IS DISTINCT FROM '3' OR r->>'finalization_authorized' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'R131_PREVIEW_PARITY';END IF;
 IF NOT p_preview THEN
 v:=ta_uta_prod_private.recover_absent_night_r131(k.emp_code,k.work_date,false);
 IF v->>'status'='COMMITTED' AND ((v-array['status','committed_changes']) IS DISTINCT FROM (r-array['status','committed_changes']) OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r75b_night_audit a WHERE a.emp_code=k.emp_code AND a.work_date=k.work_date AND a.status='VERIFIED' AND a.detail=v)) THEN RAISE EXCEPTION 'R131_COMMIT_PARITY';END IF;
 END IF;
END IF;
EXCEPTION WHEN OTHERS THEN v:=jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(SQLERRM,140),'sqlstate',SQLSTATE);END;
st:=coalesce(v->>'status','UNKNOWN');
IF st='COMMITTED' THEN RETURN jsonb_build_object('status','BATCH_COMMITTED','attempted',1,'recovered',1,'verified',1);
ELSIF st='PREVIEW_ROLLED_BACK' OR st IN('BUSY','BUSY_NO_CHANGES','YIELD_WORKER','STOP_BASELINE_CHANGED','WAITING_POSTCHECK','STOP_POSTCHECK_FAILED','HOLD_OTHER_AUDIT') THEN RETURN v||jsonb_build_object('attempted',1);
ELSIF st='HOLD_ROLLED_BACK' AND coalesce(v->>'reason','') LIKE 'R131_WORKER_SCOPE%' THEN RETURN jsonb_build_object('status','YIELD_WORKER_SCOPE','attempted',1,'recovered',0);
END IF;
IF NOT p_preview THEN
 INSERT INTO ta_uta_prod_private.r75b_night_audit(emp_code,work_date,status,detail) VALUES(k.emp_code,k.work_date,'HOLD',jsonb_build_object('status',st,'recovery_lane','R131_ABSENT_NIGHT_REVIEW','r131_attempt',jsonb_build_object('at',clock_timestamp(),'result',v)))
 ON CONFLICT(emp_code,work_date) DO UPDATE SET attempted_at=clock_timestamp(),detail=r75b_night_audit.detail||jsonb_build_object('r131_attempt',jsonb_build_object('at',clock_timestamp(),'result',v)) WHERE r75b_night_audit.status='HOLD';
END IF;
RETURN jsonb_build_object('status','SCAN_COMPLETE','attempted',1,'held',1,'recovered',0,'reason',st);
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.run_absent_night_r131(boolean) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_recovery_r131() RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $fn$
DECLARE t timestamptz:=clock_timestamp();lt timestamp:=t AT TIME ZONE 'Asia/Bangkok';r jsonb;
BEGIN
IF current_user<>'postgres' THEN RAISE EXCEPTION 'R131_OWNER';END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.tick_recovery_r130c()'::regprocedure)) IS DISTINCT FROM '89f529f40087f394fdbb666d12ea6877' OR md5(pg_get_functiondef('ta_uta_prod_private.run_absent_night_r131(boolean)'::regprocedure)) IS DISTINCT FROM '58ca4e2e202354af565fc9fad8e7b041' THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
IF extract(minute FROM lt)::int IN(6,26,46) AND lt::time NOT BETWEEN time '20:45' AND time '21:40' AND EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND enabled) THEN
 r:=ta_uta_prod_private.run_absent_night_r131(false);
 IF r->>'status' IS DISTINCT FROM 'SCAN_COMPLETE' OR r->>'attempted' IS DISTINCT FROM '0' OR clock_timestamp()-t>interval '5 seconds' THEN RETURN r||jsonb_build_object('router','R131');END IF;
END IF;
RETURN ta_uta_prod_private.tick_recovery_r130c();
END
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_recovery_r131() FROM PUBLIC,anon,authenticated,service_role;
DO $guard$
DECLARE j record;
BEGIN
SELECT * INTO STRICT j FROM cron.job WHERE jobname='timeclock_r44b4_guarded_missing_recovery';
IF NOT j.active OR j.schedule IS DISTINCT FROM '6,9,16,19,26,29,36,39,46,49,56,59 * * * *' OR j.command IS DISTINCT FROM 'SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(2); SELECT ta_uta_prod_private.tick_recovery_r130c();' THEN RAISE EXCEPTION 'R131_CRON_BASELINE';END IF;
PERFORM cron.alter_job(j.jobid,command:='SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(2); SELECT ta_uta_prod_private.tick_recovery_r131();');
END
$guard$;