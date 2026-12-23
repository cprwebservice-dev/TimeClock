-- TimeClock R207: use evidence within approved shift windows, allow an already-owned same-minute CSV duplicate.
-- Scope: provisional missing-side evaluation for existing normal day shifts; night, special, protected and baseline guards retained.
-- The original R91H verifier remains unchanged for legacy recovery writers.
-- No actual punch, attendance, certification or schedule DML; no new cron.
BEGIN;
SET LOCAL lock_timeout='1s';
SET LOCAL statement_timeout='30s';
DO $r207_pre$
BEGIN
 IF current_user<>'postgres' OR ta_uta_prod_private.assert_baseline_r1()<>14 THEN RAISE EXCEPTION 'R207_BASELINE_OWNER';END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RAISE EXCEPTION 'R207_BUSY'; END IF;
 IF EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status<>'COMPLETED') THEN RAISE EXCEPTION 'R207_IMPORT_ACTIVE';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.preview_email_evaluation_r91h(date,date,text[])'::regprocedure))<>'0f1acdd580acc5d9b482b370afcbb65d' THEN RAISE EXCEPTION 'R207_LEGACY_BASELINE';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.refresh_after_gf_r186(boolean)'::regprocedure)) IS DISTINCT FROM 'cb82f8b4d18adbf0ce54328801ab1e42' THEN RAISE EXCEPTION 'R207_BASELINE_refresh_after_gf_r186'; END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_batch_r125b(integer)'::regprocedure)) IS DISTINCT FROM 'eba96b8358803f4f80633a81a594c762' THEN RAISE EXCEPTION 'R207_BASELINE_refresh_latest_email_batch_r125b'; END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_batch_r141(boolean)'::regprocedure)) IS DISTINCT FROM 'fd74e6b98e9985523070a8a5911e6956' THEN RAISE EXCEPTION 'R207_BASELINE_refresh_latest_email_batch_r141'; END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_evaluation_r95(date)'::regprocedure)) IS DISTINCT FROM '3241fef541348d88eb584b0ef262d652' THEN RAISE EXCEPTION 'R207_BASELINE_refresh_latest_email_evaluation_r95'; END IF;
IF md5(pg_get_functiondef('public.ta_get_attendance_month_calendar_r91h(date,date,text,text,uuid,text[])'::regprocedure)) IS DISTINCT FROM '67cf9cc52e914032a470d48000215e8c' THEN RAISE EXCEPTION 'R207_BASELINE_ta_get_attendance_month_calendar_r91h'; END IF;
IF md5(pg_get_functiondef('public.ta_get_dashboard_latest_evaluation_r96(date,date,uuid,uuid,text,uuid)'::regprocedure)) IS DISTINCT FROM '9a6c74aa3a2d885c5cbc5bc836e867cd' THEN RAISE EXCEPTION 'R207_BASELINE_ta_get_dashboard_latest_evaluation_r96'; END IF;
IF md5(pg_get_functiondef('public.ta_portal_get_my_attendance_range_r95(text,date,date)'::regprocedure)) IS DISTINCT FROM '0513def4246d106c52e86a8a74cb7066' THEN RAISE EXCEPTION 'R207_BASELINE_ta_portal_get_my_attendance_range_r95'; END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.tick_recovery_r134()'::regprocedure)) IS DISTINCT FROM '1e71b92c94e737abc8952e22a129c8a8' THEN RAISE EXCEPTION 'R207_BASELINE_tick_recovery_r134'; END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.tick_recovery_r135()'::regprocedure)) IS DISTINCT FROM '515a0b30f34c631e32c6a6749e288672' THEN RAISE EXCEPTION 'R207_BASELINE_tick_recovery_r135'; END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r125()'::regprocedure)) IS DISTINCT FROM '3e010927c8328ff89f4b2d632d6bf664' THEN RAISE EXCEPTION 'R207_BASELINE_tick_supplemental_recovery_r125'; END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r126()'::regprocedure)) IS DISTINCT FROM 'ab362401a2efedf913395ed6b33ce63f' THEN RAISE EXCEPTION 'R207_BASELINE_tick_supplemental_recovery_r126'; END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r127()'::regprocedure)) IS DISTINCT FROM 'f5671a3485f31dd1650ab423b635d76b' THEN RAISE EXCEPTION 'R207_BASELINE_tick_supplemental_recovery_r127'; END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r128()'::regprocedure)) IS DISTINCT FROM 'b5c55aac6a3ff918507fe1faeb64c50e' THEN RAISE EXCEPTION 'R207_BASELINE_tick_supplemental_recovery_r128'; END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r129()'::regprocedure)) IS DISTINCT FROM 'f4269db6c9004e63925f11f2b7a8d8a3' THEN RAISE EXCEPTION 'R207_BASELINE_tick_supplemental_recovery_r129'; END IF;
END $r207_pre$;
CREATE INDEX IF NOT EXISTS ix_r207_csv_receipt_emp_day ON ta_uta_prod_private.r90_csv_endpoint_receipts (emp_code,punch_date,punch_time,mode,status);
CREATE OR REPLACE FUNCTION ta_uta_prod_private.preview_email_evaluation_r207(p_from date, p_through date, p_emp_codes text[] DEFAULT NULL::text[])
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
 OR (a.is_night_shift AND a.last_out IS NULL AND a.actual_out_at IS NULL AND a.source_out_date IS NULL
 AND ((a.first_in IS NULL AND a.actual_in_at IS NULL AND a.source_in_date IS NULL) OR (a.first_in IS NOT NULL AND a.source_in_date=c.work_date AND ta_uta_prod_private.approved_night_in_evaluation_r127(c.emp_code,c.work_date,c.planned_start_at,c.planned_end_at,a.first_in,a.last_out)))
 AND c.planned_start_at=c.work_date+time '19:30' AND ((a.shift_code='S134' AND c.planned_end_at=c.work_date+1+time '05:00') OR (a.shift_code='S135' AND c.planned_end_at=c.work_date+1+time '04:30'))))
 AND c.planned_end_at+interval '3 hours'<=statement_timestamp() AT TIME ZONE 'Asia/Bangkok'
 )
, guarded AS MATERIALIZED (SELECT h.* FROM held h WHERE public._ta_missing_punch_hold_r28b(h.e,h.d)
 AND (SELECT count(*) FROM public.employees e WHERE public.normalize_emp_code(e."EmployeeId")=h.e AND e.start_date<=h.d AND coalesce(e.resign_date,'infinity')>=h.d)=1
 AND NOT EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=h.e AND x.work_date=h.d AND x.work_mode_code IS DISTINCT FROM 'NORMAL')
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_certifications x WHERE x.emp_code=h.e AND x.work_date BETWEEN h.d-1 AND h.d+1)
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=h.e AND a.work_date BETWEEN h.d-1 AND h.d+1 AND (a.locked_at IS NOT NULL OR a.confirmed_at IS NOT NULL))
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_calculations c WHERE c.emp_code=h.e AND c.work_date BETWEEN h.d-1 AND h.d+1 AND (c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL))
 AND NOT EXISTS(SELECT 1 FROM public.ta_leave_requests l JOIN public.ta_leave_request_days ld ON ld.request_id=l.id WHERE l.emp_code=h.e AND ld.leave_date=h.d)
 AND EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=h.e AND g.work_date=h.d AND g.status='PROCESSED' AND g.processed_source_at>=g.last_source_at)
 AND NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=h.e AND g.work_date BETWEEN h.d-1 AND h.d+1 AND g.status IS DISTINCT FROM 'PROCESSED')
 AND NOT EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j o WHERE o.emp_code=h.e AND o.work_date BETWEEN h.d-1 AND h.d+1 AND o.dispatched_at IS NULL)

 AND (NOT EXISTS(SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=h.e AND r.punch_date=h.d AND r.parse_status='VALID' AND (h.pe::date<>h.d OR ((r.punch_date+r.punch_time BETWEEN h.ps-interval '3 hours' AND h.ps+interval '3 hours') OR (r.punch_date+r.punch_time BETWEEN h.pe-interval '3 hours' AND h.pe+interval '3 hours'))) AND (r.punch_date+r.punch_time) IS DISTINCT FROM h.source_in_date+h.first_in AND (r.punch_date+r.punch_time) IS DISTINCT FROM h.source_out_date+h.last_out)
 OR ta_uta_prod_private.approved_single_window_evaluation_r122d(h.e,h.d,h.ps,h.pe,h.first_in,h.last_out) OR ta_uta_prod_private.approved_single_window_evaluation_r125(h.e,h.d,h.ps,h.pe,h.first_in,h.last_out) OR ta_uta_prod_private.approved_night_in_evaluation_r127(h.e,h.d,h.ps,h.pe,h.first_in,h.last_out))
 AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=h.e AND l.inout_date=h.d AND (l.inout_date+l.inout_time) IS DISTINCT FROM h.source_in_date+h.first_in AND (l.inout_date+l.inout_time) IS DISTINCT FROM h.source_out_date+h.last_out)
 AND (CASE WHEN h.pe::date=h.d THEN NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts x WHERE x.emp_code=h.e AND x.punch_date=h.d AND ((x.punch_date+x.punch_time BETWEEN h.ps-interval '3 hours' AND h.ps+interval '3 hours') OR (x.punch_date+x.punch_time BETWEEN h.pe-interval '3 hours' AND h.pe+interval '3 hours')) AND NOT (x.status IN('EXACT_MATCH','HOLD_CROSS_SOURCE_MINUTE','INSERTED','FILE_DUPLICATE') AND ((x.mode='IN' AND h.first_in IS NOT NULL AND date_trunc('minute',x.punch_date+x.punch_time)=date_trunc('minute',h.source_in_date+h.first_in) AND x.punch_date+x.punch_time BETWEEN h.ps-interval '3 hours' AND h.ps+interval '3 hours') OR (x.mode='OUT' AND h.last_out IS NOT NULL AND date_trunc('minute',x.punch_date+x.punch_time)=date_trunc('minute',h.source_out_date+h.last_out) AND x.punch_date+x.punch_time BETWEEN h.pe-interval '3 hours' AND h.pe+interval '3 hours')))) ELSE NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts x WHERE x.emp_code=h.e AND x.punch_date=h.d) END)
 AND (h.pe::date=h.d OR (
   NOT EXISTS(SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=h.e AND r.punch_date=h.d+1 AND r.parse_status='VALID' AND r.punch_date+r.punch_time BETWEEN h.ps-interval '3 hours' AND h.pe+interval '3 hours')
   AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=h.e AND l.inout_date=h.d+1 AND l.inout_date+l.inout_time BETWEEN h.ps-interval '3 hours' AND h.pe+interval '3 hours')
   AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts r WHERE r.emp_code=h.e AND r.punch_date=h.d+1)
   AND NOT EXISTS(SELECT 1 FROM public.attendance_workday n WHERE n.emp_code=h.e AND n.work_date IN(h.d-1,h.d+1) AND (n.actual_in_at BETWEEN h.ps-interval '3 hours' AND h.pe+interval '3 hours' OR n.actual_out_at BETWEEN h.ps-interval '3 hours' AND h.pe+interval '3 hours' OR n.source_in_date+n.first_in BETWEEN h.ps-interval '3 hours' AND h.pe+interval '3 hours' OR n.source_out_date+n.last_out BETWEEN h.ps-interval '3 hours' AND h.pe+interval '3 hours'))
 ))
 AND (h.first_in IS NULL OR EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=h.e AND l.inout_date=h.d AND l.inout_time=h.first_in AND l.normalized_mode='IN'))
 AND (h.last_out IS NULL OR EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=h.e AND l.inout_date=h.d AND l.inout_time=h.last_out AND l.normalized_mode='OUT'))
 )
 SELECT h.e,h.d,CASE WHEN h.first_in IS NULL AND h.last_out IS NULL THEN 'PRELIMINARY_MISSING_BOTH' WHEN h.first_in IS NULL THEN 'PRELIMINARY_MISSING_IN' ELSE 'PRELIMINARY_MISSING_OUT' END
 FROM guarded h
 WHERE EXISTS(SELECT 1 FROM public._ta_resolve_work_context_v630(h.e,h.d) x WHERE x.expected_day=1 AND x.day_type='WORKDAY' AND (CASE WHEN x.template_code IN('SINGLE_0830','SINGLE_0830_1730') THEN 'ST6' WHEN x.template_code='SINGLE_0830_1800' THEN 'ST5' ELSE x.template_code END)=h.template_code AND x.effective_start_time=h.ps::time AND x.effective_end_time=h.pe::time AND x.custom_segments IS NULL AND x.customer_window_start IS NULL AND x.customer_window_end IS NULL AND x.day_override_type IS NULL);
END $function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.preview_email_evaluation_r207(date,date,text[]) FROM PUBLIC,anon,authenticated,service_role;
DO $r207_link$
DECLARE f text;hnew text:=md5(pg_get_functiondef('ta_uta_prod_private.preview_email_evaluation_r207(date,date,text[])'::regprocedure));hashes jsonb:='{}'::jsonb;kv record;
BEGIN
 f:=pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_evaluation_r95(date)'::regprocedure);
f:=replace(f,'preview_email_evaluation_r91h','preview_email_evaluation_r207');
f:=replace(f,'0f1acdd580acc5d9b482b370afcbb65d',hnew);
EXECUTE f;
hashes:=hashes||jsonb_build_object('3241fef541348d88eb584b0ef262d652',md5(pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_evaluation_r95(date)'::regprocedure)));
 f:=pg_get_functiondef('ta_uta_prod_private.refresh_after_gf_r186(boolean)'::regprocedure);
FOR kv IN SELECT key,value FROM jsonb_each_text(hashes) LOOP f:=replace(f,kv.key,kv.value);END LOOP;
IF md5(f)='cb82f8b4d18adbf0ce54328801ab1e42' THEN RAISE EXCEPTION 'R207_NO_DEP_CHANGE_refresh_after_gf_r186';END IF;
EXECUTE f;
hashes:=hashes||jsonb_build_object('cb82f8b4d18adbf0ce54328801ab1e42',md5(pg_get_functiondef('ta_uta_prod_private.refresh_after_gf_r186(boolean)'::regprocedure)));
f:=pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_batch_r125b(integer)'::regprocedure);
FOR kv IN SELECT key,value FROM jsonb_each_text(hashes) LOOP f:=replace(f,kv.key,kv.value);END LOOP;
IF md5(f)='eba96b8358803f4f80633a81a594c762' THEN RAISE EXCEPTION 'R207_NO_DEP_CHANGE_refresh_latest_email_batch_r125b';END IF;
EXECUTE f;
hashes:=hashes||jsonb_build_object('eba96b8358803f4f80633a81a594c762',md5(pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_batch_r125b(integer)'::regprocedure)));
f:=pg_get_functiondef('ta_uta_prod_private.tick_recovery_r134()'::regprocedure);
FOR kv IN SELECT key,value FROM jsonb_each_text(hashes) LOOP f:=replace(f,kv.key,kv.value);END LOOP;
IF md5(f)='1e71b92c94e737abc8952e22a129c8a8' THEN RAISE EXCEPTION 'R207_NO_DEP_CHANGE_tick_recovery_r134';END IF;
EXECUTE f;
hashes:=hashes||jsonb_build_object('1e71b92c94e737abc8952e22a129c8a8',md5(pg_get_functiondef('ta_uta_prod_private.tick_recovery_r134()'::regprocedure)));
f:=pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r125()'::regprocedure);
FOR kv IN SELECT key,value FROM jsonb_each_text(hashes) LOOP f:=replace(f,kv.key,kv.value);END LOOP;
IF md5(f)='3e010927c8328ff89f4b2d632d6bf664' THEN RAISE EXCEPTION 'R207_NO_DEP_CHANGE_tick_supplemental_recovery_r125';END IF;
EXECUTE f;
hashes:=hashes||jsonb_build_object('3e010927c8328ff89f4b2d632d6bf664',md5(pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r125()'::regprocedure)));
f:=pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_batch_r141(boolean)'::regprocedure);
FOR kv IN SELECT key,value FROM jsonb_each_text(hashes) LOOP f:=replace(f,kv.key,kv.value);END LOOP;
IF md5(f)='fd74e6b98e9985523070a8a5911e6956' THEN RAISE EXCEPTION 'R207_NO_DEP_CHANGE_refresh_latest_email_batch_r141';END IF;
EXECUTE f;
hashes:=hashes||jsonb_build_object('fd74e6b98e9985523070a8a5911e6956',md5(pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_batch_r141(boolean)'::regprocedure)));
f:=pg_get_functiondef('ta_uta_prod_private.tick_recovery_r135()'::regprocedure);
FOR kv IN SELECT key,value FROM jsonb_each_text(hashes) LOOP f:=replace(f,kv.key,kv.value);END LOOP;
IF md5(f)='515a0b30f34c631e32c6a6749e288672' THEN RAISE EXCEPTION 'R207_NO_DEP_CHANGE_tick_recovery_r135';END IF;
EXECUTE f;
hashes:=hashes||jsonb_build_object('515a0b30f34c631e32c6a6749e288672',md5(pg_get_functiondef('ta_uta_prod_private.tick_recovery_r135()'::regprocedure)));
f:=pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r126()'::regprocedure);
FOR kv IN SELECT key,value FROM jsonb_each_text(hashes) LOOP f:=replace(f,kv.key,kv.value);END LOOP;
IF md5(f)='ab362401a2efedf913395ed6b33ce63f' THEN RAISE EXCEPTION 'R207_NO_DEP_CHANGE_tick_supplemental_recovery_r126';END IF;
EXECUTE f;
hashes:=hashes||jsonb_build_object('ab362401a2efedf913395ed6b33ce63f',md5(pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r126()'::regprocedure)));
f:=pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r127()'::regprocedure);
FOR kv IN SELECT key,value FROM jsonb_each_text(hashes) LOOP f:=replace(f,kv.key,kv.value);END LOOP;
IF md5(f)='f5671a3485f31dd1650ab423b635d76b' THEN RAISE EXCEPTION 'R207_NO_DEP_CHANGE_tick_supplemental_recovery_r127';END IF;
EXECUTE f;
hashes:=hashes||jsonb_build_object('f5671a3485f31dd1650ab423b635d76b',md5(pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r127()'::regprocedure)));
f:=pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r128()'::regprocedure);
FOR kv IN SELECT key,value FROM jsonb_each_text(hashes) LOOP f:=replace(f,kv.key,kv.value);END LOOP;
IF md5(f)='b5c55aac6a3ff918507fe1faeb64c50e' THEN RAISE EXCEPTION 'R207_NO_DEP_CHANGE_tick_supplemental_recovery_r128';END IF;
EXECUTE f;
hashes:=hashes||jsonb_build_object('b5c55aac6a3ff918507fe1faeb64c50e',md5(pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r128()'::regprocedure)));
f:=pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r129()'::regprocedure);
FOR kv IN SELECT key,value FROM jsonb_each_text(hashes) LOOP f:=replace(f,kv.key,kv.value);END LOOP;
IF md5(f)='f4269db6c9004e63925f11f2b7a8d8a3' THEN RAISE EXCEPTION 'R207_NO_DEP_CHANGE_tick_supplemental_recovery_r129';END IF;
EXECUTE f;
hashes:=hashes||jsonb_build_object('f4269db6c9004e63925f11f2b7a8d8a3',md5(pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r129()'::regprocedure)));
 f:=pg_get_functiondef('public.ta_get_attendance_month_calendar_r91h(date,date,text,text,uuid,text[])'::regprocedure);
f:=replace(f,'preview_email_evaluation_r91h','preview_email_evaluation_r207');
f:=replace(f,'0f1acdd580acc5d9b482b370afcbb65d',hnew);
EXECUTE f;
f:=pg_get_functiondef('public.ta_get_dashboard_latest_evaluation_r96(date,date,uuid,uuid,text,uuid)'::regprocedure);
f:=replace(f,'preview_email_evaluation_r91h','preview_email_evaluation_r207');
f:=replace(f,'0f1acdd580acc5d9b482b370afcbb65d',hnew);
f:=replace(f,'SET statement_timeout TO ''20s''','SET statement_timeout TO ''30s''');
EXECUTE f;
f:=pg_get_functiondef('public.ta_portal_get_my_attendance_range_r95(text,date,date)'::regprocedure);
f:=replace(f,'preview_email_evaluation_r91h','preview_email_evaluation_r207');
f:=replace(f,'0f1acdd580acc5d9b482b370afcbb65d',hnew);
EXECUTE f;
END $r207_link$;
-- Pre-commit regression gate on a representative verified actual batch date.
DO $r207_verify$
DECLARE old_n int;new_n int;lost int;
BEGIN
 WITH a AS MATERIALIZED(SELECT * FROM ta_uta_prod_private.preview_email_evaluation_r91h(date'2026-12-19',date'2026-12-19',NULL)),
 b AS MATERIALIZED(SELECT * FROM ta_uta_prod_private.preview_email_evaluation_r207(date'2026-12-19',date'2026-12-19',NULL))
 SELECT (SELECT count(*) FROM a),(SELECT count(*) FROM b),(SELECT count(*) FROM (SELECT * FROM a EXCEPT SELECT * FROM b) q)
 INTO old_n,new_n,lost;
 IF lost<>0 OR new_n<old_n OR old_n=0 THEN RAISE EXCEPTION 'R207_REGRESSION old=% new=% lost=%',old_n,new_n,lost; END IF;
END $r207_verify$;
COMMIT;
