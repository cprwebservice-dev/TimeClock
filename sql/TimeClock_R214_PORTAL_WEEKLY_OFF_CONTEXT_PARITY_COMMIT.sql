-- TimeClock R214: Employee Portal natural weekly-off context parity with Web.
-- Read-only calendar correction; no change to attendance, certificates, schedule,
-- user/session authorization, grants, or any closed period data.
DO $r214_pre$
BEGIN
 IF md5(pg_get_functiondef('public.ta_portal_get_my_calendar_v61482(text,date,date)'::regprocedure)) IS DISTINCT FROM '236695b34db151d8ca89c8cec790567f'
 OR md5(pg_get_functiondef('public.ta_get_off_shift_basis_read_v61425(text,date)'::regprocedure)) IS DISTINCT FROM '1254a6085d37ad4e0dc2bc763c3b7665'
 OR md5(pg_get_functiondef('public._ta_portal_session_emp_v61482(text)'::regprocedure)) IS DISTINCT FROM 'd5f1e996b0fc0f7436972073b0da99ad'
 THEN RAISE EXCEPTION 'R214_READER_BASELINE_CHANGED'; END IF;
END
$r214_pre$;

CREATE OR REPLACE FUNCTION public.ta_portal_get_my_calendar_v61482(p_session_token text, p_start_date date, p_end_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions', 'pg_catalog'
AS $function$
declare
  v_emp text;
  v_start date:=least(p_start_date,p_end_date);
  v_end date:=greatest(p_start_date,p_end_date);
  v_result jsonb;
begin
  v_emp:=public._ta_portal_session_emp_v61482(p_session_token);

  if v_start is null or v_end is null then
    raise exception 'DATE_RANGE_REQUIRED';
  end if;

  if v_end-v_start>62 then
    raise exception 'PORTAL_DATE_RANGE_MAX_63_DAYS';
  end if;

  with days as (
    select d::date as work_date
    from generate_series(v_start,v_end,interval '1 day') d
  ),

  ctx as (
    select
      d.work_date,
      p.pattern_code,
      p.pattern_name,
      p.work_days_per_week,
      p.scheduled_minutes_including_break,
      p.standard_work_minutes,
      p.break_minutes,
      p.weekly_off_dows,
      p.default_template_code,
      p.default_shift_code,
      p.default_shift_name,
      p.default_shift_start_time,
      p.default_shift_end_time
    from days d
    left join lateral
      public.ta_resolve_employee_work_pattern_v651(
        v_emp,d.work_date
      ) p
      on true
  ),

  resolved as (
    select
      c.*,
      h.holiday_name,
      (h.holiday_date is not null)
        as natural_is_public_holiday,

      (
        h.holiday_date is null
        and extract(dow from c.work_date)::integer
            =any(
              coalesce(
                c.weekly_off_dows,
                array[]::integer[]
              )
            )
      ) as natural_is_weekly_off,

      sc.shift_code as assigned_shift_code,
      to_jsonb(sc) as shift_calendar_json,
      to_jsonb(aw) as attendance_json,
      to_jsonb(sr) as rule_json,

      -- R214: use the same previous-effective-work-shift offday basis as Web.
      coalesce(nullif(off_basis.basis->>'off_shift_code',''),off.off_shift_code) as off_shift_code,
      coalesce(nullif(off_basis.basis->>'off_shift_name',''),off.off_shift_name) as off_shift_name,
      coalesce(nullif(off_basis.basis->>'off_start_time','')::time,off.off_start_time) as off_start_time,
      coalesce(nullif(off_basis.basis->>'off_end_time','')::time,off.off_end_time) as off_end_time

    from ctx c

    left join public.holidays h
      on h.holiday_date=c.work_date

    left join lateral (
      select x.*
      from public.shift_calendar x
      where public.normalize_emp_code(x.emp_code)=v_emp
        and x.work_date=c.work_date
      order by coalesce(x.updated_at,now()) desc
      limit 1
    ) sc on true

    left join public.attendance_workday aw
      on public.normalize_emp_code(aw.emp_code)=v_emp
     and aw.work_date=c.work_date

    left join public.ta_schedule_rule_assignments sr
      on public.normalize_emp_code(sr.emp_code)=v_emp
     and sr.work_date=c.work_date

    left join lateral
      public.ta_resolve_paired_dayoff_shift_v6134(
        c.default_shift_code
      ) off
      on true

    -- A natural weekly off (not a public holiday or explicit assignment)
    -- inherits the preceding effective work shift, including its night pair.
    -- Limit to the Production boundary; unchanged historical/assigned days.
    left join lateral (
      select b.basis
      from (select public.ta_get_off_shift_basis_read_v61425(v_emp,c.work_date) as basis) b
      where c.work_date>=date '2026-12-01'
        and nullif(trim(coalesce(sc.shift_code,'')),'') is null
        and h.holiday_date is null
        and extract(dow from c.work_date)::integer=any(coalesce(c.weekly_off_dows,array[]::integer[]))
        and b.basis->>'basis_source'='PREVIOUS_WORK_SHIFT'
        and b.basis->>'mapping_missing'='false'
        and nullif(b.basis->>'off_shift_code','') is not null
        and nullif(b.basis->>'off_start_time','') is not null
        and nullif(b.basis->>'off_end_time','') is not null
    ) off_basis on true
  ),

  coded as (
    select
      r.*,

      upper(
        trim(
          coalesce(
            nullif(r.assigned_shift_code,''),
            case
              when r.natural_is_public_holiday
                then 'HOL'
            end,
            case
              when r.natural_is_weekly_off
                then r.off_shift_code
            end,
            r.default_shift_code,
            case
              when upper(
                trim(
                  coalesce(r.pattern_code,'')
                )
              )='TECH_5D'
                then 'STD'
              else 'S043'
            end
          )
        )
      ) as effective_shift_code,

      (
        nullif(
          trim(coalesce(r.assigned_shift_code,'')),
          ''
        ) is not null
      ) as has_explicit_assignment

    from resolved r
  ),

  classified as (
    select
      c.*,

      coalesce(sm.shift_name,case when not c.has_explicit_assignment and c.natural_is_weekly_off then c.off_shift_name end) as shift_name,
      coalesce(sm.start_time,case when not c.has_explicit_assignment and c.natural_is_weekly_off then c.off_start_time end) as shift_start_time,
      coalesce(sm.end_time,case when not c.has_explicit_assignment and c.natural_is_weekly_off then c.off_end_time end) as shift_end_time,

      coalesce(sm.is_night_shift,case when not c.has_explicit_assignment and c.natural_is_weekly_off then c.off_end_time<=c.off_start_time end,false)
        as effective_is_night_shift,

      case
        when c.has_explicit_assignment then
          c.effective_shift_code='HOL'
        else
          c.natural_is_public_holiday
      end as effective_is_public_holiday,

      case
        when c.has_explicit_assignment then
          (
            c.effective_shift_code not in (
              'LV','LEAVE','HOL'
            )
            and coalesce(sm.is_workday,true)=false
          )
        else
          c.natural_is_weekly_off
      end as effective_is_weekly_off,

      case
        when c.effective_shift_code in (
          'LV','LEAVE'
        ) then
          'LEAVE'

        when (
          case
            when c.has_explicit_assignment then
              c.effective_shift_code='HOL'
            else
              c.natural_is_public_holiday
          end
        ) then
          'PUBLIC_HOLIDAY'

        when (
          case
            when c.has_explicit_assignment then
              (
                c.effective_shift_code not in (
                  'LV','LEAVE','HOL'
                )
                and coalesce(sm.is_workday,true)=false
              )
            else
              c.natural_is_weekly_off
          end
        ) then
          'WEEKLY_OFF'

        else
          'WORKDAY'
      end as effective_day_type,

      case
        when c.effective_shift_code in (
          'LV','LEAVE','HOL'
        ) then
          false

        when sm.is_workday is not null then
          sm.is_workday

        when c.has_explicit_assignment then
          true

        else
          not (
            c.natural_is_public_holiday
            or c.natural_is_weekly_off
          )
      end as effective_is_workday

    from coded c

    left join public.shift_master sm
      on upper(trim(sm.shift_code))
         =c.effective_shift_code
  )

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'work_date',c.work_date,
        'emp_code',v_emp,

        'pattern_code',c.pattern_code,
        'pattern_name',c.pattern_name,
        'default_shift_code',c.default_shift_code,

        'day_type',c.effective_day_type,

        'is_public_holiday',
          c.effective_is_public_holiday,

        'is_weekly_off',
          c.effective_is_weekly_off,

        'is_workday',
          c.effective_is_workday,

        'natural_is_public_holiday',
          c.natural_is_public_holiday,

        'natural_is_weekly_off',
          c.natural_is_weekly_off,

        'holiday_name',c.holiday_name,

        'has_explicit_assignment',
          c.has_explicit_assignment,

        'assigned_shift_code',
          c.assigned_shift_code,

        'effective_shift_code',
          c.effective_shift_code,

        'shift_name',
          c.shift_name,

        'shift_start_time',
          c.shift_start_time,

        'shift_end_time',
          c.shift_end_time,

        'is_night_shift',
          c.effective_is_night_shift,

        'work_mode_code',
          coalesce(
            c.rule_json->>'work_mode_code',
            c.shift_calendar_json->>'work_mode_code',
            c.attendance_json->>'work_mode_code'
          ),

        'first_segment_end',
          c.rule_json->>'first_segment_end',

        'second_segment_start',
          c.rule_json->>'second_segment_start',

        'second_segment_planned_end',
          c.rule_json->>'second_segment_planned_end',

        'custom_start_time',
          c.rule_json->>'custom_start_time',

        'custom_end_time',
          c.rule_json->>'custom_end_time',

        'customer_window_start',
          c.shift_calendar_json->>'customer_window_start',

        'customer_window_end',
          c.shift_calendar_json->>'customer_window_end',

        'customer_end_mode',
          c.shift_calendar_json->>'customer_end_mode',

        'template_code',
          coalesce(
            c.shift_calendar_json->>'template_code',
            c.attendance_json->>'template_code'
          ),

        'first_in',
          coalesce(
            c.attendance_json->>'first_in',
            c.attendance_json->>'actual_in_at'
          ),

        'last_out',
          coalesce(
            c.attendance_json->>'last_out',
            c.attendance_json->>'actual_out_at'
          ),

        'actual_in_at',
          c.attendance_json->>'actual_in_at',

        'actual_out_at',
          c.attendance_json->>'actual_out_at',

        'late_minutes',
          coalesce(
            nullif(
              c.attendance_json->>'late_minutes',''
            )::numeric,
            0
          ),

        'early_leave_minutes',
          coalesce(
            nullif(
              c.attendance_json->>'early_leave_minutes',''
            )::numeric,
            nullif(
              c.attendance_json->>'early_minutes',''
            )::numeric,
            0
          ),

        'calculation_status',
          coalesce(
            c.attendance_json->>'calculation_status',
            c.attendance_json->>'attendance_status'
          ),

        'time_certification_active',
          coalesce(
            nullif(
              c.attendance_json->>'time_certification_active',''
            )::boolean,
            false
          ),

        'attendance',
          coalesce(
            c.attendance_json,
            '{}'::jsonb
          ),

        'schedule',
          coalesce(
            c.shift_calendar_json,
            '{}'::jsonb
          ),

        'schedule_rule',
          coalesce(
            c.rule_json,
            '{}'::jsonb
          ),

        'portal_calendar_version',
          'V6.15.07-R214'
      )
      order by c.work_date
    ),
    '[]'::jsonb
  )
  into v_result
  from classified c;

  return v_result;
end;
$function$
;

DO $r214_post$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid='public.ta_portal_get_my_calendar_v61482(text,date,date)'::regprocedure
     AND prosecdef AND pg_get_userbyid(proowner)='postgres'
     AND proacl::text='{postgres=X/postgres,anon=X/postgres,authenticated=X/postgres,service_role=X/postgres}'
     AND prosrc LIKE '%V6.15.07-R214%'
     AND prosrc LIKE '%_ta_portal_session_emp_v61482(p_session_token)%')
 THEN
   -- Session check is split across lines in the original function; preserve it exactly.
   IF NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid='public.ta_portal_get_my_calendar_v61482(text,date,date)'::regprocedure
       AND prosecdef AND pg_get_userbyid(proowner)='postgres'
       AND proacl::text='{postgres=X/postgres,anon=X/postgres,authenticated=X/postgres,service_role=X/postgres}'
       AND prosrc LIKE '%V6.15.07-R214%'
       AND regexp_replace(prosrc,'[[:space:]]','','g') LIKE '%_ta_portal_session_emp_v61482(p_session_token)%')
   THEN RAISE EXCEPTION 'R214_READER_POSTCHECK_FAILED'; END IF;
 END IF;
END
$r214_post$;
