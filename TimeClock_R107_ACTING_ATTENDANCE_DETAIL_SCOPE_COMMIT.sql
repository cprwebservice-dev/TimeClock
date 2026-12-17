-- R107: scoped Acting Manager Attendance detail parity
-- Read-only RPC replacement; no data changes, role updates, ACL changes or certification changes.
-- Preflight baseline guard; never overwrite a newer implementation.
SET LOCAL lock_timeout = '3s';
DO $r107_guard$
BEGIN
  IF md5(pg_get_functiondef('public.ta_get_attendance_detail_v61020(date,date,text,text,text,text[],text[],text[],integer)'::regprocedure)) <> '80eeb94c1df0352206bf7563bf933c47' THEN
    RAISE EXCEPTION 'R107_LIVE_SOURCE_CHANGED_NO_CHANGES';
  END IF;
END;
$r107_guard$;
CREATE OR REPLACE FUNCTION public.ta_get_attendance_detail_v61020(p_start_date date, p_end_date date, p_area text DEFAULT NULL::text, p_sub_area text DEFAULT NULL::text, p_department text DEFAULT NULL::text, p_emp_codes text[] DEFAULT NULL::text[], p_attendance_statuses text[] DEFAULT NULL::text[], p_schedule_statuses text[] DEFAULT NULL::text[], p_limit integer DEFAULT 5000)
 RETURNS TABLE(work_date date, emp_code text, full_name text, department text, zone text, area text, sub_area text, effective_shift_start_time time without time zone, effective_shift_end_time time without time zone, effective_shift_code text, assigned_shift_code text, shift_code text, schedule_status text, actual_in_at time without time zone, actual_out_at time without time zone, first_in time without time zone, last_out time without time zone, net_work_minutes numeric, late_minutes numeric, early_leave_minutes numeric, attendance_result text, attendance_status text, pattern_code text, pattern_name text, template_code text, day_type text, planned_paid_minutes numeric, waiting_minutes numeric, break_deducted_minutes numeric, regular_minutes numeric, overtime_minutes numeric, offday_work_minutes numeric, comp_off_earned boolean, calculation_status text, segment_count integer, has_open_segment boolean, schedule_source text, comp_off_balance numeric, absence_minutes numeric, absence_reason text, display_status text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_role text;
  v_email text;
  v_emp_code text;
  v_is_active boolean;
  v_start date;
  v_end date;
  v_limit integer;
begin
  v_start :=
    least(
      coalesce(
        p_start_date,
        current_date
      ),
      coalesce(
        p_end_date,
        current_date
      )
    );

  v_end :=
    greatest(
      coalesce(
        p_start_date,
        current_date
      ),
      coalesce(
        p_end_date,
        current_date
      )
    );

  v_limit :=
    greatest(
      1,
      least(
        coalesce(
          p_limit,
          5000
        ),
        5000
      )
    );

  select
    a.role,
    a.email,
    a.emp_code,
    a.is_active
  into
    v_role,
    v_email,
    v_emp_code,
    v_is_active
  from public._ta_current_access_v681() a
  limit 1;

  if not coalesce(
    v_is_active,
    false
  ) then
    return;
  end if;

  -- ------------------------------------------------------------------------
  -- MANAGER:
  -- Preserve existing detailed Manager Scope rules through V6.6.4.
  -- Frontend V6.10.20 calls this API in small date chunks, preventing one
  -- long statement from processing a very large date range.
  -- ------------------------------------------------------------------------
  -- R107: Acting stays VIEWER in the profile, but has canonical employee-day
  -- read scope during the effective assignment. Reuse the existing v664
  -- reader, with an additional scoped employee/day allowlist; never promote
  -- the base role or expose records outside an active assignment.
  if v_role = 'VIEWER'
     and public._ta_is_acting_manager_v616cb(timezone('Asia/Bangkok',now())::date) then
    return query
    with scope_days as materialized (
      select distinct public.normalize_emp_code(s.emp_code) as code, s.work_date as day
      from public.ta_get_scope_access_days_v616n(null::uuid,v_start,v_end) s
      where nullif(public.normalize_emp_code(s.emp_code),'') is not null
        and (p_emp_codes is null or public.normalize_emp_code(s.emp_code) = any(
          array(select public.normalize_emp_code(u.code) from unnest(p_emp_codes) u(code))
        ))
    ), scoped_codes as materialized (
      select coalesce(array_agg(distinct s.code),array[]::text[]) as codes
      from scope_days s
    )
    select d.*
    from scoped_codes k
    cross join lateral public.ta_get_attendance_detail_v664(
      v_start,v_end,null,p_department,k.codes,
      p_attendance_statuses,p_schedule_statuses,v_limit
    ) d
    where cardinality(k.codes)>0
      and exists(select 1 from scope_days s
        where s.code=public.normalize_emp_code(d.emp_code) and s.day=d.work_date)
      and (p_area is null or trim(p_area)='' or d.area=trim(p_area))
      and (p_sub_area is null or trim(p_sub_area)='' or d.sub_area=trim(p_sub_area))
    order by d.work_date desc,d.emp_code
    limit v_limit;
    return;
  end if;

  if v_role = 'MANAGER' then
    return query
    select
      d.work_date,
      d.emp_code,
      d.full_name,
      d.department,
      d.zone,
      d.area,
      d.sub_area,
      d.effective_shift_start_time,
      d.effective_shift_end_time,
      d.effective_shift_code,
      d.assigned_shift_code,
      d.shift_code,
      d.schedule_status,
      d.actual_in_at,
      d.actual_out_at,
      d.first_in,
      d.last_out,
      d.net_work_minutes,
      d.late_minutes,
      d.early_leave_minutes,
      d.attendance_result,
      d.attendance_status,
      d.pattern_code,
      d.pattern_name,
      d.template_code,
      d.day_type,
      d.planned_paid_minutes,
      d.waiting_minutes,
      d.break_deducted_minutes,
      d.regular_minutes,
      d.overtime_minutes,
      d.offday_work_minutes,
      d.comp_off_earned,
      d.calculation_status,
      d.segment_count,
      d.has_open_segment,
      d.schedule_source,
      d.comp_off_balance,
      d.absence_minutes,
      d.absence_reason,
      d.display_status
    from public.ta_get_attendance_detail_v664(
      v_start,
      v_end,
      p_area,
      p_department,
      p_emp_codes,
      p_attendance_statuses,
      p_schedule_statuses,
      v_limit
    ) d
    where (
      p_sub_area is null
      or trim(p_sub_area) = ''
      or d.sub_area = trim(p_sub_area)
    )
    order by
      d.work_date desc,
      d.emp_code
    limit v_limit;

    return;
  end if;

  -- ------------------------------------------------------------------------
  -- HR_ADMIN / VIEWER:
  -- Direct query. Avoid ta_can_manage_employee_schedule() per Attendance row.
  -- VIEWER is restricted directly to own employee code.
  -- ------------------------------------------------------------------------
  return query
  with selected as materialized (
    select
      aw.work_date,
      public.normalize_emp_code(
        aw.emp_code
      ) as emp_code,

      coalesce(
        nullif(
          trim(aw.full_name),
          ''
        ),
        public.normalize_emp_code(
          aw.emp_code
        )
      ) as full_name,

      aw.department,

      coalesce(
        nullif(
          trim(aw.zone),
          ''
        ),
        aw.area
      ) as zone,

      aw.area,
      aw.sub_area,

      coalesce(
        c.planned_start_at::time,
        aw.shift_start_time
      ) as effective_shift_start_time,

      coalesce(
        c.planned_end_at::time,
        aw.shift_end_time
      ) as effective_shift_end_time,

      coalesce(
        nullif(
          aw.shift_code,
          ''
        ),
        nullif(
          c.template_code,
          ''
        ),
        c.pattern_code
      ) as effective_shift_code,

      sc.shift_code
        as assigned_shift_code,

      aw.shift_code,

      case
        when sc.id is null
          then 'UNASSIGNED'
        when coalesce(
          sc.is_confirmed,
          false
        )
          then 'CONFIRMED'
        else 'DRAFT'
      end as schedule_status,

      aw.first_in
        as actual_in_at,

      aw.last_out
        as actual_out_at,

      aw.first_in,
      aw.last_out,

      c.paid_work_minutes
        as net_work_minutes,

      c.late_minutes,
      c.early_leave_minutes,

      c.calculation_status
        as attendance_result,

      c.calculation_status
        as attendance_status,

      c.pattern_code,
      c.pattern_name,
      c.template_code,
      c.day_type,
      c.planned_paid_minutes,
      c.waiting_minutes,
      c.break_deducted_minutes,
      c.regular_minutes,
      c.overtime_minutes,
      c.offday_work_minutes,
      c.comp_off_earned,
      c.calculation_status,
      c.segment_count::integer,
      c.has_open_segment,
      c.schedule_source,

      c.expected_day,
      c.planned_start_at,
      c.planned_end_at,
      c.scheduled_minutes_including_break,
      c.standard_work_minutes,
      c.pattern_break_minutes,
      c.leave_request_id,

      h.hold_missing,
      case when h.hold_missing then 0::numeric else greatest(
        coalesce(
          c.absence_minutes,
          0
        ),

        public._ta_absence_minutes_v664(
          c.day_type,
          c.expected_day,
          aw.first_in,
          aw.last_out,
          c.planned_start_at,
          c.planned_end_at,

          greatest(
            coalesce(
              c.scheduled_minutes_including_break,
              0
            ),

            coalesce(
              c.standard_work_minutes,
              0
            )
              + coalesce(
                c.pattern_break_minutes,
                0
              ),

            coalesce(
              c.planned_paid_minutes,
              0
            )
          ),

          c.leave_request_id
        )
      )::numeric end
        as resolved_absence_minutes,

      coalesce(
        (
          select
            sum(
              cc.earned_units
              - cc.used_units
            )
          from public.ta_comp_off_credits cc
          where cc.emp_code =
              public.normalize_emp_code(
                aw.emp_code
              )
            and cc.status in (
              'AVAILABLE',
              'PARTIAL'
            )
            and (
              cc.expires_on is null
              or cc.expires_on
                >= aw.work_date
            )
        ),
        0
      )::numeric
        as comp_off_balance

    from public.attendance_workday aw

    join public.ta_attendance_calculations c
      on c.emp_code =
        public.normalize_emp_code(
          aw.emp_code
        )
     and c.work_date =
        aw.work_date

    left join public.shift_calendar sc
      on public.normalize_emp_code(
          sc.emp_code
        ) =
        public.normalize_emp_code(
          aw.emp_code
        )
     and sc.work_date =
        aw.work_date

    cross join lateral (select (CASE WHEN (aw.first_in IS NULL OR aw.last_out IS NULL) AND (upper(coalesce(c.day_type,''))='WORKDAY' AND c.expected_day=1) AND c.leave_request_id IS NULL AND c.certificate_id IS NULL AND c.time_correction_request_id IS NULL THEN (public._ta_missing_punch_hold_r11(c.emp_code,c.work_date) OR (coalesce(c.raw_meta->>'r11_missing_punch_hold'='true',false) AND public._ta_missing_punch_hold_r28b(c.emp_code,c.work_date))) ELSE false END) as hold_missing) h
    where aw.work_date
      between v_start and v_end

      and (
        v_role = 'HR_ADMIN'
        or (
          v_role = 'VIEWER'
          and public.normalize_emp_code(
            aw.emp_code
          ) =
          public.normalize_emp_code(
            v_emp_code
          )
        )
      )

      and (
        p_area is null
        or trim(p_area) = ''
        or aw.area = trim(p_area)
      )

      and (
        p_sub_area is null
        or trim(p_sub_area) = ''
        or aw.sub_area =
          trim(p_sub_area)
      )

      and (
        p_department is null
        or trim(p_department) = ''
        or aw.department =
          trim(p_department)
      )

      and (
        p_emp_codes is null
        or public.normalize_emp_code(
          aw.emp_code
        ) = any(
          array(
            select
              public.normalize_emp_code(
                u.emp_code
              )
            from unnest(
              p_emp_codes
            ) as u(emp_code)
          )
        )
      )

      and (
        p_schedule_statuses is null
        or (
          case
            when sc.id is null
              then 'UNASSIGNED'
            when coalesce(
              sc.is_confirmed,
              false
            )
              then 'CONFIRMED'
            else 'DRAFT'
          end
        ) = any(
          p_schedule_statuses
        )
      )

    order by
      aw.work_date desc,
      public.normalize_emp_code(
        aw.emp_code
      )

    limit v_limit
  ),

  enriched as materialized (
    select
      s.*,

      case
        when s.resolved_absence_minutes
          <= 0
          then null

        when s.first_in is null
          and s.last_out is null
          then 'MISSING_BOTH'

        when s.first_in is null
          then 'MISSING_IN'

        when s.last_out is null
          then 'MISSING_OUT'

        else null
      end
        as resolved_absence_reason,

      case
        when s.hold_missing then 'COVERAGE_UNKNOWN'
        when s.resolved_absence_minutes
          > 0
          then 'ABSENCE'

        when s.leave_request_id is not null
          or upper(
            coalesce(
              s.day_type,
              ''
            )
          ) = 'LEAVE'

          or upper(
            coalesce(
              s.calculation_status,
              ''
            )
          ) in (
            'LEAVE_APPROVED',
            'LEAVE_WITH_TIME',
            'PARTIAL_LEAVE',
            'PARTIAL_LEAVE_NO_TIME'
          )
          then 'LEAVE'

        when upper(
          coalesce(
            s.day_type,
            ''
          )
        ) in (
          'WEEKLY_OFF',
          'COMP_OFF',
          'HOLIDAY'
        )
          then 'DAY_OFF'

        when upper(
          coalesce(
            s.calculation_status,
            ''
          )
        ) = 'OVERTIME'
          then 'NORMAL'

        else upper(
          coalesce(
            nullif(
              s.calculation_status,
              ''
            ),
            nullif(
              s.attendance_result,
              ''
            ),
            nullif(
              s.attendance_status,
              ''
            ),
            'NORMAL'
          )
        )
      end
        as resolved_display_status

    from selected s
  )

  select
    e.work_date,
    e.emp_code,
    e.full_name,
    e.department,
    e.zone,
    e.area,
    e.sub_area,
    e.effective_shift_start_time,
    e.effective_shift_end_time,
    e.effective_shift_code,
    e.assigned_shift_code,
    e.shift_code,
    e.schedule_status,
    e.actual_in_at,
    e.actual_out_at,
    e.first_in,
    e.last_out,
    e.net_work_minutes,
    e.late_minutes,
    e.early_leave_minutes,
    case when e.hold_missing then 'COVERAGE_UNKNOWN' else e.attendance_result end,
    case when e.hold_missing then 'COVERAGE_UNKNOWN' else e.attendance_status end,
    e.pattern_code,
    e.pattern_name,
    e.template_code,
    e.day_type,
    e.planned_paid_minutes,
    e.waiting_minutes,
    e.break_deducted_minutes,
    e.regular_minutes,
    e.overtime_minutes,
    e.offday_work_minutes,
    e.comp_off_earned,
    case when e.hold_missing then 'COVERAGE_UNKNOWN' else e.calculation_status end,
    e.segment_count,
    e.has_open_segment,
    e.schedule_source,
    e.comp_off_balance,
    e.resolved_absence_minutes,
    e.resolved_absence_reason,
    e.resolved_display_status

  from enriched e

  where (
    p_attendance_statuses is null

    or e.resolved_display_status =
      any(
        array(
          select
            upper(
              trim(
                s.status_code
              )
            )
          from unnest(
            p_attendance_statuses
          ) as s(status_code)
        )
      )

    or upper(
      coalesce(
        case when e.hold_missing then 'COVERAGE_UNKNOWN' else e.calculation_status end,
        ''
      )
    ) =
      any(
        array(
          select
            upper(
              trim(
                s.status_code
              )
            )
          from unnest(
            p_attendance_statuses
          ) as s(status_code)
        )
      )
  )

  order by
    e.work_date desc,
    e.emp_code

  limit v_limit;
end;
$function$
;
