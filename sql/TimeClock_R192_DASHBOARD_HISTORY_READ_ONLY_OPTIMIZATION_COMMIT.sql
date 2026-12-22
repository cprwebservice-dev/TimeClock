-- Production migration 20261222075820; already applied. Do not re-run on Production.
-- R192: HR Admin history fast path and set-based detail sources; original non-HR authorization preserved.
SET LOCAL lock_timeout='2s';
DO $guard$ BEGIN
 IF ta_uta_prod_private.assert_baseline_r1() IS DISTINCT FROM 14
 OR md5(pg_get_functiondef('public.ta_get_manager_dashboard_history_v616fw(date,date,uuid,uuid,text,uuid)'::regprocedure)) IS DISTINCT FROM '68ff94535b6933a6b9741cb2751d718b'
 OR md5(pg_get_functiondef('public.ta_dashboard_expected_punch_days_v616es(date,date)'::regprocedure)) IS DISTINCT FROM '3353ac234ffabff5014a2bd84fa840be'
 OR md5(pg_get_functiondef('public._ta_dashboard_scope_access_days_v616gl05(date,date)'::regprocedure)) IS DISTINCT FROM 'fe3a018f9d6fbd3c8cb642b66c750272'
 OR md5(pg_get_functiondef('public.ta_get_manager_dashboard_filters_v616eq(date,date)'::regprocedure)) IS DISTINCT FROM 'ab23fb8a027a94ae4ed4ba281e9ae844'
 THEN RAISE EXCEPTION 'R192_BASELINE_CHANGED'; END IF;
END $guard$;
CREATE OR REPLACE FUNCTION public.ta_get_manager_dashboard_history_v616fw(p_start_date date, p_end_date date, p_side_id uuid DEFAULT NULL::uuid, p_division_id uuid DEFAULT NULL::uuid, p_zone text DEFAULT NULL::text, p_org_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
 SET work_mem TO '16MB'
 SET statement_timeout TO '20s'
AS $function$
WITH RECURSIVE
bounds AS MATERIALIZED (
  SELECT LEAST(coalesce(p_start_date,current_date),coalesce(p_end_date,current_date))::date AS d1,
         GREATEST(coalesce(p_start_date,current_date),coalesce(p_end_date,current_date))::date AS d2
),
period AS MATERIALIZED (
  SELECT greatest(d1,d2-30)::date AS history_from,d2 AS history_to,
         (d2+1)::date AS forecast_from,(d2+14)::date AS forecast_to
  FROM bounds
),
actor AS MATERIALIZED (
 SELECT coalesce((SELECT upper(trim(coalesce(a.role,'VIEWER')))='HR_ADMIN' AND coalesce(a.is_active,false) FROM public._ta_current_access_v681() a LIMIT 1),false) hr_admin
),
hr_orgs AS MATERIALIZED (
 SELECT o.org_id,o.org_name,o.parent_org_id,o.org_level_name,o.org_level_code,o.zone,o.area
 FROM public.ta_org_units o CROSS JOIN actor a
 WHERE a.hr_admin AND coalesce(o.is_active,true)
),
hr_chain AS (
 SELECT o.org_id base_org_id,o.org_id,o.parent_org_id,o.org_level_name,o.org_level_code,
   nullif(trim(coalesce(o.zone,'')),'') zone,nullif(trim(coalesce(o.area,'')),'') area,0 depth
 FROM hr_orgs o
 UNION ALL
 SELECT c.base_org_id,o.org_id,o.parent_org_id,o.org_level_name,o.org_level_code,
   nullif(trim(coalesce(o.zone,'')),''),nullif(trim(coalesce(o.area,'')),''),c.depth+1
 FROM hr_chain c JOIN public.ta_org_units o ON o.org_id=c.parent_org_id WHERE c.depth<30
),
hr_path AS MATERIALIZED (
 SELECT c.base_org_id,
   (array_agg(c.zone ORDER BY c.depth) FILTER(WHERE c.zone IS NOT NULL))[1] zone,
   (array_agg(c.area ORDER BY c.depth) FILTER(WHERE c.area IS NOT NULL))[1] area,
   (array_agg(c.org_id ORDER BY c.depth) FILTER(WHERE lower(trim(coalesce(c.org_level_name,''))) LIKE '%ด้าน%' OR upper(trim(coalesce(c.org_level_code,''))) IN ('SIDE','FUNCTION','FUNCTION_GROUP')))[1] side_id,
   (array_agg(c.org_id ORDER BY c.depth) FILTER(WHERE lower(trim(coalesce(c.org_level_name,''))) LIKE '%ฝ่าย%' OR upper(trim(coalesce(c.org_level_code,''))) IN ('DIVISION','DIV')))[1] division_id
 FROM hr_chain c GROUP BY c.base_org_id
),
legacy_org_meta AS MATERIALIZED (
  SELECT nullif(m.value->>'org_id','')::uuid AS org_id,
         coalesce(nullif(m.value->>'org_name',''),'ไม่ระบุหน่วยงาน')::text AS org_name,
         coalesce(nullif(m.value->>'area_bucket',''),'OTHER')::text AS area_bucket,
         coalesce(nullif(m.value->>'zone',''),'')::text AS zone,
         coalesce(nullif(m.value->>'area',''),'')::text AS area,
         nullif(m.value->>'side_id','')::uuid AS side_id,
         nullif(m.value->>'division_id','')::uuid AS division_id
  FROM actor a CROSS JOIN bounds b
  CROSS JOIN LATERAL public.ta_get_manager_dashboard_filters_v616eq(b.d1,b.d2) fx(payload)
  CROSS JOIN LATERAL jsonb_array_elements(coalesce(fx.payload->'orgs','[]'::jsonb)) m(value)
  WHERE NOT a.hr_admin
),

org_meta AS MATERIALIZED (
 SELECT o.org_id,coalesce(nullif(o.org_name,''),'ไม่ระบุหน่วยงาน')::text org_name,
  coalesce(nullif(public._ta_dashboard_area_bucket_v616eq(p.zone,p.area),''),'OTHER')::text area_bucket,
  coalesce(p.zone,'')::text zone,coalesce(p.area,'')::text area,p.side_id,p.division_id
 FROM hr_orgs o LEFT JOIN hr_path p ON p.base_org_id=o.org_id
 UNION ALL SELECT * FROM legacy_org_meta
),
selected_org AS MATERIALIZED (
  SELECT org_id,org_name,area_bucket
  FROM org_meta m
  WHERE (p_side_id IS NULL OR m.side_id=p_side_id OR m.org_id=p_side_id)
    AND (p_division_id IS NULL OR m.division_id=p_division_id OR m.org_id=p_division_id)
    AND (p_zone IS NULL OR trim(p_zone)='' OR m.area_bucket=trim(p_zone)
         OR m.zone=trim(p_zone) OR m.area=trim(p_zone))
    AND (p_org_id IS NULL OR m.org_id=p_org_id
         OR public.ta_org_is_descendant_v690(m.org_id,p_org_id))
),
expected AS MATERIALIZED (
  SELECT w.emp_code,w.work_date,w.matched_org_id,w.is_expected_workday,w.complete_pair
  FROM period p
  CROSS JOIN LATERAL (with
bounds as materialized (
  select least(coalesce(p.history_from,current_date),coalesce(p.history_to,current_date))::date as d1,
         greatest(coalesce(p.history_from,current_date),coalesce(p.history_to,current_date))::date as d2
),
scoped_days as materialized (
  select distinct d.emp_code,d.work_date,d.matched_org_id
  from bounds b CROSS JOIN actor a
  cross join lateral public._ta_dashboard_scope_access_days_v616gl05(b.d1,b.d2) d WHERE a.hr_admin
  union
  select distinct d.emp_code,d.work_date,d.matched_org_id
  from bounds b CROSS JOIN actor a
  cross join lateral public.ta_get_scope_access_days_v616n(null,b.d1,b.d2) d WHERE NOT a.hr_admin
),
-- Approved leave request is authoritative even if calculations lag a refresh.
full_leave as materialized (
  select distinct public.normalize_emp_code(r.emp_code)::text as emp_code,
                  d.leave_date::date as work_date
  from public.ta_leave_requests r
  join public.ta_leave_request_days d on d.request_id=r.id
  join bounds b on d.leave_date between b.d1 and b.d2
  where upper(trim(coalesce(r.status,'')))='APPROVED'
    and coalesce(d.leave_units,0)>=1
    and upper(trim(coalesce(d.leave_period,'FULL_DAY')))='FULL_DAY'
),
full_leave_plan as materialized (
  select distinct public.normalize_emp_code(p.emp_code)::text as emp_code,
                  p.work_date
  from public.ta_daily_work_plans p
  join bounds b on p.work_date between b.d1 and b.d2
  where upper(trim(coalesce(p.day_override_type,'')))='LEAVE'
    and upper(trim(coalesce(p.status,'CONFIRMED'))) in ('CONFIRMED','APPROVED')
),
-- FIX16_DASH_LOAD_R2_BULK_DATE_SLICES
scope_date_bounds as materialized (
  select min(s.work_date) as d1,max(s.work_date) as d2
  from scoped_days s
),
attendance_slice as materialized (
  select public.normalize_emp_code(aw.emp_code) as emp_code,
         aw.work_date,aw.first_in,aw.last_out
  from public.attendance_workday aw
  cross join scope_date_bounds b
  where aw.work_date between b.d1 and b.d2
),
calculation_slice as materialized (
  select public.normalize_emp_code(c.emp_code) as emp_code,
         c.work_date,c.expected_day,c.day_type,c.leave_request_id,c.leave_units,c.leave_period
  from public.ta_attendance_calculations c
  cross join scope_date_bounds b
  where c.work_date between b.d1 and b.d2
),
shift_slice as materialized (
  select public.normalize_emp_code(sc.emp_code) as emp_code,
         sc.work_date,sc.shift_code
  from public.shift_calendar sc
  cross join scope_date_bounds b
  where sc.work_date between b.d1 and b.d2
),
sources as materialized (
  select
    s.emp_code,s.work_date,s.matched_org_id,
    aw.first_in,aw.last_out,
    c.expected_day,c.day_type,c.leave_request_id,c.leave_units,c.leave_period,
    sc.shift_code,sm.is_workday as master_is_workday,
    (fl.emp_code is not null or fp.emp_code is not null) as approved_full_day_leave
  from scoped_days s
  left join attendance_slice aw
    on aw.emp_code=s.emp_code
   and aw.work_date=s.work_date
  left join calculation_slice c
    on c.emp_code=s.emp_code
   and c.work_date=s.work_date
  left join shift_slice sc
    on sc.emp_code=s.emp_code
   and sc.work_date=s.work_date
  left join public.shift_master sm
    on upper(trim(coalesce(sm.shift_code,'')))=upper(trim(coalesce(sc.shift_code,'')))
   and coalesce(sm.is_active,true)
  left join full_leave fl on fl.emp_code=s.emp_code and fl.work_date=s.work_date
  left join full_leave_plan fp on fp.emp_code=s.emp_code and fp.work_date=s.work_date
),
classified as materialized (
  select s.*,
    case
      when s.approved_full_day_leave
        or upper(trim(coalesce(s.day_type,'')))='LEAVE'
        or (s.leave_request_id is not null and coalesce(s.leave_units,0)>=1
            and upper(trim(coalesce(s.leave_period,'FULL_DAY')))='FULL_DAY')
        or upper(trim(coalesce(s.shift_code,'')))='LV'
      then false
      when upper(trim(coalesce(s.shift_code,''))) in
        ('OFF','HOL','HOLIDAY','LEAVE','DAY_OFF','COMP_OFF','WEEKLY_OFF')
      then false
      when s.master_is_workday is not null then s.master_is_workday
      when upper(trim(coalesce(s.day_type,'')))='WORKDAY'
        and coalesce(s.expected_day,0)=1
      then true
      else false
    end as eligible
  from sources s
)
select
  c.emp_code,c.work_date,c.matched_org_id,
  coalesce(c.eligible,false)::boolean as is_expected_workday,
  (c.first_in is not null and c.last_out is not null)::boolean as complete_pair,
  case
    when c.approved_full_day_leave
      or upper(trim(coalesce(c.day_type,'')))='LEAVE'
      or (c.leave_request_id is not null and coalesce(c.leave_units,0)>=1
         and upper(trim(coalesce(c.leave_period,'FULL_DAY')))='FULL_DAY')
      or upper(trim(coalesce(c.shift_code,'')))='LV'
    then 'FULL_DAY_LEAVE'
    when upper(trim(coalesce(c.shift_code,''))) in
      ('OFF','HOL','HOLIDAY','LEAVE','DAY_OFF','COMP_OFF','WEEKLY_OFF') then 'OFF_SHIFT'
    when c.master_is_workday is true then 'WORK_SHIFT'
    when c.master_is_workday is false then 'NON_WORK_SHIFT'
    when upper(trim(coalesce(c.day_type,'')))='WORKDAY'
      and coalesce(c.expected_day,0)=1 then 'CALCULATED_WORKDAY'
    else 'NOT_EXPECTED_OR_UNRESOLVED'
  end::text as workday_source
from classified c) w
  JOIN selected_org o ON o.org_id=w.matched_org_id
),
-- R192: normalize each source row once, constrained to the historical interval.
calc_history AS MATERIALIZED (
 SELECT public.normalize_emp_code(c.emp_code)::text AS emp_code,c.work_date,c.late_minutes,c.early_leave_minutes,c.regular_minutes,c.overtime_minutes,c.day_type
 FROM public.ta_attendance_calculations c CROSS JOIN period p
 WHERE c.work_date BETWEEN p.history_from AND p.history_to
),
shift_history AS MATERIALIZED (
 SELECT public.normalize_emp_code(sc.emp_code)::text AS emp_code,sc.work_date,sc.shift_code
 FROM public.shift_calendar sc CROSS JOIN period p
 WHERE sc.work_date BETWEEN p.history_from AND p.history_to
),
employee_names AS MATERIALIZED (
 SELECT public.normalize_emp_code(emp."EmployeeId")::text AS emp_code,
 coalesce(nullif(trim(to_jsonb(emp)->>'full_name'),''),
                  nullif(trim(to_jsonb(emp)->>'employee_name'),''),
                  nullif(trim(to_jsonb(emp)->>'name'),''),
                  nullif(trim(to_jsonb(emp)->>'FullName'),''),
                  nullif(trim(to_jsonb(emp)->>'EmployeeName'),''),
                  nullif(trim(to_jsonb(emp)->>'ชื่อ-นามสกุล'),''),
                  nullif(trim(to_jsonb(emp)->>'ชื่อ-สกุล ภาษาไทย'),''),
                  nullif(trim(to_jsonb(emp)->>'Name'),''),
                  nullif(trim(concat_ws(' ',to_jsonb(emp)->>'first_name',to_jsonb(emp)->>'last_name')),''),
                  public.normalize_emp_code(emp."EmployeeId"))::text AS employee_name
 FROM public.employees emp
),
details AS MATERIALIZED (
  SELECT e.emp_code,e.work_date,e.matched_org_id,o.org_name,
         e.is_expected_workday,e.complete_pair,
         greatest(0,coalesce(c.late_minutes,0))::numeric AS late_minutes,
         greatest(0,coalesce(c.early_leave_minutes,0))::numeric AS early_minutes,
         greatest(0,coalesce(c.regular_minutes,0))::numeric AS regular_minutes,
         greatest(0,coalesce(c.overtime_minutes,0))::numeric AS ot_minutes,
         upper(trim(coalesce(c.day_type,''))) AS day_type,
         upper(trim(coalesce(sc.shift_code,''))) AS shift_code,
         coalesce(emp.employee_name,e.emp_code)::text AS employee_name
  FROM expected e
  JOIN selected_org o ON o.org_id=e.matched_org_id
  LEFT JOIN calc_history c
    ON c.emp_code=e.emp_code AND c.work_date=e.work_date
  LEFT JOIN shift_history sc
    ON sc.emp_code=e.emp_code AND sc.work_date=e.work_date
  LEFT JOIN employee_names emp
    ON emp.emp_code=e.emp_code
),
latest_day AS MATERIALIZED (
  SELECT max(work_date) AS work_date
  FROM details WHERE is_expected_workday
),
status_day AS MATERIALIZED (
  SELECT d.*,
    CASE
      WHEN NOT d.is_expected_workday AND (d.day_type IN ('LEAVE','LV') OR d.shift_code='LV') THEN 'LEAVE'
      WHEN NOT d.is_expected_workday THEN 'NO_PUNCH_REQUIRED'
      WHEN NOT d.complete_pair OR d.late_minutes>=30 THEN 'ABSENT_OR_INCOMPLETE'
      WHEN d.late_minutes>0 THEN 'LATE'
      WHEN d.early_minutes>0 THEN 'EARLY'
      ELSE 'NORMAL'
    END AS attendance_bucket
  FROM details d CROSS JOIN latest_day l WHERE d.work_date=l.work_date
),
daily AS MATERIALIZED (
  SELECT work_date,
    count(*) FILTER (WHERE is_expected_workday)::bigint AS expected_days,
    count(*) FILTER (WHERE is_expected_workday AND complete_pair)::bigint AS complete_days,
    count(*) FILTER (WHERE is_expected_workday AND ((work_date < date '2026-11-01' AND NOT complete_pair) OR (complete_pair AND late_minutes>=30)))::bigint AS absent,
    count(*) FILTER (WHERE is_expected_workday AND late_minutes BETWEEN 1 AND 29)::bigint AS late,
    count(*) FILTER (WHERE is_expected_workday AND early_minutes>0)::bigint AS early,
    round(sum(regular_minutes)/60.0,2) AS regular_hours,
    round(sum(ot_minutes)/60.0,2) AS ot_hours
  FROM details GROUP BY work_date
),
employee_rollup AS MATERIALIZED (
  SELECT emp_code,max(employee_name) AS employee_name,max(org_name) AS org_name,
         count(*) FILTER (WHERE is_expected_workday AND ((work_date < date '2026-11-01' AND NOT complete_pair) OR (complete_pair AND late_minutes>=30)))::bigint AS absent,
         count(*) FILTER (WHERE is_expected_workday AND late_minutes BETWEEN 1 AND 29)::bigint AS late,
         count(*) FILTER (WHERE is_expected_workday AND early_minutes>0)::bigint AS early,
         round(sum(ot_minutes)/60.0,2) AS ot_hours,
         round(sum(regular_minutes)/60.0,2) AS regular_hours
  FROM details GROUP BY emp_code
),
org_rollup AS MATERIALIZED (
  SELECT matched_org_id,max(org_name) AS org_name,
         count(*) FILTER (WHERE is_expected_workday)::bigint AS expected_days,
         count(*) FILTER (WHERE is_expected_workday AND (
           NOT complete_pair OR late_minutes>0 OR early_minutes>0
         ))::bigint AS anomalous_days,
         count(*) FILTER (WHERE is_expected_workday AND ((work_date < date '2026-11-01' AND NOT complete_pair) OR (complete_pair AND late_minutes>=30)))::bigint AS absent,
         count(*) FILTER (WHERE is_expected_workday AND late_minutes BETWEEN 1 AND 29)::bigint AS late,
         count(*) FILTER (WHERE is_expected_workday AND early_minutes>0)::bigint AS early,
         count(DISTINCT emp_code)::bigint AS employees
  FROM details GROUP BY matched_org_id
),

-- FIX16FQ_BASELINE_FIRST. Effective shift: baseline (date-aware) -> calendar override.
forecast_scope AS MATERIALIZED (
  SELECT DISTINCT ON (a.emp_code,a.work_date)
         a.emp_code,a.work_date,a.matched_org_id
  FROM period p
  CROSS JOIN LATERAL public.ta_get_scope_access_days_v616n(NULL,p.forecast_from,p.forecast_to) a
  JOIN selected_org o ON o.org_id=a.matched_org_id
  ORDER BY a.emp_code,a.work_date,a.matched_org_id
),
forecast_leave AS MATERIALIZED (
  SELECT DISTINCT public.normalize_emp_code(r.emp_code)::text AS emp_code,
                  ld.leave_date::date AS work_date
  FROM period p
  JOIN public.ta_leave_request_days ld
    ON ld.leave_date BETWEEN p.forecast_from AND p.forecast_to
  JOIN public.ta_leave_requests r ON r.id=ld.request_id
  WHERE upper(trim(coalesce(r.status,'')))='APPROVED'
    AND coalesce(ld.leave_units,0)>=1
    AND upper(trim(coalesce(ld.leave_period,'FULL_DAY')))='FULL_DAY'
),
forecast_pattern AS MATERIALIZED (
  SELECT s.emp_code,s.work_date,s.matched_org_id,
    upper(trim(coalesce(p.pattern_code,
      CASE WHEN regexp_replace(upper(coalesce(
        to_jsonb(emp)->>'pc',to_jsonb(emp)->>'PC',to_jsonb(emp)->>'PCgrade',
        to_jsonb(emp)->>'pcgrade','')),'[^0-9]','','g')='4'
      THEN 'TECH_5D' ELSE 'TECH_6D' END)))::text AS pattern_code,
    nullif(upper(trim(coalesce(p.default_shift_code,''))),'')::text AS employee_default_shift,
    p.override_weekly_off_dows
  FROM forecast_scope s
  LEFT JOIN LATERAL (
    SELECT e.* FROM public.employees e
    WHERE public.normalize_emp_code(e."EmployeeId")=s.emp_code
    LIMIT 1
  ) emp ON TRUE
  LEFT JOIN LATERAL (
    SELECT w.pattern_code,w.default_shift_code,w.override_weekly_off_dows
    FROM public.ta_employee_work_patterns w
    WHERE w.emp_code=s.emp_code
      AND w.effective_from<=s.work_date
      AND (w.effective_to IS NULL OR w.effective_to>=s.work_date)
    ORDER BY w.effective_from DESC,w.ui_saved_at DESC NULLS LAST,
             w.updated_at DESC NULLS LAST,
             w.created_at DESC NULLS LAST,w.id DESC
    LIMIT 1
  ) p ON TRUE
),
forecast_baseline AS MATERIALIZED (
  SELECT f.*,
    coalesce(f.override_weekly_off_dows,wp.weekly_off_dows,
      CASE WHEN f.pattern_code='TECH_5D' THEN ARRAY[0,6]::integer[]
           ELSE ARRAY[0]::integer[] END) AS weekly_off_dows,
    CASE
      WHEN f.employee_default_shift IN ('STD','S043','S134','S135')
        THEN f.employee_default_shift
      WHEN upper(trim(coalesce(md.shift_code,''))) IN ('D5','ST5','SINGLE_0830_1800')
        THEN 'STD'
      WHEN upper(trim(coalesce(md.shift_code,''))) IN ('D6','ST6','SINGLE_0830','SINGLE_0830_1730')
        THEN 'S043'
      WHEN nullif(trim(coalesce(md.shift_code,'')),'') IS NOT NULL
        THEN upper(trim(md.shift_code))
      WHEN f.pattern_code='TECH_5D' THEN 'STD'
      ELSE 'S043'
    END AS baseline_shift_code
  FROM forecast_pattern f
  LEFT JOIN public.ta_work_patterns wp
    ON upper(trim(wp.pattern_code))=f.pattern_code
   AND coalesce(wp.is_active,true)
  LEFT JOIN LATERAL (
    SELECT d.shift_code
    FROM public.ta_work_pattern_default_shifts d
    WHERE upper(trim(d.pattern_code))=f.pattern_code
    ORDER BY d.shift_code
    LIMIT 1
  ) md ON TRUE
),
forecast_effective AS MATERIALIZED (
  SELECT f.emp_code,f.work_date,f.matched_org_id,f.baseline_shift_code,
    (f.employee_default_shift IN ('STD','S043','S134','S135')) AS has_personal_default_shift,
    nullif(upper(trim(coalesce(sc.shift_code,''))),'') AS assigned_shift_code,
    (h.holiday_date IS NOT NULL) AS is_public_holiday,
    (extract(dow from f.work_date)::integer=ANY(f.weekly_off_dows)) AS is_weekly_off,
    (lv.emp_code IS NOT NULL) AS is_full_day_approved_leave,
    CASE
      WHEN lv.emp_code IS NOT NULL THEN 'LV'
      WHEN nullif(upper(trim(coalesce(sc.shift_code,''))),'') IS NOT NULL
        THEN upper(trim(sc.shift_code))
      WHEN h.holiday_date IS NOT NULL THEN 'HOL'
      WHEN extract(dow from f.work_date)::integer=ANY(f.weekly_off_dows) THEN 'OFF'
      ELSE f.baseline_shift_code
    END::text AS effective_shift_code,
    CASE
      WHEN lv.emp_code IS NOT NULL THEN 'APPROVED_LEAVE'
      WHEN nullif(upper(trim(coalesce(sc.shift_code,''))),'') IS NOT NULL THEN 'DAILY_ASSIGNMENT'
      WHEN h.holiday_date IS NOT NULL THEN 'PUBLIC_HOLIDAY'
      WHEN extract(dow from f.work_date)::integer=ANY(f.weekly_off_dows) THEN 'WEEKLY_OFF'
      ELSE 'BASELINE'
    END::text AS effective_source
  FROM forecast_baseline f
  LEFT JOIN public.holidays h ON h.holiday_date=f.work_date
  LEFT JOIN LATERAL (
    SELECT c.shift_code
    FROM public.shift_calendar c
    WHERE public.normalize_emp_code(c.emp_code)=f.emp_code
      AND c.work_date=f.work_date
    ORDER BY coalesce(c.is_confirmed,false) DESC,c.id DESC
    LIMIT 1
  ) sc ON TRUE
  LEFT JOIN forecast_leave lv
    ON lv.emp_code=f.emp_code AND lv.work_date=f.work_date
),
forecast_detail AS MATERIALIZED (
  SELECT e.emp_code,e.work_date,e.effective_source,
    e.is_public_holiday,e.is_weekly_off,e.has_personal_default_shift,
    CASE
      WHEN e.effective_shift_code IN ('LV','LEAVE') THEN 'LEAVE'
      WHEN e.effective_shift_code IN ('OFF','HOL','HOLIDAY','PUBLIC_HOLIDAY')
        OR sm.is_workday IS FALSE THEN 'OFF'
      WHEN coalesce(sm.is_workday,false)
           AND sm.start_time>=TIME '18:00' THEN 'NIGHT'
      WHEN coalesce(sm.is_workday,false) THEN 'MORNING'
      ELSE 'UNASSIGNED'
    END::text AS shift_bucket,
    (e.assigned_shift_code IS NOT NULL AND
      (e.assigned_shift_code IS DISTINCT FROM
        CASE WHEN e.is_public_holiday THEN 'HOL'
             WHEN e.is_weekly_off THEN 'OFF'
             ELSE e.baseline_shift_code END)) AS is_changed
  FROM forecast_effective e
  LEFT JOIN public.shift_master sm
    ON upper(trim(sm.shift_code))=e.effective_shift_code
   AND coalesce(sm.is_active,true)
),
forecast AS MATERIALIZED (
  SELECT work_date,
    count(*) FILTER (WHERE shift_bucket='MORNING')::bigint AS morning,
    count(*) FILTER (WHERE shift_bucket='NIGHT')::bigint AS night,
    count(*) FILTER (WHERE shift_bucket='OFF')::bigint AS off_days,
    count(*) FILTER (WHERE shift_bucket='LEAVE')::bigint AS leave_days,
    count(*) FILTER (WHERE shift_bucket='UNASSIGNED')::bigint AS unassigned,
    count(*)::bigint AS scoped_employees,
    count(*) FILTER (WHERE effective_source='BASELINE')::bigint AS from_baseline,
    count(*) FILTER (WHERE effective_source='BASELINE' AND has_personal_default_shift)::bigint AS baseline_personal,
    count(*) FILTER (WHERE effective_source='BASELINE' AND NOT has_personal_default_shift)::bigint AS baseline_standard,
    bool_or(is_public_holiday) AS holiday_master,
    bool_and(is_weekly_off) AS weekly_off_all,
    count(*) FILTER (WHERE effective_source='DAILY_ASSIGNMENT')::bigint AS assigned_daily,
    count(*) FILTER (WHERE is_changed)::bigint AS changed_daily
  FROM forecast_detail
  GROUP BY work_date
)

SELECT jsonb_build_object(
  'version','FIX16FQ','source','CANONICAL_WORKDAY_WITH_SCOPED_DETAIL',
  'history_from',(SELECT history_from FROM period),
  'history_to',(SELECT history_to FROM period),
  'latest_day',(SELECT work_date FROM latest_day),
  'today_expected',(SELECT count(*) FROM status_day WHERE is_expected_workday),
  'today_complete',(SELECT count(*) FROM status_day WHERE is_expected_workday AND complete_pair),
  'today_status',coalesce((SELECT jsonb_object_agg(attendance_bucket,n) FROM
    (SELECT attendance_bucket,count(*)::bigint AS n FROM status_day GROUP BY attendance_bucket) z),'{}'::jsonb),
  'daily',coalesce((SELECT jsonb_agg(jsonb_build_object(
      'date',work_date,'expected',expected_days,'complete',complete_days,
      'absent',absent,'late',late,'early',early,
      'regular',regular_hours,'ot',ot_hours
    ) ORDER BY work_date) FROM daily),'[]'::jsonb),
  'people',coalesce((SELECT jsonb_agg(jsonb_build_object(
      'code',emp_code,'name',employee_name,'org',org_name,
      'absent',absent,'late',late,'early',early,'ot',ot_hours,'regular',regular_hours
    ) ORDER BY ot_hours DESC, emp_code) FROM employee_rollup),'[]'::jsonb),
  'org_risk',coalesce((SELECT jsonb_agg(jsonb_build_object(
      'org_id',matched_org_id,'org',org_name,'employees',employees,
      'expected',expected_days,'anomalous',anomalous_days,
      'absent',absent,'late',late,'early',early
    ) ORDER BY CASE WHEN expected_days>0 THEN anomalous_days*1.0/expected_days ELSE -1 END DESC,org_name)
    FROM org_rollup),'[]'::jsonb),
  'forecast','[]'::jsonb
);
$function$;
DO $post$ BEGIN
 IF ta_uta_prod_private.assert_baseline_r1() IS DISTINCT FROM 14
 OR (SELECT proacl::text FROM pg_proc WHERE oid='public.ta_get_manager_dashboard_history_v616fw(date,date,uuid,uuid,text,uuid)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}'
 OR has_function_privilege('anon','public.ta_get_manager_dashboard_history_v616fw(date,date,uuid,uuid,text,uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'R192_POSTCHECK_FAILED'; END IF;
END $post$;
