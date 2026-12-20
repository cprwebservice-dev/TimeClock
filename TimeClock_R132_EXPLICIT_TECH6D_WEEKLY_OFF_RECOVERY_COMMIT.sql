-- R132: classical explicit TECH_6D/ST6/S043 Sunday context (one effective assignment per day).
-- Four previews passed. The only permitted preceding-day change is schedule_source from WORK_PATTERN_DEFAULT_SHIFT to EMPLOYEE_DEFAULT_SHIFT, verified against current explicit master; all other fields, hours and neighboring credits unchanged.
-- Preview always rolls back; actual requires active Recovery and shared postcheck.
CREATE OR REPLACE FUNCTION ta_uta_prod_private.recover_explicit_weekly_off_r132(p_emp text, p_day date, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
declare e text:=public.normalize_emp_code(p_emp); d date:=p_day; k record; ci timestamp; co timestamp; n int; h text; ch text; v jsonb; c public.ta_attendance_calculations%rowtype; reg numeric; ot numeric; report jsonb; err text; st text; prev jsonb; nxt jsonb; nxt2 jsonb; expected_credit int; g jsonb; prev_hash text; changed_keys text; prev_source_reconciled boolean:=false; previous_before_hash text;
begin
 if current_user<>'postgres' or p_preview is null then raise exception 'R45RAWPAIR_OWNER'; end if;
 if d is null or d<greatest(date '2026-12-02',(statement_timestamp() at time zone 'Asia/Bangkok')::date-62) or d>(statement_timestamp() at time zone 'Asia/Bangkok')::date-2 then return jsonb_build_object('status','HOLD_DATE'); end if;
 if not pg_try_advisory_xact_lock(616,1606) or not pg_try_advisory_xact_lock(616,1601) then return jsonb_build_object('status','BUSY_NO_CHANGES'); end if;
 if md5(pg_get_functiondef('ta_uta_prod_private.recover_late_weekly_off_r124(text,date,boolean)'::regprocedure)) IS DISTINCT FROM 'de90174de637db8eaf64dbeb2c4b462c'
 or md5(pg_get_functiondef('ta_uta_prod_private.recover_late_weekly_off_r123(text,date,boolean)'::regprocedure)) IS DISTINCT FROM '937fbe216a1f54fa4debc879f180ae96'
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
 if not p_preview then g:=ta_uta_prod_private.shared_postcheck_r70();
 if g->>'status' is distinct from 'POSTCHECK_OK' then return jsonb_build_object('status','HOLD_SHARED_POSTCHECK','gate',g); end if; end if;
 lock table public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.r46_natural_off_audit in share row exclusive mode nowait;
 lock table public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,ta_uta_prod_private.r90_csv_endpoint_receipts,public.ta_time_csv_import_batches,public.ta_time_correction_requests,ta_uta_prod_private.reprocessing_worklist_r1 in share mode nowait;
 if nullif(e,'') is null or not exists(select 1 from ta_uta_prod_private.r46_natural_off_audit a where a.emp_code=e and a.work_date=d and a.status='HOLD' and a.detail->>'recovery_lane'='R124_AUTO_REVIEW' and a.detail->'r124_attempt'->'result'->>'status'='HOLD_STRICT_CONTEXT') or exists(select 1 from ta_uta_prod_private.r46_natural_off_audit x where x.emp_code=e and x.work_date=d and x.status<>'HOLD')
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
 if exists(select 1 from generate_series(-2,1) g(x) where public._ta_missing_punch_hold_r28b(e,d+x) is distinct from true or public._ta_is_employee_suspended_v616az(e,d+x) is distinct from false or not exists(select 1 from public._ta_resolve_effective_normal_shift_v61476(e,d+x) z where z.is_night_shift is false and z.effective_shift_code='S043' and z.shift_start_time='08:30' and z.shift_end_time='17:30') or (select count(*) from public.ta_employee_work_patterns p where p.emp_code=e and p.effective_from<=d+x and coalesce(p.effective_to,'infinity')>=d+x)<>1 or not exists(select 1 from public.ta_employee_work_patterns p where p.emp_code=e and p.effective_from<=d+x and coalesce(p.effective_to,'infinity')>=d+x and p.pattern_code='TECH_6D' and p.default_template_code='ST6' and p.default_shift_code='S043') or (select count(*) from public.ta_resolve_employee_work_pattern_v651(e,d+x) p where p.pattern_code='TECH_6D' and p.weekly_off_dows=array[0] and p.default_shift_code='S043' and p.default_template_code='ST6' and p.break_minutes=60 and p.standard_work_minutes=480 and p.work_days_per_week=6)=0 or not exists(select 1 from public._ta_resolve_effective_normal_shift_v61476(e,d+x) z where z.pattern_code='TECH_6D' and z.schedule_source='EMPLOYEE_DEFAULT_SHIFT' and z.employee_default_shift_code='S043'))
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
 or (not p_preview and not exists(select 1 from ta_uta_prod_private.r44b4_control where singleton and enabled))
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
 select e,x.ts::date,x.ts::time,x.mode,'TEXTTIME_R46','TEXTTIME_EMAIL','Guarded natural weekly off recovery','TEXTTIME','TEXTTIME_R46_NATURAL_OFF',r.line_no,jsonb_build_object('batch_id',r.batch_id,'raw_punch_id',r.id,'work_date',d,'source_coverage_verified',false,'recovery_version','R132_EXPLICIT_WEEKLY_OFF'),'TEXTTIME_R46OFF:'||md5(e||'|'||d||'|'||x.mode||'|'||r.id)
 from (values(k.i,ci,'IN'),(k.o,co,'OUT')) x(id,ts,mode) join public.ta_texttime_raw_punches_v616gm02 r on r.id=x.id;
 get diagnostics n=row_count; if n<>2 then raise exception 'R46OFF_INSERT';end if;
 v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,array[e]);
 select * into strict c from public.ta_attendance_calculations x where x.emp_code=e and x.work_date=d;
 if v->>'recalculated' is distinct from 'true' or not exists(select 1 from public.attendance_workday a where a.emp_code=e and a.work_date=d and a.expected_day=0 and a.source_in_date+a.first_in=ci and a.source_out_date+a.last_out=co) or c.expected_day is distinct from 0 or c.day_type is distinct from 'WEEKLY_OFF' or c.calculation_status is distinct from 'WORKED_ON_WEEKLY_OFF' or c.planned_start_at is distinct from d+time '08:30' or c.planned_end_at is distinct from d+time '17:30' or c.break_deducted_minutes is distinct from 60 or c.paid_work_minutes is distinct from reg or c.offday_work_minutes is distinct from reg or c.regular_minutes is distinct from 0 or c.overtime_minutes is distinct from 0 or c.absence_minutes is distinct from 0 or c.comp_off_earned is distinct from c.allow_comp_off or public._ta_pattern_ge_neighbor_hash_v616ge(e,d) is distinct from h then raise exception 'R46OFF_TARGET_PARITY';end if;
 h:=public._ta_pattern_ge_neighbor_hash_v616ge(e,d-1);
 v:=public._ta_rebuild_recalculate_schedule_v616ba(d-1,d-1,array[e]);
 if v->>'recalculated' is distinct from 'true' or (ta_uta_prod_private.business_snapshot_r46(e,d-1) is distinct from prev and not (prev->'workday'->0->>'schedule_source'='WORK_PATTERN_DEFAULT_SHIFT' and jsonb_array_length(prev->'workday')=1 and prev->'workday'->0->>'shift_code'='S043' and ta_uta_prod_private.business_snapshot_r46(e,d-1)=jsonb_set(prev,'{workday,0,schedule_source}',to_jsonb('EMPLOYEE_DEFAULT_SHIFT'::text),false))) or ta_uta_prod_private.business_snapshot_r46(e,d+1) is distinct from nxt or ta_uta_prod_private.business_snapshot_r46(e,d+2) is distinct from nxt2 or public._ta_pattern_ge_neighbor_hash_v616ge(e,d-1) is distinct from h or (select md5(coalesce(jsonb_agg(to_jsonb(x) order by x.id)::text,'[]')) from public.ta_comp_off_credits x where not(x.emp_code=e and x.earned_from_date=d)) is distinct from ch then select string_agg(s.section||'.'||f.key,',' order by s.section,f.key) into changed_keys from (values('workday'),('calc'),('segments')) s(section) cross join lateral jsonb_each(coalesce(prev->s.section->0,'{}'::jsonb)) f where f.value is distinct from (ta_uta_prod_private.business_snapshot_r46(e,d-1)->s.section->0->f.key);raise exception 'R46OFF_PREVIOUS_PARITY p:% n:% n2:% h:% c:% keys:%',ta_uta_prod_private.business_snapshot_r46(e,d-1) is not distinct from prev,ta_uta_prod_private.business_snapshot_r46(e,d+1) is not distinct from nxt,ta_uta_prod_private.business_snapshot_r46(e,d+2) is not distinct from nxt2,public._ta_pattern_ge_neighbor_hash_v616ge(e,d-1) is not distinct from h,(select md5(coalesce(jsonb_agg(to_jsonb(x) order by x.id)::text,'[]')) from public.ta_comp_off_credits x where not(x.emp_code=e and x.earned_from_date=d)) is not distinct from ch,left(coalesce(changed_keys,'other'),85);end if;
 previous_before_hash:=jsonb_hash_extended(prev,0)::text;prev_source_reconciled:=ta_uta_prod_private.business_snapshot_r46(e,d-1) is distinct from prev;prev:=ta_uta_prod_private.business_snapshot_r46(e,d-1);
 expected_credit:=case when c.comp_off_earned then 1 else 0 end;
 if (select count(*) from public.ta_comp_off_credits x where x.emp_code=e and x.earned_from_date=d)<>expected_credit then raise exception 'R46OFF_CREDIT_COUNT';end if;
 if c.comp_off_earned and not exists(select 1 from public.ta_comp_off_credits x where x.emp_code=e and x.earned_from_date=d and x.earned_units=1 and x.used_units=0 and x.status='AVAILABLE' and x.source_type='AUTO_WEEKLY_OFF_WORK') then raise exception 'R46OFF_CREDIT_PARITY';end if;
 report:=jsonb_build_object('status',case when p_preview then 'PREVIEW_ROLLED_BACK' else 'COMMITTED' end,'in',ci,'out',co,'paid',reg,'offday_minutes',reg,'regular',0,'ot',0,'comp_off_earned',c.comp_off_earned,'previous_hash',jsonb_hash_extended(prev,0)::text,'previous_before_hash',previous_before_hash,'previous_schedule_source_reconciled',prev_source_reconciled,'punches',case when p_preview then 0 else 2 end,'finalization_authorized',false,'source_coverage_verified',false,'recovery_lane','R132_EXPLICIT_WEEKLY_OFF','raw_in_id',k.i,'raw_out_id',k.o,'next_parity',true,'next2_parity',true);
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
$function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.recover_explicit_weekly_off_r132(text,date,boolean) FROM PUBLIC,anon,authenticated,service_role;


CREATE OR REPLACE FUNCTION ta_uta_prod_private.run_explicit_weekly_off_r132(p_preview boolean DEFAULT true) RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE k record;r jsonb;v jsonb;st text;
BEGIN
IF current_user<>'postgres' OR p_preview IS NULL THEN RAISE EXCEPTION 'R132_OWNER';END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.recover_explicit_weekly_off_r132(text,date,boolean)'::regprocedure)) IS DISTINCT FROM '373c398e19b4334059df087d9d577321' OR ta_uta_prod_private.assert_baseline_r1()<>14 THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
IF (clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time '20:45' AND time '21:40' THEN RETURN jsonb_build_object('status','YIELD_IMPORT_WINDOW');END IF;
IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
IF NOT p_preview AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND enabled) THEN RETURN jsonb_build_object('status','YIELD_WORKER','attempted',0);END IF;
SELECT a.emp_code,a.work_date INTO k FROM ta_uta_prod_private.r46_natural_off_audit a
CROSS JOIN LATERAL public.ta_resolve_employee_work_pattern_v651(a.emp_code,a.work_date) p
WHERE a.status='HOLD' AND a.detail->>'recovery_lane'='R124_AUTO_REVIEW' AND a.detail->'r124_attempt'->'result'->>'status'='HOLD_STRICT_CONTEXT'
AND p.pattern_code='TECH_6D' AND p.default_template_code='ST6' AND p.default_shift_code='S043' AND extract(dow FROM a.work_date)::int=ANY(p.weekly_off_dows)
AND a.work_date BETWEEN greatest(date '2026-12-02',(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-62) AND (statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-3
AND ((a.detail->'r132_attempt'->>'at') IS NULL OR (a.detail->'r132_attempt'->>'at')::timestamptz<statement_timestamp()-interval '12 hours')
ORDER BY a.work_date,a.emp_code LIMIT 1;
IF NOT FOUND THEN RETURN jsonb_build_object('status','SCAN_COMPLETE','attempted',0,'recovered',0);END IF;
BEGIN
r:=ta_uta_prod_private.recover_explicit_weekly_off_r132(k.emp_code,k.work_date,true);v:=r;
IF r->>'status'='PREVIEW_ROLLED_BACK' THEN
 IF r->>'independent_postcheck' IS DISTINCT FROM 'true' OR r->>'worker_keys' IS DISTINCT FROM '2' OR r->>'finalization_authorized' IS DISTINCT FROM 'false' OR r->>'source_coverage_verified' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'R132_PREVIEW_PARITY';END IF;
 IF NOT p_preview THEN
 v:=ta_uta_prod_private.recover_explicit_weekly_off_r132(k.emp_code,k.work_date,false);
 IF v->>'status'='COMMITTED' AND ((v-array['status','punches']) IS DISTINCT FROM (r-array['status','punches']) OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r46_natural_off_audit a WHERE a.emp_code=k.emp_code AND a.work_date=k.work_date AND a.status='VERIFIED' AND a.detail=v)) THEN RAISE EXCEPTION 'R132_COMMIT_PARITY';END IF;
 END IF;
END IF;
EXCEPTION WHEN OTHERS THEN v:=jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(SQLERRM,140),'sqlstate',SQLSTATE);END;
st:=coalesce(v->>'status','UNKNOWN');
IF st='COMMITTED' THEN RETURN jsonb_build_object('status','BATCH_COMMITTED','attempted',1,'recovered',1,'verified',1);
ELSIF st='PREVIEW_ROLLED_BACK' OR st IN('BUSY','BUSY_NO_CHANGES','YIELD_WORKER','YIELD_CAPACITY','STOP_BASELINE_CHANGED','HOLD_SHARED_POSTCHECK') THEN RETURN v||jsonb_build_object('attempted',1);
ELSIF st='HOLD_ROLLED_BACK' AND coalesce(v->>'reason','') LIKE 'R123_WORKER_SCOPE%' THEN RETURN jsonb_build_object('status','YIELD_WORKER_SCOPE','attempted',1,'recovered',0);
END IF;
IF NOT p_preview THEN UPDATE ta_uta_prod_private.r46_natural_off_audit SET detail=detail||jsonb_build_object('r132_attempt',jsonb_build_object('at',clock_timestamp(),'result',v)) WHERE emp_code=k.emp_code AND work_date=k.work_date AND status='HOLD';END IF;
RETURN jsonb_build_object('status','SCAN_COMPLETE','attempted',1,'held',1,'recovered',0,'reason',st);
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.run_explicit_weekly_off_r132(boolean) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_recovery_r132() RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $fn$
DECLARE t timestamptz:=clock_timestamp();lt timestamp:=t AT TIME ZONE 'Asia/Bangkok';r jsonb;
BEGIN
IF current_user<>'postgres' THEN RAISE EXCEPTION 'R132_OWNER';END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.tick_recovery_r131()'::regprocedure)) IS DISTINCT FROM 'b5595449ae04368dde228deb4bdf0623' OR md5(pg_get_functiondef('ta_uta_prod_private.run_explicit_weekly_off_r132(boolean)'::regprocedure)) IS DISTINCT FROM 'a957f05ccfdaad5df829e84a05f005e1' THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
IF extract(minute FROM lt)::int IN(16,56) AND lt::time NOT BETWEEN time '20:45' AND time '21:40' AND EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND enabled) THEN
 r:=ta_uta_prod_private.run_explicit_weekly_off_r132(false);
 IF r->>'status' IS DISTINCT FROM 'SCAN_COMPLETE' OR r->>'attempted' IS DISTINCT FROM '0' OR clock_timestamp()-t>interval '5 seconds' THEN RETURN r||jsonb_build_object('router','R132');END IF;
END IF;
RETURN ta_uta_prod_private.tick_recovery_r131();
END
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_recovery_r132() FROM PUBLIC,anon,authenticated,service_role;
DO $guard$
DECLARE j record;
BEGIN
SELECT * INTO STRICT j FROM cron.job WHERE jobname='timeclock_r44b4_guarded_missing_recovery';
IF NOT j.active OR j.schedule IS DISTINCT FROM '6,9,16,19,26,29,36,39,46,49,56,59 * * * *' OR j.command IS DISTINCT FROM 'SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(2); SELECT ta_uta_prod_private.tick_recovery_r131();' THEN RAISE EXCEPTION 'R132_CRON_BASELINE';END IF;
PERFORM cron.alter_job(j.jobid,command:='SET statement_timeout=''45s''; SET lock_timeout=''1s''; SELECT pg_sleep(2); SELECT ta_uta_prod_private.tick_recovery_r132();');
END
$guard$;