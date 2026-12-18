-- TimeClock R124 Production installation 2026-12-18.
-- Reuses independently verified R122/R123 canonical arithmetic, with rolling open-period scope.
-- R45_RAW_FIRST worklist hints are revalidated against live exact raw rows and verified exports.
-- Owner-only invoker functions. Preview + commit + independent worker check per employee-day.
-- Preserves protected records, adjacent dates, comp-off, and existing finalization policy.
-- Guard failures preserve existing HOLD detail, with a bounded retry cooldown.
-- Existing R99 cron schedule retained; R100 holiday priority at :11/:41 retained.
-- R124 priority workdays :01/:31; weekly-off :21/:51; idle fallback to original R114.
-- Rollback of orchestration only (keeps recovered attendance): revert the cron command to
-- SET statement_timeout='45s'; SET lock_timeout='1s'; SELECT pg_sleep(4); SELECT ta_uta_prod_private.tick_supplemental_recovery_r114();
-- Do not replay this migration on a project already installed.

CREATE FUNCTION ta_uta_prod_private.verify_s043_pair_r124(e text, d date, j jsonb)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
 SELECT coalesce(current_user='postgres' AND d BETWEEN greatest(date '2026-12-02',(statement_timestamp() at time zone 'Asia/Bangkok')::date-62) AND (statement_timestamp() at time zone 'Asia/Bangkok')::date-2
 AND (j->>'recovery_lane')='R124_S043_PAIR'
 AND (SELECT count(*) FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date=d AND a.is_night_shift IS FALSE AND a.locked_at IS NULL AND a.confirmed_at IS NULL AND a.source_in_date+a.first_in=(j->>'in')::timestamp AND a.source_out_date+a.last_out=(j->>'out')::timestamp)=1
 AND (SELECT count(*) FROM public.ta_attendance_calculations c WHERE c.emp_code=e AND c.work_date=d AND c.expected_day=1 AND c.day_type='WORKDAY' AND c.calculation_status=j->>'calculation_status' AND c.calculation_status IN ('OVERTIME','NORMAL','LATE') AND c.planned_start_at=d+time '08:30' AND c.planned_end_at=d+time '17:30' AND c.paid_work_minutes=(j->>'paid_expected')::numeric AND c.offday_work_minutes=0 AND abs(c.regular_minutes-(j->>'regular_expected')::numeric)<=0.01 AND abs(c.overtime_minutes-(j->>'ot_expected')::numeric)<=0.01 AND c.late_minutes=(j->>'late_expected')::numeric AND c.early_leave_minutes=0 AND c.absence_minutes=0 AND c.break_deducted_minutes=60 AND c.comp_off_earned IS FALSE AND c.certificate_id IS NULL AND c.time_correction_request_id IS NULL AND c.leave_request_id IS NULL)=1
 AND md5((ta_uta_prod_private.business_snapshot_r46(e,d)-'logs')::text)=j->>'target_hash'
 AND md5((ta_uta_prod_private.business_snapshot_r46(e,d-1)-'logs')::text)=j->>'previous_hash'
 AND md5((ta_uta_prod_private.business_snapshot_r46(e,d+1)-'logs')::text)=j->>'next_hash'
 AND md5((ta_uta_prod_private.business_snapshot_r46(e,d+2)-'logs')::text)=j->>'next2_hash'
 AND (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x WHERE x.emp_code=e)=j->>'employee_credit_hash'
 AND (SELECT md5(coalesce(jsonb_agg(to_jsonb(p) ORDER BY p.work_date)::text,'[]')) FROM public.ta_daily_work_plans p WHERE p.emp_code=e AND p.work_date BETWEEN d-1 AND d+2)=j->>'plan_hash'
 AND NOT EXISTS(SELECT 1 FROM public.ta_comp_off_credits x WHERE x.emp_code=e AND x.earned_from_date BETWEEN d-1 AND d+2)
 AND (SELECT count(*) FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=e AND g.work_date BETWEEN d-1 AND d AND g.status='PROCESSED' AND g.processed_source_at>=g.last_source_at)=2
 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date+l.inout_time BETWEEN d+time '02:30' AND d+1+time '01:30')=2
 AND (SELECT count(*) FROM public.time_logs l JOIN public.ta_texttime_raw_punches_v616gm02 r ON r.id=(l.raw_data->>'raw_punch_id')::bigint WHERE l.emp_code=e AND public.normalize_emp_code(r.emp_code)=e AND l.source_file='TEXTTIME_R122_S043_PAIR' AND l.raw_data->>'work_date'=d::text AND l.raw_data->>'batch_id'=r.batch_id::text AND r.parse_status='VALID' AND r.punch_date+r.punch_time=l.inout_date+l.inout_time AND ((l.inout_mode='IN' AND r.id=(j->>'raw_in_id')::bigint AND l.inout_date+l.inout_time=(j->>'in')::timestamp) OR (l.inout_mode='OUT' AND r.id=(j->>'raw_out_id')::bigint AND l.inout_date+l.inout_time=(j->>'out')::timestamp)))=2,false)
$function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.verify_s043_pair_r124(text,date,jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.recover_late_weekly_off_r124(p_emp text, p_day date, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
declare e text:=public.normalize_emp_code(p_emp); d date:=p_day; k record; ci timestamp; co timestamp; n int; h text; ch text; v jsonb; c public.ta_attendance_calculations%rowtype; reg numeric; ot numeric; report jsonb; err text; st text; prev jsonb; nxt jsonb; nxt2 jsonb; expected_credit int; g jsonb; prev_hash text;
begin
 if current_user<>'postgres' or p_preview is null then raise exception 'R45RAWPAIR_OWNER'; end if;
 if d is null or d<greatest(date '2026-12-02',(statement_timestamp() at time zone 'Asia/Bangkok')::date-62) or d>(statement_timestamp() at time zone 'Asia/Bangkok')::date-2 then return jsonb_build_object('status','HOLD_DATE'); end if;
 if not pg_try_advisory_xact_lock(616,1606) or not pg_try_advisory_xact_lock(616,1601) then return jsonb_build_object('status','BUSY_NO_CHANGES'); end if;
 if md5(pg_get_functiondef('ta_uta_prod_private.recover_late_weekly_off_r123(text,date,boolean)'::regprocedure)) IS DISTINCT FROM '937fbe216a1f54fa4debc879f180ae96'
 or md5(pg_get_functiondef('ta_uta_prod_private.recover_default_off_s043_r73(text,date,boolean)'::regprocedure))<>'09ff88e8e7ce2db6a1b287724be5c488'
 or md5(pg_get_functiondef('ta_uta_prod_private.r93_verified_exports(date,date)'::regprocedure))<>'e54b4e49eb020a414164c0d99dcbb37a'
 or md5(pg_get_functiondef('ta_uta_prod_private.postcheck_natural_off_r46()'::regprocedure))<>'3ef7c33cccea98a097c0ebc8c99f40aa'
 or md5(pg_get_functiondef('ta_uta_prod_private.shared_postcheck_r70()'::regprocedure))<>'e9cf61bb910c38bd8fbe2f4d371fdf93'
 or md5(pg_get_functiondef('public._ta_pattern_gi_tick_v616gi()'::regprocedure))<>'25473708c26daac1f2c8b2a67c0a9f01'
 or ta_uta_prod_private.assert_baseline_r1()<>14
 or md5(pg_get_functiondef('public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])'::regprocedure))<>'632a1a818928284ef31c0ee36d8bb4a7'
 or md5(pg_get_functiondef('public.rebuild_attendance_workday(date,date,text[])'::regprocedure))<>'e4044b9fa4ed2c983177ffed191831de'
 or md5(pg_get_functiondef('ta_uta_prod_private.discover_missing_employee_r73(text,date)'::regprocedure))<>'32e4bc63d38af497660a995e9779c2fa'
 or md5(pg_get_functiondef('public._ta_pattern_ge_neighbor_hash_v616ge(text,date)'::regprocedure))<>'6feed5eb5bde25e6f67b065ed8cd37c4'
 or md5(pg_get_functiondef('ta_uta_prod_private.export_evidence_r1(date)'::regprocedure))<>'1f698b01751ce6231093b8fa147970b9'
 or md5(pg_get_functiondef('public._ta_pattern_gf_punch_enqueue_v616gf(text,date)'::regprocedure))<>'b43ea1719ba8908e0a69c3ce327a8927'
 or md5(pg_get_functiondef('public._ta_pattern_gf_punch_capture_v616gf()'::regprocedure))<>'9cb005eb1433e35a60bd518eb47b7049'
 or md5(pg_get_functiondef('public._ta_resolve_effective_normal_shift_v61476(text,date)'::regprocedure))<>'11736f48874be26f99317aea947ed7ba'
 or md5(pg_get_functiondef('public._ta_missing_punch_hold_r28b(text,date)'::regprocedure))<>'101beae960cca0340bbe00c03a2b4e18'
 or md5(pg_get_functiondef('public._ta_expected_workday_v61448(text,date)'::regprocedure))<>'5d718ffd213d85d70927a5eeb011ab2a'
 then return jsonb_build_object('status','STOP_BASELINE_CHANGED'); end if;
 if (clock_timestamp() at time zone 'Asia/Bangkok')::time between time '20:45' and time '21:40'
 or exists(select 1 from public.ta_attendance_rebuild_tasks where status='RUNNING')
 or exists(select 1 from public.ta_texttime_auto_queue_v616gm06b where status in('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED'))
 or not exists(select 1 from public.ta_pattern_gi_control_v616gi where id=1 and is_enabled and daily_limit-day_handled>=100)
 or not exists(select 1 from public.ta_pattern_gf_control_v616gf where id=1 and is_enabled and max_total_steps-handled_steps>=100)
 or exists(select 1 from public.ta_comp_off_credits where status in('AVAILABLE','PARTIAL') and expires_on<current_date)
 then return jsonb_build_object('status','YIELD_CAPACITY'); end if;
 g:=ta_uta_prod_private.shared_postcheck_r70();
 if g->>'status' is distinct from 'POSTCHECK_OK' then return jsonb_build_object('status','HOLD_SHARED_POSTCHECK','gate',g); end if;
 lock table public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.r46_natural_off_audit in share row exclusive mode nowait;
 lock table public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,ta_uta_prod_private.r90_csv_endpoint_receipts,public.ta_time_csv_import_batches,public.ta_time_correction_requests,ta_uta_prod_private.reprocessing_worklist_r1 in share mode nowait;
 if nullif(e,'') is null or exists(select 1 from ta_uta_prod_private.r46_natural_off_audit x where x.emp_code=e and x.work_date=d and x.status<>'HOLD')
 or not exists(select 1 from ta_uta_prod_private.reprocessing_worklist_r1 w where w.emp_code=e and w.work_date=d and w.event_evidence->'texttime_reconcile_r30c'->>'discovery_version'='R45_RAW_FIRST' and w.event_evidence->'texttime_reconcile_r30c'->>'expected_day'='0' and w.event_evidence->'texttime_reconcile_r30c'->>'effective_shift'='S043' and w.event_evidence->'texttime_reconcile_r30c'->>'observed_punch_count'='2')
 or exists(select 1 from ta_uta_prod_private.r90_csv_endpoint_receipts where emp_code=e and punch_date between d-2 and d+2)
 or exists(select 1 from public.ta_time_csv_import_batches where status='PROCESSING')
 or exists(select 1 from public.ta_time_correction_requests where emp_code=e and work_date between d-2 and d+2)
 or exists(select 1 from ta_uta_private.raw_rows_v1 x where x.source_kind<>'TEXTTIME' and x.rejection_reason is null and x.normalized_punch->>'emp'=e and (x.normalized_punch->>'stamp')::timestamp::date between d-2 and d+2)
 or (select count(*) from ta_uta_prod_private.r93_verified_exports(d-2,d+1))<>4 then return jsonb_build_object('status','HOLD_R123_SOURCE_SCOPE');end if;
 select count(*) n,min(r.punch_at at time zone 'Asia/Bangkok') ci,max(r.punch_at at time zone 'Asia/Bangkok') co,(array_agg(r.id order by r.punch_at,r.id))[1] i,(array_agg(r.id order by r.punch_at,r.id))[2] o into k
 from public.ta_texttime_raw_punches_v616gm02 r where public.normalize_emp_code(r.emp_code)=e and r.punch_date=d and r.parse_status='VALID';
 ci:=k.ci;co:=k.co;
 if k.n<>2 or ci is null or co is null or ci<=d+time '08:30' or ci>d+time '11:30' or co not between d+time '14:30' and d+time '20:30' or co-ci<interval '5 hours' then return jsonb_build_object('status','HOLD_WINDOW');end if;
 if (select count(*) from public.ta_texttime_raw_punches_v616gm02 r where public.normalize_emp_code(r.emp_code)=e and r.parse_status='VALID' and r.punch_date+r.punch_time between d+time '02:30' and d+1+time '01:30')<>2
 or exists(select 1 from public.time_logs l where l.emp_code=e and l.inout_date+l.inout_time between d+time '02:30' and d+1+time '01:30')
 or (select count(*) from ta_uta_private.raw_rows_v1 x where x.source_kind='TEXTTIME' and x.rejection_reason is null and x.normalized_punch->>'emp'=e and (x.normalized_punch->>'stamp')::timestamp::date=d)<>2
 or exists(select 1 from public.ta_texttime_raw_punches_v616gm02 t where t.id in(k.i,k.o) and not exists(select 1 from ta_uta_private.raw_rows_v1 x where x.source_kind='TEXTTIME' and x.rejection_reason is null and x.batch_id=t.batch_id and x.normalized_punch->>'emp'=e and (x.normalized_punch->>'stamp')::timestamp=t.punch_at at time zone 'Asia/Bangkok'))
 then return jsonb_build_object('status','HOLD_R123_RAW_COPY');end if;
 if exists(select 1 from generate_series(-2,1) g(x) where public._ta_missing_punch_hold_r28b(e,d+x) is distinct from true or public._ta_is_employee_suspended_v616az(e,d+x) is distinct from false or not exists(select 1 from public._ta_resolve_effective_normal_shift_v61476(e,d+x) z where z.is_night_shift is false and z.effective_shift_code='S043' and z.shift_start_time='08:30' and z.shift_end_time='17:30') or (select count(*) from public.ta_employee_work_patterns p where p.emp_code=e and p.effective_from<=d+x and coalesce(p.effective_to,'infinity')>=d+x)<>0 or (select count(*) from public.ta_resolve_employee_work_pattern_v651(e,d+x) p where p.pattern_code='TECH_6D' and p.weekly_off_dows=array[0] and p.default_shift_code='S043' and p.default_template_code='SINGLE_0830_1730' and p.break_minutes=60 and p.standard_work_minutes=480 and p.work_days_per_week=6)=0 or not exists(select 1 from public._ta_resolve_effective_normal_shift_v61476(e,d+x) z where z.pattern_code='TECH_6D' and z.schedule_source='WORK_PATTERN_DEFAULT_SHIFT' and z.employee_default_shift_code is null))
 or public._ta_expected_workday_v61448(e,d) is distinct from 0 or not exists(select 1 from public.ta_resolve_employee_work_pattern_v651(e,d) p where extract(dow from d)::int=any(p.weekly_off_dows)) or exists(select 1 from public.shift_calendar s where s.emp_code=e and s.work_date between d-2 and d+1) or public._ta_expected_workday_v61448(e,d-1) is distinct from 1 or exists(select 1 from public.holidays where holiday_date in(d-1,d))
 or (select count(*) from public.employees x where public.normalize_emp_code(x."EmployeeId")=e and x.start_date<=d-2 and coalesce(x.resign_date,'infinity')>=d+1)<>1
 or exists(select 1 from public.attendance_workday x where public.normalize_emp_code(x.emp_code)=e and x.work_date=d)
 or exists(select 1 from public.ta_attendance_calculations x where public.normalize_emp_code(x.emp_code)=e and x.work_date=d)
 or exists(select 1 from public.ta_attendance_segment_results x where public.normalize_emp_code(x.emp_code)=e and x.work_date=d)
 or exists(select 1 from public.time_logs x where public.normalize_emp_code(x.emp_code)=e and x.inout_date=d)
 or exists(select 1 from public.ta_daily_work_plans x where x.emp_code=e and x.work_date between d-2 and d+1 and x.status<>'CANCELLED')
 or exists(select 1 from public.ta_schedule_rule_assignments x where x.emp_code=e and x.work_date between d-2 and d+1)
 or exists(select 1 from public.ta_leave_requests x join public.ta_leave_request_days ld on ld.request_id=x.id where x.emp_code=e and ld.leave_date between d-2 and d+1)
 or exists(select 1 from public.ta_attendance_certifications x where public.normalize_emp_code(x.emp_code)=e and x.work_date between d-2 and d+1)
 or exists(select 1 from public.ta_attendance_calculations x where public.normalize_emp_code(x.emp_code)=e and x.work_date between d-2 and d+1 and (x.certificate_id is not null or x.time_correction_request_id is not null or x.leave_request_id is not null or coalesce(x.leave_units,0)>0))
 or exists(select 1 from public.ta_master_schedule_outbox_m02j x where x.emp_code=e and x.work_date between d-2 and d+1 and x.dispatched_at is null)
 or exists(select 1 from public.ta_pattern_gf_punch_days_v616gf x where x.emp_code=e and x.work_date between d-2 and d+1 and (x.status<>'PROCESSED' or x.processed_source_at is null or x.processed_source_at<x.last_source_at))
 or exists(select 1 from public._ta_previous_cross_midnight_context_v61450(e,d) p where p.previous_cross_midnight and p.previous_owned_until_at>=ci)
 or exists(select 1 from public.attendance_workday x where x.emp_code=e and x.work_date in(d-2,d+1) and (x.source_in_date+x.first_in in(ci,co) or x.source_out_date+x.last_out in(ci,co)))
 or exists(select 1 from ta_uta_private.raw_rows_v1 x where x.source_kind<>'TEXTTIME' and x.rejection_reason is null and x.normalized_punch->>'emp'=e and (x.normalized_punch->>'stamp')::timestamp::date in(d-1,d))
 or exists(select 1 from public.ta_comp_off_credits x where x.emp_code=e and x.earned_from_date in(d-1,d))
 or exists(select 1 from public.ta_portal_partial_leave_overlays_v61511 x where x.emp_code=e and x.work_date between d-2 and d+1 and x.is_active)
 or exists(select 1 from public.attendance_workday x where x.emp_code=e and x.work_date between d-2 and d+1 and (x.locked_at is not null or x.confirmed_at is not null))
 or exists(select 1 from ta_uta_prod_private.r46_natural_off_audit x where x.emp_code=e and x.work_date=d and x.status<>'HOLD')
 or not exists(select 1 from ta_uta_prod_private.r44b4_control where singleton and enabled)
 or exists(select 1 from ta_uta_prod_private.r46_natural_off_audit where status in('PENDING_POSTCHECK','POSTCHECK_FAILED') and emp_code=e and work_date between d-2 and d+1)
 then return jsonb_build_object('status','HOLD_STRICT_CONTEXT'); end if;
 select count(*) into n from public.ta_texttime_raw_punches_v616gm02 r join public.ta_texttime_import_batches_v616gm02 b on b.id=r.batch_id and b.source='EMAIL' join public.ta_texttime_auto_queue_v616gm06b q on q.batch_id=b.id and q.status='COMPLETED' join ta_uta_prod_private.intake_receipts_r1 x on x.batch_id=b.id and x.source_kind='TEXTTIME'
 where public.normalize_emp_code(r.emp_code)=e and r.punch_date=d and r.parse_status='VALID' and ((r.id=k.i and r.punch_at at time zone 'Asia/Bangkok'=ci) or (r.id=k.o and r.punch_at at time zone 'Asia/Bangkok'=co)) and ta_uta_prod_private.export_evidence_r1(x.export_date)->>'exact_copy_match'='true' and ta_uta_prod_private.export_evidence_r1(x.export_date)->>'batch_id'=r.batch_id::text;
 if n<>2 then return jsonb_build_object('status','HOLD_SOURCE_EVIDENCE'); end if;
 if not exists(select 1 from public.attendance_workday a join public.ta_attendance_calculations pc using(emp_code,work_date) where a.emp_code=e and a.work_date=d-1 and a.locked_at is null and a.first_in is not null and a.last_out is not null and a.source_in_date=d-1 and a.source_out_date=d-1 and pc.expected_day=1 and pc.paid_work_minutes>0 and pc.calculation_status in('NORMAL','EARLY_LEAVE','OVERTIME') and coalesce(pc.absence_minutes,0)=0 and (select count(*) from public.time_logs l where l.emp_code=e and l.inout_date=d-1)=2 and exists(select 1 from public.time_logs l where l.emp_code=e and l.inout_date=d-1 and l.inout_time=a.first_in and l.normalized_mode='IN') and exists(select 1 from public.time_logs l where l.emp_code=e and l.inout_date=d-1 and l.inout_time=a.last_out and l.normalized_mode='OUT')) then return jsonb_build_object('status','HOLD_PREVIOUS');end if;
 prev:=ta_uta_prod_private.business_snapshot_r46(e,d-1);
 nxt:=ta_uta_prod_private.business_snapshot_r46(e,d+1); nxt2:=ta_uta_prod_private.business_snapshot_r46(e,d+2);
 h:=public._ta_pattern_ge_neighbor_hash_v616ge(e,d);
 select md5(coalesce(jsonb_agg(to_jsonb(x) order by x.id)::text,'[]')) into ch from public.ta_comp_off_credits x where not(x.emp_code=e and x.earned_from_date=d);
 reg:=round(extract(epoch from (co-greatest(ci,d+time '08:30')))/60-60,2);
 begin
 insert into public.time_logs(emp_code,inout_date,inout_time,inout_mode,verify_mode,reader_name,remarks,source_sheet,source_file,source_row_no,raw_data,source_hash)
 select e,x.ts::date,x.ts::time,x.mode,'TEXTTIME_R46','TEXTTIME_EMAIL','Guarded natural weekly off recovery','TEXTTIME','TEXTTIME_R46_NATURAL_OFF',r.line_no,jsonb_build_object('batch_id',r.batch_id,'raw_punch_id',r.id,'work_date',d,'source_coverage_verified',false,'recovery_version','R124_LATE_WEEKLY_OFF'),'TEXTTIME_R46OFF:'||md5(e||'|'||d||'|'||x.mode||'|'||r.id)
 from (values(k.i,ci,'IN'),(k.o,co,'OUT')) x(id,ts,mode) join public.ta_texttime_raw_punches_v616gm02 r on r.id=x.id;
 get diagnostics n=row_count; if n<>2 then raise exception 'R46OFF_INSERT';end if;
 v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,array[e]);
 select * into strict c from public.ta_attendance_calculations x where x.emp_code=e and x.work_date=d;
 if v->>'recalculated' is distinct from 'true' or not exists(select 1 from public.attendance_workday a where a.emp_code=e and a.work_date=d and a.expected_day=0 and a.source_in_date+a.first_in=ci and a.source_out_date+a.last_out=co) or c.expected_day is distinct from 0 or c.day_type is distinct from 'WEEKLY_OFF' or c.calculation_status is distinct from 'WORKED_ON_WEEKLY_OFF' or c.planned_start_at is distinct from d+time '08:30' or c.planned_end_at is distinct from d+time '17:30' or c.break_deducted_minutes is distinct from 60 or c.paid_work_minutes is distinct from reg or c.offday_work_minutes is distinct from reg or c.regular_minutes is distinct from 0 or c.overtime_minutes is distinct from 0 or c.absence_minutes is distinct from 0 or c.comp_off_earned is distinct from c.allow_comp_off or public._ta_pattern_ge_neighbor_hash_v616ge(e,d) is distinct from h then raise exception 'R46OFF_TARGET_PARITY';end if;
 h:=public._ta_pattern_ge_neighbor_hash_v616ge(e,d-1);
 v:=public._ta_rebuild_recalculate_schedule_v616ba(d-1,d-1,array[e]);
 if v->>'recalculated' is distinct from 'true' or ta_uta_prod_private.business_snapshot_r46(e,d-1) is distinct from prev or ta_uta_prod_private.business_snapshot_r46(e,d+1) is distinct from nxt or ta_uta_prod_private.business_snapshot_r46(e,d+2) is distinct from nxt2 or public._ta_pattern_ge_neighbor_hash_v616ge(e,d-1) is distinct from h or (select md5(coalesce(jsonb_agg(to_jsonb(x) order by x.id)::text,'[]')) from public.ta_comp_off_credits x where not(x.emp_code=e and x.earned_from_date=d)) is distinct from ch then raise exception 'R46OFF_PREVIOUS_PARITY';end if;
 expected_credit:=case when c.comp_off_earned then 1 else 0 end;
 if (select count(*) from public.ta_comp_off_credits x where x.emp_code=e and x.earned_from_date=d)<>expected_credit then raise exception 'R46OFF_CREDIT_COUNT';end if;
 if c.comp_off_earned and not exists(select 1 from public.ta_comp_off_credits x where x.emp_code=e and x.earned_from_date=d and x.earned_units=1 and x.used_units=0 and x.status='AVAILABLE' and x.source_type='AUTO_WEEKLY_OFF_WORK') then raise exception 'R46OFF_CREDIT_PARITY';end if;
 report:=jsonb_build_object('status',case when p_preview then 'PREVIEW_ROLLED_BACK' else 'COMMITTED' end,'in',ci,'out',co,'paid',reg,'offday_minutes',reg,'regular',0,'ot',0,'comp_off_earned',c.comp_off_earned,'previous_hash',jsonb_hash_extended(prev,0)::text,'punches',case when p_preview then 0 else 2 end,'finalization_authorized',false,'source_coverage_verified',false,'recovery_lane','R124_LATE_WEEKLY_OFF','raw_in_id',k.i,'raw_out_id',k.o,'next_parity',true,'next2_parity',true);
 insert into ta_uta_prod_private.r46_natural_off_audit(emp_code,work_date,status,detail) values(e,d,'PENDING_POSTCHECK',report) on conflict(emp_code,work_date) do update set status=excluded.status,detail=excluded.detail,attempted_at=clock_timestamp(),verified_at=null where r46_natural_off_audit.status='HOLD';
 if not found then raise exception 'R123_AUDIT_CONFLICT';end if;
 g:=public._ta_pattern_gi_tick_v616gi();
 if g->>'status' is distinct from 'PROCESSED_BATCH' or (g->>'processed_in_tick')::int is distinct from 2 or (g->'schedule_dispatch'->>'dispatched')::int is distinct from 0 or (g->'schedule_dispatch'->>'pattern_dispatched')::int is distinct from 0 then raise exception 'R123_WORKER_SCOPE %/%',g->>'status',g->>'processed_in_tick';end if;
 g:=ta_uta_prod_private.postcheck_natural_off_r46();
 if g->>'status' is distinct from 'POSTCHECK_OK' or not exists(select 1 from ta_uta_prod_private.r46_natural_off_audit where emp_code=e and work_date=d and status='VERIFIED')
 or ta_uta_prod_private.business_snapshot_r46(e,d+1) is distinct from nxt or ta_uta_prod_private.business_snapshot_r46(e,d+2) is distinct from nxt2
 or (select md5(coalesce(jsonb_agg(to_jsonb(x) order by x.id)::text,'[]')) from public.ta_comp_off_credits x where not(x.emp_code=e and x.earned_from_date=d)) is distinct from ch then raise exception 'R123_INDEPENDENT_POSTCHECK';end if;
 report:=report||jsonb_build_object('independent_postcheck',true,'worker_keys',2);
 update ta_uta_prod_private.r46_natural_off_audit set detail=report where emp_code=e and work_date=d and status='VERIFIED';
 if p_preview then raise exception using errcode='ZX462',message='PREVIEW';end if;
 exception when sqlstate 'ZX462' then null;when others then get stacked diagnostics err=message_text;report:=jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,150));end;
 return report;
exception when lock_not_available then return jsonb_build_object('status','BUSY_NO_CHANGES');
end;
$function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.recover_late_weekly_off_r124(text,date,boolean) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.recover_s043_pair_r124(p_emp text, p_day date, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE e text:=public.normalize_emp_code(p_emp); d date:=p_day; ci timestamp; co timestamp; i bigint; o bigint; n int; pre jsonb; nxt jsonb; nxt2 jsonb; ch text; plan_hash text; v jsonb; v_aw public.attendance_workday%rowtype; v_calc public.ta_attendance_calculations%rowtype; prev_result jsonb; g jsonb; next_result jsonb; result jsonb;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR d IS NULL OR D<GREATEST(DATE '2026-12-02',(STATEMENT_TIMESTAMP() AT TIME ZONE 'Asia/Bangkok')::DATE-62) OR D>(STATEMENT_TIMESTAMP() AT TIME ZONE 'Asia/Bangkok')::DATE-2 THEN RETURN jsonb_build_object('status','HOLD_SCOPE'); END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY'); END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.recover_s043_pair_r122(text,date,boolean)'::regprocedure)) IS DISTINCT FROM 'ac514aa565fc18f0610520157a4c53e9' OR md5(pg_get_functiondef('ta_uta_prod_private.verify_s043_pair_r122(text,date,jsonb)'::regprocedure)) IS DISTINCT FROM '7f6dc7d0a0346cf082eb5d4457e272d6' OR md5(pg_get_functiondef('public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])'::regprocedure)) IS DISTINCT FROM '632a1a818928284ef31c0ee36d8bb4a7' OR md5(pg_get_functiondef('public._ta_missing_punch_hold_r28b(text,date)'::regprocedure)) IS DISTINCT FROM '101beae960cca0340bbe00c03a2b4e18' OR md5(pg_get_functiondef('public._ta_pattern_gi_tick_v616gi()'::regprocedure)) IS DISTINCT FROM '25473708c26daac1f2c8b2a67c0a9f01' OR md5(pg_get_functiondef('ta_uta_prod_private.shared_postcheck_r70()'::regprocedure)) IS DISTINCT FROM 'e9cf61bb910c38bd8fbe2f4d371fdf93' OR md5(pg_get_functiondef('ta_uta_prod_private.business_snapshot_r46(text,date)'::regprocedure)) IS DISTINCT FROM 'bfa6280fb1cad12863dd6fe5a7e32610' OR md5(pg_get_functiondef('ta_uta_prod_private.postcheck_holiday_r79()'::regprocedure)) IS DISTINCT FROM '4eb14773d81c674c0dde3ec33a37fca2' OR md5(pg_get_functiondef('ta_uta_prod_private.r93_verified_exports(date,date)'::regprocedure)) IS DISTINCT FROM 'e54b4e49eb020a414164c0d99dcbb37a' OR md5(pg_get_functiondef('public._ta_resolve_work_context_v630(text,date)'::regprocedure)) IS DISTINCT FROM '9bbd6dce9526a45b8531835f8d77f133' OR md5(pg_get_functiondef('public._ta_resolve_effective_normal_shift_v61476(text,date)'::regprocedure)) IS DISTINCT FROM '11736f48874be26f99317aea947ed7ba' OR md5(pg_get_functiondef('public.ta_resolve_employee_work_pattern_v651(text,date)'::regprocedure)) IS DISTINCT FROM 'a7444d4e55e1384ef5040bd05229e96f' OR md5(pg_get_functiondef('ta_uta_prod_private.verify_holiday_night_r120(text,date,jsonb)'::regprocedure)) IS DISTINCT FROM 'cbd609e934e2d532edad35c004b138c9' OR md5(pg_get_functiondef('ta_uta_prod_private.postcheck_night_r75b()'::regprocedure)) IS DISTINCT FROM '4969d6e821a354ef15f32c615744faa9' OR md5(pg_get_functiondef('ta_uta_prod_private.postcheck_context_r46()'::regprocedure)) IS DISTINCT FROM '70b6a02dfb0aaa6c5ec5c6d6d3235c49' THEN RETURN jsonb_build_object('status','STOP_BASELINE'); END IF;
 IF (clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time '20:50' AND time '21:35' THEN RETURN jsonb_build_object('status','HOLD_IMPORT_WINDOW'); END IF;
 g:=ta_uta_prod_private.shared_postcheck_r70();
 IF g->>'status' IS DISTINCT FROM 'POSTCHECK_OK' THEN RETURN jsonb_build_object('status','HOLD_SHARED_POSTCHECK','gate',g); END IF;
 LOCK TABLE public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.r46_context_recovery_audit IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 LOCK TABLE public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,public.ta_time_csv_import_batches,ta_uta_prod_private.r90_csv_endpoint_receipts,public.ta_time_correction_requests,ta_uta_prod_private.r79_holiday_audit,ta_uta_prod_private.reprocessing_worklist_r1 IN SHARE MODE NOWAIT;
 IF nullif(e,'') IS NULL OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r46_context_recovery_audit a WHERE a.emp_code=e AND a.work_date=d AND a.status<>'HOLD')
 OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.reprocessing_worklist_r1 w WHERE w.emp_code=e AND w.work_date=d AND w.event_evidence->'texttime_reconcile_r30c'->>'discovery_version'='R45_RAW_FIRST' AND w.event_evidence->'texttime_reconcile_r30c'->>'expected_day'='1' AND w.event_evidence->'texttime_reconcile_r30c'->>'effective_shift'='S043' AND w.event_evidence->'texttime_reconcile_r30c'->>'observed_punch_count'='2')
 OR (SELECT count(*) FROM public.employees x WHERE public.normalize_emp_code(x."EmployeeId")=e AND x.start_date<=d-1 AND coalesce(x.resign_date,'infinity')>=d+2)<>1
 OR EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-1 AND d+2)
 OR EXISTS(SELECT 1 FROM public.ta_portal_partial_leave_overlays_v61511 x WHERE x.emp_code=e AND x.work_date BETWEEN d-1 AND d+2 AND x.is_active)
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r79_holiday_audit WHERE emp_code=e AND work_date=d)
 OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE enabled)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND daily_limit-day_handled>=100)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND max_total_steps-handled_steps>=100)
 OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IS DISTINCT FROM 'COMPLETED')
 OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING')
 OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 OR EXISTS(SELECT 1 FROM generate_series(-1,2) x(j) WHERE public._ta_missing_punch_hold_r28b(e,d+x.j) IS DISTINCT FROM true OR public._ta_is_employee_suspended_v616az(e,d+x.j) IS DISTINCT FROM false)
 OR EXISTS(SELECT 1 FROM public.ta_attendance_certifications WHERE emp_code=e AND work_date BETWEEN d-2 AND d+2)
 OR EXISTS(SELECT 1 FROM public.ta_time_correction_requests WHERE emp_code=e AND work_date BETWEEN d-2 AND d+2)
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts WHERE emp_code=e AND punch_date BETWEEN d-1 AND d+2)
 OR EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date BETWEEN d-1 AND d+2 AND (locked_at IS NOT NULL OR confirmed_at IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date BETWEEN d-1 AND d+2 AND (certificate_id IS NOT NULL OR time_correction_request_id IS NOT NULL OR leave_request_id IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_leave_requests l JOIN public.ta_leave_request_days ld ON ld.request_id=l.id WHERE l.emp_code=e AND ld.leave_date BETWEEN d-1 AND d+2)
 OR EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j m WHERE m.emp_code=e AND m.work_date BETWEEN d-1 AND d+2 AND m.dispatched_at IS NULL)
 OR EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=e AND g.work_date BETWEEN d-1 AND d+2 AND (g.status IS DISTINCT FROM 'PROCESSED' OR g.processed_source_at IS NULL OR g.processed_source_at<g.last_source_at))
 OR EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE emp_code=e AND earned_from_date BETWEEN d-1 AND d+2)
 OR EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_attendance_segment_results WHERE emp_code=e AND work_date=d)
 OR EXISTS(SELECT 1 FROM public.shift_calendar WHERE emp_code=e AND work_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_daily_work_plans WHERE emp_code=e AND work_date BETWEEN d-1 AND d AND status<>'CANCELLED')
 OR NOT EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(e,d) z WHERE NOT z.is_night_shift AND z.effective_shift_code='S043' AND z.shift_start_time=time '08:30' AND z.shift_end_time=time '17:30' AND z.pattern_code='TECH_6D' AND z.schedule_source IN ('EMPLOYEE_DEFAULT_SHIFT','WORK_PATTERN_DEFAULT_SHIFT'))
 OR NOT EXISTS(SELECT 1 FROM public.ta_resolve_employee_work_pattern_v651(e,d) z WHERE z.pattern_code='TECH_6D' AND z.break_minutes=60 AND z.weekly_off_dows=array[0])
 OR EXISTS(SELECT 1 FROM generate_series(-1,1) x(j) WHERE NOT EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(e,d+x.j) z WHERE NOT z.is_night_shift AND z.effective_shift_code IN ('S043','OS043') AND z.pattern_code='TECH_6D'))
 OR public._ta_expected_workday_v61448(e,d) IS DISTINCT FROM 1
 OR EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date=d)
 OR (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(d-1,d+2))<>4
 THEN RETURN jsonb_build_object('status','HOLD_GUARD'); END IF;
 SELECT count(*),min(r.id),min(r.punch_date+r.punch_time) INTO n,i,ci FROM public.ta_texttime_raw_punches_v616gm02 r JOIN ta_uta_prod_private.r93_verified_exports(d-1,d+2) v ON v.batch=r.batch_id WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date=d AND r.punch_time BETWEEN time '05:30' AND time '11:30' AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=r.punch_date+r.punch_time; IF n<>1 THEN RETURN jsonb_build_object('status','HOLD_IN'); END IF;
 SELECT count(*),min(r.id),min(r.punch_date+r.punch_time) INTO n,o,co FROM public.ta_texttime_raw_punches_v616gm02 r JOIN ta_uta_prod_private.r93_verified_exports(d-1,d+2) v ON v.batch=r.batch_id WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date=d AND r.punch_time BETWEEN time '14:30' AND time '20:30' AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=r.punch_date+r.punch_time; IF n<>1 THEN RETURN jsonb_build_object('status','HOLD_OUT'); END IF;
 IF i=o OR (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date=d)<>2 OR ci>=d+time '08:59:59' OR co<d+time '17:30' OR co-greatest(ci,d+time '08:30')<interval '5 hours'
 OR (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date+r.punch_time BETWEEN d+time '02:30' AND d+1+time '01:30')<>2
 OR EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date+l.inout_time BETWEEN d+time '02:30' AND d+1+time '01:30')
 OR EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date BETWEEN d-2 AND d+2 AND (a.source_in_date+a.first_in IN(ci,co) OR a.source_out_date+a.last_out IN(ci,co)))
 OR (SELECT count(*) FROM ta_uta_private.raw_rows_v1 r WHERE r.normalized_punch->>'emp'=e AND r.rejection_reason IS NULL AND r.source_kind='TEXTTIME' AND (r.normalized_punch->>'stamp')::timestamp BETWEEN d+time '02:30' AND d+1+time '01:30')<>2
 OR EXISTS(SELECT 1 FROM ta_uta_private.raw_rows_v1 r WHERE r.normalized_punch->>'emp'=e AND r.rejection_reason IS NULL AND (r.normalized_punch->>'stamp')::timestamp BETWEEN d+time '02:30' AND d+1+time '01:30' AND (r.source_kind IS DISTINCT FROM 'TEXTTIME' OR (r.normalized_punch->>'stamp')::timestamp NOT IN(ci,co)))
 THEN RETURN jsonb_build_object('status','HOLD_SOURCE_AMBIGUITY'); END IF;
 pre:=ta_uta_prod_private.business_snapshot_r46(e,d-1)-'logs'; nxt:=ta_uta_prod_private.business_snapshot_r46(e,d+1)-'logs'; nxt2:=ta_uta_prod_private.business_snapshot_r46(e,d+2)-'logs';
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO ch FROM public.ta_comp_off_credits x;
 SELECT md5(coalesce(jsonb_agg(to_jsonb(p) ORDER BY p.work_date)::text,'[]')) INTO plan_hash FROM public.ta_daily_work_plans p WHERE p.emp_code=e AND p.work_date BETWEEN d-1 AND d+2;
 BEGIN
 INSERT INTO public.time_logs(emp_code,inout_date,inout_time,inout_mode,verify_mode,reader_name,remarks,source_sheet,source_file,source_row_no,raw_data,source_hash)
 SELECT e,k.ts::date,k.ts::time,k.mode,'TEXTTIME_R46','TEXTTIME_EMAIL','R122 guarded S043 day recovery','TEXTTIME','TEXTTIME_R122_S043_PAIR',r.line_no,jsonb_build_object('batch_id',r.batch_id,'raw_punch_id',r.id,'work_date',d,'source_coverage_verified',false,'recovery_version','R124_S043_PAIR'),'TEXTTIME_R122:'||md5(e||'|'||d||'|'||k.mode||'|'||r.id) FROM (VALUES(i,ci,'IN'),(o,co,'OUT')) k(id,ts,mode) JOIN public.ta_texttime_raw_punches_v616gm02 r ON r.id=k.id;
 GET DIAGNOSTICS n=ROW_COUNT; IF n<>2 THEN RAISE EXCEPTION 'R122_INSERT'; END IF;
 v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,array[e]);
 SELECT * INTO v_aw FROM public.attendance_workday WHERE emp_code=e AND work_date=d;
 SELECT * INTO v_calc FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d;
 prev_result:=public._ta_rebuild_recalculate_schedule_v616ba(d-1,d-1,array[e]);
 next_result:=jsonb_build_object('recalculated',true);
 IF (ta_uta_prod_private.business_snapshot_r46(e,d-1)-'logs') IS DISTINCT FROM pre THEN
  IF pre IS DISTINCT FROM jsonb_build_object('workday','[]'::jsonb,'calc','[]'::jsonb,'segments','[]'::jsonb) OR public._ta_expected_workday_v61448(e,d-1) IS DISTINCT FROM 1 OR EXISTS(SELECT 1 FROM public.time_logs WHERE emp_code=e AND inout_date=d-1) OR NOT EXISTS(SELECT 1 FROM public.attendance_workday a JOIN public.ta_attendance_calculations c USING(emp_code,work_date) WHERE a.emp_code=e AND a.work_date=d-1 AND a.first_in IS NULL AND a.last_out IS NULL AND a.actual_in_at IS NULL AND a.actual_out_at IS NULL AND a.source_in_date IS NULL AND a.source_out_date IS NULL AND a.locked_at IS NULL AND a.confirmed_at IS NULL AND c.expected_day=1 AND c.calculation_status='COVERAGE_UNKNOWN' AND c.paid_work_minutes=0 AND c.absence_minutes=0 AND c.comp_off_earned IS FALSE AND c.certificate_id IS NULL AND c.time_correction_request_id IS NULL AND c.leave_request_id IS NULL) THEN RAISE EXCEPTION 'R122_PREVIOUS_NEIGHBOR_CHANGED'; END IF;
  pre:=ta_uta_prod_private.business_snapshot_r46(e,d-1)-'logs';
  prev_result:=prev_result||jsonb_build_object('neutral_seed',true);
 END IF;
 result:=jsonb_build_object('status','PREVIEW_ROLLED_BACK','in',ci,'out',co,'recalculated',v->>'recalculated','endpoint_parity',coalesce(v_aw.source_in_date+v_aw.first_in=ci AND v_aw.source_out_date+v_aw.last_out=co,false),'night',v_aw.is_night_shift,'expected_day',v_calc.expected_day,'day_type',v_calc.day_type,'calculation_status',v_calc.calculation_status,'planned_start',v_calc.planned_start_at,'planned_end',v_calc.planned_end_at,'paid',v_calc.paid_work_minutes,'offday',v_calc.offday_work_minutes,'regular',v_calc.regular_minutes,'ot',v_calc.overtime_minutes,'absence',v_calc.absence_minutes,'break',v_calc.break_deducted_minutes,'credit_earned',v_calc.comp_off_earned,'credit_unchanged',(SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x)=ch,'previous_neutral_seed',coalesce((prev_result->>'neutral_seed')::boolean,false),'previous_parity',ta_uta_prod_private.business_snapshot_r46(e,d-1)-'logs'=pre,'next_parity',ta_uta_prod_private.business_snapshot_r46(e,d+1)-'logs'=nxt,'next2_parity',ta_uta_prod_private.business_snapshot_r46(e,d+2)-'logs'=nxt2,'prev_recalculated',prev_result->>'recalculated','next_recalculated',next_result->>'recalculated','late',v_calc.late_minutes,'early',v_calc.early_leave_minutes,'paid_expected',round(extract(epoch FROM(co-greatest(ci,d+time '08:30')))/60-60,2),'regular_expected',round(round(extract(epoch FROM(co-greatest(ci,d+time '08:30')))/60-60,2)-greatest(0,extract(epoch FROM(co-(d+time '17:30')))/60),2),'ot_expected',round(greatest(0,extract(epoch FROM(co-(d+time '17:30')))/60),2),'late_expected',round(greatest(0,extract(epoch FROM(ci-(d+time '08:30')))/60),2));
 IF NOT coalesce((result->>'endpoint_parity')::boolean AND NOT (result->>'night')::boolean AND (result->>'expected_day')::integer=1 AND result->>'day_type'='WORKDAY' AND result->>'calculation_status'=CASE WHEN (result->>'late_expected')::numeric>=1 THEN 'LATE' WHEN co>d+time '17:30' THEN 'OVERTIME' ELSE 'NORMAL' END AND (result->>'planned_start')::timestamp=d+time '08:30' AND (result->>'planned_end')::timestamp=d+time '17:30' AND (result->>'paid')::numeric=(result->>'paid_expected')::numeric AND (result->>'offday')::numeric=0 AND abs((result->>'regular')::numeric-(result->>'regular_expected')::numeric)<=0.01 AND abs((result->>'ot')::numeric-(result->>'ot_expected')::numeric)<=0.01 AND (result->>'late')::numeric=(result->>'late_expected')::numeric AND (result->>'early')::numeric=0 AND (result->>'absence')::numeric=0 AND (result->>'break')::numeric=60 AND NOT (result->>'credit_earned')::boolean AND (result->>'credit_unchanged')::boolean AND (result->>'previous_parity')::boolean AND (result->>'next_parity')::boolean AND (result->>'next2_parity')::boolean AND (result->>'recalculated')::boolean AND (result->>'prev_recalculated')::boolean AND (result->>'next_recalculated')::boolean,false) THEN RAISE EXCEPTION 'R122_CANONICAL_PARITY %/%/%/%',result->>'calculation_status',result->>'previous_parity',result->>'next_parity',result->>'endpoint_parity'; END IF;
 result:=result||jsonb_build_object('recovery_lane','R124_S043_PAIR','raw_in_id',i,'raw_out_id',o,'source_coverage_verified',false,'finalization_authorized',false,'comp_off_earned',false,'plan_hash',plan_hash,'previous_hash',md5(pre::text),'next_hash',md5(nxt::text),'next2_hash',md5(nxt2::text),'target_hash',md5((ta_uta_prod_private.business_snapshot_r46(e,d)-'logs')::text),'employee_credit_hash',(SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x WHERE x.emp_code=e));
 g:=public._ta_pattern_gi_tick_v616gi();
 IF g->>'status' IS DISTINCT FROM 'PROCESSED_BATCH' OR (g->>'processed_in_tick')::int IS DISTINCT FROM 2 OR (g->'schedule_dispatch'->>'dispatched')::int IS DISTINCT FROM 0 OR (g->'schedule_dispatch'->>'pattern_dispatched')::int IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'R122_WORKER_SCOPE: %/%/%',g->>'status',g->>'processed_in_tick',g->'schedule_dispatch'->>'status'; END IF;
 IF NOT ta_uta_prod_private.verify_s043_pair_r124(e,d,result) OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x) IS DISTINCT FROM ch THEN RAISE EXCEPTION 'R122_INDEPENDENT_POSTCHECK'; END IF;
 result:=result||jsonb_build_object('independent_postcheck',true,'worker_keys',2,'punches',case when p_preview then 0 else 2 end,'status',case when p_preview then 'PREVIEW_ROLLED_BACK' else 'COMMITTED' end);
 IF p_preview THEN RAISE EXCEPTION USING ERRCODE='ZX122',MESSAGE='ROLLBACK'; END IF;
 INSERT INTO ta_uta_prod_private.r46_context_recovery_audit(emp_code,work_date,status,detail,verified_at) VALUES(e,d,'VERIFIED',result,clock_timestamp()) ON CONFLICT(emp_code,work_date) DO UPDATE SET status=excluded.status,detail=excluded.detail,attempted_at=clock_timestamp(),verified_at=clock_timestamp() WHERE r46_context_recovery_audit.status='HOLD';
 IF NOT FOUND THEN RAISE EXCEPTION 'R122_AUDIT_CONFLICT'; END IF;
 RETURN result;
 EXCEPTION WHEN SQLSTATE 'ZX122' THEN RETURN result; WHEN OTHERS THEN RETURN jsonb_build_object('status','HOLD_ROLLED_BACK','sqlstate',SQLSTATE,'reason',left(SQLERRM,160)); END;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY'); END
$function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.recover_s043_pair_r124(text,date,boolean) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.discover_s043_pairs_r124(p_limit int DEFAULT 2, p_lane text DEFAULT 'ALL')
RETURNS TABLE(emp_code text,work_date date,lane text,ci timestamp,co timestamp)
LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $fn$
WITH p AS MATERIALIZED (SELECT (statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date today),
 verified AS MATERIALIZED (SELECT v.* FROM p CROSS JOIN LATERAL ta_uta_prod_private.r93_verified_exports(greatest(date '2026-12-02',p.today-62)-2,p.today-1) v),
 days AS MATERIALIZED (SELECT g.d::date d,
 (SELECT count(*) FROM verified v WHERE v.export_day BETWEEN g.d::date-2 AND g.d::date+1)=4 off_ready,
 (SELECT count(*) FROM verified v WHERE v.export_day BETWEEN g.d::date-1 AND g.d::date+2)=4 day_ready
 FROM p CROSS JOIN LATERAL generate_series(greatest(date '2026-12-02',p.today-62),p.today-2,interval '1 day') g(d)
 JOIN public.ta_system_periods sp ON sp.period_month=date_trunc('month',g.d)::date AND sp.schedule_open AND sp.certification_open AND sp.schedule_edit_deadline>=p.today AND sp.attendance_certify_deadline>=p.today),
 w AS MATERIALIZED (SELECT w.emp_code,w.work_date,w.last_changed_capture_at,w.event_evidence->'texttime_reconcile_r30c' ev,dy.off_ready,dy.day_ready
 FROM ta_uta_prod_private.reprocessing_worklist_r1 w JOIN days dy ON dy.d=w.work_date
 WHERE current_user='postgres' AND p_limit BETWEEN 1 AND 6 AND w.event_evidence->'texttime_reconcile_r30c'->>'discovery_version'='R45_RAW_FIRST'
 AND w.event_evidence->'texttime_reconcile_r30c'->>'effective_shift'='S043'
 AND w.event_evidence->'texttime_reconcile_r30c'->>'observed_punch_count'='2'
 AND w.event_evidence->'texttime_reconcile_r30c'->>'expected_day' IN('0','1')
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=w.emp_code AND a.work_date=w.work_date)
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_calculations c WHERE c.emp_code=w.emp_code AND c.work_date=w.work_date)
 AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=w.emp_code AND l.inout_date=w.work_date)
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_segment_results s WHERE s.emp_code=w.emp_code AND s.work_date=w.work_date)
 AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts r WHERE r.emp_code=w.emp_code AND r.punch_date BETWEEN w.work_date-2 AND w.work_date+2)
 AND NOT EXISTS(SELECT 1 FROM public.ta_time_correction_requests r WHERE r.emp_code=w.emp_code AND r.work_date BETWEEN w.work_date-2 AND w.work_date+2)
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_certifications r WHERE r.emp_code=w.emp_code AND r.work_date BETWEEN w.work_date-2 AND w.work_date+2)
 AND NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=w.emp_code AND g.work_date BETWEEN w.work_date-2 AND w.work_date+2 AND (g.status IS DISTINCT FROM 'PROCESSED' OR g.processed_source_at IS NULL OR g.processed_source_at<g.last_source_at))
 ),
 c AS MATERIALIZED (SELECT w.*, (ev->>'expected_day')::int expected,(ev->>'observed_first')::timestamp ci,(ev->>'observed_last')::timestamp co FROM w),
 hint AS MATERIALIZED (SELECT c.*, CASE WHEN c.expected=0 THEN 'WEEKLY_OFF' ELSE 'WORKDAY' END lane
 FROM c WHERE ((c.expected=0 AND c.off_ready AND extract(dow FROM c.work_date)=0 AND c.ci>c.work_date+time '08:30' AND c.ci<=c.work_date+time '11:30' AND c.co BETWEEN c.work_date+time '14:30' AND c.work_date+time '20:30' AND c.co-c.ci>=interval '5 hours')
 OR (c.expected=1 AND c.day_ready AND c.ci BETWEEN c.work_date+time '05:30' AND c.work_date+time '08:59:58' AND c.co BETWEEN c.work_date+time '17:30' AND c.work_date+time '20:30' AND c.co-greatest(c.ci,c.work_date+time '08:30')>=interval '5 hours'))
 AND public._ta_expected_workday_v61448(c.emp_code,c.work_date)=c.expected
 AND NOT EXISTS(SELECT 1 FROM public.shift_calendar s WHERE s.emp_code=c.emp_code AND s.work_date=c.work_date)
 AND NOT EXISTS(SELECT 1 FROM public.holidays h WHERE h.holiday_date=c.work_date)
 AND EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(c.emp_code,c.work_date) z WHERE z.effective_shift_code='S043' AND z.pattern_code='TECH_6D' AND z.is_night_shift IS FALSE AND z.shift_start_time=time '08:30' AND z.shift_end_time=time '17:30')
 AND public._ta_missing_punch_hold_r28b(c.emp_code,c.work_date)
 AND CASE WHEN c.expected=0 THEN
 EXISTS(SELECT 1 FROM public.attendance_workday a JOIN public.ta_attendance_calculations pc USING(emp_code,work_date) WHERE a.emp_code=c.emp_code AND a.work_date=c.work_date-1 AND a.first_in IS NOT NULL AND a.last_out IS NOT NULL AND a.locked_at IS NULL AND pc.expected_day=1 AND pc.calculation_status IN('NORMAL','OVERTIME','EARLY_LEAVE') AND pc.paid_work_minutes>0 AND pc.absence_minutes=0)
 AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r46_natural_off_audit a WHERE a.emp_code=c.emp_code AND a.work_date=c.work_date AND (a.status<>'HOLD' OR (coalesce((a.detail->'r124_attempt'->>'at')::timestamptz,'-infinity')>statement_timestamp()-interval '6 hours' AND c.last_changed_capture_at<=coalesce((a.detail->'r124_attempt'->>'at')::timestamptz,'-infinity'))))
 ELSE NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r46_context_recovery_audit a WHERE a.emp_code=c.emp_code AND a.work_date=c.work_date AND (a.status<>'HOLD' OR (coalesce((a.detail->'r124_attempt'->>'at')::timestamptz,'-infinity')>statement_timestamp()-interval '6 hours' AND c.last_changed_capture_at<=coalesce((a.detail->'r124_attempt'->>'at')::timestamptz,'-infinity')))) END
 ), live AS MATERIALIZED (SELECT h.emp_code,h.work_date,h.lane,h.ci,h.co FROM hint h CROSS JOIN LATERAL (SELECT count(*) n,min(r.punch_date+r.punch_time) ci,max(r.punch_date+r.punch_time) co FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=h.emp_code AND r.parse_status='VALID' AND r.punch_date=h.work_date) raw WHERE raw.n=2 AND raw.ci=h.ci AND raw.co=h.co)

 SELECT l.emp_code,l.work_date,l.lane,l.ci,l.co FROM live l WHERE p_lane IN('ALL',l.lane)
 ORDER BY l.work_date DESC,l.emp_code LIMIT greatest(0,least(coalesce(p_limit,0),6))
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.discover_s043_pairs_r124(integer,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION ta_uta_prod_private.run_s043_recovery_r124(p_lane text DEFAULT 'ALL',p_limit int DEFAULT 2,p_preview boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE k record;r jsonb;v jsonb;g jsonb;t timestamptz:=clock_timestamp();lt timestamp:=t at time zone 'Asia/Bangkok';s text;n int:=0;attempted int:=0;held int:=0;passed int:=0;stats jsonb:='{}';attempt jsonb;err text;st text;
BEGIN
 IF current_user<>'postgres' OR p_lane NOT IN('ALL','WORKDAY','WEEKLY_OFF') OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 2 OR p_preview IS NULL THEN RAISE EXCEPTION 'R124_OWNER_OR_LIMIT'; END IF;
 IF lt::time BETWEEN time '20:45' AND time '21:40' THEN RETURN jsonb_build_object('status','YIELD_IMPORT_WINDOW'); END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES'); END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.discover_s043_pairs_r124(integer,text)'::regprocedure)) IS DISTINCT FROM '0fde9782d065e8ab3fb52c82ee8f2832'
 OR md5(pg_get_functiondef('ta_uta_prod_private.recover_s043_pair_r124(text,date,boolean)'::regprocedure)) IS DISTINCT FROM '116f492a88610b2953ab7f94c0a4e569'
 OR md5(pg_get_functiondef('ta_uta_prod_private.recover_late_weekly_off_r124(text,date,boolean)'::regprocedure)) IS DISTINCT FROM 'de90174de637db8eaf64dbeb2c4b462c'
 OR md5(pg_get_functiondef('ta_uta_prod_private.verify_s043_pair_r124(text,date,jsonb)'::regprocedure)) IS DISTINCT FROM '7ca7b9800adf9a2cc09fbaa1c93dcb32'
 OR md5(pg_get_functiondef('ta_uta_prod_private.shared_postcheck_r70()'::regprocedure)) IS DISTINCT FROM 'e9cf61bb910c38bd8fbe2f4d371fdf93'
 OR ta_uta_prod_private.assert_baseline_r1()<>14 THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED'); END IF;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND enabled)
 OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IS DISTINCT FROM 'COMPLETED')
 OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING')
 OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND daily_limit-day_handled>=100)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND max_total_steps-handled_steps>=100)
 THEN RETURN jsonb_build_object('status','YIELD_WORKER'); END IF;
 g:=ta_uta_prod_private.shared_postcheck_r70(); IF g->>'status' IS DISTINCT FROM 'POSTCHECK_OK' THEN RETURN g;END IF;
 FOR k IN SELECT * FROM ta_uta_prod_private.discover_s043_pairs_r124(p_limit,p_lane) LOOP
 EXIT WHEN clock_timestamp()-t>interval '18 seconds';
 BEGIN
 r:=CASE WHEN k.lane='WORKDAY' THEN ta_uta_prod_private.recover_s043_pair_r124(k.emp_code,k.work_date,true) ELSE ta_uta_prod_private.recover_late_weekly_off_r124(k.emp_code,k.work_date,true) END;v:=r;
 IF r->>'status'='PREVIEW_ROLLED_BACK' THEN
 IF r->>'independent_postcheck' IS DISTINCT FROM 'true' OR (r->>'in')::timestamp IS DISTINCT FROM k.ci OR (r->>'out')::timestamp IS DISTINCT FROM k.co THEN RAISE EXCEPTION 'R124_PREVIEW_PARITY';END IF;
 IF NOT p_preview THEN
 v:=CASE WHEN k.lane='WORKDAY' THEN ta_uta_prod_private.recover_s043_pair_r124(k.emp_code,k.work_date,false) ELSE ta_uta_prod_private.recover_late_weekly_off_r124(k.emp_code,k.work_date,false) END;
 IF v->>'status'='COMMITTED' AND (v->>'independent_postcheck' IS DISTINCT FROM 'true' OR (v->>'in') IS DISTINCT FROM (r->>'in') OR (v->>'out') IS DISTINCT FROM (r->>'out') OR (v->>'paid') IS DISTINCT FROM (r->>'paid') OR (v->>'regular') IS DISTINCT FROM (r->>'regular') OR (v->>'ot') IS DISTINCT FROM (r->>'ot') OR (v->>'comp_off_earned') IS DISTINCT FROM (r->>'comp_off_earned') OR (v->>'raw_in_id') IS DISTINCT FROM (r->>'raw_in_id') OR (v->>'raw_out_id') IS DISTINCT FROM (r->>'raw_out_id')) THEN RAISE EXCEPTION 'R124_COMMIT_PARITY'; END IF;
 END IF;
 END IF;
 EXCEPTION WHEN OTHERS THEN GET STACKED DIAGNOSTICS err=MESSAGE_TEXT,st=RETURNED_SQLSTATE;v:=jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,140),'sqlstate',st); END;
 s:=coalesce(v->>'status','UNKNOWN');attempted:=attempted+1;
 stats:=jsonb_set(stats,ARRAY[s],to_jsonb(coalesce((stats->>s)::int,0)+1),true);
 IF s='COMMITTED' THEN n:=n+1; 
 ELSIF s='PREVIEW_ROLLED_BACK' THEN passed:=passed+1;
 ELSIF s IN('BUSY','BUSY_NO_CHANGES','YIELD_CAPACITY','YIELD_WORKER','HOLD_SHARED_POSTCHECK','STOP_BASELINE','STOP_BASELINE_CHANGED','YIELD_IMPORT_WINDOW') THEN
 RETURN v||jsonb_build_object('lane',p_lane,'attempted',attempted,'recovered',n,'routes',stats);
 ELSE
 held:=held+1;
 IF NOT p_preview THEN
 attempt:=jsonb_build_object('at',clock_timestamp(),'lane',k.lane,'result',v);
 IF k.lane='WORKDAY' THEN
 INSERT INTO ta_uta_prod_private.r46_context_recovery_audit(emp_code,work_date,status,detail) values(k.emp_code,k.work_date,'HOLD',jsonb_build_object('status','HOLD_R124_REVIEW','recovery_lane','R124_AUTO_REVIEW','r124_attempt',attempt))
 ON CONFLICT(emp_code,work_date) DO UPDATE SET detail=r46_context_recovery_audit.detail||jsonb_build_object('r124_attempt',attempt) WHERE r46_context_recovery_audit.status='HOLD';
 ELSE
 INSERT INTO ta_uta_prod_private.r46_natural_off_audit(emp_code,work_date,status,detail) values(k.emp_code,k.work_date,'HOLD',jsonb_build_object('status','HOLD_R124_REVIEW','recovery_lane','R124_AUTO_REVIEW','r124_attempt',attempt))
 ON CONFLICT(emp_code,work_date) DO UPDATE SET detail=r46_natural_off_audit.detail||jsonb_build_object('r124_attempt',attempt) WHERE r46_natural_off_audit.status='HOLD';
 END IF;
 END IF;
 END IF;
 END LOOP;
 RETURN jsonb_build_object('status',case when n>0 then 'BATCH_COMMITTED' when p_preview then 'PREVIEW_COMPLETE' else 'SCAN_COMPLETE' end,'lane',p_lane,'attempted',attempted,'recovered',n,'preview_passed',passed,'held',held,'punches',n*2,'routes',stats,'runtime_ms',round(extract(epoch from clock_timestamp()-t)*1000,1));
 EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');
END $fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.run_s043_recovery_r124(text,integer,boolean) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.tick_supplemental_recovery_r124()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE r jsonb;t timestamptz:=clock_timestamp();lt timestamp:=t AT TIME ZONE 'Asia/Bangkok';m int:=extract(minute FROM lt)::int;lane text;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R124_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r114()'::regprocedure)) IS DISTINCT FROM '1532a6126799ab4bb77df7da06849b6f'
 OR md5(pg_get_functiondef('ta_uta_prod_private.run_s043_recovery_r124(text,integer,boolean)'::regprocedure)) IS DISTINCT FROM 'b2a0f66c596ba812f2b8abbf5f7c0a50' THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
 -- Preserve the holiday-priority slots and the former R100/R114 workflow.
 IF m IN(11,41) OR m NOT IN(1,21,31,51) THEN
  r:=ta_uta_prod_private.tick_supplemental_recovery_r114();
  IF r->>'status'='SCAN_COMPLETE' AND r->>'attempted'='0' AND clock_timestamp()-t<interval '5 seconds' AND m IN(11,41) THEN
   RETURN ta_uta_prod_private.run_s043_recovery_r124('ALL',2,false)||jsonb_build_object('previous_lane',r,'router','R124');
  END IF;
  RETURN r;
 END IF;
 lane:=case when m IN(1,31) THEN 'WORKDAY' ELSE 'WEEKLY_OFF' END;
 r:=ta_uta_prod_private.run_s043_recovery_r124(lane,2,false);
 IF r->>'status'='SCAN_COMPLETE' AND r->>'attempted'='0' AND clock_timestamp()-t<interval '5 seconds' THEN
   RETURN ta_uta_prod_private.tick_supplemental_recovery_r114()||jsonb_build_object('r124_idle',r);
 END IF;
 RETURN r||jsonb_build_object('router','R124');
END $fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_supplemental_recovery_r124() FROM PUBLIC,anon,authenticated,service_role;
DO $guard$
DECLARE j cron.job%rowtype;
BEGIN
 SELECT * INTO STRICT j FROM cron.job WHERE jobname='timeclock_r99_verified_raw_workday_10min';
 IF j.schedule IS DISTINCT FROM '1,11,21,31,41,51 * * * *' OR j.username IS DISTINCT FROM 'postgres' OR j.active IS DISTINCT FROM true OR j.command IS DISTINCT FROM 'SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(4); SELECT ta_uta_prod_private.tick_supplemental_recovery_r114();' THEN RAISE EXCEPTION 'R124_CRON_BASELINE_CHANGED'; END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RAISE EXCEPTION 'R124_WORKER_BUSY_NO_CHANGES'; END IF;
 PERFORM cron.alter_job(job_id=>j.jobid,command=>'SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(4); SELECT ta_uta_prod_private.tick_supplemental_recovery_r124();');
END $guard$;