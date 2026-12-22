-- Production migration 20261221165129: r168_isolate_current_day_review_from_verified_intake
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
DO $g$ BEGIN IF md5(pg_get_functiondef('ta_uta_prod_private.apply_pattern_s043_scoped_r166(uuid,integer,boolean)'::regprocedure)) IS DISTINCT FROM '52c34330d8b3d985c99d0015598b08da' OR md5(pg_get_functiondef('ta_uta_prod_private.apply_safe_normal_scoped_r166(uuid,integer,boolean)'::regprocedure)) IS DISTINCT FROM 'f3937b8711d388171d7fdb183a149837' OR md5(pg_get_functiondef('ta_uta_prod_private.auto_tick_scoped_r166()'::regprocedure)) IS DISTINCT FROM '807f581fe5e91ceca80f8fa3335dee9d' OR md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_r166()'::regprocedure)) IS DISTINCT FROM '5f822a988b442449b97741989ab56053' THEN RAISE EXCEPTION 'R168 baseline changed';END IF;END $g$;
CREATE FUNCTION ta_uta_prod_private.defer_same_batch_review_r168(p_batch uuid,p_emp text,p_day date,p_source timestamptz,p_lo date,p_hi date) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog,public AS $f$
SELECT coalesce(p_batch IS NOT NULL AND p_lo IS NOT NULL AND p_hi IS NOT NULL AND p_day=p_hi AND p_day=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date
 AND EXISTS(SELECT 1 FROM ta_uta_prod_private.r136_finished_day_retry r WHERE r.emp_code=p_emp AND r.work_date=p_day AND r.source_at=p_source AND r.detail->>'status'='HOLD_PAIR_WINDOW')
 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=p_emp AND l.inout_date=p_day)=2
 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=p_emp AND l.inout_date=p_day AND l.raw_data->>'batch_id'=p_batch::text AND l.raw_data->>'work_date'=p_day::text AND l.source_file IN('TEXTTIME_V3_AUTO_NORMAL','TEXTTIME_V3_PATTERN_S043') AND l.normalized_mode='IN')=1
 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=p_emp AND l.inout_date=p_day AND l.raw_data->>'batch_id'=p_batch::text AND l.raw_data->>'work_date'=p_day::text AND l.source_file IN('TEXTTIME_V3_AUTO_NORMAL','TEXTTIME_V3_PATTERN_S043') AND l.normalized_mode='OUT')=1
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=p_emp AND a.work_date=p_day)
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_calculations a WHERE a.emp_code=p_emp AND a.work_date=p_day)
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_segment_results a WHERE a.emp_code=p_emp AND a.work_date=p_day),false);
$f$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.apply_pattern_s043_scoped_r168(p_batch_id uuid, p_limit integer DEFAULT 25, p_dry_run boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_mode text;
  v_import boolean;
  v_auto boolean;
  v_candidates integer:=0;
  v_inserted integer:=0;
  v_pending_before bigint:=0;
  v_pending_after bigint:=0;
  v_failed_before bigint:=0;
  -- TT_R4_APPLY_GATE: mirror Auto Tick R2/R3 date envelope.
  v_scope record;
  v_batch_min_date date;
  v_batch_max_date date;
  v_batch_dates_ok boolean:=false;
  v_today date:=(now() AT TIME ZONE 'Asia/Bangkok')::date;
  v_limit integer:=greatest(1,least(coalesce(p_limit,25),100));
begin
  -- Serialize all real GM05B apply calls.
  -- TT_R4_APPLY_GATE: same attendance lock as Auto Tick; reentrant in its transaction.
  if not pg_try_advisory_xact_lock(616,1601) then
    raise exception 'TT_R4_BUSY_ATTENDANCE_WORKER';
  end if;

  perform pg_advisory_xact_lock(hashtext('ta_texttime_apply_pattern_s043_batch_v616gm06b:'||p_batch_id::text));

  select count(*)::integer
  into v_candidates
  from public.ta_texttime_safe_pattern_s043_candidates_batch_v616gm06b(p_batch_id,v_limit);

  if coalesce(p_dry_run,true) then
    return jsonb_build_object(
      'status','DRY_RUN_PATTERN_DEFAULT_S043',
      'changed',false,
      'candidate_segments',v_candidates,
      'planned_punch_rows',v_candidates*2,
      'max_real_apply_segments',25
    );
  end if;

  select mode,import_enabled,auto_apply_enabled
  into v_mode,v_import,v_auto
  from public.ta_texttime_settings_v616gm02
  where singleton=true;

  if upper(coalesce(v_mode,''))<>'ACTIVE'
     or not coalesce(v_import,false)
     or not coalesce(v_auto,false) then
    raise exception
      'TEXTTIME_GM05B_BLOCKED: mode=% import_enabled=% auto_apply_enabled=%',
      coalesce(v_mode,'NULL'),coalesce(v_import,false),coalesce(v_auto,false);
  end if;

  -- TT_R4_APPLY_GATE: exclude only proven unrelated deferred rows.
  -- TT_R11_DYNAMIC_BOUNDARY: protect closed periods and adjacent certification.

  select min(r.punch_date),max(r.punch_date),
         count(*)>0 AND count(r.punch_date)=count(*)
  into v_batch_min_date,v_batch_max_date,v_batch_dates_ok
  from public.ta_texttime_raw_punches_v616gm02 r
  where r.batch_id=p_batch_id and r.parse_status='VALID';
  SELECT * INTO v_scope FROM ta_uta_prod_private.gate_source_r166(p_batch_id);

  select
    count(*) filter(where p.status='PENDING' AND NOT coalesce(ta_uta_prod_private.defer_empty_or_unrelated_gf_r166(p.emp_code,p.work_date,p.last_source_at,v_scope.lo,v_scope.hi,v_scope.codes,v_scope.enqueued),false) AND NOT ta_uta_prod_private.defer_same_batch_review_r168(p_batch_id,p.emp_code,p.work_date,p.last_source_at,v_scope.lo,v_scope.hi) AND NOT public._ta_tt_r9_defer_reviewed_nextday(p_batch_id,p.emp_code,p.work_date) AND (
        coalesce(v_batch_dates_ok,false)
        AND (p.work_date NOT BETWEEN v_batch_min_date-1 AND v_batch_max_date+1
          OR /* D6B_PROTECTED_GF_KEY_ISOLATION */ (p.work_date<v_today
            AND date_trunc('month',p.work_date)::date <> DATE '2026-09-01'
            AND EXISTS (SELECT 1 FROM public.ta_system_periods sp
              WHERE sp.period_month=date_trunc('month',p.work_date)::date
                AND sp.schedule_open IS TRUE AND sp.certification_open IS TRUE
                AND v_today<=sp.schedule_edit_deadline AND v_today<=sp.attendance_certify_deadline)
            AND EXISTS (SELECT 1 FROM public.ta_attendance_certifications c
              WHERE c.work_date IN (p.work_date-1,p.work_date+1)
                AND upper(btrim(coalesce(c.status,'')))='CERTIFIED'
                AND public.normalize_emp_code(c.emp_code)=p.emp_code)))
        AND (
          (date_trunc('month',p.work_date)::date <> DATE '2026-09-01'
            AND EXISTS (SELECT 1 FROM public.ta_system_periods sp
              WHERE sp.period_month=date_trunc('month',p.work_date)::date
                AND (sp.schedule_open IS NOT TRUE OR v_today>sp.schedule_edit_deadline) IS TRUE
                AND (sp.certification_open IS NOT TRUE OR v_today>sp.attendance_certify_deadline) IS TRUE))
          OR p.work_date>=v_today
          OR (date_trunc('month',p.work_date)::date <> DATE '2026-09-01'
            AND EXISTS (SELECT 1 FROM public.ta_system_periods sp
              WHERE sp.period_month=date_trunc('month',p.work_date)::date
                AND sp.schedule_open IS TRUE AND sp.certification_open IS TRUE
                AND v_today<=sp.schedule_edit_deadline AND v_today<=sp.attendance_certify_deadline)
            AND EXISTS (SELECT 1 FROM public.ta_attendance_certifications c
              WHERE c.work_date IN (p.work_date-1,p.work_date+1)
                AND upper(btrim(coalesce(c.status,'')))='CERTIFIED'
                AND public.normalize_emp_code(c.emp_code)=p.emp_code))
        )
      ) IS NOT TRUE),
    count(*) filter(where p.status in ('FAILED','BLOCKED'))
  into v_pending_before,v_failed_before
  from public.ta_pattern_gf_punch_days_v616gf p;

  if v_pending_before<>0 then
    raise exception
      'TEXTTIME_GM05B_BLOCKED: existing punch worker queue has % PENDING row(s)',
      v_pending_before;
  end if;

  if v_failed_before<>0 then
    raise exception
      'TEXTTIME_GM05B_BLOCKED: existing punch worker queue has % FAILED/BLOCKED row(s)',
      v_failed_before;
  end if;

  if v_candidates=0 then
    return jsonb_build_object(
      'status','NO_SAFE_PATTERN_DEFAULT_S043_CANDIDATE',
      'changed',false,
      'candidate_segments',0,
      'inserted_punch_rows',0
    );
  end if;

  insert into public.time_logs(
    emp_code,
    inout_date,
    inout_time,
    inout_mode,
    verify_mode,
    reader_name,
    remarks,
    source_sheet,
    source_file,
    raw_data,
    source_hash
  )
  select
    p.emp_code,
    p.local_at::date,
    p.local_at::time,
    p.inout_mode,
    'TEXTTIME_V3_GM05B',
    'TEXTTIME_EMAIL',
    'GM05B guarded PATTERN_DEFAULT S043 apply',
    'TEXTTIME',
    'TEXTTIME_V3_PATTERN_S043',
    jsonb_build_object(
      'integration_stage','GM05B_PATTERN_DEFAULT_S043',
      'resolver_run_id',p.resolver_run_id,
      'batch_id',p.batch_id,
      'work_date',p.work_date,
      'segment_no',p.segment_no,
      'normalized_mode',p.normalized_mode,
      'schedule_source','PATTERN_DEFAULT',
      'effective_shift_code','S043'
    ),
    (
      'TEXTTIME_GM05B_PATTERN_S043:'||
      md5(
        p.batch_id||'|'||
        p.emp_code||'|'||
        p.work_date::text||'|'||
        p.segment_no::text||'|'||
        p.normalized_mode||'|'||
        p.local_at::text
      )
    )::text
  from (
    select
      c.resolver_run_id,
      c.batch_id,
      c.emp_code,
      c.work_date,
      c.segment_no,
      v.normalized_mode,
      v.inout_mode,
      v.local_at
    from public.ta_texttime_safe_pattern_s043_candidates_batch_v616gm06b(p_batch_id,v_limit) c
    cross join lateral (
      values
        ('IN'::text,'เข้า'::text,c.resolved_in_at),
        ('OUT'::text,'ออก'::text,c.resolved_out_at)
    ) v(normalized_mode,inout_mode,local_at)
  ) p;

  get diagnostics v_inserted=row_count;

  if v_inserted<>v_candidates*2 then
    raise exception
      'TEXTTIME_GM05B_ATOMICITY_ABORT: candidates=% expected_rows=% inserted_rows=%',
      v_candidates,v_candidates*2,v_inserted;
  end if;

  select count(*)
  into v_pending_after
  from public.ta_pattern_gf_punch_days_v616gf
  where status='PENDING';

  return jsonb_build_object(
    'status','APPLIED_PATTERN_DEFAULT_S043',
    'changed',true,
    'candidate_segments',v_candidates,
    'inserted_punch_rows',v_inserted,
    'pending_queue_after',v_pending_after
  );
end
$function$
;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.apply_safe_normal_scoped_r168(p_batch_id uuid, p_limit integer DEFAULT 25, p_dry_run boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_mode text;
  v_import boolean;
  v_auto boolean;
  v_candidates integer:=0;
  v_inserted integer:=0;
  v_pending_before bigint:=0;
  v_pending_after bigint:=0;
  -- TT_R4_APPLY_GATE: mirror Auto Tick R2/R3 date envelope.
  v_scope record;
  v_batch_min_date date;
  v_batch_max_date date;
  v_batch_dates_ok boolean:=false;
  v_today date:=(now() AT TIME ZONE 'Asia/Bangkok')::date;
  v_failed_before bigint:=0;
  v_limit integer:=greatest(1,least(coalesce(p_limit,25),100));
begin
  -- Serialize TextTime real-apply calls.
  -- TT_R4_APPLY_GATE: same attendance lock as Auto Tick; reentrant in its transaction.
  if not pg_try_advisory_xact_lock(616,1601) then
    raise exception 'TT_R4_BUSY_ATTENDANCE_WORKER';
  end if;

  perform pg_advisory_xact_lock(hashtext('ta_texttime_apply_safe_normal_batch_v616gm06b:'||p_batch_id::text));

  select count(*)::integer
    into v_candidates
  from public.ta_texttime_safe_normal_candidates_batch_v616gm06b(p_batch_id,v_limit);

  if coalesce(p_dry_run,true) then
    return jsonb_build_object(
      'status','DRY_RUN',
      'changed',false,
      'candidate_segments',v_candidates,
      'planned_punch_rows',v_candidates*2,
      'max_real_apply_segments',25
    );
  end if;

  select mode,import_enabled,auto_apply_enabled
    into v_mode,v_import,v_auto
  from public.ta_texttime_settings_v616gm02
  where singleton=true;

  if upper(coalesce(v_mode,''))='SHADOW'
     or not coalesce(v_import,false)
     or not coalesce(v_auto,false) then
    raise exception
      'TEXTTIME_AUTO_APPLY_BLOCKED: mode=% import_enabled=% auto_apply_enabled=%',
      coalesce(v_mode,'NULL'),coalesce(v_import,false),coalesce(v_auto,false);
  end if;

  -- TT_R4_APPLY_GATE: exclude only proven unrelated deferred rows.
  -- TT_R11_DYNAMIC_BOUNDARY: protect closed periods and adjacent certification.

  select min(r.punch_date),max(r.punch_date),
         count(*)>0 AND count(r.punch_date)=count(*)
  into v_batch_min_date,v_batch_max_date,v_batch_dates_ok
  from public.ta_texttime_raw_punches_v616gm02 r
  where r.batch_id=p_batch_id and r.parse_status='VALID';
  SELECT * INTO v_scope FROM ta_uta_prod_private.gate_source_r166(p_batch_id);

  select
    count(*) filter(where p.status='PENDING' AND NOT coalesce(ta_uta_prod_private.defer_empty_or_unrelated_gf_r166(p.emp_code,p.work_date,p.last_source_at,v_scope.lo,v_scope.hi,v_scope.codes,v_scope.enqueued),false) AND NOT ta_uta_prod_private.defer_same_batch_review_r168(p_batch_id,p.emp_code,p.work_date,p.last_source_at,v_scope.lo,v_scope.hi) AND NOT public._ta_tt_r9_defer_reviewed_nextday(p_batch_id,p.emp_code,p.work_date) AND (
        coalesce(v_batch_dates_ok,false)
        AND (p.work_date NOT BETWEEN v_batch_min_date-1 AND v_batch_max_date+1
          OR /* D6B_PROTECTED_GF_KEY_ISOLATION */ (p.work_date<v_today
            AND date_trunc('month',p.work_date)::date <> DATE '2026-09-01'
            AND EXISTS (SELECT 1 FROM public.ta_system_periods sp
              WHERE sp.period_month=date_trunc('month',p.work_date)::date
                AND sp.schedule_open IS TRUE AND sp.certification_open IS TRUE
                AND v_today<=sp.schedule_edit_deadline AND v_today<=sp.attendance_certify_deadline)
            AND EXISTS (SELECT 1 FROM public.ta_attendance_certifications c
              WHERE c.work_date IN (p.work_date-1,p.work_date+1)
                AND upper(btrim(coalesce(c.status,'')))='CERTIFIED'
                AND public.normalize_emp_code(c.emp_code)=p.emp_code)))
        AND (
          (date_trunc('month',p.work_date)::date <> DATE '2026-09-01'
            AND EXISTS (SELECT 1 FROM public.ta_system_periods sp
              WHERE sp.period_month=date_trunc('month',p.work_date)::date
                AND (sp.schedule_open IS NOT TRUE OR v_today>sp.schedule_edit_deadline) IS TRUE
                AND (sp.certification_open IS NOT TRUE OR v_today>sp.attendance_certify_deadline) IS TRUE))
          OR p.work_date>=v_today
          OR (date_trunc('month',p.work_date)::date <> DATE '2026-09-01'
            AND EXISTS (SELECT 1 FROM public.ta_system_periods sp
              WHERE sp.period_month=date_trunc('month',p.work_date)::date
                AND sp.schedule_open IS TRUE AND sp.certification_open IS TRUE
                AND v_today<=sp.schedule_edit_deadline AND v_today<=sp.attendance_certify_deadline)
            AND EXISTS (SELECT 1 FROM public.ta_attendance_certifications c
              WHERE c.work_date IN (p.work_date-1,p.work_date+1)
                AND upper(btrim(coalesce(c.status,'')))='CERTIFIED'
                AND public.normalize_emp_code(c.emp_code)=p.emp_code))
        )
      ) IS NOT TRUE),
    count(*) filter(where p.status in ('FAILED','BLOCKED'))
  into v_pending_before,v_failed_before
  from public.ta_pattern_gf_punch_days_v616gf p;

  if v_pending_before<>0 then
    raise exception
      'TEXTTIME_AUTO_APPLY_BLOCKED: existing punch worker queue has % PENDING row(s)',
      v_pending_before;
  end if;

  if v_failed_before<>0 then
    raise exception
      'TEXTTIME_AUTO_APPLY_BLOCKED: existing punch worker queue has % FAILED/BLOCKED row(s)',
      v_failed_before;
  end if;

  if v_candidates=0 then
    return jsonb_build_object(
      'status','NO_SAFE_CANDIDATE',
      'changed',false,
      'candidate_segments',0,
      'inserted_punch_rows',0
    );
  end if;

  insert into public.time_logs(
    emp_code,
    inout_date,
    inout_time,
    inout_mode,
    verify_mode,
    reader_name,
    remarks,
    source_sheet,
    source_file,
    raw_data,
    source_hash
  )
  select
    p.emp_code,
    p.local_at::date,
    p.local_at::time,
    p.inout_mode,
    'TEXTTIME_V3',
    'TEXTTIME_EMAIL',
    'GM05A guarded safe-normal auto apply',
    'TEXTTIME',
    'TEXTTIME_V3_AUTO_NORMAL',
    jsonb_build_object(
      'integration_stage','GM05A_AUTO_SAFE_NORMAL',
      'resolver_run_id',p.resolver_run_id,
      'batch_id',p.batch_id,
      'work_date',p.work_date,
      'segment_no',p.segment_no,
      'normalized_mode',p.normalized_mode,
      'explicit_shift_code','S043'
    ),
    (
      'TEXTTIME_AUTO_NORMAL:'||
      md5(
        p.batch_id||'|'||
        p.emp_code||'|'||
        p.work_date::text||'|'||
        p.segment_no::text||'|'||
        p.normalized_mode||'|'||
        p.local_at::text
      )
    )::text
  from (
    select
      c.resolver_run_id,
      c.batch_id,
      c.emp_code,
      c.work_date,
      c.segment_no,
      v.normalized_mode,
      v.inout_mode,
      v.local_at
    from public.ta_texttime_safe_normal_candidates_batch_v616gm06b(p_batch_id,v_limit) c
    cross join lateral (
      values
        ('IN'::text,'เข้า'::text,c.resolved_in_at),
        ('OUT'::text,'ออก'::text,c.resolved_out_at)
    ) v(normalized_mode,inout_mode,local_at)
  ) p;

  get diagnostics v_inserted = row_count;

  if v_inserted<>v_candidates*2 then
    raise exception
      'TEXTTIME_AUTO_APPLY_ATOMICITY_ABORT: candidates=% expected_rows=% inserted_rows=%',
      v_candidates,v_candidates*2,v_inserted;
  end if;

  select count(*) into v_pending_after
  from public.ta_pattern_gf_punch_days_v616gf
  where status='PENDING';

  return jsonb_build_object(
    'status','APPLIED_SAFE_NORMAL',
    'changed',true,
    'candidate_segments',v_candidates,
    'inserted_punch_rows',v_inserted,
    'pending_queue_after',v_pending_after
  );
end
$function$
;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.auto_tick_scoped_r168()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
 SET statement_timeout TO '240s'
 SET lock_timeout TO '5s'
AS $function$
declare
  v_ctl public.ta_texttime_auto_control_v616gm06b%rowtype;
  v_q public.ta_texttime_auto_queue_v616gm06b%rowtype;
  v_target_status text;
  v_gm04h jsonb;
  v_v3 jsonb;
  v_apply jsonb;
  v_auto boolean;
  v_limit integer;
  -- TT_TURBO_R1_DEFERRED_BOUNDARY
  -- TT_QUEUE_GATE_R2: defer only unrelated protected/unfinished work.
  v_scope record;
  v_batch_min_date date;
  v_batch_max_date date;
  v_batch_dates_ok boolean:=false;
  v_today date:=(now() AT TIME ZONE 'Asia/Bangkok')::date;
  v_gf_pending bigint:=0;
  v_gf_blocked bigint:=0;
  v_explicit integer:=0;
  v_pattern integer:=0;
  v_h uuid;
  v_t uuid;
  v_pilot boolean:=false;
  v_chunks_after integer:=0;
begin
  if not pg_try_advisory_xact_lock(616,1606) then
    return jsonb_build_object('status','BUSY_ANOTHER_GM06B_TICK');
  end if;

  -- Nonblocking shared lock with GF/GI and historical full-loop worker.
  if not pg_try_advisory_xact_lock(616,1601) then
    return jsonb_build_object('status','BUSY_ATTENDANCE_WORKER');
  end if;

  -- TT_R11_DYNAMIC_BOUNDARY: protect closed periods and adjacent certification.

  select * into v_ctl
  from public.ta_texttime_auto_control_v616gm06b
  where id=1
  for update;

  if not found then
    return jsonb_build_object('status','CONTROL_MISSING');
  end if;

  if not v_ctl.is_enabled then
    update public.ta_texttime_auto_control_v616gm06b
    set last_status='PAUSED',
        arm_mode='PAUSED',
        last_run_at=now(),
        updated_at=now()
    where id=1
      and coalesce(last_status,'') not in (
        'PILOT_CHUNK_APPLIED_PAUSED',
        'PILOT_COMPLETED_NO_CANDIDATE',
        'PILOT_RESOLVED_ONLY_PAUSED',
        'PILOT_EXPIRED',
        'STOP_GF_BLOCKED',
        'STOP_UNEXPECTED_ERROR'
      );
    return jsonb_build_object('status','PAUSED');
  end if;

  v_pilot:=coalesce(v_ctl.arm_mode,'PAUSED')='PILOT_NEXT_BATCH';

  if v_pilot
     and v_ctl.pilot_expires_at is not null
     and clock_timestamp()>=v_ctl.pilot_expires_at then
    update public.ta_texttime_auto_control_v616gm06b
    set is_enabled=false,
        arm_mode='PAUSED',
        last_status='PILOT_EXPIRED',
        pilot_completed_at=now(),
        last_run_at=now(),
        updated_at=now()
    where id=1;

    return jsonb_build_object(
      'status','PILOT_EXPIRED',
      'target_batch_id',v_ctl.pilot_target_batch_id
    );
  end if;

  -- PILOT: once a target is selected, no other batch may be processed.
  if v_pilot and v_ctl.pilot_target_batch_id is not null then
    select * into v_q
    from public.ta_texttime_auto_queue_v616gm06b
    where batch_id=v_ctl.pilot_target_batch_id
      and status in ('PENDING','WAITING_ATTENDANCE')
    for update skip locked;

    if not found then
      select status into v_target_status
      from public.ta_texttime_auto_queue_v616gm06b
      where batch_id=v_ctl.pilot_target_batch_id;

      if v_target_status in ('COMPLETED','RESOLVED_ONLY','FAILED') then
        update public.ta_texttime_auto_control_v616gm06b
        set is_enabled=false,
            arm_mode='PAUSED',
            last_status=case v_target_status
              when 'COMPLETED' then 'PILOT_TARGET_COMPLETED_PAUSED'
              when 'RESOLVED_ONLY' then 'PILOT_TARGET_RESOLVED_ONLY_PAUSED'
              else 'STOP_PILOT_TARGET_FAILED'
            end,
            pilot_completed_at=now(),
            last_run_at=now(),
            updated_at=now()
        where id=1;

        return jsonb_build_object(
          'status','PILOT_TARGET_TERMINAL_PAUSED',
          'target_batch_id',v_ctl.pilot_target_batch_id,
          'queue_status',v_target_status
        );
      end if;

      update public.ta_texttime_auto_control_v616gm06b
      set last_status='PILOT_TARGET_BUSY_OR_NOT_READY',
          last_run_at=now(),
          updated_at=now()
      where id=1;

      return jsonb_build_object(
        'status','PILOT_TARGET_BUSY_OR_NOT_READY',
        'target_batch_id',v_ctl.pilot_target_batch_id,
        'queue_status',v_target_status
      );
    end if;

  else
    -- No pilot target yet, or future LIVE mode: take the oldest eligible queue row.
    select * into v_q
    from public.ta_texttime_auto_queue_v616gm06b
    where status in ('PENDING','WAITING_ATTENDANCE')
    order by enqueued_at,batch_id
    for update skip locked
    limit 1;

    if not found then
      update public.ta_texttime_auto_control_v616gm06b
      set last_status=case when v_pilot
             then 'PILOT_ARMED_WAITING_NEXT_BATCH'
             else 'IDLE'
          end,
          last_run_at=now(),
          updated_at=now()
      where id=1;

      return jsonb_build_object(
        'status',case when v_pilot
          then 'PILOT_ARMED_WAITING_NEXT_BATCH'
          else 'IDLE'
        end
      );
    end if;

    if v_pilot then
      update public.ta_texttime_auto_control_v616gm06b
      set pilot_target_batch_id=v_q.batch_id,
          pilot_started_at=coalesce(pilot_started_at,now()),
          last_status='PILOT_TARGET_LOCKED',
          last_run_at=now(),
          updated_at=now()
      where id=1;

      v_ctl.pilot_target_batch_id:=v_q.batch_id;
    end if;
  end if;

  -- Conservative date envelope: include adjacent work dates for cross-midnight
  -- punches. Missing/NULL dates fail closed (do not exclude deferred work).
  select min(r.punch_date),max(r.punch_date),
         count(*)>0 AND count(r.punch_date)=count(*)
  into v_batch_min_date,v_batch_max_date,v_batch_dates_ok
  from public.ta_texttime_raw_punches_v616gm02 r
  where r.batch_id=v_q.batch_id and r.parse_status='VALID';
  SELECT * INTO v_scope FROM ta_uta_prod_private.gate_source_r166(v_q.batch_id);

  select auto_apply_enabled into v_auto
  from public.ta_texttime_settings_v616gm02
  where singleton=true;

  select
    count(*) filter(where p.status='PENDING' AND NOT coalesce(ta_uta_prod_private.defer_empty_or_unrelated_gf_r166(p.emp_code,p.work_date,p.last_source_at,v_scope.lo,v_scope.hi,v_scope.codes,v_scope.enqueued),false) AND NOT ta_uta_prod_private.defer_same_batch_review_r168(v_q.batch_id,p.emp_code,p.work_date,p.last_source_at,v_scope.lo,v_scope.hi) AND NOT public._ta_tt_r9_defer_reviewed_nextday(v_q.batch_id,p.emp_code,p.work_date) AND (
        coalesce(v_batch_dates_ok,false)
        AND (p.work_date NOT BETWEEN v_batch_min_date-1 AND v_batch_max_date+1
          OR /* D6B_PROTECTED_GF_KEY_ISOLATION */ (p.work_date<v_today
            AND date_trunc('month',p.work_date)::date <> DATE '2026-09-01'
            AND EXISTS (SELECT 1 FROM public.ta_system_periods sp
              WHERE sp.period_month=date_trunc('month',p.work_date)::date
                AND sp.schedule_open IS TRUE AND sp.certification_open IS TRUE
                AND v_today<=sp.schedule_edit_deadline AND v_today<=sp.attendance_certify_deadline)
            AND EXISTS (SELECT 1 FROM public.ta_attendance_certifications c
              WHERE c.work_date IN (p.work_date-1,p.work_date+1)
                AND upper(btrim(coalesce(c.status,'')))='CERTIFIED'
                AND public.normalize_emp_code(c.emp_code)=p.emp_code)))
        AND (
          (date_trunc('month',p.work_date)::date <> DATE '2026-09-01'
            AND EXISTS (SELECT 1 FROM public.ta_system_periods sp
              WHERE sp.period_month=date_trunc('month',p.work_date)::date
                AND (sp.schedule_open IS NOT TRUE OR v_today>sp.schedule_edit_deadline) IS TRUE
                AND (sp.certification_open IS NOT TRUE OR v_today>sp.attendance_certify_deadline) IS TRUE))
          OR p.work_date>=v_today
          OR (date_trunc('month',p.work_date)::date <> DATE '2026-09-01'
            AND EXISTS (SELECT 1 FROM public.ta_system_periods sp
              WHERE sp.period_month=date_trunc('month',p.work_date)::date
                AND sp.schedule_open IS TRUE AND sp.certification_open IS TRUE
                AND v_today<=sp.schedule_edit_deadline AND v_today<=sp.attendance_certify_deadline)
            AND EXISTS (SELECT 1 FROM public.ta_attendance_certifications c
              WHERE c.work_date IN (p.work_date-1,p.work_date+1)
                AND upper(btrim(coalesce(c.status,'')))='CERTIFIED'
                AND public.normalize_emp_code(c.emp_code)=p.emp_code))
        )
      ) IS NOT TRUE),
    count(*) filter(where status in ('FAILED','BLOCKED'))
  into v_gf_pending,v_gf_blocked
  from public.ta_pattern_gf_punch_days_v616gf p;

  if v_q.status='WAITING_ATTENDANCE' and v_gf_pending>0 then
    update public.ta_texttime_auto_control_v616gm06b
    set last_status=case when v_pilot
          then 'PILOT_WAITING_ATTENDANCE'
          else 'WAITING_ATTENDANCE'
        end,
        last_run_at=now(),
        updated_at=now()
    where id=1;

    return jsonb_build_object(
      'status',case when v_pilot
        then 'PILOT_WAITING_ATTENDANCE'
        else 'WAITING_ATTENDANCE'
      end,
      'batch_id',v_q.batch_id,
      'gf_pending',v_gf_pending
    );
  end if;

  if v_gf_blocked>0 then
    update public.ta_texttime_auto_queue_v616gm06b
    set status='FAILED',
        last_error='Existing FIX16GF queue has FAILED/BLOCKED rows='||v_gf_blocked,
        updated_at=now()
    where batch_id=v_q.batch_id;

    update public.ta_texttime_auto_control_v616gm06b
    set is_enabled=false,
        arm_mode='PAUSED',
        last_status='STOP_GF_BLOCKED',
        pilot_completed_at=case when v_pilot then now() else pilot_completed_at end,
        last_run_at=now(),
        updated_at=now()
    where id=1;

    return jsonb_build_object(
      'status','STOP_GF_BLOCKED',
      'batch_id',v_q.batch_id,
      'gf_blocked',v_gf_blocked
    );
  end if;

  update public.ta_texttime_auto_queue_v616gm06b
  set status='RESOLVING',
      attempt_count=attempt_count+1,
      started_at=coalesce(started_at,now()),
      last_error=null,
      updated_at=now()
  where batch_id=v_q.batch_id;

  begin
    v_gm04h:=public.ta_texttime_resolve_gm04h_batch_v616gm06b(v_q.batch_id);
    v_v3:=public.ta_texttime_resolve_v3_batch_v616gm06b(v_q.batch_id);

    select id into v_h
    from public.ta_texttime_system_resolver_runs_v616gm04h
    where batch_id=v_q.batch_id
      and status='SHADOW_READY'
    order by started_at desc
    limit 1;

    select id into v_t
    from public.ta_texttime_resolver_v3_runs_v616gm04t
    where batch_id=v_q.batch_id
      and status='SHADOW_READY'
    order by started_at desc
    limit 1;

    if not coalesce(v_auto,false) then
      update public.ta_texttime_auto_queue_v616gm06b
      set status='RESOLVED_ONLY',
          gm04h_run_id=v_h,
          gm04t_run_id=v_t,
          updated_at=now()
      where batch_id=v_q.batch_id;

      update public.ta_texttime_auto_control_v616gm06b
      set is_enabled=case when v_pilot then false else is_enabled end,
          arm_mode=case when v_pilot then 'PAUSED' else arm_mode end,
          last_status=case when v_pilot
            then 'PILOT_RESOLVED_ONLY_PAUSED'
            else 'RESOLVED_ONLY_AUTO_APPLY_DISABLED'
          end,
          pilot_completed_at=case when v_pilot then now() else pilot_completed_at end,
          last_run_at=now(),
          updated_at=now()
      where id=1;

      return jsonb_build_object(
        'status',case when v_pilot
          then 'PILOT_RESOLVED_ONLY_PAUSED'
          else 'RESOLVED_ONLY_AUTO_APPLY_DISABLED'
        end,
        'batch_id',v_q.batch_id,
        'gm04h',v_gm04h,
        'v3',v_v3
      );
    end if;

    -- Re-check attendance queue after resolver work, before any real apply.
    select
      count(*) filter(where p.status='PENDING' AND NOT coalesce(ta_uta_prod_private.defer_empty_or_unrelated_gf_r166(p.emp_code,p.work_date,p.last_source_at,v_scope.lo,v_scope.hi,v_scope.codes,v_scope.enqueued),false) AND NOT ta_uta_prod_private.defer_same_batch_review_r168(v_q.batch_id,p.emp_code,p.work_date,p.last_source_at,v_scope.lo,v_scope.hi) AND NOT public._ta_tt_r9_defer_reviewed_nextday(v_q.batch_id,p.emp_code,p.work_date) AND (
        coalesce(v_batch_dates_ok,false)
        AND (p.work_date NOT BETWEEN v_batch_min_date-1 AND v_batch_max_date+1
          OR /* D6B_PROTECTED_GF_KEY_ISOLATION */ (p.work_date<v_today
            AND date_trunc('month',p.work_date)::date <> DATE '2026-09-01'
            AND EXISTS (SELECT 1 FROM public.ta_system_periods sp
              WHERE sp.period_month=date_trunc('month',p.work_date)::date
                AND sp.schedule_open IS TRUE AND sp.certification_open IS TRUE
                AND v_today<=sp.schedule_edit_deadline AND v_today<=sp.attendance_certify_deadline)
            AND EXISTS (SELECT 1 FROM public.ta_attendance_certifications c
              WHERE c.work_date IN (p.work_date-1,p.work_date+1)
                AND upper(btrim(coalesce(c.status,'')))='CERTIFIED'
                AND public.normalize_emp_code(c.emp_code)=p.emp_code)))
        AND (
          (date_trunc('month',p.work_date)::date <> DATE '2026-09-01'
            AND EXISTS (SELECT 1 FROM public.ta_system_periods sp
              WHERE sp.period_month=date_trunc('month',p.work_date)::date
                AND (sp.schedule_open IS NOT TRUE OR v_today>sp.schedule_edit_deadline) IS TRUE
                AND (sp.certification_open IS NOT TRUE OR v_today>sp.attendance_certify_deadline) IS TRUE))
          OR p.work_date>=v_today
          OR (date_trunc('month',p.work_date)::date <> DATE '2026-09-01'
            AND EXISTS (SELECT 1 FROM public.ta_system_periods sp
              WHERE sp.period_month=date_trunc('month',p.work_date)::date
                AND sp.schedule_open IS TRUE AND sp.certification_open IS TRUE
                AND v_today<=sp.schedule_edit_deadline AND v_today<=sp.attendance_certify_deadline)
            AND EXISTS (SELECT 1 FROM public.ta_attendance_certifications c
              WHERE c.work_date IN (p.work_date-1,p.work_date+1)
                AND upper(btrim(coalesce(c.status,'')))='CERTIFIED'
                AND public.normalize_emp_code(c.emp_code)=p.emp_code))
        )
      ) IS NOT TRUE),
      count(*) filter(where status in ('FAILED','BLOCKED'))
    into v_gf_pending,v_gf_blocked
    from public.ta_pattern_gf_punch_days_v616gf p;

    if v_gf_blocked>0 then
      raise exception 'GM06C_GF_BLOCKED_ROWS=%',v_gf_blocked;
    end if;

    if v_gf_pending>0 then
      update public.ta_texttime_auto_queue_v616gm06b
      set status='WAITING_ATTENDANCE',
          gm04h_run_id=v_h,
          gm04t_run_id=v_t,
          updated_at=now()
      where batch_id=v_q.batch_id;

      update public.ta_texttime_auto_control_v616gm06b
      set last_status=case when v_pilot
            then 'PILOT_WAITING_ATTENDANCE_BEFORE_APPLY'
            else 'WAITING_ATTENDANCE_BEFORE_APPLY'
          end,
          last_run_at=now(),
          updated_at=now()
      where id=1;

      return jsonb_build_object(
        'status',case when v_pilot
          then 'PILOT_WAITING_ATTENDANCE_BEFORE_APPLY'
          else 'WAITING_ATTENDANCE_BEFORE_APPLY'
        end,
        'batch_id',v_q.batch_id,
        'gf_pending',v_gf_pending
      );
    end if;

    v_limit:=greatest(
      1,
      least(coalesce(v_ctl.max_apply_segments_per_tick,25),100)
    );

    select count(*)::integer into v_explicit
    from public.ta_texttime_safe_normal_candidates_batch_v616gm06b(
      v_q.batch_id,v_limit
    );

    select count(*)::integer into v_pattern
    from public.ta_texttime_safe_pattern_s043_candidates_batch_v616gm06b(
      v_q.batch_id,v_limit
    );

    -- R168: do not complete or apply the fallback lane while same-batch reviewed GF rows remain.
    IF v_explicit=0 AND v_pattern=0 AND EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf p WHERE p.status='PENDING' AND ta_uta_prod_private.defer_same_batch_review_r168(v_q.batch_id,p.emp_code,p.work_date,p.last_source_at,v_scope.lo,v_scope.hi)) THEN
      UPDATE public.ta_texttime_auto_queue_v616gm06b SET status='WAITING_ATTENDANCE', explicit_candidates_remaining=0,pattern_candidates_remaining=0,updated_at=now() WHERE batch_id=v_q.batch_id;
      UPDATE public.ta_texttime_auto_control_v616gm06b SET last_status='WAITING_ATTENDANCE',last_run_at=now(),updated_at=now() WHERE id=1;
      RETURN jsonb_build_object('status','WAITING_ATTENDANCE','batch_id',v_q.batch_id,'r168_review_pending',true);
    END IF;
    -- R48: main GM06B guarded STD lane, after the established S043 lanes.
    -- A held candidate remains for R46/R47 reconciliation; never fabricate a pair.
    if v_explicit=0 and v_pattern=0 and not v_pilot then
      v_apply:=ta_uta_prod_private.apply_main_std_r48(v_q.batch_id,false);
      if v_apply->>'status'='COMMITTED' then
        update public.ta_texttime_auto_queue_v616gm06b
        set status='WAITING_ATTENDANCE',last_apply_lane='PATTERN_DEFAULT_STD_R48',
            last_apply_result=v_apply,explicit_candidates_remaining=0,
            pattern_candidates_remaining=0,gm04h_run_id=v_h,gm04t_run_id=v_t,
            updated_at=now()
        where batch_id=v_q.batch_id;
        update public.ta_texttime_auto_control_v616gm06b
        set last_status='APPLIED_CHUNK_WAITING_ATTENDANCE',last_run_at=now(),updated_at=now()
        where id=1;
        return jsonb_build_object('status','APPLIED_CHUNK_WAITING_ATTENDANCE','batch_id',v_q.batch_id,'apply_result',v_apply,'lane','PATTERN_DEFAULT_STD_R48');
      elsif v_apply->>'status'='BUSY_NO_CHANGES' then
        update public.ta_texttime_auto_queue_v616gm06b
        set status='PENDING',gm04h_run_id=v_h,gm04t_run_id=v_t,updated_at=now()
        where batch_id=v_q.batch_id;
        return jsonb_build_object('status','R48_DEFERRED_LOCK','batch_id',v_q.batch_id,'apply_result',v_apply);
      else
        update public.ta_texttime_auto_queue_v616gm06b
        set last_apply_result=coalesce(last_apply_result,'{}'::jsonb)||jsonb_build_object('r48_main_std',v_apply)
        where batch_id=v_q.batch_id;
      end if;
    end if;
    if v_explicit=0 and v_pattern=0 then
      update public.ta_texttime_auto_queue_v616gm06b
      set status='COMPLETED',
          gm04h_run_id=v_h,
          gm04t_run_id=v_t,
          explicit_candidates_remaining=0,
          pattern_candidates_remaining=0,
          completed_at=now(),
          updated_at=now()
      where batch_id=v_q.batch_id;

      update public.ta_texttime_auto_control_v616gm06b
      set is_enabled=case when v_pilot then false else is_enabled end,
          arm_mode=case when v_pilot then 'PAUSED' else arm_mode end,
          last_status=case when v_pilot
            then 'PILOT_COMPLETED_NO_CANDIDATE'
            else 'COMPLETED_BATCH'
          end,
          pilot_completed_at=case when v_pilot then now() else pilot_completed_at end,
          last_run_at=now(),
          updated_at=now()
      where id=1;

      return jsonb_build_object(
        'status',case when v_pilot
          then 'PILOT_COMPLETED_NO_CANDIDATE'
          else 'COMPLETED_BATCH'
        end,
        'batch_id',v_q.batch_id,
        'gm04h_run_id',v_h,
        'gm04t_run_id',v_t
      );
    end if;

    if v_explicit>0 then
      v_apply:=ta_uta_prod_private.apply_safe_normal_scoped_r168(
        v_q.batch_id,v_limit,false
      );

      update public.ta_texttime_auto_queue_v616gm06b
      set last_apply_lane='EXPLICIT_S043',
          last_apply_result=v_apply,
          explicit_candidates_remaining=v_explicit,
          pattern_candidates_remaining=v_pattern,
          gm04h_run_id=v_h,
          gm04t_run_id=v_t,
          updated_at=now()
      where batch_id=v_q.batch_id;
    else
      v_apply:=ta_uta_prod_private.apply_pattern_s043_scoped_r168(
        v_q.batch_id,v_limit,false
      );

      update public.ta_texttime_auto_queue_v616gm06b
      set last_apply_lane='PATTERN_DEFAULT_S043',
          last_apply_result=v_apply,
          explicit_candidates_remaining=v_explicit,
          pattern_candidates_remaining=v_pattern,
          gm04h_run_id=v_h,
          gm04t_run_id=v_t,
          updated_at=now()
      where batch_id=v_q.batch_id;
    end if;

    select count(*) into v_gf_pending
    from public.ta_pattern_gf_punch_days_v616gf p
    where p.status='PENDING' AND NOT coalesce(ta_uta_prod_private.defer_empty_or_unrelated_gf_r166(p.emp_code,p.work_date,p.last_source_at,v_scope.lo,v_scope.hi,v_scope.codes,v_scope.enqueued),false) AND NOT public._ta_tt_r9_defer_reviewed_nextday(v_q.batch_id,p.emp_code,p.work_date) AND (
        coalesce(v_batch_dates_ok,false)
        AND (p.work_date NOT BETWEEN v_batch_min_date-1 AND v_batch_max_date+1
          OR /* D6B_PROTECTED_GF_KEY_ISOLATION */ (p.work_date<v_today
            AND date_trunc('month',p.work_date)::date <> DATE '2026-09-01'
            AND EXISTS (SELECT 1 FROM public.ta_system_periods sp
              WHERE sp.period_month=date_trunc('month',p.work_date)::date
                AND sp.schedule_open IS TRUE AND sp.certification_open IS TRUE
                AND v_today<=sp.schedule_edit_deadline AND v_today<=sp.attendance_certify_deadline)
            AND EXISTS (SELECT 1 FROM public.ta_attendance_certifications c
              WHERE c.work_date IN (p.work_date-1,p.work_date+1)
                AND upper(btrim(coalesce(c.status,'')))='CERTIFIED'
                AND public.normalize_emp_code(c.emp_code)=p.emp_code)))
        AND (
          (date_trunc('month',p.work_date)::date <> DATE '2026-09-01'
            AND EXISTS (SELECT 1 FROM public.ta_system_periods sp
              WHERE sp.period_month=date_trunc('month',p.work_date)::date
                AND (sp.schedule_open IS NOT TRUE OR v_today>sp.schedule_edit_deadline) IS TRUE
                AND (sp.certification_open IS NOT TRUE OR v_today>sp.attendance_certify_deadline) IS TRUE))
          OR p.work_date>=v_today
          OR (date_trunc('month',p.work_date)::date <> DATE '2026-09-01'
            AND EXISTS (SELECT 1 FROM public.ta_system_periods sp
              WHERE sp.period_month=date_trunc('month',p.work_date)::date
                AND sp.schedule_open IS TRUE AND sp.certification_open IS TRUE
                AND v_today<=sp.schedule_edit_deadline AND v_today<=sp.attendance_certify_deadline)
            AND EXISTS (SELECT 1 FROM public.ta_attendance_certifications c
              WHERE c.work_date IN (p.work_date-1,p.work_date+1)
                AND upper(btrim(coalesce(c.status,'')))='CERTIFIED'
                AND public.normalize_emp_code(c.emp_code)=p.emp_code))
        )
      ) IS NOT TRUE;

    update public.ta_texttime_auto_queue_v616gm06b
    set status=case
          when v_gf_pending>0 then 'WAITING_ATTENDANCE'
          else 'PENDING'
        end,
        updated_at=now()
    where batch_id=v_q.batch_id;

    if v_pilot then
      v_chunks_after:=coalesce(v_ctl.pilot_apply_chunks_done,0)+1;

      update public.ta_texttime_auto_control_v616gm06b
      set pilot_apply_chunks_done=v_chunks_after,
          is_enabled=case
            when v_chunks_after>=greatest(1,coalesce(v_ctl.pilot_max_apply_chunks,1))
              then false
            else true
          end,
          arm_mode=case
            when v_chunks_after>=greatest(1,coalesce(v_ctl.pilot_max_apply_chunks,1))
              then 'PAUSED'
            else arm_mode
          end,
          last_status=case
            when v_chunks_after>=greatest(1,coalesce(v_ctl.pilot_max_apply_chunks,1))
              then 'PILOT_CHUNK_APPLIED_PAUSED'
            when v_gf_pending>0
              then 'PILOT_APPLIED_CHUNK_WAITING_ATTENDANCE'
            else 'PILOT_APPLIED_CHUNK_CONTINUE'
          end,
          pilot_completed_at=case
            when v_chunks_after>=greatest(1,coalesce(v_ctl.pilot_max_apply_chunks,1))
              then now()
            else pilot_completed_at
          end,
          last_run_at=now(),
          updated_at=now()
      where id=1;

      return jsonb_build_object(
        'status',case
          when v_chunks_after>=greatest(1,coalesce(v_ctl.pilot_max_apply_chunks,1))
            then 'PILOT_CHUNK_APPLIED_PAUSED'
          when v_gf_pending>0
            then 'PILOT_APPLIED_CHUNK_WAITING_ATTENDANCE'
          else 'PILOT_APPLIED_CHUNK_CONTINUE'
        end,
        'batch_id',v_q.batch_id,
        'explicit_candidates',v_explicit,
        'pattern_candidates',v_pattern,
        'apply_result',v_apply,
        'gf_pending_after',v_gf_pending,
        'pilot_apply_chunks_done',v_chunks_after
      );
    end if;

    update public.ta_texttime_auto_control_v616gm06b
    set last_status=case
          when v_gf_pending>0 then 'APPLIED_CHUNK_WAITING_ATTENDANCE'
          else 'APPLIED_CHUNK_CONTINUE'
        end,
        last_run_at=now(),
        updated_at=now()
    where id=1;

    return jsonb_build_object(
      'status',case
        when v_gf_pending>0 then 'APPLIED_CHUNK_WAITING_ATTENDANCE'
        else 'APPLIED_CHUNK_CONTINUE'
      end,
      'batch_id',v_q.batch_id,
      'explicit_candidates',v_explicit,
      'pattern_candidates',v_pattern,
      'apply_result',v_apply,
      'gf_pending_after',v_gf_pending
    );

  exception when others then
    update public.ta_texttime_auto_queue_v616gm06b
    set status='FAILED',
        last_error=left(sqlstate||': '||sqlerrm,1000),
        updated_at=now()
    where batch_id=v_q.batch_id;

    update public.ta_texttime_auto_control_v616gm06b
    set is_enabled=false,
        arm_mode='PAUSED',
        last_status='STOP_UNEXPECTED_ERROR',
        pilot_completed_at=case when v_pilot then now() else pilot_completed_at end,
        last_run_at=now(),
        updated_at=now()
    where id=1;

    return jsonb_build_object(
      'status','STOP_UNEXPECTED_ERROR',
      'batch_id',v_q.batch_id,
      'sqlstate',sqlstate,
      'message',left(sqlerrm,500)
    );
  end;
end
$function$
;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_texttime_r168()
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
  s:=ta_uta_prod_private.run_finished_current_day_r166((r->>'batch_id')::uuid,false);
  r:=r||jsonb_build_object('r166_finished_day',s);
 ELSIF r->>'status'='COMPLETED_BATCH' AND r->>'batch_id' IS NOT NULL AND clock_timestamp()-t<interval'25 seconds' THEN
  s:=ta_uta_prod_private.run_intake_pair_r138((r->>'batch_id')::uuid,false);
  r:=r||jsonb_build_object('r138_intake',s);
 END IF;
 UPDATE public.ta_pattern_gi_control_v616gi SET daily_limit=5000 WHERE id=1 AND daily_limit=10000;
 IF NOT FOUND THEN RAISE EXCEPTION 'R166_LIMIT_RESTORE_FAILED';END IF;
 RETURN r||jsonb_build_object('r166_scoped_gate',true,'r168_review_isolation',true,'r165_reserved_limit',10000);
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');
END $function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.defer_same_batch_review_r168(uuid,text,date,timestamptz,date,date) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION ta_uta_prod_private.apply_pattern_s043_scoped_r168(uuid,integer,boolean) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION ta_uta_prod_private.apply_safe_normal_scoped_r168(uuid,integer,boolean) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION ta_uta_prod_private.auto_tick_scoped_r168() FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_texttime_r168() FROM PUBLIC,anon,authenticated,service_role;
