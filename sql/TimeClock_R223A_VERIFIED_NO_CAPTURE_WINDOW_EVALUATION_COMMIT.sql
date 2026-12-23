-- R223A: activate strict verified no-event capture-window status rule in shared Web/Portal evaluation; no raw or canonical payroll writes.
BEGIN;
SET LOCAL lock_timeout='1s';
CREATE TEMP TABLE r223_guard_map(sig text PRIMARY KEY,old_hash text NOT NULL,depth integer NOT NULL,new_hash text) ON COMMIT DROP;
INSERT INTO r223_guard_map(sig,old_hash,depth) VALUES ('ta_uta_prod_private.preview_email_evaluation_r207(date,date,text[])','11e8d7b1ebf842ea4c9c019c18666e3e',0),
('public.ta_get_dashboard_latest_evaluation_r96(date,date,uuid,uuid,text,uuid)','15090140b215b80784b623499c078c6e',1),
('ta_uta_prod_private.refresh_latest_email_evaluation_r95(date)','19b3423f30e0ba44510a07c454c08c6e',1),
('ta_uta_prod_private.refresh_after_gf_r186(boolean)','47488c4dd5e0c103b80f5620bd934e51',2),
('ta_uta_prod_private.refresh_latest_email_batch_r125b(integer)','392906431d2b8ff046b797a7371e064c',2),
('ta_uta_prod_private.tick_recovery_r134()','9ae635cc0944439f24d4ddf7b330c7fe',2),
('ta_uta_prod_private.tick_supplemental_recovery_r125()','70c62737df5708ed65444b29e49b68af',2),
('ta_uta_prod_private.refresh_latest_email_batch_r141(boolean)','773a6de2d0a3614fc912ad00351acca0',3),
('ta_uta_prod_private.tick_recovery_r135()','1cd6655eb5afe437a19c83cf3adb2308',3),
('ta_uta_prod_private.tick_supplemental_recovery_r126()','86483b290185a10bd5bd91eacce767f4',3),
('ta_uta_prod_private.tick_supplemental_recovery_r127()','6fa7a16efc1d15b798b6b7ba71c6db26',4),
('ta_uta_prod_private.tick_supplemental_recovery_r128()','f25f8071d6035c4634d77fae54b7a2c5',5),
('ta_uta_prod_private.tick_supplemental_recovery_r129()','fb6ec684011c5a531a2bf016c2b78986',6);
DO $check$ BEGIN
 IF current_user<>'postgres' OR md5(pg_get_functiondef('ta_uta_prod_private.preview_email_evaluation_r223(date,date,text[])'::regprocedure)) IS DISTINCT FROM 'd6c7b3f67f42f95120cf9cd13f85567c' OR EXISTS(SELECT 1 FROM r223_guard_map WHERE md5(pg_get_functiondef(to_regprocedure(sig))) IS DISTINCT FROM old_hash) THEN RAISE EXCEPTION 'R223A_BASELINE';END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace JOIN r223_guard_map x ON strpos(p.prosrc,x.old_hash)>0 WHERE p.prokind='f' AND n.nspname IN('public','ta_uta_prod_private') AND NOT EXISTS(SELECT 1 FROM r223_guard_map y WHERE to_regprocedure(y.sig)=p.oid)) THEN RAISE EXCEPTION 'R223A_UNKNOWN_DEPENDENCY';END IF;
END $check$;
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
 AND (EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=h.e AND g.work_date=h.d AND g.status='PROCESSED' AND g.processed_source_at>=g.last_source_at)
 OR (h.first_in IS NULL AND h.last_out IS NULL AND h.ps=h.d+time'08:30' AND h.pe IN(h.d+time'17:30',h.d+time'18:00')
 AND NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=h.e AND g.work_date=h.d)
 AND NOT EXISTS(SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=h.e AND r.punch_date=h.d AND r.parse_status='VALID' AND ((r.punch_date+r.punch_time BETWEEN h.ps-interval'3 hours' AND h.ps+interval'3 hours') OR (r.punch_date+r.punch_time BETWEEN h.pe-interval'3 hours' AND h.pe+interval'3 hours')))
 AND NOT EXISTS(SELECT 1 FROM public.time_logs r WHERE public.normalize_emp_code(r.emp_code)=h.e AND r.inout_date=h.d)
 AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts r WHERE r.emp_code=h.e AND r.punch_date=h.d)
 AND EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(h.e,h.d-1) prev WHERE prev.is_night_shift=false)
 AND NOT EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(h.e,h.d) prev WHERE prev.previous_cross_midnight)
 AND h.d IN(SELECT export_day FROM ta_uta_prod_private.r93_verified_exports(p_from,p_through+1)) AND h.d+1 IN(SELECT export_day FROM ta_uta_prod_private.r93_verified_exports(p_from,p_through+1))))
 AND NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.emp_code=h.e AND g.work_date BETWEEN h.d-1 AND h.d+1 AND g.status IS DISTINCT FROM 'PROCESSED')
 AND NOT EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j o WHERE o.emp_code=h.e AND o.work_date BETWEEN h.d-1 AND h.d+1 AND o.dispatched_at IS NULL)

 AND (NOT EXISTS(SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=h.e AND r.punch_date=h.d AND r.parse_status='VALID' AND (h.pe::date<>h.d OR ((r.punch_date+r.punch_time BETWEEN h.ps-interval '3 hours' AND h.ps+interval '3 hours') OR (r.punch_date+r.punch_time BETWEEN h.pe-interval '3 hours' AND h.pe+interval '3 hours'))) AND (r.punch_date+r.punch_time) IS DISTINCT FROM h.source_in_date+h.first_in AND (r.punch_date+r.punch_time) IS DISTINCT FROM h.source_out_date+h.last_out)
 OR ta_uta_prod_private.approved_single_window_evaluation_r122d(h.e,h.d,h.ps,h.pe,h.first_in,h.last_out) OR ta_uta_prod_private.approved_single_window_evaluation_r125(h.e,h.d,h.ps,h.pe,h.first_in,h.last_out) OR ta_uta_prod_private.approved_night_in_evaluation_r127(h.e,h.d,h.ps,h.pe,h.first_in,h.last_out))
 AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=h.e AND l.inout_date=h.d AND (l.inout_date+l.inout_time) IS DISTINCT FROM h.source_in_date+h.first_in AND (l.inout_date+l.inout_time) IS DISTINCT FROM h.source_out_date+h.last_out)
 AND (CASE WHEN h.pe::date=h.d THEN NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts x WHERE x.emp_code=h.e AND x.punch_date=h.d AND ((x.punch_date+x.punch_time BETWEEN h.ps-interval '3 hours' AND h.ps+interval '3 hours') OR (x.punch_date+x.punch_time BETWEEN h.pe-interval '3 hours' AND h.pe+interval '3 hours')) AND NOT ((x.status IN('EXACT_MATCH','HOLD_CROSS_SOURCE_MINUTE','INSERTED','FILE_DUPLICATE') OR (x.status='HOLD_PROTECTED' AND h.last_out IS NULL AND x.mode='IN' AND EXISTS(SELECT 1 FROM ta_uta_prod_private.r144_single_in_audit au WHERE au.emp_code=h.e AND au.work_date=h.d AND au.status='VERIFIED' AND au.detail->>'r219b_csv_corroboration_guard'='true' AND (au.detail->>'in')::timestamp=h.source_in_date+h.first_in) AND EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_finish_receipts f JOIN public.ta_time_csv_import_batches b ON b.id=f.batch_id AND b.status='COMPLETED' WHERE f.batch_id=x.batch_id))) AND ((x.mode='IN' AND h.first_in IS NOT NULL AND date_trunc('minute',x.punch_date+x.punch_time)=date_trunc('minute',h.source_in_date+h.first_in) AND x.punch_date+x.punch_time BETWEEN h.ps-interval '3 hours' AND h.ps+interval '3 hours') OR (x.mode='OUT' AND h.last_out IS NOT NULL AND date_trunc('minute',x.punch_date+x.punch_time)=date_trunc('minute',h.source_out_date+h.last_out) AND x.punch_date+x.punch_time BETWEEN h.pe-interval '3 hours' AND h.pe+interval '3 hours')))) ELSE NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts x WHERE x.emp_code=h.e AND x.punch_date=h.d) END)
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
END $function$
;
DO $propagate$ DECLARE r record; h record; s text; newdef text;
BEGIN
 UPDATE r223_guard_map SET new_hash=md5(pg_get_functiondef(to_regprocedure(sig))) WHERE depth=0;
 FOR r IN SELECT * FROM r223_guard_map WHERE depth>0 ORDER BY depth,sig LOOP
   s:=pg_get_functiondef(to_regprocedure(r.sig));newdef:=s;
   IF md5(s) IS DISTINCT FROM r.old_hash THEN RAISE EXCEPTION 'R223A_DEPENDENCY_CHANGED %',r.sig;END IF;
   FOR h IN SELECT old_hash,new_hash FROM r223_guard_map WHERE new_hash IS NOT NULL AND new_hash<>old_hash LOOP newdef:=replace(newdef,h.old_hash,h.new_hash);END LOOP;
   IF newdef=s THEN RAISE EXCEPTION 'R223A_EXPECTED_HASH_NOT_FOUND %',r.sig;END IF;
   EXECUTE newdef;
   UPDATE r223_guard_map SET new_hash=md5(pg_get_functiondef(to_regprocedure(sig))) WHERE sig=r.sig;
 END LOOP;
 IF EXISTS(SELECT 1 FROM r223_guard_map WHERE new_hash IS NULL OR new_hash=old_hash) OR EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace JOIN r223_guard_map x ON strpos(p.prosrc,x.old_hash)>0 WHERE p.prokind='f' AND n.nspname IN('public','ta_uta_prod_private')) OR ta_uta_prod_private.assert_baseline_r1()<>14 THEN RAISE EXCEPTION 'R223A_POSTCHECK';END IF;
END $propagate$;
COMMIT;