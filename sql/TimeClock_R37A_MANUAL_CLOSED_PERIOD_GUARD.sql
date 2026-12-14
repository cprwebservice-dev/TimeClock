-- TimeClock R37A - Enforce manual period closures across interactive roles.
-- Function-only migration. No period, certification, schedule or attendance rows are modified.
DO $r37a$
DECLARE
  v_hash text;
BEGIN
  PERFORM set_config('lock_timeout','3s',true);
  SELECT md5(prosrc) INTO v_hash FROM pg_proc WHERE pronamespace='public'::regnamespace AND proname='_ta_assert_system_period_action_v6110';
  IF v_hash IS DISTINCT FROM '9e52abd6125fdf4cff9d92f6a5663fd0' THEN
    RAISE EXCEPTION 'R37A_LIVE_SOURCE_CHANGED: _ta_assert_system_period_action_v6110';
  END IF;
  SELECT md5(prosrc) INTO v_hash FROM pg_proc WHERE pronamespace='public'::regnamespace AND proname='ta_get_system_period_for_date_v6126';
  IF v_hash IS DISTINCT FROM 'edf3d78b3c35a225e3b3293de8641be3' THEN
    RAISE EXCEPTION 'R37A_LIVE_SOURCE_CHANGED: ta_get_system_period_for_date_v6126';
  END IF;
  SELECT md5(prosrc) INTO v_hash FROM pg_proc WHERE pronamespace='public'::regnamespace AND proname='ta_preview_time_certification_bulk_v616ar';
  IF v_hash IS DISTINCT FROM '650cbeb01354c68739d58cdeb4c099f1' THEN
    RAISE EXCEPTION 'R37A_LIVE_SOURCE_CHANGED: ta_preview_time_certification_bulk_v616ar';
  END IF;
  EXECUTE $r37ddl$
CREATE OR REPLACE FUNCTION public._ta_assert_system_period_action_v6110(p_work_date date, p_action text)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_access record;
  v_state jsonb;
  v_action text :=
    upper(
      trim(
        coalesce(
          p_action,
          ''
        )
      )
    );
  v_deadline date;
  v_is_hr boolean;
begin
  select *
  into v_access
  from public._ta_current_access_v681()
  limit 1;

  if not found
     or not coalesce(
       v_access.is_active,
       false
     ) then
    raise exception
      'USER_PROFILE_NOT_ACTIVE';
  end if;

  -- R37A: a manual period closure also applies to HR Admin.
  -- HR retains its deadline override while the action remains explicitly open.
  v_is_hr := upper(trim(coalesce(v_access.role, ''))) = 'HR_ADMIN';

  v_state :=
    public._ta_system_period_state_v6110(
      p_work_date
    );

  -- Backward-compatible rollout:
  -- a month without System Period configuration stays open.
  if not coalesce(
    (
      v_state->>'configured'
    )::boolean,
    false
  ) then
    return;
  end if;

  if v_action in (
    'SCHEDULE_EDIT',
    'SCHEDULE_CONFIRM',
    'SCHEDULE_DELETE'
  ) then
    v_deadline :=
      (
        v_state
        ->>'schedule_edit_deadline'
      )::date;

    if not coalesce(
      (
        v_state->>'schedule_open'
      )::boolean,
      false
    ) then
      raise exception
        'SYSTEM_PERIOD_SCHEDULE_CLOSED: MANUAL | % | %',
        p_work_date,
        v_deadline;
    end if;

    if not v_is_hr and coalesce(
      (
        v_state
        ->>'schedule_deadline_passed'
      )::boolean,
      false
    ) then
      raise exception
        'SYSTEM_PERIOD_SCHEDULE_CLOSED: DEADLINE | % | %',
        p_work_date,
        v_deadline;
    end if;

    return;
  end if;

  if v_action in (
    'ATTENDANCE_CERTIFY',
    'ATTENDANCE_REVOKE_CERTIFICATION'
  ) then
    v_deadline :=
      (
        v_state
        ->>'attendance_certify_deadline'
      )::date;

    if not coalesce(
      (
        v_state
        ->>'certification_open'
      )::boolean,
      false
    ) then
      raise exception
        'SYSTEM_PERIOD_CERTIFICATION_CLOSED: MANUAL | % | %',
        p_work_date,
        v_deadline;
    end if;

    if not v_is_hr and coalesce(
      (
        v_state
        ->>'certification_deadline_passed'
      )::boolean,
      false
    ) then
      raise exception
        'SYSTEM_PERIOD_CERTIFICATION_CLOSED: DEADLINE | % | %',
        p_work_date,
        v_deadline;
    end if;

    return;
  end if;
end;
$function$
$r37ddl$;
  EXECUTE $r37ddl$
CREATE OR REPLACE FUNCTION public.ta_get_system_period_for_date_v6126(p_work_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_access record;
  v_base_role text;
  v_effective_role text;
  v_is_acting boolean:=false;
  v_month date;
  v_today date:=timezone('Asia/Bangkok',now())::date;
  v_period public.ta_system_periods%rowtype;
  v_configured boolean:=false;
  v_schedule_allowed boolean:=false;
  v_certify_allowed boolean:=false;
  v_state jsonb;
begin
  if p_work_date is null then
    raise exception 'WORK_DATE_REQUIRED';
  end if;

  select *
  into v_access
  from public._ta_current_access_v681()
  limit 1;

  if not found or not coalesce(v_access.is_active,false) then
    raise exception 'USER_PROFILE_NOT_ACTIVE';
  end if;

  v_base_role:=upper(trim(coalesce(v_access.role,'VIEWER')));
  v_effective_role:=case
    when v_base_role='USER' then 'MANAGER'
    when v_base_role in ('HR_ADMIN','MANAGER','VIEWER') then v_base_role
    else 'VIEWER'
  end;

  if v_base_role<>'HR_ADMIN' then
    v_is_acting:=coalesce(
      public._ta_is_acting_manager_v616cb(p_work_date),
      false
    );
    if v_is_acting then
      v_effective_role:='MANAGER';
    end if;
  end if;

  v_month:=date_trunc('month',p_work_date)::date;

  select *
  into v_period
  from public.ta_system_periods p
  where p.period_month=v_month
  limit 1;

  v_configured:=found;

  if not v_configured then
    v_state:=jsonb_build_object(
      'configured',false,
      'period_month',v_month,
      'schedule_status','NOT_CONFIGURED',
      'certification_status','NOT_CONFIGURED'
    );
  else
    v_state:=jsonb_build_object(
      'configured',true,
      'period_id',v_period.period_id,
      'period_month',v_period.period_month,
      'period_start',v_period.period_month,
      'period_end',(v_period.period_month+interval '1 month'-interval '1 day')::date,
      'today',v_today,
      'schedule_edit_deadline',v_period.schedule_edit_deadline,
      'attendance_certify_deadline',v_period.attendance_certify_deadline,
      'schedule_open',v_period.schedule_open,
      'certification_open',v_period.certification_open,
      'schedule_deadline_passed',v_today>v_period.schedule_edit_deadline,
      'certification_deadline_passed',v_today>v_period.attendance_certify_deadline,
      'schedule_status',case
        when not v_period.schedule_open then 'CLOSED_MANUAL'
        when v_today>v_period.schedule_edit_deadline then 'CLOSED_DEADLINE'
        when (v_period.schedule_edit_deadline-v_today) between 0 and 3 then 'DUE_SOON'
        else 'OPEN'
      end,
      'certification_status',case
        when not v_period.certification_open then 'CLOSED_MANUAL'
        when v_today>v_period.attendance_certify_deadline then 'CLOSED_DEADLINE'
        when (v_period.attendance_certify_deadline-v_today) between 0 and 3 then 'DUE_SOON'
        else 'OPEN'
      end,
      'note',v_period.note,
      'updated_by_email',v_period.updated_by_email,
      'updated_at',v_period.updated_at
    );
  end if;

  if v_effective_role='HR_ADMIN' then
    -- R37A: manual closures apply to every operational role.
    v_schedule_allowed:=not v_configured or coalesce(v_period.schedule_open,false);
    v_certify_allowed:=not v_configured or coalesce(v_period.certification_open,false);
  elsif v_effective_role='MANAGER' then
    if not v_configured then
      v_schedule_allowed:=true;
      v_certify_allowed:=true;
    else
      v_schedule_allowed:=coalesce(v_period.schedule_open,false)
        and not (v_today>v_period.schedule_edit_deadline);
      v_certify_allowed:=coalesce(v_period.certification_open,false)
        and not (v_today>v_period.attendance_certify_deadline);
    end if;
  end if;

  return v_state || jsonb_build_object(
    'role',v_base_role,
    'base_role',v_base_role,
    'effective_role',v_effective_role,
    'is_acting',v_is_acting,
    'can_schedule_edit',v_schedule_allowed,
    'can_certify_attendance',v_certify_allowed,
    'hr_admin_override',(v_base_role='HR_ADMIN'),
    'actor_source','CANONICAL_V681',
    'version','V6.15.29-FIX16CE-R1'
  );
end;
$function$
$r37ddl$;
  EXECUTE $r37ddl$
CREATE OR REPLACE FUNCTION public.ta_preview_time_certification_bulk_v616ar(p_emp_code text, p_start_date date, p_end_date date)
 RETURNS TABLE(work_date date, emp_code text, full_name text, department text, effective_shift_code text, planned_start_at timestamp without time zone, planned_end_at timestamp without time zone, actual_in_at timestamp without time zone, actual_out_at timestamp without time zone, proposed_start_at timestamp without time zone, proposed_end_at timestamp without time zone, existing_status text, existing_start_at timestamp without time zone, existing_end_at timestamp without time zone, eligible boolean, status_code text, status_message text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_emp text:=public.normalize_emp_code(p_emp_code);
  v_start date:=least(p_start_date,p_end_date);
  v_end date:=greatest(p_start_date,p_end_date);
begin
  if nullif(v_emp,'') is null then
    raise exception 'FIX16AR_EMP_CODE_REQUIRED';
  end if;

  if p_start_date is null or p_end_date is null then
    raise exception 'FIX16AR_DATE_RANGE_REQUIRED';
  end if;

  if (v_end-v_start) > 30 then
    raise exception 'FIX16AR_MAX_31_DAYS';
  end if;

  return query
  with actor as materialized (
    select * from public._ta_current_access_v681() where is_active limit 1
  ), days as materialized (
    select g::date as work_date,
      case
        when a.user_id is null or (a.role not in ('HR_ADMIN','MANAGER') and not coalesce(public._ta_is_acting_manager_v616cb(g::date),false)) then 'CERTIFICATION_PERMISSION_DENIED'
        when (a.role='MANAGER' or coalesce(public._ta_is_acting_manager_v616cb(g::date),false)) and v_emp=public.normalize_emp_code(a.emp_code) then 'MANAGER_SELF_CERTIFICATION'
        when not coalesce(public.ta_can_access_employee_v680(v_emp,g::date,'CERTIFY_ATTENDANCE'),false) then 'NO_ACCESS_OR_SCHEDULE'
        -- R37A: manual closures apply to HR Admin in Bulk Preview as well.
        when coalesce((st.doc->>'configured')::boolean,false)
         and (not coalesce((st.doc->>'certification_open')::boolean,false)
           or (a.role<>'HR_ADMIN' and coalesce((st.doc->>'certification_deadline_passed')::boolean,false))) then 'CERTIFICATION_PERIOD_CLOSED'
        else null
      end::text as permission_code
    from generate_series(v_start,v_end,interval '1 day') g
    left join actor a on true
    cross join lateral (select public._ta_system_period_state_v6110(g::date) doc) st
  ),
  schedule_rows as materialized (
    select
      s.work_date::date,
      public.normalize_emp_code(s.emp_code)::text as emp_code,
      s.full_name::text,
      s.department::text,
      s.day_type::text,
      s.is_public_holiday,
      s.is_weekly_off,
      upper(coalesce(s.assigned_shift_code,''))::text as assigned_shift_code,
      upper(coalesce(s.effective_shift_code,''))::text as effective_shift_code,
      s.shift_start_time,
      s.shift_end_time
    from public.ta_get_schedule_range_v61024(
      v_start,v_end,null,null,array[v_emp]::text[],null
    ) s
    where public.normalize_emp_code(s.emp_code)=v_emp
      and exists(select 1 from days d where d.work_date=s.work_date and d.permission_code is null)
  ),
  punch as materialized (
    select
      p.work_date::date,
      public.normalize_emp_code(p.emp_code)::text as emp_code,
      p.paid_segment_count,
      p.shift_1_planned_start_at,
      p.shift_1_planned_end_at,
      p.shift_1_actual_in_at,
      p.shift_1_actual_out_at
    from public.ta_get_attendance_shift_punch_meta_v61110(
      v_start,v_end,array[v_emp]::text[]
    ) p
    where public.normalize_emp_code(p.emp_code)=v_emp
      and exists(select 1 from schedule_rows s where s.work_date=p.work_date and s.emp_code=v_emp)
  ),
  base as materialized (
    select
      d.work_date,
      d.permission_code,
      s.emp_code,
      s.full_name,
      s.department,
      s.day_type,
      s.is_public_holiday,
      s.is_weekly_off,
      s.assigned_shift_code,
      s.effective_shift_code,
      coalesce(
        p.shift_1_planned_start_at,
        case
          when s.shift_start_time is null then null
          else (d.work_date+s.shift_start_time)::timestamp
        end
      ) as planned_start_at,
      coalesce(
        p.shift_1_planned_end_at,
        case
          when s.shift_start_time is null or s.shift_end_time is null then null
          else
            (d.work_date+s.shift_end_time)::timestamp
            + case
                when s.shift_end_time<=s.shift_start_time
                  then interval '1 day'
                else interval '0 day'
              end
        end
      ) as planned_end_at,
      p.shift_1_actual_in_at as actual_in_at,
      p.shift_1_actual_out_at as actual_out_at,
      c.status::text as existing_status,
      c.certified_start_at as existing_start_at,
      c.certified_end_at as existing_end_at
    from days d
    left join schedule_rows s
      on s.work_date=d.work_date
    left join punch p
      on p.work_date=d.work_date
     and p.emp_code=v_emp
    left join public.ta_attendance_certifications c
      on public.normalize_emp_code(c.emp_code)=v_emp
     and c.work_date=d.work_date
     and s.emp_code is not null
  ),
  evaluated as (
    select
      b.*,
      b.planned_start_at as proposed_start_at,
      coalesce(b.actual_out_at,b.planned_end_at) as proposed_end_at,
      case
        when b.permission_code is not null then false
        when b.emp_code is null then false
        when b.work_date>public._ta_bangkok_today_v6110() then false
        when upper(coalesce(b.assigned_shift_code,''))='LV'
          or upper(coalesce(b.effective_shift_code,''))='LV'
          or upper(coalesce(b.day_type,''))='LEAVE'
          then false
        when upper(coalesce(b.assigned_shift_code,'')) in ('OFF','HOL','OSTD','OS043','OS134','OS135')
          or upper(coalesce(b.effective_shift_code,'')) in ('OFF','HOL','OSTD','OS043','OS134','OS135')
          or upper(coalesce(b.assigned_shift_code,'')) like 'OH5%'
          or upper(coalesce(b.assigned_shift_code,'')) like 'OH6%'
          or upper(coalesce(b.effective_shift_code,'')) like 'OH5%'
          or upper(coalesce(b.effective_shift_code,'')) like 'OH6%'
          then false
        when b.planned_start_at is null or b.planned_end_at is null then false
        when coalesce(b.actual_out_at,b.planned_end_at)<=b.planned_start_at then false
        else true
      end as eligible,
      case
        when b.permission_code is not null then b.permission_code
        when b.emp_code is null then 'NO_ACCESS_OR_SCHEDULE'
        when b.work_date>public._ta_bangkok_today_v6110() then 'FUTURE'
        when upper(coalesce(b.assigned_shift_code,''))='LV'
          or upper(coalesce(b.effective_shift_code,''))='LV'
          or upper(coalesce(b.day_type,''))='LEAVE'
          then 'LEAVE'
        when upper(coalesce(b.assigned_shift_code,'')) in ('OFF','HOL','OSTD','OS043','OS134','OS135')
          or upper(coalesce(b.effective_shift_code,'')) in ('OFF','HOL','OSTD','OS043','OS134','OS135')
          or upper(coalesce(b.assigned_shift_code,'')) like 'OH5%'
          or upper(coalesce(b.assigned_shift_code,'')) like 'OH6%'
          or upper(coalesce(b.effective_shift_code,'')) like 'OH5%'
          or upper(coalesce(b.effective_shift_code,'')) like 'OH6%'
          then 'OFF'
        when b.planned_start_at is null or b.planned_end_at is null then 'NO_WORK_SHIFT'
        when coalesce(b.actual_out_at,b.planned_end_at)<=b.planned_start_at then 'INVALID_TIME_RANGE'
        when upper(coalesce(b.existing_status,''))='CERTIFIED' then 'EXISTING_CERTIFICATION'
        else 'READY'
      end::text as status_code
    from base b
  )
  select
    e.work_date,
    coalesce(e.emp_code,v_emp)::text,
    e.full_name::text,
    e.department::text,
    nullif(e.effective_shift_code,'')::text,
    e.planned_start_at,
    e.planned_end_at,
    e.actual_in_at,
    e.actual_out_at,
    e.proposed_start_at,
    e.proposed_end_at,
    e.existing_status,
    e.existing_start_at,
    e.existing_end_at,
    e.eligible,
    e.status_code,
    case e.status_code
      when 'CERTIFICATION_PERMISSION_DENIED' then 'ไม่มีสิทธิ์รับรองเวลา'
      when 'MANAGER_SELF_CERTIFICATION' then 'ไม่สามารถรับรองเวลาของตนเอง'
      when 'CERTIFICATION_PERIOD_CLOSED' then 'รอบรับรองเวลาปิดแล้ว'
      when 'READY' then 'พร้อมรับรอง'
      when 'EXISTING_CERTIFICATION' then 'มีรายการรับรองอยู่แล้ว'
      when 'FUTURE' then 'ยังไม่สามารถรับรองวันที่อนาคต'
      when 'LEAVE' then 'วันลาไม่สามารถรับรองเวลา'
      when 'OFF' then 'วันหยุด / กะ OFF ไม่สามารถรับรองเวลา'
      when 'NO_WORK_SHIFT' then 'ไม่พบกะทำงานที่ใช้รับรอง'
      when 'INVALID_TIME_RANGE' then 'ช่วงเวลาที่คำนวณได้ไม่ถูกต้อง'
      when 'NO_ACCESS_OR_SCHEDULE' then 'ไม่พบข้อมูลใน Scope หรือไม่มีตารางทำงาน'
      else e.status_code
    end::text
  from evaluated e
  order by e.work_date;
end;
$function$
$r37ddl$;
END;
$r37a$;
