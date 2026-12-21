CREATE TABLE ta_uta_prod_private.r149_night_in_audit(batch_id uuid NOT NULL,emp_code text NOT NULL,work_date date NOT NULL,status text NOT NULL CHECK(status IN('VERIFIED','HOLD')),detail jsonb NOT NULL,attempted_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(batch_id,emp_code,work_date));
ALTER TABLE ta_uta_prod_private.r149_night_in_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ta_uta_prod_private.r149_night_in_audit FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.approved_night_single_in_r149(e text,d date,ps timestamp,pe timestamp,fi time,lo time) RETURNS boolean LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $fn$
SELECT coalesce((SELECT current_user='postgres' AND fi IS NOT NULL AND lo IS NULL AND d+fi=(a.detail->>'in')::timestamp AND ps=(a.detail->>'planned_start')::timestamp AND pe=(a.detail->>'planned_end')::timestamp
 AND EXISTS(SELECT 1 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.id=(a.detail->>'raw_in_id')::bigint AND r.batch_id::text=a.detail->>'in_batch_id' AND public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date+r.punch_time=d+fi)
 AND (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date+r.punch_time BETWEEN ps-interval'6 hours' AND pe+interval'8 hours')=1
 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d)=1
 AND EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d AND l.inout_time=fi AND l.normalized_mode='IN' AND l.source_file='TEXTTIME_R149_NIGHT_IN' AND l.raw_data->>'raw_punch_id'=a.detail->>'raw_in_id' AND l.raw_data->>'batch_id'=a.detail->>'in_batch_id')
 AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts r WHERE r.emp_code=e AND r.punch_date BETWEEN d-1 AND d+1)
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_certifications r WHERE r.emp_code=e AND r.work_date BETWEEN d-2 AND d+1)
 AND NOT EXISTS(SELECT 1 FROM public.ta_time_correction_requests r WHERE r.emp_code=e AND r.work_date BETWEEN d-2 AND d+1)
 FROM ta_uta_prod_private.r149_night_in_audit a WHERE a.emp_code=e AND a.work_date=d AND a.status='VERIFIED' AND a.detail->>'target_verified'='true' AND a.detail->>'finalization_authorized'='false' ORDER BY a.attempted_at DESC LIMIT 1),false)
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.approved_night_single_in_r149(text,date,timestamp,timestamp,time,time) FROM PUBLIC,anon,authenticated,service_role;
DO $guard$ BEGIN IF md5(pg_get_functiondef('ta_uta_prod_private.approved_night_in_evaluation_r127(text,date,timestamp,timestamp,time,time)'::regprocedure)) IS DISTINCT FROM '1529bbf78e61197169c8df9599392344' OR md5(pg_get_functiondef('ta_uta_prod_private.apply_historical_night_pair_r147(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '0be61287dbe4dd8f5dd569c9a70bccbc' THEN RAISE EXCEPTION 'R149_BASELINE_CHANGED';END IF;END $guard$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.approved_night_in_evaluation_r127(e text, d date, ps timestamp without time zone, pe timestamp without time zone, fi time without time zone, lo time without time zone)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
SELECT coalesce((SELECT current_user='postgres' AND fi IS NOT NULL AND lo IS NULL AND d+fi=(a.detail->'evidence'->>'stamp')::timestamp
AND ps=(a.detail->>'planned_start')::timestamp AND pe=(a.detail->>'planned_end')::timestamp
AND ta_uta_prod_private.night_in_evidence_r127(e,d,ps,pe)=a.detail->'evidence'
AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d)=1
AND EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d AND l.inout_date+l.inout_time=(a.detail->'evidence'->>'stamp')::timestamp AND l.normalized_mode='IN' AND l.raw_data->>'raw_punch_id'=a.detail->'evidence'->>'raw_id' AND l.raw_data->>'batch_id'=a.detail->'evidence'->>'batch_id' AND l.source_file='TEXTTIME_R64_SINGLE' AND l.raw_data->>'recovery_lane'='R127_NIGHT_IN_ONLY')
AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts r WHERE r.emp_code=e AND r.punch_date BETWEEN d-1 AND d+2)
AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_certifications r WHERE r.emp_code=e AND r.work_date BETWEEN d-2 AND d+2)
AND NOT EXISTS(SELECT 1 FROM public.ta_time_correction_requests r WHERE r.emp_code=e AND r.work_date BETWEEN d-2 AND d+2)
FROM ta_uta_prod_private.r75b_night_audit a WHERE a.emp_code=e AND a.work_date=d AND a.status='VERIFIED' AND a.detail->>'recovery_lane'='R127_NIGHT_IN_ONLY' AND a.detail->>'independent_postcheck'='true' AND a.detail->>'finalization_authorized'='false'),false) OR ta_uta_prod_private.approved_night_single_in_r149(e,d,ps,pe,fi,lo)
$function$
;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.apply_night_single_in_r149(p_emp text, p_day date, p_batch uuid, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE e text:=public.normalize_emp_code(p_emp);d date:=p_day;t timestamp:=clock_timestamp() AT TIME ZONE 'Asia/Bangkok';today date:=t::date;
 z record;prevz record;nextz record;k record;src jsonb;src2 jsonb;ci timestamp;co timestamp;ps timestamp;pe timestamp;
 prior_g public.ta_pattern_gf_punch_days_v616gf%rowtype; prior_exists boolean; prior_json jsonb; next_g public.ta_pattern_gf_punch_days_v616gf%rowtype; next_exists boolean; next_json jsonb; next_hash text; source_at timestamptz; n int; qn int;
 h text; prev2_hash text; next2_hash text; prev_hash text; credit_hash text; log_hash text; plan_hash text;
 aw public.attendance_workday%rowtype;c public.ta_attendance_calculations%rowtype;
 paid numeric;reg numeric;ot numeric;late numeric;early numeric;expected_status text;v jsonb;report jsonb;err text;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR nullif(e,'') IS NULL OR d IS NULL OR p_batch IS NULL OR d<greatest(date'2026-12-02',today-62) OR t<d+1+time'21:00' OR d>today-1 THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF ta_uta_prod_private.assert_baseline_r1()<>14 OR EXISTS(SELECT 1 FROM (VALUES
 ('public._ta_pattern_ge_neighbor_hash_v616ge(text,date)','6feed5eb5bde25e6f67b065ed8cd37c4'),
 ('public._ta_pattern_gf_punch_capture_v616gf()','9cb005eb1433e35a60bd518eb47b7049'),
 ('public._ta_pattern_gf_punch_enqueue_v616gf(text,date)','b43ea1719ba8908e0a69c3ce327a8927'),
 ('public._ta_pattern_gf_punch_step_v616gf()','793d5d33af12bfa769ce2c942f855719'),
 ('public._ta_rebuild_recalculate_schedule_v616ba(date,date,text[])','632a1a818928284ef31c0ee36d8bb4a7'),
 ('public._ta_resolve_effective_normal_shift_v61476(text,date)','11736f48874be26f99317aea947ed7ba'),
 ('public._ta_missing_punch_hold_r28b(text,date)','101beae960cca0340bbe00c03a2b4e18'),
 ('public._ta_expected_workday_v61448(text,date)','5d718ffd213d85d70927a5eeb011ab2a'),
 ('public._ta_previous_cross_midnight_context_v61450(text,date)','94fa25e4a31283a20129c79f0555efb5'),
 ('ta_uta_prod_private.business_snapshot_r46(text,date)','bfa6280fb1cad12863dd6fe5a7e32610'),
 ('ta_uta_prod_private.export_evidence_r1(date)','1f698b01751ce6231093b8fa147970b9'),
 ('ta_uta_prod_private.csv_protected_r90(text,date)','7fbe747fcb4efd544cba721dbf99367e'),
 ('public.ta_import_time_csv_chunk_r90(uuid,jsonb)','305bebdbded12ef08c1a151f9513ea3f'),
 ('public.ta_finish_time_csv_import_r90(uuid)','b4f727b30532cfd4051f56aa11df82a0')
 ) x(sig,hash) WHERE md5(pg_get_functiondef(to_regprocedure(x.sig))) IS DISTINCT FROM x.hash) THEN RETURN jsonb_build_object('status','STOP_R140_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND enabled)
 OR NOT EXISTS(SELECT 1 FROM public.ta_texttime_auto_control_v616gm06b WHERE id=1 AND is_enabled AND arm_mode='LIVE') OR NOT EXISTS(SELECT 1 FROM public.ta_texttime_settings_v616gm02 WHERE singleton AND auto_apply_enabled)
 OR t::time BETWEEN time'20:45' AND time'21:40'
 OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING')
 OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED'))
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND daily_limit-day_handled>=100)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND max_total_steps-handled_steps>=100)
 THEN RETURN jsonb_build_object('status','YIELD_GATE');END IF;
 LOCK TABLE public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.r149_night_in_audit IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 LOCK TABLE public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,ta_uta_prod_private.r90_csv_endpoint_receipts,ta_uta_prod_private.r90_csv_finish_receipts,public.ta_time_csv_import_batches,public.ta_time_correction_requests IN SHARE MODE NOWAIT;
 IF NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',d)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today)
 OR EXISTS(SELECT 1 FROM generate_series(-1,1) g(i) WHERE public._ta_missing_punch_hold_r28b(e,d+i) IS DISTINCT FROM true)
 OR public._ta_expected_workday_v61448(e,d) IS DISTINCT FROM 1
 OR NOT coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d)->>'configured')::boolean,false) OR NOT coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d)->>'allowed')::boolean,false)
 THEN RETURN jsonb_build_object('status','HOLD_PERIOD_OR_EXPECTED');END IF;
 SELECT * INTO z FROM public._ta_resolve_effective_normal_shift_v61476(e,d);
 IF NOT FOUND OR z.is_workday IS DISTINCT FROM true OR z.is_night_shift IS DISTINCT FROM true OR z.effective_shift_code NOT IN('S134','S135') OR z.shift_start_time IS DISTINCT FROM time'19:30' OR z.shift_end_time IS DISTINCT FROM (CASE WHEN z.effective_shift_code='S135' THEN time'04:30' ELSE time'05:00' END) THEN RETURN jsonb_build_object('status','HOLD_SHIFT');END IF;
 ps:=d+z.shift_start_time;pe:=d+1+z.shift_end_time;
 SELECT * INTO prevz FROM public._ta_resolve_effective_normal_shift_v61476(e,d-1);
 IF NOT FOUND OR prevz.is_night_shift IS DISTINCT FROM true OR prevz.shift_start_time IS DISTINCT FROM time'19:30' OR prevz.shift_end_time IS NULL OR prevz.shift_end_time NOT IN(time'04:30',time'05:00') THEN RETURN jsonb_build_object('status','HOLD_PREVIOUS_OWNERSHIP');END IF;
 SELECT * INTO nextz FROM public._ta_resolve_effective_normal_shift_v61476(e,d+1);
 IF NOT FOUND OR nextz.is_night_shift IS DISTINCT FROM true OR nextz.shift_start_time IS DISTINCT FROM time'19:30' OR nextz.shift_end_time IS NULL OR nextz.shift_end_time NOT IN(time'04:30',time'05:00') THEN RETURN jsonb_build_object('status','HOLD_NEXT_OWNERSHIP');END IF;
 IF (SELECT count(*) FROM public.employees x WHERE public.normalize_emp_code(x."EmployeeId")=e AND x.start_date<=d-1 AND coalesce(x.resign_date,'infinity')>=d+1)<>1
 OR EXISTS(SELECT 1 FROM generate_series(-1,1) g(i) WHERE public._ta_is_employee_suspended_v616az(e,d+i) IS DISTINCT FROM false)
 OR (SELECT count(*) FROM public.ta_resolve_employee_work_pattern_v651(e,d) p WHERE p.break_minutes=60 AND p.standard_work_minutes IN(480,510))<>1
 OR EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_attendance_certifications WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_time_correction_requests WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_portal_partial_leave_overlays_v61511 WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1 AND is_active)
 OR EXISTS(SELECT 1 FROM public.ta_leave_requests l JOIN public.ta_leave_request_days ld ON ld.request_id=l.id WHERE l.emp_code=e AND ld.leave_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1 AND (locked_at IS NOT NULL OR confirmed_at IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1 AND (certificate_id IS NOT NULL OR time_correction_request_id IS NOT NULL OR leave_request_id IS NOT NULL OR coalesce(leave_units,0)>0))
 OR EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 AND dispatched_at IS NULL)
 OR EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE emp_code=e AND earned_from_date=d)
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts WHERE emp_code=e AND punch_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM ta_uta_private.raw_rows_v1 x WHERE x.source_kind<>'TEXTTIME' AND x.rejection_reason IS NULL AND x.normalized_punch->>'emp'=e AND (x.normalized_punch->>'stamp')::timestamp::date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 AND (status<>'PROCESSED' OR processed_source_at IS NULL OR processed_source_at<last_source_at))
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r149_night_in_audit WHERE batch_id=p_batch AND emp_code=e AND work_date=d AND status='VERIFIED')
 THEN RETURN jsonb_build_object('status','HOLD_PROTECTED_CONTEXT');END IF;
 IF EXISTS(SELECT 1 FROM public.ta_daily_work_plans p WHERE p.emp_code=e AND p.work_date BETWEEN d-1 AND d+1 AND p.status<>'CANCELLED' AND (p.status IS DISTINCT FROM 'CONFIRMED' OR p.template_code NOT IN('ST5','ST6') OR p.calculation_note IS DISTINCT FROM 'V6.14.4 NORMAL' OR p.day_override_type IS NOT NULL OR p.custom_segments IS NOT NULL OR p.customer_window_start IS NOT NULL OR p.customer_window_end IS NOT NULL OR p.source_leave_request_id IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.shift_calendar WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 GROUP BY work_date HAVING count(*)>1)
 THEN RETURN jsonb_build_object('status','HOLD_SPECIAL_PLAN');END IF;
 -- Allow an absent target or a precisely neutral blank target, not a certified/decided or partial result.
 IF EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date=d) THEN
  IF (SELECT count(*) FROM public.attendance_workday a JOIN public.ta_attendance_calculations pc USING(emp_code,work_date) WHERE a.emp_code=e AND a.work_date=d AND a.first_in IS NULL AND a.last_out IS NULL AND a.actual_in_at IS NULL AND a.actual_out_at IS NULL AND a.source_in_date IS NULL AND a.source_out_date IS NULL AND pc.expected_day=1 AND pc.day_type='WORKDAY' AND pc.calculation_status='COVERAGE_UNKNOWN' AND pc.paid_work_minutes=0 AND pc.payable_minutes=0 AND pc.actual_elapsed_minutes=0 AND pc.absence_minutes=0 AND pc.absence_reason IS NULL AND pc.segment_count=1 AND pc.planned_start_at=ps AND pc.planned_end_at=pe)<>1
  OR (SELECT count(*) FROM public.ta_attendance_segment_results s WHERE s.emp_code=e AND s.work_date=d AND s.segment_type='WORK' AND s.actual_start_at IS NULL AND s.actual_end_at IS NULL AND s.actual_overlap_minutes=0)<>1
  OR (SELECT count(*) FROM public.ta_attendance_segment_results WHERE emp_code=e AND work_date=d)<>1
  THEN RETURN jsonb_build_object('status','HOLD_TARGET_NOT_NEUTRAL');END IF;
 ELSIF EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d) OR EXISTS(SELECT 1 FROM public.ta_attendance_segment_results WHERE emp_code=e AND work_date=d) THEN RETURN jsonb_build_object('status','HOLD_ORPHAN_TARGET');END IF;
 SELECT count(*) n,min(r.punch_date+r.punch_time) ci,max(r.punch_date+r.punch_time) co,(array_agg(r.id ORDER BY r.punch_date,r.punch_time,r.id))[1] i,(array_agg(r.id ORDER BY r.punch_date,r.punch_time,r.id))[2] o,(array_agg(r.batch_id::text ORDER BY r.punch_date,r.punch_time,r.id))[1] ib,(array_agg(r.batch_id::text ORDER BY r.punch_date,r.punch_time,r.id))[2] ob INTO k
 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date+r.punch_time BETWEEN ps-interval'6 hours' AND pe+interval'8 hours';
 ci:=k.ci;co:=NULL;
 IF k.n<>1 OR ci IS NULL OR ci NOT BETWEEN ps-interval'3 hours' AND ps+interval'3 hours' OR ci::date<>d THEN RETURN jsonb_build_object('status','HOLD_RAW_WINDOW');END IF;
 src:=ta_uta_prod_private.export_evidence_r1(d);src2:=ta_uta_prod_private.export_evidence_r1(d+1);
 IF src->>'exact_copy_match' IS DISTINCT FROM 'true' OR src->>'metadata_match' IS DISTINCT FROM 'true' OR (src->>'raw_mismatches')::int IS DISTINCT FROM 0 OR (src->>'normalized_mismatches')::int IS DISTINCT FROM 0
 OR src2->>'exact_copy_match' IS DISTINCT FROM 'true' OR src2->>'metadata_match' IS DISTINCT FROM 'true' OR (src2->>'raw_mismatches')::int IS DISTINCT FROM 0 OR (src2->>'normalized_mismatches')::int IS DISTINCT FROM 0
 OR src2->>'batch_id' IS DISTINCT FROM p_batch::text OR k.ib IS NULL OR k.ib NOT IN(src->>'batch_id',src2->>'batch_id')
 OR (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(d,d+1))<>2
 OR (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.id=k.i AND r.parse_status='VALID' AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=r.punch_date+r.punch_time)<>1 THEN RETURN jsonb_build_object('status','HOLD_SOURCE_EVIDENCE');END IF;
 IF EXISTS(SELECT 1 FROM public.time_logs x WHERE x.emp_code=e AND (x.inout_date=d OR x.inout_date+x.inout_time BETWEEN ps-interval'6 hours' AND pe+interval'8 hours'))
 OR EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date IN(d-2,d-1,d+1,d+2) AND (a.source_in_date+a.first_in=ci OR a.source_out_date+a.last_out=ci OR a.actual_in_at=ci OR a.actual_out_at=ci OR (a.first_in IS NULL)<>(a.last_out IS NULL)))
 OR EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(e,d) x WHERE x.previous_owned_until_at>=ci)
 THEN RETURN jsonb_build_object('status','HOLD_OWNERSHIP');END IF;
 SELECT * INTO prior_g FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d-1 FOR UPDATE NOWAIT;
 prior_exists:=FOUND;prior_json:=CASE WHEN prior_exists THEN to_jsonb(prior_g) ELSE NULL END;
 SELECT * INTO next_g FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d+1 FOR UPDATE NOWAIT;
 next_exists:=FOUND;next_json:=CASE WHEN next_exists THEN to_jsonb(next_g) ELSE NULL END;
 h:=public._ta_pattern_ge_neighbor_hash_v616ge(e,d);
 prev_hash:=md5((ta_uta_prod_private.business_snapshot_r46(e,d-1))::text);next_hash:=md5((ta_uta_prod_private.business_snapshot_r46(e,d+1))::text);
 prev2_hash:=md5(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text);
 next2_hash:=md5(ta_uta_prod_private.business_snapshot_r46(e,d+2)::text);
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO credit_hash FROM public.ta_comp_off_credits x;
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO log_hash FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date BETWEEN d-2 AND d+2 AND x.inout_date<>d;
 SELECT md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')) INTO plan_hash;
 paid:=0; ot:=0;reg:=0;expected_status:='COVERAGE_UNKNOWN';
 BEGIN
  INSERT INTO public.time_logs(emp_code,inout_date,inout_time,inout_mode,verify_mode,reader_name,remarks,source_sheet,source_file,source_row_no,raw_data,source_hash)
  SELECT e,r.punch_date,r.punch_time,'IN','TEXTTIME_R149','TEXTTIME_EMAIL','Verified lone overnight IN','TEXTTIME','TEXTTIME_R149_NIGHT_IN',r.line_no,jsonb_build_object('intake_version','R149_NIGHT_IN','batch_id',r.batch_id,'raw_punch_id',r.id,'work_date',d,'source_coverage_verified',false),'TEXTTIME_R149:'||md5(e||'|'||d||'|'||r.id)
  FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.id=k.i AND r.parse_status='VALID';
  GET DIAGNOSTICS n=ROW_COUNT;IF n<>1 THEN RAISE EXCEPTION 'R149_INSERT_SCOPE';END IF;
  SELECT count(*) INTO qn FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date IN(d-1,d,d+1) AND status='PENDING' AND last_source_at>=statement_timestamp();
  IF qn<>2 THEN RAISE EXCEPTION 'R149_QUEUE_SCOPE';END IF;
  SELECT last_source_at INTO STRICT source_at FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d AND status='PENDING';
  IF prior_exists THEN UPDATE public.ta_pattern_gf_punch_days_v616gf SET event_count=prior_g.event_count,last_source_at=prior_g.last_source_at,processed_source_at=prior_g.processed_source_at,status=prior_g.status,last_error=prior_g.last_error,updated_at=prior_g.updated_at WHERE emp_code=e AND work_date=d-1 AND status='PENDING' AND event_count=prior_g.event_count+1 AND last_source_at>=statement_timestamp();
  ELSE DELETE FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d-1 AND status='PENDING' AND event_count=1 AND processed_source_at IS NULL AND last_source_at>=statement_timestamp();END IF;
  GET DIAGNOSTICS n=ROW_COUNT;IF n<>1 THEN RAISE EXCEPTION 'R140_PREVIOUS_QUEUE';END IF;
  v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,ARRAY[e]);
  SELECT * INTO STRICT aw FROM public.attendance_workday WHERE emp_code=e AND work_date=d;
  SELECT * INTO STRICT c FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d;
  IF v->>'recalculated' IS DISTINCT FROM 'true' OR v->>'attendance_workday_rebuilt' IS DISTINCT FROM 'true'
  OR aw.source_in_date+aw.first_in IS DISTINCT FROM ci OR aw.last_out IS NOT NULL OR aw.actual_out_at IS NOT NULL OR aw.source_out_date IS NOT NULL OR aw.is_night_shift IS DISTINCT FROM true OR aw.expected_day IS DISTINCT FROM 1 OR aw.locked_at IS NOT NULL OR aw.confirmed_at IS NOT NULL
  OR c.expected_day IS DISTINCT FROM 1 OR c.day_type IS DISTINCT FROM 'WORKDAY' OR c.planned_start_at IS DISTINCT FROM ps OR c.planned_end_at IS DISTINCT FROM pe OR c.calculation_status IS DISTINCT FROM expected_status OR c.paid_work_minutes IS DISTINCT FROM paid
  OR c.regular_minutes IS DISTINCT FROM 0 OR c.overtime_minutes IS DISTINCT FROM 0 OR c.payable_minutes IS DISTINCT FROM 0 OR c.absence_minutes IS DISTINCT FROM 0 OR c.absence_reason IS NOT NULL OR c.offday_work_minutes IS DISTINCT FROM 0 OR c.comp_off_earned IS DISTINCT FROM false
  OR c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL OR c.leave_request_id IS NOT NULL
  OR NOT EXISTS(SELECT 1 FROM public.ta_attendance_segment_results s WHERE s.emp_code=e AND s.work_date=d AND s.segment_type='WORK' AND s.actual_end_at IS NULL)
  OR NOT EXISTS(SELECT 1 FROM public.ta_attendance_detail_view a WHERE a.emp_code=e AND a.work_date=d AND a.first_in=ci::time AND a.last_out IS NULL)
  OR public._ta_pattern_ge_neighbor_hash_v616ge(e,d) IS DISTINCT FROM h
  OR md5((ta_uta_prod_private.business_snapshot_r46(e,d-1))::text) IS DISTINCT FROM prev_hash OR md5((ta_uta_prod_private.business_snapshot_r46(e,d+1))::text) IS DISTINCT FROM next_hash OR md5(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text) IS DISTINCT FROM prev2_hash OR md5(ta_uta_prod_private.business_snapshot_r46(e,d+2)::text) IS DISTINCT FROM next2_hash
  OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x) IS DISTINCT FROM credit_hash
  OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date BETWEEN d-2 AND d+2 AND x.inout_date<>d) IS DISTINCT FROM log_hash
  OR md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')) IS DISTINCT FROM plan_hash
  OR (SELECT to_jsonb(x) FROM public.ta_pattern_gf_punch_days_v616gf x WHERE x.emp_code=e AND x.work_date=d-1) IS DISTINCT FROM prior_json OR (SELECT to_jsonb(x) FROM public.ta_pattern_gf_punch_days_v616gf x WHERE x.emp_code=e AND x.work_date=d+1) IS DISTINCT FROM next_json
  THEN RAISE EXCEPTION 'R140_CANONICAL_PARITY status:%/% paid:%/% regular:%/% ot:%/% neighbor:%',expected_status,c.calculation_status,paid,c.paid_work_minutes,reg,c.regular_minutes,ot,c.overtime_minutes,public._ta_pattern_ge_neighbor_hash_v616ge(e,d)=h;END IF;
  UPDATE public.ta_pattern_gf_punch_days_v616gf SET status='PROCESSED',processed_source_at=source_at,updated_at=clock_timestamp()
   WHERE emp_code=e AND work_date=d AND status='PENDING' AND last_source_at=source_at;
  IF NOT FOUND THEN RAISE EXCEPTION 'R140_TARGET_QUEUE_CHANGED';END IF;
  report:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ROLLED_BACK' ELSE 'COMMITTED' END,'batch_id',p_batch,'in_batch_id',k.ib,'next_batch_id',p_batch,'planned_start',ps,'planned_end',pe,'work_date',d,'in',ci,'out',co,'raw_in_id',k.i,'paid',paid,'regular',reg,'ot',ot,'calculation_status',c.calculation_status,'previous_queue_existed',prior_exists,'previous_queue_unchanged',true,'next_queue_unchanged',true,'next_snapshot_hash',next_hash,'previous_snapshot_hash',prev_hash,'neighbor_unchanged',true,'schedule_unchanged',true,'credits_unchanged',true,'source_exports_verified',true,'target_verified',true,'source_coverage_verified',false,'finalization_authorized',false);
  INSERT INTO ta_uta_prod_private.r149_night_in_audit(batch_id,emp_code,work_date,status,detail) VALUES(p_batch,e,d,'VERIFIED',report)
   ON CONFLICT(batch_id,emp_code,work_date) DO UPDATE SET status=excluded.status,detail=excluded.detail,attempted_at=clock_timestamp() WHERE r149_night_in_audit.status='HOLD';
  IF NOT FOUND THEN RAISE EXCEPTION 'R149_AUDIT_CONFLICT';END IF;
  IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.preview_email_evaluation_r91h(d,d,ARRAY[e]) x WHERE x.emp_code=e AND x.work_date=d AND x.evaluation='PRELIMINARY_MISSING_OUT') THEN RAISE EXCEPTION 'R149_LATEST_EVALUATION_PARITY';END IF;
  IF p_preview THEN RAISE EXCEPTION USING ERRCODE='ZX140',MESSAGE='PREVIEW';END IF;
  RETURN report;
 EXCEPTION WHEN SQLSTATE 'ZX140' THEN RETURN report;
 WHEN OTHERS THEN GET STACKED DIAGNOSTICS err=MESSAGE_TEXT;RETURN jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,250),'sqlstate',SQLSTATE);
 END;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.apply_night_single_in_r149(text,date,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;

CREATE TABLE ta_uta_prod_private.r149_night_in_state(batch_id uuid NOT NULL,work_date date NOT NULL,detail jsonb NOT NULL,last_scan_at timestamptz NOT NULL DEFAULT clock_timestamp(),next_scan_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(batch_id,work_date));
ALTER TABLE ta_uta_prod_private.r149_night_in_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE ta_uta_prod_private.r149_night_in_state FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.night_single_in_scope_r149(p_day date,p_batch uuid) RETURNS TABLE(emp_code text,stamp timestamp without time zone,actionable boolean) LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $fn$
WITH v AS MATERIALIZED(SELECT * FROM ta_uta_prod_private.r93_verified_exports(p_day,p_day+1)), raw AS MATERIALIZED(
 SELECT public.normalize_emp_code(r.emp_code) e,r.punch_date+r.punch_time ts FROM public.ta_texttime_raw_punches_v616gm02 r JOIN v ON v.batch=r.batch_id WHERE r.parse_status='VALID' AND r.punch_date BETWEEN p_day AND p_day+1 AND r.punch_date+r.punch_time BETWEEN p_day+time'13:30' AND p_day+1+time'13:00'
), potential AS MATERIALIZED(
 SELECT e,min(ts) ci FROM raw GROUP BY e HAVING count(*)=1 AND min(ts) BETWEEN p_day+time'16:30' AND p_day+time'22:30'
), missing AS MATERIALIZED(
 SELECT r.* FROM potential r LEFT JOIN public.attendance_workday a ON a.emp_code=r.e AND a.work_date=p_day LEFT JOIN public.ta_attendance_calculations c ON c.emp_code=r.e AND c.work_date=p_day
 WHERE (a.emp_code IS NULL OR a.first_in IS NULL AND a.last_out IS NULL AND a.confirmed_at IS NULL AND a.locked_at IS NULL AND c.calculation_status='COVERAGE_UNKNOWN') AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=r.e AND l.inout_date=p_day)
)
SELECT m.e,m.ci,NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r149_night_in_audit a WHERE a.batch_id=p_batch AND a.emp_code=m.e AND a.work_date=p_day AND (a.status='VERIFIED' OR a.attempted_at>statement_timestamp()-interval'2 hours'))
FROM missing m CROSS JOIN LATERAL public._ta_resolve_effective_normal_shift_v61476(m.e,p_day) z
WHERE current_user='postgres' AND z.is_night_shift AND z.is_workday AND z.effective_shift_code IN('S134','S135') AND z.shift_start_time=time'19:30' AND z.shift_end_time IN(time'04:30',time'05:00') AND public._ta_expected_workday_v61448(m.e,p_day)=1;
$fn$;
CREATE FUNCTION ta_uta_prod_private.run_night_single_in_r149(p_day date,p_batch uuid,p_preview boolean DEFAULT true) RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE t timestamptz:=clock_timestamp();today date:=(t AT TIME ZONE 'Asia/Bangkok')::date;k record;v jsonb;route text;routes jsonb:='{}';n int:=0;ok int:=0;pending int;actionable int;report jsonb;x jsonb;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR p_day IS NULL OR p_batch IS NULL OR p_day<greatest(date'2026-12-02',today-62) OR p_day>=today OR (t AT TIME ZONE 'Asia/Bangkok')<p_day+1+time'21:00' THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_night_single_in_r149(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'c427ea065a64d42ef73093f7572ea4e4' OR md5(pg_get_functiondef('ta_uta_prod_private.approved_night_in_evaluation_r127(text,date,timestamp,timestamp,time,time)'::regprocedure)) IS DISTINCT FROM '60ee791de95e8577d598fce1fdb6c32b' THEN RETURN jsonb_build_object('status','STOP_R149_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(p_day,p_day+1))<>2 OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r93_verified_exports(p_day+1,p_day+1) v WHERE v.batch=p_batch) OR NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',p_day)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today) THEN RETURN jsonb_build_object('status','HOLD_EXPORT_OR_PERIOD');END IF;
 IF (t AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED')) OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN jsonb_build_object('status','YIELD_IMPORT_PRIORITY');END IF;
 FOR k IN SELECT * FROM ta_uta_prod_private.night_single_in_scope_r149(p_day,p_batch) s WHERE s.actionable ORDER BY s.emp_code LIMIT 6 LOOP
 EXIT WHEN n>0 AND clock_timestamp()-t>interval'14 seconds';
 v:=ta_uta_prod_private.apply_night_single_in_r149(k.emp_code,p_day,p_batch,p_preview);route:=v->>'status';n:=n+1;routes:=jsonb_set(routes,array[route],to_jsonb(coalesce((routes->>route)::int,0)+1),true);
 IF route IN('COMMITTED','PREVIEW_ROLLED_BACK') THEN ok:=ok+1;ELSIF route IN('BUSY_NO_CHANGES','YIELD_GATE','STOP_R140_BASELINE') THEN EXIT;
 ELSIF NOT p_preview AND route LIKE 'HOLD%' THEN INSERT INTO ta_uta_prod_private.r149_night_in_audit(batch_id,emp_code,work_date,status,detail) VALUES(p_batch,k.emp_code,p_day,'HOLD',v) ON CONFLICT(batch_id,emp_code,work_date) DO UPDATE SET detail=excluded.detail,attempted_at=clock_timestamp() WHERE r149_night_in_audit.status='HOLD';END IF;
 END LOOP;
 SELECT count(*),count(*) FILTER(WHERE s.actionable) INTO pending,actionable FROM ta_uta_prod_private.night_single_in_scope_r149(p_day,p_batch) s;
 IF NOT p_preview AND ok>0 AND clock_timestamp()-t<interval'19 seconds' THEN x:=ta_uta_prod_private.refresh_latest_email_evaluation_r95(p_day);END IF;
 report:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ONLY' WHEN actionable>0 THEN 'PROCESSING_NIGHT_SINGLE_IN' WHEN pending>0 THEN 'NIGHT_SINGLE_IN_REVIEW' ELSE 'NIGHT_SINGLE_IN_SCOPE_CHECKED' END,'batch_id',p_batch,'work_date',p_day,'pending',pending,'actionable',actionable,'last_tick_attempted',n,'last_tick_verified',ok,'routes',routes,'latest_evaluation_refresh',x,'full_attendance_completion_verified',false);
 IF NOT p_preview THEN INSERT INTO ta_uta_prod_private.r149_night_in_state(batch_id,work_date,detail,last_scan_at,next_scan_at) VALUES(p_batch,p_day,report,clock_timestamp(),clock_timestamp()+CASE WHEN actionable>0 THEN interval'0 seconds' ELSE interval'30 minutes' END) ON CONFLICT(batch_id,work_date) DO UPDATE SET detail=excluded.detail,last_scan_at=excluded.last_scan_at,next_scan_at=excluded.next_scan_at;END IF;
 RETURN report;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$fn$;
CREATE FUNCTION ta_uta_prod_private.tick_night_r149() RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE t timestamptz:=clock_timestamp();today date:=(t AT TIME ZONE 'Asia/Bangkok')::date;k record;r jsonb;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R149_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_night_r147()'::regprocedure)) IS DISTINCT FROM '7b5e8fd18fa944c2e36d5b5d4c6c0c17' THEN RETURN jsonb_build_object('status','STOP_R149_BASELINE');END IF;
 IF extract(minute FROM t AT TIME ZONE 'Asia/Bangkok')::int%20=0 THEN RETURN ta_uta_prod_private.tick_night_r147();END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF (t AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED')) OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN jsonb_build_object('status','YIELD_IMPORT_PRIORITY');END IF;
 WITH v AS MATERIALIZED(SELECT * FROM ta_uta_prod_private.r93_verified_exports(greatest(date'2026-12-02',today-62),today)) SELECT v.batch,v.export_day-1 work_date INTO k FROM v JOIN v prev ON prev.export_day=v.export_day-1 JOIN public.ta_system_periods p ON p.period_month=date_trunc('month',v.export_day-1)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today LEFT JOIN ta_uta_prod_private.r149_night_in_state s ON s.batch_id=v.batch AND s.work_date=v.export_day-1
 WHERE v.export_day-1>=date'2026-12-02' AND (s.batch_id IS NULL OR s.next_scan_at<=clock_timestamp()) ORDER BY CASE WHEN v.export_day>=today-2 AND (s.last_scan_at IS NULL OR s.last_scan_at<clock_timestamp()-interval'90 minutes') AND (s.batch_id IS NULL OR coalesce((s.detail->>'actionable')::int,0)>0) THEN 0 ELSE 1 END,coalesce(s.last_scan_at,'-infinity'::timestamptz),v.export_day DESC LIMIT 1;
 IF NOT FOUND THEN RETURN ta_uta_prod_private.tick_night_r147();END IF;
 r:=ta_uta_prod_private.run_night_single_in_r149(k.work_date,k.batch,false);
 IF (r->>'status'='NIGHT_SINGLE_IN_SCOPE_CHECKED' OR r->>'status'='NIGHT_SINGLE_IN_REVIEW') AND coalesce((r->>'last_tick_attempted')::int,0)=0 AND clock_timestamp()-t<interval'5 seconds' THEN RETURN r||jsonb_build_object('r147_night_pair',ta_uta_prod_private.tick_night_r147());END IF;
 RETURN r;
END $fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.night_single_in_scope_r149(date,uuid),ta_uta_prod_private.run_night_single_in_r149(date,uuid,boolean),ta_uta_prod_private.tick_night_r149() FROM PUBLIC,anon,authenticated,service_role;

DO $guard$ DECLARE j record;BEGIN
 SELECT * INTO STRICT j FROM cron.job WHERE jobid=21;
 IF NOT j.active OR j.command<>'SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT pg_sleep(12); SELECT ta_uta_prod_private.tick_night_r147();' OR j.schedule<>'0,10,20,30,40,50 * * * *' THEN RAISE EXCEPTION 'R149_CRON_BASELINE';END IF;
 IF (SELECT count(*) FROM ta_uta_prod_private.r149_night_in_audit WHERE status='VERIFIED')<5 OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r149_night_in_state WHERE (detail->>'last_tick_verified')::int>0 AND detail->'latest_evaluation_refresh'->>'status'='SNAPSHOT_REFRESHED') THEN RAISE EXCEPTION 'R149_TEST_REQUIRED';END IF;
 PERFORM cron.alter_job(21,command:='SET statement_timeout=''40s''; SET lock_timeout=''1s''; SELECT pg_sleep(12); SELECT ta_uta_prod_private.tick_night_r149();');
END $guard$;