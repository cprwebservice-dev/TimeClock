-- R111: preserve existing scoped endpoints, allow historical evidence under an unrelated waiting batch only.
-- All conclusions are provisional and invalidated by conflicting raw/log/CSV evidence.
DO $$ BEGIN IF ta_uta_prod_private.assert_baseline_r1()<>14 OR md5(pg_get_functiondef('ta_uta_prod_private.preview_email_evaluation_r91h(date,date,text[])'::regprocedure)) IS DISTINCT FROM 'fc64c96eae72bd663231a13ce1805460' OR md5(pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_evaluation_r95(date)'::regprocedure)) IS DISTINCT FROM 'f98354d19d7c034195ca9a9310f6389c' OR md5(pg_get_functiondef('public.ta_get_dashboard_latest_evaluation_r96(date,date,uuid,uuid,text,uuid)'::regprocedure)) IS DISTINCT FROM '96b448b57e4c4e54a2d9ab6bc380ac47' OR md5(pg_get_functiondef('ta_uta_prod_private.r109_unrelated_waiting_batch(date)'::regprocedure)) IS DISTINCT FROM 'a99d457a02acd7ec5e3a7065dda6c6a3' THEN RAISE EXCEPTION 'R111_BASELINE_CHANGED';END IF;END $$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.preview_email_evaluation_r91h(p_from date, p_through date, p_emp_codes text[] DEFAULT NULL::text[])
 RETURNS TABLE(emp_code text, work_date date, evaluation text)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R91H_PRIVATE'; END IF;
 IF p_from IS NULL OR p_through IS NULL OR NOT isfinite(p_from) OR NOT isfinite(p_through) OR p_through<p_from OR p_through-p_from>30 THEN RAISE EXCEPTION 'R91H_RANGE'; END IF;
 IF ta_uta_prod_private.assert_baseline_r1()<>14 OR md5(pg_get_functiondef('public._ta_missing_punch_hold_r28b(text,date)'::regprocedure))<>'101beae960cca0340bbe00c03a2b4e18' THEN RAISE EXCEPTION 'R91H_BASELINE'; END IF;
 IF EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches b WHERE b.status='PROCESSING') THEN RETURN; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.r109_unrelated_waiting_batch(date)'::regprocedure)) IS DISTINCT FROM 'a99d457a02acd7ec5e3a7065dda6c6a3' THEN RAISE EXCEPTION 'R111_ISOLATION_BASELINE'; END IF;
 RETURN QUERY
 WITH dates AS MATERIALIZED (
 SELECT g.d::date d FROM generate_series(greatest(p_from,date '2026-12-01'),least(p_through+1,(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date),interval '1 day') g(d)
 ), verified AS MATERIALIZED (
 SELECT z.d FROM dates z
 JOIN ta_uta_prod_private.intake_receipts_r1 i ON i.source_kind='TEXTTIME' AND i.export_date=z.d
 JOIN public.ta_texttime_import_batches_v616gm02 b ON b.id=i.batch_id AND b.source='EMAIL' AND b.status='SHADOW_READY'
 JOIN ta_uta_private.raw_batches_v1 m ON m.source_kind='TEXTTIME' AND m.batch_id=i.batch_id AND m.payload_md5=i.payload_md5 AND m.received_count=i.raw_count AND m.accepted_count=i.raw_count AND m.rejected_count=0 AND m.normalization_status='NORMALIZED_PREVIEW'
 JOIN public.ta_texttime_auto_queue_v616gm06b q ON q.batch_id=b.id AND q.status='COMPLETED'
 WHERE z.d+time '21:00'<=statement_timestamp() AT TIME ZONE 'Asia/Bangkok'
 AND b.finished_at IS NOT NULL AND b.received_at>=((z.d+time '21:00') AT TIME ZONE 'Asia/Bangkok')
 AND b.raw_rows=i.raw_count AND b.valid_rows=b.raw_rows AND b.invalid_rows=0 AND b.attachment_sha256 ~ '^[0-9a-f]{64}$' AND coalesce(b.error_message,'')=''
 AND left(upper(b.attachment_name),20)='MOBILE_CPR_'||(extract(year FROM z.d)::int+543)::text||to_char(z.d,'MMDD')||'_'
 AND (SELECT count(*) FROM public.ta_texttime_import_batches_v616gm02 b2 WHERE left(upper(b2.attachment_name),20)=left(upper(b.attachment_name),20))=1
 AND (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.batch_id=b.id)=b.raw_rows
 GROUP BY z.d HAVING count(*)=1
 ), eligible_days AS MATERIALIZED (
 SELECT v.d FROM verified v JOIN verified v2 ON v2.d=v.d+1
 WHERE NOT EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b q WHERE q.status IS DISTINCT FROM 'COMPLETED')
 OR ta_uta_prod_private.r109_unrelated_waiting_batch(v.d)
 ), held AS MATERIALIZED (
 SELECT c.emp_code e,c.work_date d,c.planned_start_at ps,c.planned_end_at pe,a.first_in,a.last_out,a.source_in_date,a.source_out_date,c.template_code,c.segment_count
 FROM public.ta_attendance_calculations c JOIN public.attendance_workday a USING(emp_code,work_date)
 JOIN eligible_days v ON v.d=c.work_date
 WHERE c.work_date BETWEEN greatest(p_from,date '2026-12-01') AND p_through
 AND (p_emp_codes IS NULL OR c.emp_code=ANY(p_emp_codes))
 AND c.day_type='WORKDAY' AND c.expected_day=1 AND c.calculation_status='COVERAGE_UNKNOWN'
 AND c.paid_work_minutes=0 AND c.absence_minutes=0 AND c.leave_request_id IS NULL AND coalesce(c.leave_units,0)=0
 AND c.certificate_id IS NULL AND c.time_correction_request_id IS NULL AND a.confirmed_at IS NULL AND a.locked_at IS NULL
 AND (a.first_in IS NULL OR a.last_out IS NULL)
 AND (a.first_in IS NULL OR a.source_in_date=c.work_date) AND (a.last_out IS NULL OR a.source_out_date=c.work_date)
 AND c.template_code IN('ST5','ST6') AND c.segment_count=1 AND ((c.planned_start_at=c.work_date+time '08:30' AND c.planned_end_at IN(c.work_date+time '17:30',c.work_date+time '18:00'))
 OR (a.is_night_shift AND a.first_in IS NULL AND a.last_out IS NULL AND a.actual_in_at IS NULL AND a.actual_out_at IS NULL AND a.source_in_date IS NULL AND a.source_out_date IS NULL
 AND c.planned_start_at=c.work_date+time '19:30' AND ((a.shift_code='S134' AND c.planned_end_at=c.work_date+1+time '05:00') OR (a.shift_code='S135' AND c.planned_end_at=c.work_date+1+time '04:30'))))
 AND c.planned_end_at+interval '3 hours'<=statement_timestamp() AT TIME ZONE 'Asia/Bangkok'
 )
 SELECT h.e,h.d,CASE WHEN h.first_in IS NULL AND h.last_out IS NULL THEN 'PRELIMINARY_MISSING_BOTH' WHEN h.first_in IS NULL THEN 'PRELIMINARY_MISSING_IN' ELSE 'PRELIMINARY_MISSING_OUT' END
 FROM held h
 WHERE public._ta_missing_punch_hold_r28b(h.e,h.d)
 AND (SELECT count(*) FROM public.employees e WHERE public.normalize_emp_code(e."EmployeeId")=h.e AND e.start_date<=h.d AND coalesce(e.resign_date,'infinity')>=h.d)=1
 AND NOT EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=h.e AND x.work_date=h.d AND x.work_mode_code IS DISTINCT FROM 'NORMAL')
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_certifications x WHERE x.emp_code=h.e AND x.work_date BETWEEN h.d-1 AND h.d+1)
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=h.e AND a.work_date BETWEEN h.d-1 AND h.d+1 AND (a.locked_at IS NOT NULL OR a.confirmed_at IS NOT NULL))
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_calculations c WHERE c.emp_code=h.e AND c.work_date BETWEEN h.d-1 AND h.d+1 AND (c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL))
 AND NOT EXISTS(SELECT 1 FROM public.ta_leave_requests l JOIN public.ta_leave_request_days ld ON ld.request_id=l.id WHERE l.emp_code=h.e AND ld.leave_date=h.d)
 AND EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=h.e AND g.work_date=h.d AND g.status='PROCESSED' AND g.processed_source_at>=g.last_source_at)
 AND NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=h.e AND g.work_date BETWEEN h.d-1 AND h.d+1 AND g.status IS DISTINCT FROM 'PROCESSED')
 AND NOT EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j o WHERE o.emp_code=h.e AND o.work_date BETWEEN h.d-1 AND h.d+1 AND o.dispatched_at IS NULL)
 AND EXISTS(SELECT 1 FROM public._ta_resolve_work_context_v630(h.e,h.d) x WHERE x.expected_day=1 AND x.day_type='WORKDAY' AND (CASE WHEN x.template_code IN('SINGLE_0830','SINGLE_0830_1730') THEN 'ST6' WHEN x.template_code='SINGLE_0830_1800' THEN 'ST5' ELSE x.template_code END)=h.template_code AND x.effective_start_time=h.ps::time AND x.effective_end_time=h.pe::time AND x.custom_segments IS NULL AND x.customer_window_start IS NULL AND x.customer_window_end IS NULL AND x.day_override_type IS NULL)
 AND NOT EXISTS(SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=h.e AND r.punch_date=h.d AND r.parse_status='VALID' AND (r.punch_date+r.punch_time) IS DISTINCT FROM h.source_in_date+h.first_in AND (r.punch_date+r.punch_time) IS DISTINCT FROM h.source_out_date+h.last_out)
 AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=h.e AND l.inout_date=h.d AND (l.inout_date+l.inout_time) IS DISTINCT FROM h.source_in_date+h.first_in AND (l.inout_date+l.inout_time) IS DISTINCT FROM h.source_out_date+h.last_out)
 AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts x WHERE x.emp_code=h.e AND x.punch_date=h.d)
 AND (h.pe::date=h.d OR (
   NOT EXISTS(SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=h.e AND r.punch_date=h.d+1 AND r.parse_status='VALID' AND r.punch_date+r.punch_time BETWEEN h.ps-interval '3 hours' AND h.pe+interval '3 hours')
   AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=h.e AND l.inout_date=h.d+1 AND l.inout_date+l.inout_time BETWEEN h.ps-interval '3 hours' AND h.pe+interval '3 hours')
   AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts r WHERE r.emp_code=h.e AND r.punch_date=h.d+1)
   AND NOT EXISTS(SELECT 1 FROM public.attendance_workday n WHERE n.emp_code=h.e AND n.work_date IN(h.d-1,h.d+1) AND (n.actual_in_at BETWEEN h.ps-interval '3 hours' AND h.pe+interval '3 hours' OR n.actual_out_at BETWEEN h.ps-interval '3 hours' AND h.pe+interval '3 hours' OR n.source_in_date+n.first_in BETWEEN h.ps-interval '3 hours' AND h.pe+interval '3 hours' OR n.source_out_date+n.last_out BETWEEN h.ps-interval '3 hours' AND h.pe+interval '3 hours'))
 ))
 AND (h.first_in IS NULL OR EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=h.e AND l.inout_date=h.d AND l.inout_time=h.first_in AND l.normalized_mode='IN'))
 AND (h.last_out IS NULL OR EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=h.e AND l.inout_date=h.d AND l.inout_time=h.last_out AND l.normalized_mode='OUT'));
END $function$
;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.refresh_latest_email_evaluation_r95(p_day date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET lock_timeout TO '750ms'
AS $function$
DECLARE d date:=p_day; local_now timestamp:=statement_timestamp() AT TIME ZONE 'Asia/Bangkok'; b1 uuid; b2 uuid; n integer; gone integer;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R95_OWNER';END IF;
 IF p_day IS NOT NULL AND (NOT isfinite(p_day) OR p_day<date '2026-12-01' OR p_day>=local_now::date) THEN RAISE EXCEPTION 'R95_DATE';END IF;
 IF local_now::time BETWEEN time '20:45' AND time '21:40'
 OR (EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IS DISTINCT FROM 'COMPLETED') AND (d IS NULL OR ta_uta_prod_private.r109_unrelated_waiting_batch(d) IS DISTINCT FROM true))
 OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING')
 OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 THEN RETURN jsonb_build_object('status','YIELD_WORKER');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF ta_uta_prod_private.assert_baseline_r1() IS DISTINCT FROM 14
 OR md5(pg_get_functiondef('ta_uta_prod_private.preview_email_evaluation_r91h(date,date,text[])'::regprocedure)) IS DISTINCT FROM '4f5ad6f4a7ebbdd997eb38a5052124d5'
 OR md5(pg_get_functiondef('ta_uta_prod_private.r93_verified_exports(date,date)'::regprocedure)) IS DISTINCT FROM 'e54b4e49eb020a414164c0d99dcbb37a'
 THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
 IF d IS NULL THEN
 WITH verified AS MATERIALIZED (SELECT * FROM ta_uta_prod_private.r93_verified_exports(greatest(date '2026-12-01',local_now::date-62),local_now::date-1))
 SELECT g.dd::date INTO d FROM generate_series(greatest(date '2026-12-01',local_now::date-62),local_now::date-2,interval '1 day') g(dd)
 JOIN verified v1 ON v1.export_day=g.dd::date JOIN verified v2 ON v2.export_day=g.dd::date+1
 JOIN public.ta_system_periods sp ON sp.period_month=date_trunc('month',g.dd)::date AND sp.schedule_open AND sp.certification_open AND sp.schedule_edit_deadline>=local_now::date AND sp.attendance_certify_deadline>=local_now::date
 LEFT JOIN ta_uta_prod_private.latest_email_evaluation_day_r95 j ON j.work_date=g.dd::date
 ORDER BY j.checked_at NULLS FIRST,g.dd LIMIT 1;
 END IF;
 IF d IS NULL OR NOT EXISTS(SELECT 1 FROM public.ta_system_periods sp WHERE sp.period_month=date_trunc('month',d)::date AND sp.schedule_open AND sp.certification_open AND sp.schedule_edit_deadline>=local_now::date AND sp.attendance_certify_deadline>=local_now::date)
 THEN RETURN jsonb_build_object('status','NO_OPEN_DATE');END IF;
 SELECT batch INTO b1 FROM ta_uta_prod_private.r93_verified_exports(d,d);
 SELECT batch INTO b2 FROM ta_uta_prod_private.r93_verified_exports(d+1,d+1);
 IF b1 IS NULL OR b2 IS NULL THEN RETURN jsonb_build_object('status','WAIT_VERIFIED_EXPORT','work_date',d);END IF;
 WITH live AS MATERIALIZED (SELECT * FROM ta_uta_prod_private.preview_email_evaluation_r91h(d,d,NULL::text[])),
 changed AS (
 INSERT INTO ta_uta_prod_private.latest_email_evaluation_r95(emp_code,work_date,evaluation,export_day_batch,next_day_batch,checked_at,active)
 SELECT emp_code,work_date,evaluation,b1,b2,statement_timestamp(),true FROM live
 ON CONFLICT(emp_code,work_date) DO UPDATE SET evaluation=excluded.evaluation,export_day_batch=excluded.export_day_batch,next_day_batch=excluded.next_day_batch,checked_at=excluded.checked_at,active=true RETURNING 1
 ), withdrawn AS (
 UPDATE ta_uta_prod_private.latest_email_evaluation_r95 r SET active=false,checked_at=statement_timestamp()
 WHERE r.work_date=d AND r.active AND NOT EXISTS(SELECT 1 FROM live l WHERE l.emp_code=r.emp_code AND l.work_date=r.work_date) RETURNING 1
 ) SELECT (SELECT count(*) FROM changed),(SELECT count(*) FROM withdrawn) INTO n,gone;
 INSERT INTO ta_uta_prod_private.latest_email_evaluation_day_r95 VALUES(d,statement_timestamp(),n)
 ON CONFLICT(work_date) DO UPDATE SET checked_at=excluded.checked_at,active_count=excluded.active_count;
 RETURN jsonb_build_object('status','SNAPSHOT_REFRESHED','work_date',d,'active',n,'withdrawn',gone);
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');
END $function$
;
CREATE OR REPLACE FUNCTION public.ta_get_dashboard_latest_evaluation_r96(p_start_date date, p_end_date date, p_side_id uuid DEFAULT NULL::uuid, p_division_id uuid DEFAULT NULL::uuid, p_zone text DEFAULT NULL::text, p_org_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
 SET statement_timeout TO '20s'
AS $function$
DECLARE result jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'AUTH_REQUIRED';END IF;
 IF NOT EXISTS(SELECT 1 FROM public._ta_current_access_v681() a WHERE a.is_active) THEN RAISE EXCEPTION 'ACCESS_REQUIRED';END IF;
 IF p_start_date IS NULL OR p_end_date IS NULL OR NOT isfinite(p_start_date) OR NOT isfinite(p_end_date) OR p_end_date<p_start_date OR p_end_date-p_start_date>6 OR p_start_date<date '2026-12-01' THEN RAISE EXCEPTION 'R96_RANGE_MAX_7_DAYS';END IF;
 IF (EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IS DISTINCT FROM 'COMPLETED') AND EXISTS(SELECT 1 FROM generate_series(p_start_date,p_end_date,interval '1 day') g(d) WHERE ta_uta_prod_private.r109_unrelated_waiting_batch(g.d::date) IS DISTINCT FROM true)) OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') THEN
 RETURN jsonb_build_object('status','WAIT_IMPORT','provisional',true);END IF;
 IF ta_uta_prod_private.assert_baseline_r1() IS DISTINCT FROM 14 OR md5(pg_get_functiondef('ta_uta_prod_private.preview_email_evaluation_r91h(date,date,text[])'::regprocedure)) IS DISTINCT FROM '4f5ad6f4a7ebbdd997eb38a5052124d5' OR md5(pg_get_functiondef('public.ta_get_manager_dashboard_v616eq(date,date,uuid,uuid,text,uuid)'::regprocedure)) IS DISTINCT FROM '728a13de4f47874427bc8799b30d3417' THEN
 RETURN jsonb_build_object('status','BASELINE_CHANGED','provisional',true);END IF;
 WITH RECURSIVE
bounds AS MATERIALIZED (
  SELECT
    least(coalesce(p_start_date,current_date),coalesce(p_end_date,current_date))::date AS d1,
    greatest(coalesce(p_start_date,current_date),coalesce(p_end_date,current_date))::date AS d2
),
actor AS MATERIALIZED (
  SELECT
    upper(trim(coalesce(a.role,'VIEWER')))::text AS role,
    coalesce(a.is_active,false)::boolean AS is_active
  FROM public._ta_current_access_v681() a
  LIMIT 1
),
non_hr_actor AS MATERIALIZED (
  SELECT *
  FROM actor
  WHERE is_active
    AND role<>'HR_ADMIN'
),
authorized AS MATERIALIZED (
  -- HR Admin fast path: all active org units are authorized.
  SELECT
    o.org_id,
    o.org_code::text AS org_code,
    o.org_name::text AS org_name,
    o.parent_org_id,
    o.org_level_code::text AS org_level_code,
    o.org_level_name::text AS org_level_name,
    o.level_order,
    o.sort_order,
    o.zone::text AS zone,
    o.area::text AS area,
    o.sub_area::text AS sub_area,
    coalesce(o.is_active,true)::boolean AS is_active
  FROM actor a
  CROSS JOIN public.ta_org_units o
  WHERE a.is_active
    AND a.role='HR_ADMIN'
    AND coalesce(o.is_active,true)

  UNION ALL

  -- Manager / Acting / Viewer: preserve canonical authorization.
  SELECT
    o.org_id,
    o.org_code::text,
    o.org_name::text,
    o.parent_org_id,
    o.org_level_code::text,
    o.org_level_name::text,
    o.level_order,
    o.sort_order,
    o.zone::text,
    o.area::text,
    o.sub_area::text,
    coalesce(o.is_active,true)::boolean
  FROM non_hr_actor a
  CROSS JOIN bounds b
  CROSS JOIN LATERAL public.ta_get_authorized_org_units_v616o(b.d1,b.d2) o
),
ancestor_chain AS (
  SELECT
    a.org_id AS base_org_id,
    a.org_id,
    a.parent_org_id,
    a.org_code,
    a.org_name,
    a.org_level_code,
    a.org_level_name,
    0::integer AS depth
  FROM authorized a

  UNION ALL

  SELECT
    c.base_org_id,
    p.org_id,
    p.parent_org_id,
    p.org_code,
    p.org_name,
    p.org_level_code,
    p.org_level_name,
    c.depth+1
  FROM ancestor_chain c
  JOIN public.ta_org_units p
    ON p.org_id=c.parent_org_id
  WHERE c.depth<30
),
nearest_side AS MATERIALIZED (
  SELECT DISTINCT ON (c.base_org_id)
    c.base_org_id,c.org_id,c.org_code,c.org_name
  FROM ancestor_chain c
  WHERE (
    lower(trim(coalesce(c.org_level_name,''))) LIKE '%ด้าน%'
    OR upper(trim(coalesce(c.org_level_code,''))) IN
      ('SIDE','FUNCTION','FUNCTION_GROUP')
  )
  ORDER BY c.base_org_id,c.depth ASC
),
nearest_division AS MATERIALIZED (
  SELECT DISTINCT ON (c.base_org_id)
    c.base_org_id,c.org_id,c.org_code,c.org_name
  FROM ancestor_chain c
  WHERE (
    lower(trim(coalesce(c.org_level_name,''))) LIKE '%ฝ่าย%'
    OR upper(trim(coalesce(c.org_level_code,''))) IN
      ('DIVISION','DIV')
  )
  ORDER BY c.base_org_id,c.depth ASC
),
org_map AS MATERIALIZED (
  SELECT
    a.*,
    s.org_id AS side_id,
    s.org_code AS side_code,
    s.org_name AS side_name,
    d.org_id AS division_id,
    d.org_code AS division_code,
    d.org_name AS division_name,
    public._ta_dashboard_area_bucket_v616eq(a.zone,a.area) AS area_bucket
  FROM authorized a
  LEFT JOIN nearest_side s ON s.base_org_id=a.org_id
  LEFT JOIN nearest_division d ON d.base_org_id=a.org_id
),
selected_org AS MATERIALIZED (
  SELECT o.*
  FROM org_map o
  WHERE (p_side_id IS NULL OR o.side_id=p_side_id OR o.org_id=p_side_id)
    AND (p_division_id IS NULL OR o.division_id=p_division_id OR o.org_id=p_division_id)
    AND (
      p_zone IS NULL OR trim(p_zone)='' OR
      public._ta_dashboard_area_bucket_v616eq(o.zone,o.area)=trim(p_zone) OR
      trim(coalesce(o.zone,''))=trim(p_zone) OR
      trim(coalesce(o.area,''))=trim(p_zone)
    )
    AND (
      p_org_id IS NULL
      OR o.org_id=p_org_id
      OR public.ta_org_is_descendant_v690(o.org_id,p_org_id)
    )
),
scoped_days AS MATERIALIZED (
  SELECT DISTINCT
    d.emp_code,
    d.work_date,
    d.matched_org_id
  FROM bounds b
  CROSS JOIN LATERAL public._ta_dashboard_scope_access_days_v616gl05(
    b.d1,b.d2
  ) d
  JOIN selected_org o
    ON o.org_id=d.matched_org_id
),


 scoped_keys AS MATERIALIZED (SELECT DISTINCT emp_code,work_date FROM scoped_days),
 codes AS MATERIALIZED (SELECT coalesce(array_agg(DISTINCT emp_code),'{}'::text[]) a FROM scoped_keys),
 verified AS MATERIALIZED (SELECT * FROM ta_uta_prod_private.r93_verified_exports(p_start_date,p_end_date+1)),
 verified_days AS MATERIALIZED (SELECT v1.export_day d FROM verified v1 JOIN verified v2 ON v2.export_day=v1.export_day+1
 WHERE v1.export_day BETWEEN p_start_date AND p_end_date AND EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',v1.export_day)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date AND p.attendance_certify_deadline>=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date)),
 evaluation AS MATERIALIZED (SELECT x.* FROM codes c CROSS JOIN LATERAL ta_uta_prod_private.preview_email_evaluation_r91h(p_start_date,p_end_date,c.a) x WHERE cardinality(c.a)>0),
 scoped_evaluation AS MATERIALIZED (SELECT e.* FROM evaluation e JOIN scoped_keys s USING(emp_code,work_date) JOIN verified_days v ON v.d=e.work_date),
 daily AS (SELECT v.d work_date,count(*) FILTER(WHERE e.evaluation='PRELIMINARY_MISSING_BOTH') AS missing_both,count(*) FILTER(WHERE e.evaluation='PRELIMINARY_MISSING_IN') AS missing_in,count(*) FILTER(WHERE e.evaluation='PRELIMINARY_MISSING_OUT') AS missing_out
 FROM verified_days v LEFT JOIN scoped_evaluation e ON e.work_date=v.d GROUP BY v.d)
 SELECT jsonb_build_object('status',CASE WHEN (SELECT count(*) FROM verified_days)>0 THEN 'READY' ELSE 'WAIT_EXPORT_OR_CLOSED' END,'provisional',true,'checked_at',statement_timestamp(),
 'start_date',p_start_date,'end_date',p_end_date,'verified_days',(SELECT count(*) FROM verified_days),
 'daily',coalesce((SELECT jsonb_agg(to_jsonb(d) ORDER BY d.work_date) FROM daily d),'[]'::jsonb)) INTO result;
 RETURN result;
END $function$
;
