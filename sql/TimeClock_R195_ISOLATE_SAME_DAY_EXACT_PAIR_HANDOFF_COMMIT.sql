-- Production migration 20261222155033; installed, do not replay.
-- R195: allow independently safe same-batch apply while current-day exact pairs remain queued for GF.
-- The GF row remains PENDING; R168's zero-candidate completion gate still checks deferred rows.
-- Scope: exactly two same-day, exact-batch derived time logs; each maps to valid original raw evidence.
-- No GF state/attendance/source writes are performed by this migration.
DO $guard$
BEGIN
 IF current_user<>'postgres'
 OR md5(pg_get_functiondef('ta_uta_prod_private.defer_same_batch_review_r168(uuid,text,date,timestamptz,date,date)'::regprocedure))<>'d12159b7510c5ba51607f9f7f07b2223'
 OR md5(pg_get_functiondef('ta_uta_prod_private.auto_tick_scoped_r168()'::regprocedure))<>'91544b5fc6838d4f8e273da4be92a999'
 OR md5(pg_get_functiondef('ta_uta_prod_private.apply_safe_normal_scoped_r168(uuid,integer,boolean)'::regprocedure))<>'41bd9a394eead6b1476552a3164dfbaa'
 OR md5(pg_get_functiondef('ta_uta_prod_private.apply_pattern_s043_scoped_r168(uuid,integer,boolean)'::regprocedure))<>'1f3062a35e407258ed56c4a681660a4c'
 OR md5(pg_get_functiondef('ta_uta_prod_private.recover_finished_current_day_r169(text,date,uuid,boolean)'::regprocedure))<>'ee87025586deb7454f0aa8b2a6aea5fe'
 THEN RAISE EXCEPTION 'R195_BASELINE_MISMATCH'; END IF;
END $guard$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.defer_same_batch_review_r168(p_batch uuid, p_emp text, p_day date, p_source timestamp with time zone, p_lo date, p_hi date)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
SELECT coalesce(p_batch IS NOT NULL AND p_lo IS NOT NULL AND p_hi IS NOT NULL AND p_day=p_hi AND p_day=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date
 AND EXISTS(SELECT 1 FROM ta_uta_prod_private.r136_finished_day_retry r WHERE r.emp_code=p_emp AND r.work_date=p_day AND r.source_at=p_source AND r.detail->>'status'='HOLD_PAIR_WINDOW')
 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=p_emp AND l.inout_date=p_day)=2
 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=p_emp AND l.inout_date=p_day AND l.raw_data->>'batch_id'=p_batch::text AND l.raw_data->>'work_date'=p_day::text AND l.source_file IN('TEXTTIME_V3_AUTO_NORMAL','TEXTTIME_V3_PATTERN_S043') AND l.normalized_mode='IN')=1
 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=p_emp AND l.inout_date=p_day AND l.raw_data->>'batch_id'=p_batch::text AND l.raw_data->>'work_date'=p_day::text AND l.source_file IN('TEXTTIME_V3_AUTO_NORMAL','TEXTTIME_V3_PATTERN_S043') AND l.normalized_mode='OUT')=1
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=p_emp AND a.work_date=p_day)
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_calculations a WHERE a.emp_code=p_emp AND a.work_date=p_day)
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_segment_results a WHERE a.emp_code=p_emp AND a.work_date=p_day),false)
 OR coalesce(CASE WHEN p_batch IS NOT NULL AND p_emp IS NOT NULL AND p_lo IS NOT NULL AND p_hi IS NOT NULL
 AND p_lo<=p_hi AND p_hi-p_lo<=2 AND p_day=p_hi AND p_day=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date
 THEN
 EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b q
 JOIN public.ta_texttime_import_batches_v616gm02 b ON b.id=q.batch_id
 WHERE q.batch_id=p_batch AND q.status IN('PENDING','WAITING_ATTENDANCE','RESOLVING')
 AND b.source='EMAIL' AND b.status='SHADOW_READY' AND b.raw_rows=b.valid_rows AND b.invalid_rows=0 AND b.raw_rows>0
 AND p_source>=q.enqueued_at)
 AND EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g
  WHERE g.emp_code=p_emp AND g.work_date=p_day AND g.last_source_at=p_source AND g.status='PENDING')
 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=p_emp AND l.inout_date=p_day)=2
 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=p_emp AND l.inout_date=p_day AND l.raw_data->>'batch_id'=p_batch::text
    AND l.raw_data->>'work_date'=p_day::text AND l.source_file IN('TEXTTIME_V3_AUTO_NORMAL','TEXTTIME_V3_PATTERN_S043') AND l.normalized_mode='IN'
    AND EXISTS(SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.batch_id=p_batch AND r.parse_status='VALID' AND public.normalize_emp_code(r.emp_code)=p_emp AND r.punch_date=p_day AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=l.inout_date+l.inout_time))=1
 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=p_emp AND l.inout_date=p_day AND l.raw_data->>'batch_id'=p_batch::text
    AND l.raw_data->>'work_date'=p_day::text AND l.source_file IN('TEXTTIME_V3_AUTO_NORMAL','TEXTTIME_V3_PATTERN_S043') AND l.normalized_mode='OUT'
    AND EXISTS(SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.batch_id=p_batch AND r.parse_status='VALID' AND public.normalize_emp_code(r.emp_code)=p_emp AND r.punch_date=p_day AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=l.inout_date+l.inout_time))=1
 ELSE false END,false);
$function$
;
