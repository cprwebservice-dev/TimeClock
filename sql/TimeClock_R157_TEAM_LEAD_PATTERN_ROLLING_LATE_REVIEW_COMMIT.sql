-- R157 stage 1: user-approved team leader fallback, keep explicit 5D/6D assignments unchanged.
DO $$ BEGIN IF md5(pg_get_functiondef('ta_uta_prod_private.initial_pattern_code_r31a(text)'::regprocedure)) IS DISTINCT FROM '39bfafe2863279882fada9cd51a73d49' OR md5(pg_get_functiondef('ta_uta_prod_private.review_batch_r30h(text[],date)'::regprocedure)) IS DISTINCT FROM 'd9be9e69b9b6d6d2b3119b2d8c51089e' THEN RAISE EXCEPTION 'R157_BASELINE_CHANGED';END IF;END $$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.initial_pattern_code_r31a(p_position text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
SELECT CASE WHEN btrim(p_position) IN('ช่างเทคนิค','ช่างเทคนิคอาวุโส','หัวหน้าทีม') THEN 'TECH_6D'
 WHEN btrim(p_position) IN('ผู้จัดการแผนก','ผู้จัดการฝ่าย','ผู้ช่วยผู้จัดการทั่วไป','รองผู้จัดการทั่วไป','ผู้จัดการทั่วไป') THEN 'TECH_5D'
 ELSE NULL END
$function$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.review_batch_r157(p_emp_codes text[], p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
 SET "TimeZone" TO 'UTC'
AS $function$
DECLARE v_guard_entry record; result jsonb; v_now timestamptz:=statement_timestamp(); v_today date:=(v_now AT TIME ZONE 'Asia/Bangkok')::date;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'D6J_POSTGRES_ONLY'; END IF;
 IF p_date IS NULL OR NOT isfinite(p_date) OR p_date>=v_today OR coalesce(cardinality(p_emp_codes),0) NOT BETWEEN 1 AND 20 OR EXISTS(SELECT 1 FROM unnest(p_emp_codes) x WHERE nullif(public.normalize_emp_code(x),'') IS NULL) THEN RAISE EXCEPTION 'D6J_RANGE_PAST_DATE_LIMIT_1_20'; END IF;
 LOCK TABLE ta_uta_prod_private.reprocessing_review_r1 IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 FOR v_guard_entry IN SELECT * FROM (VALUES
 ('ta_uta_prod_private.capture_reprocessing_days_r1(date,date)','ceae9d65a5e3d010fb2c9602fb37ef6c'),
 ('ta_uta_prod_private.route_reprocessing_candidate_r1(boolean,boolean,boolean,boolean,boolean,text,timestamp,timestamp,timestamp,timestamp,timestamp,boolean,boolean,boolean,boolean,boolean,boolean)','b4d93d8f90caa5e271de0b063b470b4d'),
 ('ta_uta_prod_private.evaluate_simple_workday_r1(boolean,boolean,boolean,boolean,boolean,text,timestamp,timestamp,timestamp,timestamp,timestamp,boolean,boolean)','f58aa88e21b68fcb89edad401e50324d'),
 ('ta_uta_prod_private.evaluation_intent_r1(boolean,boolean,boolean,boolean,text,boolean,boolean,boolean,boolean,boolean)','d4aa7b137872cfa5c6f5bd63eb3f09dd'),
 ('public._ta_resolve_effective_normal_shift_v61476(text,date)','11736f48874be26f99317aea947ed7ba'),
 ('public._ta_uta_v1_match(jsonb,jsonb,timestamp without time zone)','b140d01e31708ea62497cd7eaaa34c9f'),
 ('public._ta_is_employee_suspended_v616az(text,date)','3659ca554e3797e92a2e1d7438f323ea')
 ) x(sig,h) LOOP
  IF md5(pg_get_functiondef(to_regprocedure(v_guard_entry.sig))) IS DISTINCT FROM v_guard_entry.h THEN
   PERFORM set_config('search_path','public, pg_catalog',true);
   IF md5(pg_get_functiondef(to_regprocedure(v_guard_entry.sig))) IS DISTINCT FROM v_guard_entry.h THEN RAISE EXCEPTION 'D6J_BASELINE_CHANGED %',v_guard_entry.sig; END IF;
   PERFORM set_config('search_path','pg_catalog',true);
  END IF;
 END LOOP;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=to_regprocedure('ta_uta_prod_private.export_evidence_r1(date)') AND p.provolatile IN ('s','i') AND NOT p.prosecdef AND pg_get_userbyid(p.proowner)='postgres' AND md5(replace(p.prosrc,chr(13)||chr(10),chr(10)))='c25b6be5cb55574a2b44f52d1b2c3600') THEN RAISE EXCEPTION 'D6J_EXPORT_HELPER_CHANGED'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=to_regprocedure('ta_uta_prod_private.assert_baseline_r1()') AND p.provolatile IN ('s','i') AND NOT p.prosecdef AND pg_get_userbyid(p.proowner)='postgres' AND md5(replace(p.prosrc,chr(13)||chr(10),chr(10)))='f80f1d52f1296ed85509169591c81f01') THEN RAISE EXCEPTION 'D6J_BASELINE_HELPER_CHANGED'; END IF;
 PERFORM set_config('search_path','public, pg_catalog',true);
 IF ta_uta_prod_private.assert_baseline_r1() IS DISTINCT FROM 14 THEN RAISE EXCEPTION 'D6J_BASELINE_CHANGED'; END IF;
 PERFORM set_config('search_path','pg_catalog',true);
 PERFORM set_config('search_path','pg_catalog, public',true);
 WITH targets AS MATERIALIZED (
 SELECT w.emp_code,w.work_date,w.event_capture_token,w.latest_event_at
 FROM ta_uta_prod_private.reprocessing_worklist_r1 w LEFT JOIN ta_uta_prod_private.reprocessing_review_r1 r USING(emp_code,work_date)
 WHERE w.work_date=p_date AND w.emp_code=ANY(p_emp_codes)
 ),
receipt_dates AS MATERIALIZED (
 SELECT DISTINCT s.export_date FROM ta_uta_prod_private.intake_receipts_r1 s
 WHERE s.source_kind='TEXTTIME' AND (s.export_date BETWEEN p_date-1 AND p_date+3
 OR EXISTS(
 SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 p
 JOIN public.ta_texttime_import_batches_v616gm02 b ON b.id=p.batch_id AND b.source='EMAIL'
 JOIN public.ta_texttime_auto_queue_v616gm06b q ON q.batch_id=b.id AND q.status='COMPLETED'
 JOIN targets t ON t.emp_code=public.normalize_emp_code(p.emp_code)
 WHERE p.batch_id=s.batch_id AND p.parse_status='VALID' AND p.punch_date BETWEEN p_date-1 AND p_date+2
 AND p.punch_at AT TIME ZONE 'Asia/Bangkok'>=p_date-1
 AND p.punch_at AT TIME ZONE 'Asia/Bangkok'<p_date+3
 ))
),
evidence AS MATERIALIZED (
 SELECT d.export_date,ta_uta_prod_private.export_evidence_r1(d.export_date) doc FROM receipt_dates d
),
approved AS MATERIALIZED (
 SELECT DISTINCT s.batch_id,s.export_date FROM ta_uta_prod_private.intake_receipts_r1 s
 JOIN evidence e ON e.export_date=s.export_date
 JOIN ta_uta_private.raw_batches_v1 m USING(source_kind,batch_id)
 WHERE s.source_kind='TEXTTIME' AND e.doc->>'exact_copy_match'='true'
 AND e.doc->>'batch_id'=s.batch_id::text AND m.normalization_status='NORMALIZED_PREVIEW'
 AND m.rejected_count=0 AND m.accepted_count=m.received_count
 AND m.payload_md5=s.payload_md5 AND m.received_count=s.raw_count
),
raw AS MATERIALIZED (
 SELECT r.normalized_punch->>'emp' emp,(r.normalized_punch->>'stamp')::timestamp stamp,r.source_id::text source_id,a.export_date
 FROM approved a JOIN ta_uta_private.raw_rows_v1 r ON r.batch_id=a.batch_id AND r.source_kind='TEXTTIME'
 WHERE r.normalized_punch IS NOT NULL AND r.rejection_reason IS NULL
 AND EXISTS(SELECT 1 FROM targets t WHERE t.emp_code=r.normalized_punch->>'emp')
 AND (r.normalized_punch->>'stamp')::timestamp>=p_date-1 AND (r.normalized_punch->>'stamp')::timestamp<p_date+3
), logs AS MATERIALIZED (
 SELECT public.normalize_emp_code(l.emp_code) emp,l.inout_date+l.inout_time stamp,l.normalized_mode mode,count(*) n
 FROM public.time_logs l WHERE l.inout_date BETWEEN p_date-1 AND p_date+2
 AND EXISTS(SELECT 1 FROM targets t WHERE t.emp_code=public.normalize_emp_code(l.emp_code)) GROUP BY 1,2,3
),
keys AS MATERIALIZED (
 SELECT DISTINCT t.emp_code,t.work_date+o.delta work_date FROM targets t CROSS JOIN (VALUES(-1),(0),(1)) o(delta)
),
context AS MATERIALIZED (
 SELECT k.*,z.resolver_n,
 CASE WHEN off.natural_off THEN CASE z.shift_code WHEN 'STD' THEN 'OSTD' WHEN 'S043' THEN 'OS043' WHEN 'S134' THEN 'OS134' WHEN 'S135' THEN 'OS135' ELSE z.shift_code END ELSE z.shift_code END AS shift_code,
 CASE WHEN off.natural_off THEN false ELSE z.is_workday END AS is_workday,
 z.is_night,z.starts,z.ends,z.schedule_source,off.expected_day,
 (SELECT count(*)=1 FROM public.employees e WHERE public.normalize_emp_code(e."EmployeeId")=k.emp_code AND (e.start_date IS NULL OR e.start_date<=k.work_date) AND (e.resign_date IS NULL OR e.resign_date>=k.work_date)) master_ok,
 -- R30D: read-only fallback for explicitly known technician positions; never create historical assignments.
 (SELECT (count(*)=1 AND coalesce(bool_and(nullif(btrim(a.pattern_code),'') IS NOT NULL),false))
 OR (count(*)=0 AND EXISTS(SELECT 1 FROM public.employees e
 WHERE public.normalize_emp_code(e."EmployeeId")=k.emp_code
 AND ta_uta_prod_private.initial_pattern_code_r31a(e.position_name)='TECH_6D'
 AND e.start_date IS NOT NULL AND e.start_date<=k.work_date AND (e.resign_date IS NULL OR e.resign_date>=k.work_date))
 AND (SELECT count(*)=1 AND coalesce(bool_and(p.pattern_code='TECH_6D' AND p.work_days_per_week=6 AND p.weekly_off_dows=ARRAY[0] AND ((p.default_shift_code=z.shift_code AND p.default_shift_start_time=z.starts AND p.default_shift_end_time=z.ends)
 OR (p.default_shift_code='S043' AND p.default_shift_start_time=time '08:30' AND p.default_shift_end_time=time '17:30'
 AND z.shift_code IN('S043','S135','OS043','OS135')
 AND (SELECT count(*)=1 FROM public.shift_calendar sc WHERE public.normalize_emp_code(sc.emp_code)=k.emp_code AND sc.work_date=k.work_date)
 AND EXISTS(SELECT 1 FROM public.shift_calendar sc JOIN public.shift_master sm ON upper(btrim(sm.shift_code))=upper(btrim(sc.shift_code)) AND sm.is_active
 WHERE public.normalize_emp_code(sc.emp_code)=k.emp_code AND sc.work_date=k.work_date AND upper(btrim(sc.shift_code))=z.shift_code AND sm.start_time=z.starts AND sm.end_time=z.ends)
 AND z.is_workday IS NOT DISTINCT FROM (off.expected_day=1)
 AND ((z.shift_code IN('S043','S135') AND off.expected_day=1) OR (z.shift_code IN('OS043','OS135') AND off.expected_day=0))))),false)
 FROM public.ta_resolve_employee_work_pattern_v651(k.emp_code,k.work_date) p))
 FROM public.ta_employee_work_patterns a WHERE public.normalize_emp_code(a.emp_code)=k.emp_code AND a.effective_from<=k.work_date AND (a.effective_to IS NULL OR a.effective_to>=k.work_date)) pattern_ok,
 (SELECT count(*)<=1 FROM public.shift_calendar sc WHERE public.normalize_emp_code(sc.emp_code)=k.emp_code AND sc.work_date=k.work_date) explicit_ok,
 EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',k.work_date)::date
 AND p.schedule_open IS TRUE AND p.certification_open IS TRUE
 AND (statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date<=p.schedule_edit_deadline
 AND (statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date<=p.attendance_certify_deadline) both_open,
 (EXISTS(SELECT 1 FROM public.ta_attendance_certifications c WHERE public.normalize_emp_code(c.emp_code)=k.emp_code AND c.work_date=k.work_date)
 OR EXISTS(SELECT 1 FROM public.attendance_workday w WHERE public.normalize_emp_code(w.emp_code)=k.emp_code AND w.work_date=k.work_date AND w.locked_at IS NOT NULL)
 OR EXISTS(SELECT 1 FROM public.ta_attendance_calculations c WHERE public.normalize_emp_code(c.emp_code)=k.emp_code AND c.work_date=k.work_date AND (c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL))) protected,
 (EXISTS(SELECT 1 FROM public.ta_daily_work_plans q WHERE public.normalize_emp_code(q.emp_code)=k.emp_code AND q.work_date=k.work_date AND coalesce(q.status,'')<>'CANCELLED'
 AND (q.status='CONFIRMED' AND q.calculation_note='V6.14.4 NORMAL' AND q.custom_segments IS NULL AND q.day_override_type IS NULL AND q.customer_window_start IS NULL AND q.customer_window_end IS NULL AND q.source_leave_request_id IS NULL AND q.note IS NULL AND ((z.shift_code IN('STD','S134','OSTD','OS134') AND q.template_code='ST5') OR (z.shift_code IN('S043','S135','OS043','OS135') AND q.template_code='ST6'))) IS NOT TRUE)
 OR EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments q WHERE public.normalize_emp_code(q.emp_code)=k.emp_code AND q.work_date=k.work_date AND (q.work_mode_code='DYNAMIC_OFF' AND z.is_workday IS FALSE AND off.expected_day=0 AND q.planned_minutes=0 AND q.generated_shift_code IS NULL AND q.first_segment_end IS NULL AND q.second_segment_start IS NULL AND q.second_segment_planned_end IS NULL AND q.custom_start_time IS NULL AND q.custom_end_time IS NULL AND ((z.shift_code='OSTD' AND q.off_basis_shift_code='STD' AND q.off_window_start=time '08:30' AND q.off_window_end=time '18:00') OR (z.shift_code='OS043' AND q.off_basis_shift_code='S043' AND q.off_window_start=time '08:30' AND q.off_window_end=time '17:30') OR (z.shift_code='OS134' AND q.off_basis_shift_code='S134' AND q.off_window_start=time '19:30' AND q.off_window_end=time '05:00') OR (z.shift_code='OS135' AND q.off_basis_shift_code='S135' AND q.off_window_start=time '19:30' AND q.off_window_end=time '04:30'))) IS NOT TRUE)
 OR EXISTS(SELECT 1 FROM public.ta_leave_requests r JOIN public.ta_leave_request_days q ON q.request_id=r.id WHERE public.normalize_emp_code(r.emp_code)=k.emp_code AND q.leave_date=k.work_date)
 OR EXISTS(SELECT 1 FROM public.ta_portal_partial_leave_overlays_v61511 q WHERE public.normalize_emp_code(q.emp_code)=k.emp_code AND q.work_date=k.work_date AND q.is_active)
 OR (EXISTS(SELECT 1 FROM public.holidays h WHERE h.holiday_date=k.work_date) AND NOT ta_uta_prod_private.adjacent_empty_holiday_r30m(k.emp_code,k.work_date,p_date) AND (
 (z.is_workday IS TRUE AND off.expected_day=1 AND z.shift_code IN('STD','S043','S134','S135') OR z.is_workday IS FALSE AND off.expected_day=0 AND z.shift_code IN('OSTD','OS043','OS134','OS135'))
 AND (SELECT count(*)=1 FROM public.shift_calendar sc WHERE public.normalize_emp_code(sc.emp_code)=k.emp_code AND sc.work_date=k.work_date AND upper(btrim(sc.shift_code))=z.shift_code)) IS NOT TRUE)
 OR public._ta_is_employee_suspended_v616az(k.emp_code,k.work_date) IS DISTINCT FROM false
 OR EXISTS(SELECT 1 FROM public.ta_attendance_calculations q WHERE public.normalize_emp_code(q.emp_code)=k.emp_code AND q.work_date=k.work_date AND (q.leave_request_id IS NOT NULL OR coalesce(q.leave_units,0)>0))) special_context
 FROM keys k CROSS JOIN LATERAL (
 SELECT count(*) resolver_n,min(a.effective_shift_code) shift_code,bool_and(a.is_workday) is_workday,
 bool_or(a.is_night_shift) is_night,min(a.shift_start_time) starts,min(a.shift_end_time) ends,min(a.schedule_source) schedule_source
 FROM public._ta_resolve_effective_normal_shift_v61476(k.emp_code,k.work_date) a
 ) z CROSS JOIN LATERAL (
 SELECT q.expected_day, (q.expected_day=0 AND z.is_workday IS TRUE AND z.shift_code IN ('STD','S043','S134','S135')
 AND NOT EXISTS(SELECT 1 FROM public.shift_calendar sc WHERE public.normalize_emp_code(sc.emp_code)=k.emp_code AND sc.work_date=k.work_date)
 AND (EXISTS(SELECT 1 FROM public.ta_resolve_employee_work_pattern_v651(k.emp_code,k.work_date) p WHERE extract(dow FROM k.work_date)::integer=ANY(p.weekly_off_dows)) OR ta_uta_prod_private.adjacent_empty_holiday_r30m(k.emp_code,k.work_date,p_date))) AS natural_off
 FROM (SELECT public._ta_expected_workday_v61448(k.emp_code,k.work_date) AS expected_day) q
 ) off
),
facts AS MATERIALIZED (
 SELECT t.*,c.shift_code,c.is_workday,c.resolver_n,c.both_open,c.protected,c.special_context,c.starts,c.ends,
 t.work_date+c.starts planned_start,(t.work_date+CASE WHEN c.ends<c.starts THEN 1 ELSE 0 END)+c.ends planned_end,
 cx.context_days,cx.context_clear,cx.all_open,cx.any_protected,cx.intervals,cx.context_rows,
 rp.punches,rp.in_n,rp.out_n,
 EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf q WHERE q.emp_code=t.emp_code AND q.work_date BETWEEN t.work_date-1 AND t.work_date+1 AND q.status IN ('PENDING','FAILED','BLOCKED')) active_gf,
 EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j q WHERE q.emp_code=t.emp_code AND q.work_date BETWEEN t.work_date-1 AND t.work_date+1 AND q.dispatched_at IS NULL) waiting_outbox,
 EXISTS(SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 q WHERE public.normalize_emp_code(q.emp_code::text)=t.emp_code AND q.parse_status='VALID'
 AND (q.punch_at AT TIME ZONE 'Asia/Bangkok')>=p_date-1 AND (q.punch_at AT TIME ZONE 'Asia/Bangkok')<p_date+3
 AND NOT EXISTS(SELECT 1 FROM approved a WHERE a.batch_id=q.batch_id)) unapproved_legacy_raw,
 EXISTS(SELECT 1 FROM ta_uta_private.raw_rows_v1 r WHERE r.normalized_punch->>'emp'=t.emp_code AND r.normalized_punch IS NOT NULL AND r.rejection_reason IS NULL
 AND (r.normalized_punch->>'stamp')::timestamp>=p_date-1 AND (r.normalized_punch->>'stamp')::timestamp<p_date+3
 AND (r.source_kind IS DISTINCT FROM 'TEXTTIME' OR NOT EXISTS(SELECT 1 FROM approved a WHERE a.batch_id=r.batch_id))) unapproved_private_raw,
 (SELECT coalesce(jsonb_agg(to_jsonb(l) ORDER BY l.stamp,l.mode),'[]'::jsonb) FROM logs l WHERE l.emp=t.emp_code) log_evidence
 FROM targets t JOIN context c USING(emp_code,work_date)
 CROSS JOIN LATERAL (
 SELECT count(*) context_days,coalesce(bool_and(k.resolver_n=1 AND k.master_ok AND k.pattern_ok AND k.explicit_ok AND k.is_workday IS NOT DISTINCT FROM (k.expected_day=1) AND k.both_open AND NOT k.protected AND NOT k.special_context AND
 ((k.is_workday IS TRUE AND k.shift_code IN ('STD','S043','S134','S135') AND k.starts IS NOT NULL AND k.ends IS NOT NULL AND k.starts<>k.ends) OR (k.is_workday IS FALSE AND k.shift_code IN ('OSTD','OS043','OS134','OS135','OFF')))),false) context_clear,
 coalesce(bool_and(k.both_open),false) all_open,coalesce(bool_or(k.protected),true) any_protected,
 coalesce(jsonb_agg(jsonb_build_object('emp',k.emp_code,'k',k.work_date::text,'starts',k.work_date+k.starts,'ends',(k.work_date+CASE WHEN k.ends<k.starts THEN 1 ELSE 0 END)+k.ends,'required',true,'protected',k.protected,'coverage_through',NULL::timestamp) ORDER BY k.work_date) FILTER(WHERE k.is_workday IS TRUE),'[]'::jsonb) intervals,
 jsonb_agg(to_jsonb(k) ORDER BY k.work_date) context_rows FROM context k WHERE k.emp_code=t.emp_code AND k.work_date BETWEEN t.work_date-1 AND t.work_date+1
 ) cx CROSS JOIN LATERAL (
 SELECT coalesce(jsonb_agg(jsonb_build_object('emp',r.emp,'stamp',r.stamp,'source_id',r.source_id,'direction','UNKNOWN') ORDER BY r.stamp,r.source_id),'[]'::jsonb) punches,
 count(DISTINCT r.stamp) FILTER(WHERE r.stamp BETWEEN t.work_date+c.starts-interval '3 hours' AND t.work_date+c.starts+interval '3 hours') in_n,
 count(DISTINCT r.stamp) FILTER(WHERE r.stamp BETWEEN (t.work_date+CASE WHEN c.ends<c.starts THEN 1 ELSE 0 END)+c.ends-interval '3 hours' AND (t.work_date+CASE WHEN c.ends<c.starts THEN 1 ELSE 0 END)+c.ends+interval '3 hours') out_n
 FROM raw r WHERE r.emp=t.emp_code
 ) rp
), matched AS MATERIALIZED (
 SELECT f.*,CASE WHEN f.context_days=3 AND f.context_clear AND f.is_workday IS TRUE AND NOT f.unapproved_legacy_raw AND NOT f.unapproved_private_raw AND NOT f.active_gf AND NOT f.waiting_outbox AND EXISTS(SELECT 1 FROM approved) THEN public._ta_uta_v1_match(f.intervals,f.punches,v_now AT TIME ZONE 'Asia/Bangkok') END matcher FROM facts f
), picked AS MATERIALIZED (
 SELECT m.*,x.n match_n,x.target_result,
 coalesce(m.matcher->>'status'='SHADOW_ONLY' AND m.matcher->'write_authorized'='false'::jsonb AND x.n=1 AND x.target_result->'review_reasons'='[]'::jsonb AND x.target_result->'write_authorized'='false'::jsonb AND (x.target_result->>'in_candidates')::int<=1 AND (x.target_result->>'out_candidates')::int<=1 AND m.in_n<=1 AND m.out_n<=1,false) unambiguous
 FROM matched m CROSS JOIN LATERAL(SELECT count(*) n,jsonb_agg(v)->0 target_result FROM jsonb_array_elements(coalesce(m.matcher->'results','[]'::jsonb)) v WHERE v->>'emp'=m.emp_code AND v->>'k'=m.work_date::text) x
), routed AS MATERIALIZED (
 SELECT p.*,ta_uta_prod_private.route_reprocessing_candidate_r1(p.all_open,p.any_protected,p.context_days=3 AND p.context_clear,p.unambiguous,true,CASE WHEN p.is_workday IS TRUE THEN 'WORKDAY' ELSE 'NON_WORKDAY' END,p.planned_start,p.planned_end,(p.target_result->>'actual_in')::timestamp,(p.target_result->>'actual_out')::timestamp,v_now AT TIME ZONE 'Asia/Bangkok',EXISTS(SELECT 1 FROM approved) AND NOT p.unapproved_legacy_raw AND NOT p.unapproved_private_raw,false,NULL::boolean,false,false,false) route_result,
 (SELECT coalesce(sum(l.n),0) FROM logs l WHERE l.emp=p.emp_code AND (l.stamp BETWEEN p.planned_start-interval '3 hours' AND p.planned_start+interval '3 hours' OR l.stamp BETWEEN p.planned_end-interval '3 hours' AND p.planned_end+interval '3 hours')) window_log_n,
 (SELECT coalesce(sum(l.n),0) FROM logs l WHERE l.emp=p.emp_code AND ((l.mode='IN' AND l.stamp=(p.target_result->>'actual_in')::timestamp) OR (l.mode='OUT' AND l.stamp=(p.target_result->>'actual_out')::timestamp))) exact_log_n
 FROM picked p
), results AS MATERIALIZED (
 SELECT r.emp_code,r.work_date,r.event_capture_token,
 md5(jsonb_build_object('punches',r.punches,'logs',r.log_evidence,'unapproved_legacy',r.unapproved_legacy_raw,'unapproved_private',r.unapproved_private_raw,'verified_exports',(SELECT coalesce(jsonb_agg(doc ORDER BY export_date),'[]'::jsonb) FROM evidence))::text) source_observation_hash,
 md5(jsonb_build_object('event',r.event_capture_token,'context',r.context_rows,'active_gf',r.active_gf,'waiting_outbox',r.waiting_outbox)::text) context_observation_hash,
 CASE WHEN NOT r.all_open OR r.any_protected THEN 'PRESERVE_PROTECTED_OR_PERIOD'
 WHEN r.context_days<>3 OR NOT r.context_clear OR r.is_workday IS DISTINCT FROM true THEN 'HOLD_CONTEXT'
 WHEN r.active_gf OR r.waiting_outbox THEN 'HOLD_ACTIVE_HANDOFF'
 WHEN r.unapproved_legacy_raw OR r.unapproved_private_raw OR NOT EXISTS(SELECT 1 FROM approved) THEN 'HOLD_SOURCE_EVIDENCE'
 WHEN r.route_result->>'route'='REVIEW_PAIR' AND r.in_n=1 AND r.out_n=1 AND r.target_result->>'endpoint_shape'='PAIR' THEN
 CASE WHEN r.window_log_n=0 THEN 'REVIEW_PAIR_MISSING_LOGS' WHEN r.window_log_n=2 AND r.exact_log_n=2 THEN 'REVIEW_PAIR_EXISTING_LOGS' ELSE 'HOLD_EXISTING_LOG_CONFLICT' END
 WHEN r.in_n=0 OR r.out_n=0 THEN 'WAITING_SOURCE_OR_MATCH_REVIEW'
 ELSE 'HOLD_MATCH_REVIEW' END review_route,
 jsonb_build_object('context',r.context_rows,'in_n',r.in_n,'out_n',r.out_n,'matcher_target',r.target_result,'route_result',r.route_result,'active_gf',r.active_gf,'waiting_outbox',r.waiting_outbox,'window_log_n',r.window_log_n,'exact_log_n',r.exact_log_n,'unapproved_legacy_raw',r.unapproved_legacy_raw,'unapproved_private_raw',r.unapproved_private_raw,'verified_export_count',(SELECT count(*) FROM approved),'source_coverage_verified',false,'write_authorized',false,'finalization_authorized',false,'r157_pattern_policy','TEAM_LEAD_TECH_6D') evidence
 FROM routed r
), saved AS (
 INSERT INTO ta_uta_prod_private.reprocessing_review_r1(emp_code,work_date,event_capture_token,source_observation_hash,context_observation_hash,review_route,evidence,reviewed_at,next_review_at)
 SELECT emp_code,work_date,event_capture_token,source_observation_hash,context_observation_hash,review_route,evidence,v_now,v_now+interval '30 minutes' FROM results
 ON CONFLICT(emp_code,work_date) DO UPDATE SET event_capture_token=excluded.event_capture_token,source_observation_hash=excluded.source_observation_hash,context_observation_hash=excluded.context_observation_hash,review_route=excluded.review_route,evidence=excluded.evidence,reviewed_at=excluded.reviewed_at,next_review_at=excluded.next_review_at
 RETURNING emp_code,work_date,review_route
) SELECT jsonb_build_object('work_date',p_date,'selected',(SELECT count(*) FROM targets),'saved',(SELECT count(*) FROM saved),'routes',(SELECT coalesce(jsonb_object_agg(review_route,n),'{}'::jsonb) FROM(SELECT review_route,count(*) n FROM saved GROUP BY review_route) g),'verified_exports',(SELECT count(*) FROM approved),'attendance_writes',0,'production_dispatch_authorized',false) INTO result;
 IF (result->>'selected')::int IS DISTINCT FROM cardinality(p_emp_codes) OR (result->>'saved')::int IS DISTINCT FROM cardinality(p_emp_codes) THEN RAISE EXCEPTION 'D6J_REVIEW_COUNT_MISMATCH %',result; END IF;
 RETURN result;
END $function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.review_batch_r157(text[],date) FROM PUBLIC,anon,authenticated;


-- R157 stage 2: bounded policy review and permanent rolling late evidence discovery, without raw/Attendance writes.
DO $$ BEGIN IF md5(pg_get_functiondef('ta_uta_prod_private.refresh_changed_raw_evidence_r76(date,integer,boolean)'::regprocedure)) IS DISTINCT FROM '12287de4f89afa5c49c69477f0443799' OR md5(pg_get_functiondef('ta_uta_prod_private.review_batch_r157(text[],date)'::regprocedure)) IS DISTINCT FROM '6bae85528c658806d3fa7bd4b4b509fc' THEN RAISE EXCEPTION 'R157_STAGE2_BASELINE_CHANGED';END IF;END $$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.refresh_changed_raw_evidence_r157(p_day date, p_limit integer DEFAULT 100, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
declare result jsonb; today date:=(statement_timestamp() at time zone 'Asia/Bangkok')::date;
begin
if current_user<>'postgres' then raise exception 'R76_OWNER';end if;
if p_day is null or p_day<greatest(date '2026-12-01',today-62) or p_day>today-1 or p_limit is null or p_limit not between 1 and 100 or p_preview is null then return jsonb_build_object('status','HOLD_DATE_LIMIT');end if;
if not exists(select 1 from public.ta_system_periods s where s.period_month=date_trunc('month',p_day)::date and s.schedule_open and s.certification_open and today<=s.schedule_edit_deadline and today<=s.attendance_certify_deadline) then return jsonb_build_object('status','HOLD_PERIOD');end if;
if not pg_try_advisory_xact_lock(616,1606) or not pg_try_advisory_xact_lock(616,1601) then return jsonb_build_object('status','BUSY_NO_CHANGES');end if;
if ta_uta_prod_private.assert_baseline_r1()<>14 then return jsonb_build_object('status','STOP_BASELINE_CHANGED');end if;
if exists(select 1 from public.ta_texttime_auto_queue_v616gm06b where status<>'COMPLETED') or not exists(select 1 from ta_uta_prod_private.r44b4_control where singleton and enabled) then return jsonb_build_object('status','YIELD_WORKER');end if;
lock table ta_uta_prod_private.reprocessing_worklist_r1 in share row exclusive mode nowait;
lock table public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,ta_uta_prod_private.intake_receipts_r1,public.employees,public.ta_employee_work_patterns,public.ta_system_periods,public.ta_attendance_certifications,public.shift_calendar,public.attendance_workday,public.ta_attendance_calculations in share mode nowait;
with w as materialized (
select emp_code,work_date,event_evidence,event_capture_token,event_evidence->'texttime_reconcile_r30c' j from ta_uta_prod_private.reprocessing_worklist_r1
where work_date=p_day and event_evidence->'texttime_reconcile_r30c'->>'discovery_version'='R45_RAW_FIRST'
and event_evidence->'texttime_reconcile_r30c'->>'observed_punch_count' ~ '^[0-9]+$'
), k as materialized (
select w.*,z.effective_shift_code shift,z.shift_start_time starts,z.shift_end_time ends,z.is_night_shift night
from w cross join lateral public._ta_resolve_effective_normal_shift_v61476(w.emp_code,w.work_date) z
where public._ta_missing_punch_hold_r28b(w.emp_code,w.work_date)
and not exists(select 1 from public.ta_attendance_certifications c where c.emp_code=w.emp_code and c.work_date=w.work_date)
and not exists(select 1 from public.attendance_workday a where a.emp_code=w.emp_code and a.work_date=w.work_date and a.locked_at is not null)
), a as materialized (
select k.*,r.n,r.ci,r.co,r.latest from k cross join lateral (
select count(distinct p.punch_at) n,min(p.punch_at at time zone 'Asia/Bangkok') ci,max(p.punch_at at time zone 'Asia/Bangkok') co,max(i.prepared_at) latest
from public.ta_texttime_raw_punches_v616gm02 p join public.ta_texttime_import_batches_v616gm02 b on b.id=p.batch_id and b.source='EMAIL'
join public.ta_texttime_auto_queue_v616gm06b q on q.batch_id=b.id and q.status='COMPLETED'
join ta_uta_prod_private.intake_receipts_r1 i on i.batch_id=b.id and i.source_kind='TEXTTIME'
where public.normalize_emp_code(p.emp_code)=k.emp_code and p.parse_status='VALID' and p.punch_date between k.work_date and k.work_date+1
and ((k.night is true and p.punch_at at time zone 'Asia/Bangkok' between k.work_date+k.starts-interval '3 hours' and k.work_date+1+k.ends+interval '3 hours') or (k.night is not true and p.punch_date=k.work_date))) r
where r.latest>(k.j->>'latest_receipt')::timestamptz and r.n>(k.j->>'observed_punch_count')::int
and k.shift is not distinct from k.j->>'effective_shift' and k.night is not distinct from (k.j->>'is_night')::boolean
and public._ta_expected_workday_v61448(k.emp_code,k.work_date)::text=k.j->>'expected_day'
), docs as materialized (
select a.*,jsonb_set(event_evidence,'{texttime_reconcile_r30c}',j||jsonb_build_object('observed_punch_count',n,'observed_first',ci,'observed_last',co,'latest_receipt',latest,'review_only',true,'write_authorized',false,'source_coverage_verified',false,'refresh_version','R76_LATE_RAW_REFRESH')) new_doc
from a order by emp_code limit p_limit
), changed as (
update ta_uta_prod_private.reprocessing_worklist_r1 w set event_evidence=d.new_doc,event_capture_token=md5(d.new_doc::text),latest_event_at=greatest(w.latest_event_at,d.latest),last_changed_capture_at=clock_timestamp()
from docs d where not p_preview and w.emp_code=d.emp_code and w.work_date=d.work_date and w.event_capture_token=d.event_capture_token returning 1
)
select jsonb_build_object('status',case when p_preview then 'PREVIEW_NO_CHANGES' else 'REFRESHED_REVIEW_ONLY' end,'work_date',p_day,'candidates',(select count(*) from docs),'single_to_pair',(select count(*) from docs where j->>'observed_punch_count'='1' and n=2),'updated',(select count(*) from changed),'attendance_writes',0,'dispatch_authorized',false,'source_coverage_verified',false) into result;
if not p_preview and result->>'candidates' is distinct from result->>'updated' then raise exception 'R76_UPDATE_PARITY';end if;
return result;
exception when lock_not_available then return jsonb_build_object('status','BUSY_NO_CHANGES');
end $function$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.review_team_lead_context_r157(p_limit integer DEFAULT 20)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s'
AS $function$
DECLARE d date;ids text[];r jsonb;now_bkk timestamp:=statement_timestamp() AT TIME ZONE 'Asia/Bangkok';
BEGIN
 IF current_user<>'postgres' OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 20 THEN RAISE EXCEPTION 'R157_OWNER_LIMIT';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.review_batch_r157(text[],date)'::regprocedure)) IS DISTINCT FROM '6bae85528c658806d3fa7bd4b4b509fc' OR md5(pg_get_functiondef('ta_uta_prod_private.initial_pattern_code_r31a(text)'::regprocedure)) IS DISTINCT FROM '584b6e7789f2c31a93297d0db4bc3ee7' THEN RETURN jsonb_build_object('status','STOP_R157_BASELINE');END IF;
 IF now_bkk::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status<>'COMPLETED') OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') THEN RETURN jsonb_build_object('status','YIELD_IMPORT');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 WITH c AS MATERIALIZED(
 SELECT w.emp_code,w.work_date,v.reviewed_at
 FROM ta_uta_prod_private.reprocessing_worklist_r1 w JOIN ta_uta_prod_private.reprocessing_review_r1 v USING(emp_code,work_date)
 JOIN public.employees e ON public.normalize_emp_code(e."EmployeeId")=w.emp_code
 JOIN public.ta_system_periods p ON p.period_month=date_trunc('month',w.work_date)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=now_bkk::date AND p.attendance_certify_deadline>=now_bkk::date
 WHERE w.work_date BETWEEN greatest(date'2026-12-01',now_bkk::date-62) AND now_bkk::date-1
 AND btrim(e.position_name)='หัวหน้าทีม' AND v.review_route='HOLD_CONTEXT' AND v.event_capture_token=w.event_capture_token
 AND v.evidence->>'r157_pattern_policy' IS DISTINCT FROM 'TEAM_LEAD_TECH_6D'
 AND EXISTS(SELECT 1 FROM jsonb_array_elements(v.evidence->'context') x WHERE x->>'pattern_ok'='false')
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=w.emp_code AND a.work_date=w.work_date AND (a.first_in IS NOT NULL OR a.last_out IS NOT NULL OR a.confirmed_at IS NOT NULL OR a.locked_at IS NOT NULL))
 ), day AS (SELECT work_date FROM c ORDER BY reviewed_at,work_date LIMIT 1)
 SELECT min(work_date),array_agg(emp_code ORDER BY emp_code) INTO d,ids FROM (SELECT c.* FROM c JOIN day USING(work_date) ORDER BY reviewed_at,emp_code LIMIT p_limit) x;
 IF coalesce(cardinality(ids),0)=0 THEN RETURN jsonb_build_object('status','NO_TEAM_LEAD_REVIEW','attendance_writes',0);END IF;
 r:=ta_uta_prod_private.review_batch_r157(ids,d);
 IF r->>'attendance_writes' IS DISTINCT FROM '0' OR r->>'production_dispatch_authorized' IS DISTINCT FROM 'false' OR (r->>'saved')::int IS DISTINCT FROM cardinality(ids) THEN RAISE EXCEPTION 'R157_REVIEW_CONTRACT';END IF;
 RETURN r||jsonb_build_object('status','TEAM_LEAD_REVIEW_REFRESHED','review_only',true);
 EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES','attendance_writes',0);
END $function$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.refresh_changed_raw_evidence_r157(date,integer,boolean),ta_uta_prod_private.review_team_lead_context_r157(integer) FROM PUBLIC,anon,authenticated;


-- R157 stage 3: activate on the existing review cron; no new recurring job.
DO $$ BEGIN IF md5(pg_get_functiondef('ta_uta_prod_private.tick_late_review_r130b()'::regprocedure)) IS DISTINCT FROM 'dda8a1a98a1a60ef36ff6108864aa29b' THEN RAISE EXCEPTION 'R157_STAGE3_BASELINE_CHANGED';END IF;END $$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_late_review_r130b()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
DECLARE t timestamptz:=clock_timestamp();lt timestamp:=t AT TIME ZONE 'Asia/Bangkok';r jsonb;d date;m integer:=extract(minute FROM lt)::int;
BEGIN
IF current_user<>'postgres' THEN RAISE EXCEPTION 'R130B_OWNER';END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.tick_late_raw_review_r76()'::regprocedure)) IS DISTINCT FROM 'f432aa431ef96d9c01705e3e62cd0add' OR md5(pg_get_functiondef('ta_uta_prod_private.review_late_changed_r130b(integer)'::regprocedure)) IS DISTINCT FROM '4a651ed29882ebcdf7249191a059f1c4' THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.review_team_lead_context_r157(integer)'::regprocedure)) IS DISTINCT FROM '8cd0c17e5cb9f0f71aefa4305f0fdec6' OR md5(pg_get_functiondef('ta_uta_prod_private.refresh_changed_raw_evidence_r157(date,integer,boolean)'::regprocedure)) IS DISTINCT FROM 'c7bcf0cabd127651263971795e3a29ea' THEN RETURN jsonb_build_object('status','STOP_R157_BASELINE');END IF;
-- Keep the standard R130B late reviewer and fallback capture path; use dedicated bounded slots.
IF m IN(3,33) AND lt::time NOT BETWEEN time'20:45' AND time'21:40' THEN
 r:=ta_uta_prod_private.review_team_lead_context_r157(20);
 IF r->>'status' IS DISTINCT FROM 'NO_TEAM_LEAD_REVIEW' OR clock_timestamp()-t>interval'4 seconds' THEN RETURN r||jsonb_build_object('router','R157_TEAM_LEAD');END IF;
END IF;
IF m IN(23,53) AND lt::time NOT BETWEEN time'20:45' AND time'21:40' THEN
 WITH days AS MATERIALIZED (
 SELECT g.d::date d FROM generate_series(greatest(date'2026-12-01',lt::date-62),lt::date-1,interval'1 day') g(d)
 JOIN public.ta_system_periods p ON p.period_month=date_trunc('month',g.d)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=lt::date AND p.attendance_certify_deadline>=lt::date
 ) SELECT z.d INTO d FROM days z LEFT JOIN ta_uta_prod_private.r76_refresh_scan_state s ON s.work_date=z.d
 ORDER BY CASE WHEN m=23 AND z.d=lt::date-1 THEN 0 ELSE 1 END,s.last_scan_at NULLS FIRST,z.d LIMIT 1;
 IF d IS NOT NULL THEN
  r:=ta_uta_prod_private.refresh_changed_raw_evidence_r157(d,100,false);
  IF r->>'status'='REFRESHED_REVIEW_ONLY' THEN INSERT INTO ta_uta_prod_private.r76_refresh_scan_state(work_date,last_scan_at,detail) VALUES(d,clock_timestamp(),r) ON CONFLICT(work_date) DO UPDATE SET last_scan_at=excluded.last_scan_at,detail=excluded.detail;END IF;
  IF r->>'status' IS DISTINCT FROM 'REFRESHED_REVIEW_ONLY' OR coalesce((r->>'updated')::int,0)>0 OR clock_timestamp()-t>interval'4 seconds' THEN RETURN r||jsonb_build_object('router','R157_ROLLING_LATE_RAW');END IF;
 END IF;
 RETURN ta_uta_prod_private.tick_priority_review_r50()||jsonb_build_object('r157_late_refresh',r);
END IF;
IF extract(minute FROM lt)::int IN(13,43) AND lt::time NOT BETWEEN time '20:45' AND time '21:40' THEN
 r:=ta_uta_prod_private.review_late_changed_r130b(20);
 IF r->>'status' IS DISTINCT FROM 'NO_STALE_LATE_REVIEW' OR clock_timestamp()-t>interval '4 seconds' THEN RETURN r||jsonb_build_object('router','R130B');END IF;
END IF;
RETURN ta_uta_prod_private.tick_late_raw_review_r76();
END
$function$;
