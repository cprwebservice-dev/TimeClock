-- R154 stage 1: preserve the established R145 OUT hook, queue scope and canonical checks.
-- New guarded writer accepts only two exact, same-export raw punches: one OUT inside the capture
-- window and one early outside the IN window. Keep the excluded raw unchanged. No new cron yet.
DO $guard$ BEGIN
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_mature_single_out_r145(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'e087b980e4790ac5e57c11eb56f385f9'
 OR md5(pg_get_functiondef('ta_uta_prod_private.approved_single_window_evaluation_r122d(text,date,timestamp,timestamp,time,time)'::regprocedure)) IS DISTINCT FROM 'c4bc4c8e8b87f077cb43919d13b752fc'
 OR md5(pg_get_functiondef('ta_uta_prod_private.preview_email_evaluation_r91h(date,date,text[])'::regprocedure)) IS DISTINCT FROM '0f1acdd580acc5d9b482b370afcbb65d'
 THEN RAISE EXCEPTION 'R154_BASELINE_CHANGED'; END IF;
END $guard$;
CREATE FUNCTION ta_uta_prod_private.outside_early_out_evidence_r154(e text,d date,ps timestamp,pe timestamp,p_batch uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $r154$
WITH raw AS MATERIALIZED (
 SELECT r.id,r.batch_id,r.punch_date+r.punch_time ts,r.punch_at
 FROM public.ta_texttime_raw_punches_v616gm02 r
 WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date=d
), selected AS (
 SELECT * FROM raw WHERE ts BETWEEN pe-interval'3 hours' AND pe+interval'3 hours'
), excluded AS (
 SELECT * FROM raw WHERE ts>=ps-interval'6 hours' AND ts<ps-interval'3 hours'
)
SELECT jsonb_build_object('raw_out_id',s.id,'out_stamp',s.ts,'excluded_raw_id',x.id,'excluded_stamp',x.ts,'batch_id',p_batch,'excluded_reason','OUTSIDE_3H_START_WINDOW')
FROM selected s CROSS JOIN excluded x
WHERE current_user='postgres' AND ps=d+time'08:30' AND pe IN(d+time'17:30',d+time'18:00')
AND (SELECT count(*) FROM raw)=2 AND (SELECT count(*) FROM selected)=1 AND (SELECT count(*) FROM excluded)=1 AND s.id<>x.id
AND s.batch_id=p_batch AND x.batch_id=p_batch
AND s.punch_at AT TIME ZONE 'Asia/Bangkok'=s.ts AND x.punch_at AT TIME ZONE 'Asia/Bangkok'=x.ts
AND (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date+r.punch_time BETWEEN ps-interval'6 hours' AND pe+interval'8 hours')=2
AND (SELECT count(*) FROM ta_uta_private.raw_rows_v1 r WHERE r.source_kind='TEXTTIME' AND r.batch_id=p_batch AND r.rejection_reason IS NULL AND r.normalized_punch->>'emp'=e AND r.normalized_punch->>'direction'='UNKNOWN' AND (r.normalized_punch->>'stamp')::timestamp IN(s.ts,x.ts))=2
AND (SELECT count(*) FROM ta_uta_private.raw_rows_v1 r WHERE r.source_kind='TEXTTIME' AND r.rejection_reason IS NULL AND r.normalized_punch->>'emp'=e AND (r.normalized_punch->>'stamp')::timestamp BETWEEN ps-interval'6 hours' AND pe+interval'8 hours')=2
AND NOT EXISTS(SELECT 1 FROM ta_uta_private.raw_rows_v1 r WHERE r.rejection_reason IS NULL AND r.normalized_punch->>'emp'=e AND (r.normalized_punch->>'stamp')::timestamp BETWEEN ps-interval'6 hours' AND pe+interval'8 hours' AND (r.source_kind IS DISTINCT FROM 'TEXTTIME' OR r.batch_id IS DISTINCT FROM p_batch OR (r.normalized_punch->>'stamp')::timestamp NOT IN(s.ts,x.ts)))
AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date BETWEEN d-2 AND d+2 AND ((a.work_date<>d AND (a.source_in_date+a.first_in IN(s.ts,x.ts) OR a.source_out_date+a.last_out IN(s.ts,x.ts) OR a.actual_in_at IN(s.ts,x.ts) OR a.actual_out_at IN(s.ts,x.ts))) OR (a.work_date=d AND (a.source_in_date+a.first_in=x.ts OR a.source_out_date+a.last_out=x.ts OR a.actual_in_at=x.ts OR a.actual_out_at=x.ts))))
AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=e AND l.inout_date+l.inout_time=x.ts)
AND NOT EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(e,d) y WHERE y.previous_cross_midnight OR y.previous_owned_until_at>=x.ts)
$r154$;
CREATE FUNCTION ta_uta_prod_private.approved_outside_early_out_r154(e text,d date,ps timestamp,pe timestamp,fi time,lo time)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $r154$
SELECT current_user='postgres' AND fi IS NULL AND lo IS NOT NULL AND EXISTS(
 SELECT 1 FROM ta_uta_prod_private.r145_single_out_audit a
 WHERE a.emp_code=e AND a.work_date=d AND a.status='VERIFIED' AND a.detail->>'r154_outside_early'='true'
 AND d+lo IS NOT DISTINCT FROM (a.detail->'r154_evidence'->>'out_stamp')::timestamp
 AND ta_uta_prod_private.outside_early_out_evidence_r154(e,d,ps,pe,a.batch_id)=a.detail->'r154_evidence'
 AND (SELECT count(*) FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=e AND l.inout_date=d)=1
 AND EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d AND l.normalized_mode='OUT' AND l.inout_date+l.inout_time=d+lo AND l.source_file='TEXTTIME_R145_SINGLE_OUT'
 AND l.raw_data->>'rule_version'='R154_OUTSIDE_EARLY_OUT' AND l.raw_data->>'raw_punch_id'=a.detail->'r154_evidence'->>'raw_out_id'
 AND l.raw_data->>'excluded_raw_punch_id'=a.detail->'r154_evidence'->>'excluded_raw_id' AND l.raw_data->>'batch_id'=a.batch_id::text)
 AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts c WHERE c.emp_code=e AND c.punch_date BETWEEN d-1 AND d+1)
)
$r154$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.approved_single_window_evaluation_r122d(e text, d date, ps timestamp without time zone, pe timestamp without time zone, fi time without time zone, lo time without time zone)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
 SELECT coalesce((SELECT CASE
 WHEN a.detail->'evidence'->>'side'='IN' AND fi IS NOT NULL AND lo IS NULL AND d+fi=(a.detail->'evidence'->>'stamp')::timestamp
 OR a.detail->'evidence'->>'side'='OUT' AND lo IS NOT NULL AND fi IS NULL AND d+lo=(a.detail->'evidence'->>'stamp')::timestamp
 THEN ta_uta_prod_private.single_window_evidence_r122d(e,d,ps,pe)=a.detail->'evidence'
 AND (SELECT count(*) FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d)=1
 AND EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=e AND l.inout_date=d AND l.inout_date+l.inout_time=(a.detail->'evidence'->>'stamp')::timestamp AND l.normalized_mode=a.detail->'evidence'->>'side' AND l.raw_data->>'raw_punch_id'=a.detail->'evidence'->>'raw_id' AND l.raw_data->>'batch_id'=a.detail->'evidence'->>'batch_id' AND l.source_file='TEXTTIME_R64_SINGLE')
 ELSE false END
 FROM ta_uta_prod_private.r46_context_recovery_audit a WHERE current_user='postgres' AND a.emp_code=e AND a.work_date=d AND a.status='VERIFIED' AND a.detail->>'recovery_lane'='R122D_SINGLE_WINDOW' AND a.detail->>'independent_postcheck'='true'),false) OR ta_uta_prod_private.approved_outside_early_out_r154(e,d,ps,pe,fi,lo)
$function$
;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.apply_outside_early_out_r154(p_emp text, p_day date, p_batch uuid, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE e text:=public.normalize_emp_code(p_emp);d date:=p_day;t timestamp:=clock_timestamp() AT TIME ZONE 'Asia/Bangkok';today date:=t::date;
 z record;prevz record;k record;src jsonb; src2 jsonb;ci timestamp;co timestamp;ps timestamp;pe timestamp;
 prior_g public.ta_pattern_gf_punch_days_v616gf%rowtype; prior_exists boolean; prior_json jsonb; source_at timestamptz; n int; qn int;
 h text; prev2_hash text; next2_hash text; prev_hash text; credit_hash text; log_hash text; plan_hash text;
 aw public.attendance_workday%rowtype;c public.ta_attendance_calculations%rowtype;
 ev jsonb; paid numeric;reg numeric;ot numeric;late numeric;early numeric;expected_status text;v jsonb;report jsonb;err text;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR nullif(e,'') IS NULL OR d IS NULL OR p_batch IS NULL OR d<date'2026-12-02' OR d>=today OR t<d+1+time'21:00' THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='public.attendance_workday'::regclass AND tgname='trg_ad_aw_verified_single_out_r145' AND tgenabled='O' AND tgfoid='ta_uta_prod_private.restore_mature_single_out_r145()'::regprocedure) THEN RETURN jsonb_build_object('status','STOP_R145_HOOK');END IF;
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
 ('public.ta_finish_time_csv_import_r90(uuid)','b4f727b30532cfd4051f56aa11df82a0'),
 ('ta_uta_prod_private.preview_email_evaluation_r91h(date,date,text[])','0f1acdd580acc5d9b482b370afcbb65d'),
 ('ta_uta_prod_private.r93_verified_exports(date,date)','e54b4e49eb020a414164c0d99dcbb37a')
 ) x(sig,hash) WHERE md5(pg_get_functiondef(to_regprocedure(x.sig))) IS DISTINCT FROM x.hash) THEN RETURN jsonb_build_object('status','STOP_R145_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r44b4_control WHERE singleton AND enabled)
 OR NOT EXISTS(SELECT 1 FROM public.ta_texttime_auto_control_v616gm06b WHERE id=1 AND is_enabled AND arm_mode='LIVE')
 OR t::time BETWEEN time'20:45' AND time'21:40'
 OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING')
 OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED'))
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND daily_limit-day_handled>=100)
 OR NOT EXISTS(SELECT 1 FROM public.ta_pattern_gf_control_v616gf WHERE id=1 AND is_enabled AND max_total_steps-handled_steps>=100)
 THEN RETURN jsonb_build_object('status','YIELD_GATE');END IF;
 LOCK TABLE public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.r145_single_out_audit,ta_uta_prod_private.r145_out_permits IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 LOCK TABLE public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,ta_uta_prod_private.r90_csv_endpoint_receipts,ta_uta_prod_private.r90_csv_finish_receipts,public.ta_time_csv_import_batches,public.ta_time_correction_requests IN SHARE MODE NOWAIT;
 IF NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',d)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today)
 OR EXISTS(SELECT 1 FROM generate_series(-1,1) g(i) WHERE public._ta_missing_punch_hold_r28b(e,d+i) IS DISTINCT FROM true)
 OR public._ta_expected_workday_v61448(e,d) IS DISTINCT FROM 1
 OR NOT coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d)->>'configured')::boolean,false) OR NOT coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d)->>'allowed')::boolean,false)
 THEN RETURN jsonb_build_object('status','HOLD_PERIOD_OR_EXPECTED');END IF;
 SELECT * INTO z FROM public._ta_resolve_effective_normal_shift_v61476(e,d);
 IF NOT FOUND OR z.is_workday IS DISTINCT FROM true OR z.is_night_shift IS DISTINCT FROM false OR z.effective_shift_code NOT IN('STD','S043') OR z.shift_start_time IS DISTINCT FROM time'08:30' OR z.shift_end_time IS DISTINCT FROM (CASE WHEN z.effective_shift_code='S043' THEN time'17:30' ELSE time'18:00' END) THEN RETURN jsonb_build_object('status','HOLD_SHIFT');END IF;
 ps:=d+z.shift_start_time;pe:=d+z.shift_end_time;
 IF t<pe+interval'3 hours' THEN RETURN jsonb_build_object('status','HOLD_WINDOW_OPEN');END IF;
 SELECT * INTO prevz FROM public._ta_resolve_effective_normal_shift_v61476(e,d-1);
 IF NOT FOUND OR prevz.is_night_shift IS DISTINCT FROM false OR prevz.effective_shift_code NOT IN('STD','S043') OR prevz.shift_start_time IS DISTINCT FROM time'08:30' OR (prevz.shift_end_time IS NULL OR prevz.shift_end_time NOT IN(time'17:30',time'18:00'))
 OR EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(e,d) p WHERE p.previous_cross_midnight)
 THEN RETURN jsonb_build_object('status','HOLD_PREVIOUS_OWNERSHIP');END IF;
 IF (SELECT count(*) FROM public.employees x WHERE public.normalize_emp_code(x."EmployeeId")=e AND x.start_date<=d-1 AND coalesce(x.resign_date,'infinity')>=d)<>1
 OR EXISTS(SELECT 1 FROM generate_series(-1,0) g(i) WHERE public._ta_is_employee_suspended_v616az(e,d+i) IS DISTINCT FROM false)
 OR (SELECT count(*) FROM public.ta_resolve_employee_work_pattern_v651(e,d) p WHERE p.break_minutes=60 AND p.standard_work_minutes IN(480,510))<>1
 OR EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_attendance_certifications WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_time_correction_requests WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_portal_partial_leave_overlays_v61511 WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1 AND is_active)
 OR EXISTS(SELECT 1 FROM public.ta_leave_requests l JOIN public.ta_leave_request_days ld ON ld.request_id=l.id WHERE l.emp_code=e AND ld.leave_date BETWEEN d-1 AND d)
 OR EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1 AND (locked_at IS NOT NULL OR confirmed_at IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date BETWEEN d-2 AND d+1 AND (certificate_id IS NOT NULL OR time_correction_request_id IS NOT NULL OR leave_request_id IS NOT NULL OR coalesce(leave_units,0)>0))
 OR EXISTS(SELECT 1 FROM public.ta_master_schedule_outbox_m02j WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 AND dispatched_at IS NULL)
 OR EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE emp_code=e AND earned_from_date=d)
 OR EXISTS(SELECT 1 FROM public.time_logs WHERE emp_code=e AND inout_date=d)
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts WHERE emp_code=e AND punch_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM ta_uta_private.raw_rows_v1 x WHERE x.source_kind<>'TEXTTIME' AND x.rejection_reason IS NULL AND x.normalized_punch->>'emp'=e AND (x.normalized_punch->>'stamp')::timestamp::date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 AND (status<>'PROCESSED' OR processed_source_at IS NULL OR processed_source_at<last_source_at))
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r145_single_out_audit WHERE batch_id=p_batch AND emp_code=e AND work_date=d AND status='VERIFIED')
 THEN RETURN jsonb_build_object('status','HOLD_PROTECTED_CONTEXT');END IF;
 IF EXISTS(SELECT 1 FROM public.ta_daily_work_plans p WHERE p.emp_code=e AND p.work_date BETWEEN d-1 AND d+1 AND p.status<>'CANCELLED' AND (p.status IS DISTINCT FROM 'CONFIRMED' OR p.template_code NOT IN('ST5','ST6','SINGLE_0830','SINGLE_0830_1730','SINGLE_0830_1800') OR p.calculation_note IS DISTINCT FROM 'V6.14.4 NORMAL' OR p.day_override_type IS NOT NULL OR p.custom_segments IS NOT NULL OR p.customer_window_start IS NOT NULL OR p.customer_window_end IS NOT NULL OR p.source_leave_request_id IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1)
 OR EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date=d-1 AND (coalesce(is_night_shift,false) OR (source_in_date IS NOT NULL AND source_in_date<>work_date) OR (source_out_date IS NOT NULL AND source_out_date<>work_date)))
 OR NOT EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(e,d+1) x WHERE x.is_night_shift IS FALSE AND x.effective_shift_code IN('S043','STD','OS043','OSTD') AND x.shift_start_time=time'08:30')
 OR (SELECT count(*) FROM public.shift_calendar WHERE emp_code=e AND work_date=d)>1
 THEN RETURN jsonb_build_object('status','HOLD_SPECIAL_PLAN');END IF;
 -- Allow an absent target or a precisely neutral blank target, not a certified/decided or partial result.
 IF EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date=d) THEN
  IF (SELECT count(*) FROM public.attendance_workday a JOIN public.ta_attendance_calculations pc USING(emp_code,work_date) WHERE a.emp_code=e AND a.work_date=d AND a.first_in IS NULL AND a.last_out IS NULL AND a.actual_in_at IS NULL AND a.actual_out_at IS NULL AND a.source_in_date IS NULL AND a.source_out_date IS NULL AND pc.expected_day=1 AND pc.day_type='WORKDAY' AND pc.calculation_status='COVERAGE_UNKNOWN' AND pc.paid_work_minutes=0 AND pc.payable_minutes=0 AND pc.actual_elapsed_minutes=0 AND pc.absence_minutes=0 AND pc.absence_reason IS NULL AND pc.segment_count=1 AND pc.planned_start_at=ps AND pc.planned_end_at=pe)<>1
  OR (SELECT count(*) FROM public.ta_attendance_segment_results s WHERE s.emp_code=e AND s.work_date=d AND s.segment_type='WORK' AND s.actual_start_at IS NULL AND s.actual_end_at IS NULL AND s.actual_overlap_minutes=0)<>1
  OR (SELECT count(*) FROM public.ta_attendance_segment_results WHERE emp_code=e AND work_date=d)<>1
  THEN RETURN jsonb_build_object('status','HOLD_TARGET_NOT_NEUTRAL');END IF;
 ELSIF EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d) OR EXISTS(SELECT 1 FROM public.ta_attendance_segment_results WHERE emp_code=e AND work_date=d) THEN RETURN jsonb_build_object('status','HOLD_ORPHAN_TARGET');END IF;
 ev:=ta_uta_prod_private.outside_early_out_evidence_r154(e,d,ps,pe,p_batch);
 IF ev IS NULL THEN RETURN jsonb_build_object('status','HOLD_R154_OUTSIDE_WINDOW_OR_OWNERSHIP');END IF;
 SELECT 2 n,(ev->>'out_stamp')::timestamp ci,(ev->>'raw_out_id')::bigint i,(ev->>'batch_id') batch INTO k;
 ci:=k.ci;
 src:=ta_uta_prod_private.export_evidence_r1(d);src2:=ta_uta_prod_private.export_evidence_r1(d+1);
 IF src->>'exact_copy_match' IS DISTINCT FROM 'true' OR src->>'metadata_match' IS DISTINCT FROM 'true' OR src->>'batch_id' IS DISTINCT FROM p_batch::text OR (src->>'raw_mismatches')::int IS DISTINCT FROM 0 OR (src->>'normalized_mismatches')::int IS DISTINCT FROM 0
 OR src2->>'exact_copy_match' IS DISTINCT FROM 'true' OR src2->>'metadata_match' IS DISTINCT FROM 'true' OR (src2->>'raw_mismatches')::int IS DISTINCT FROM 0 OR (src2->>'normalized_mismatches')::int IS DISTINCT FROM 0 OR (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(d,d+1))<>2
 OR (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.id=k.i AND r.batch_id=p_batch AND r.parse_status='VALID' AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=r.punch_date+r.punch_time)<>1
 THEN RETURN jsonb_build_object('status','HOLD_SOURCE_EVIDENCE');END IF;
 IF (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date+r.punch_time BETWEEN ps-interval'6 hours' AND pe+interval'8 hours')<>2
 OR EXISTS(SELECT 1 FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date+x.inout_time BETWEEN ps-interval'6 hours' AND pe+interval'8 hours')
 OR EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date IN(d-2,d-1,d+1) AND (a.source_in_date+a.first_in=ci OR a.source_out_date+a.last_out=ci OR a.actual_in_at=ci OR a.actual_out_at=ci))
 OR EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(e,d) x WHERE x.previous_cross_midnight OR x.previous_owned_until_at>=ci)
 THEN RETURN jsonb_build_object('status','HOLD_OWNERSHIP');END IF;
 SELECT * INTO prior_g FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d-1 FOR UPDATE NOWAIT;
 prior_exists:=FOUND;prior_json:=CASE WHEN prior_exists THEN to_jsonb(prior_g) ELSE NULL END;
 IF prior_exists AND (prior_g.status IS DISTINCT FROM 'PROCESSED' OR prior_g.processed_source_at IS NULL OR prior_g.processed_source_at<prior_g.last_source_at) THEN RETURN jsonb_build_object('status','HOLD_PRIOR_QUEUE');END IF;
 h:=public._ta_pattern_ge_neighbor_hash_v616ge(e,d);
 prev_hash:=md5(ta_uta_prod_private.business_snapshot_r46(e,d-1)::text);
 prev2_hash:=md5(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text);
 next2_hash:=md5(ta_uta_prod_private.business_snapshot_r46(e,d+2)::text);
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO credit_hash FROM public.ta_comp_off_credits x;
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO log_hash FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date BETWEEN d-2 AND d+2 AND x.inout_date<>d;
 SELECT md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')) INTO plan_hash;
 BEGIN
  INSERT INTO ta_uta_prod_private.r145_out_permits(emp_code,work_date,batch_id,raw_punch_id,punch_at,shift_code) VALUES(e,d,p_batch,k.i,ci,z.effective_shift_code);
  INSERT INTO public.time_logs(emp_code,inout_date,inout_time,inout_mode,verify_mode,reader_name,remarks,source_sheet,source_file,source_row_no,raw_data,source_hash)
  SELECT e,d,r.punch_time,'OUT','TEXTTIME_R145','TEXTTIME_EMAIL','R154 verified OUT in capture window; earlier raw retained outside IN window','TEXTTIME','TEXTTIME_R145_SINGLE_OUT',r.line_no,
  jsonb_build_object('batch_id',p_batch,'next_batch_id',src2->>'batch_id','raw_punch_id',r.id,'work_date',d,'source_coverage_verified',false,'intake_version','R145_SINGLE_OUT','rule_version','R154_OUTSIDE_EARLY_OUT','excluded_raw_punch_id',ev->>'excluded_raw_id','excluded_stamp',ev->>'excluded_stamp','excluded_reason',ev->>'excluded_reason'),'TEXTTIME_R145:'||md5(e||'|'||d||'|'||r.id)
  FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.id=k.i AND r.batch_id=p_batch AND r.parse_status='VALID';
  GET DIAGNOSTICS n=ROW_COUNT;IF n<>1 THEN RAISE EXCEPTION 'R145_INSERT_SCOPE';END IF;
  SELECT count(*) INTO qn FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date IN(d-1,d) AND status='PENDING' AND last_source_at>=statement_timestamp();
  IF qn<>2 THEN RAISE EXCEPTION 'R145_QUEUE_SCOPE';END IF;
  SELECT last_source_at INTO STRICT source_at FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d AND status='PENDING';
  IF prior_exists THEN
   UPDATE public.ta_pattern_gf_punch_days_v616gf SET event_count=prior_g.event_count,last_source_at=prior_g.last_source_at,processed_source_at=prior_g.processed_source_at,status=prior_g.status,last_error=prior_g.last_error,updated_at=prior_g.updated_at
   WHERE emp_code=e AND work_date=d-1 AND status='PENDING' AND event_count=prior_g.event_count+1 AND last_source_at>=statement_timestamp();
  ELSE
   -- Remove only the notification created by this one verified OUT insert; do not delete a pre-existing queue row.
   DELETE FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d-1 AND status='PENDING' AND event_count=1 AND processed_source_at IS NULL AND last_source_at>=statement_timestamp();
  END IF;
  GET DIAGNOSTICS n=ROW_COUNT;
  IF n<>1 OR (SELECT to_jsonb(x) FROM public.ta_pattern_gf_punch_days_v616gf x WHERE x.emp_code=e AND x.work_date=d-1) IS DISTINCT FROM prior_json THEN RAISE EXCEPTION 'R145_PRIOR_QUEUE_PARITY';END IF;

  v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,ARRAY[e]);
  IF p_preview THEN
    IF v->>'recalculated' IS DISTINCT FROM 'true' OR v->>'attendance_workday_rebuilt' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'R145_FIRST_REBUILD';END IF;
    v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,ARRAY[e]);
  END IF;
  SELECT * INTO STRICT aw FROM public.attendance_workday WHERE emp_code=e AND work_date=d;
  SELECT * INTO STRICT c FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d;
  IF v->>'recalculated' IS DISTINCT FROM 'true' OR v->>'attendance_workday_rebuilt' IS DISTINCT FROM 'true'
  OR aw.source_out_date+aw.last_out IS DISTINCT FROM ci OR aw.first_in IS NOT NULL OR aw.actual_in_at IS NOT NULL OR aw.source_in_date IS NOT NULL OR aw.is_night_shift IS DISTINCT FROM false OR aw.expected_day IS DISTINCT FROM 1 OR aw.locked_at IS NOT NULL OR aw.confirmed_at IS NOT NULL
  OR c.expected_day IS DISTINCT FROM 1 OR c.day_type IS DISTINCT FROM 'WORKDAY' OR c.planned_start_at IS DISTINCT FROM ps OR c.planned_end_at IS DISTINCT FROM pe OR c.calculation_status IS DISTINCT FROM 'COVERAGE_UNKNOWN' OR c.paid_work_minutes IS DISTINCT FROM 0 OR c.regular_minutes IS DISTINCT FROM 0 OR c.overtime_minutes IS DISTINCT FROM 0 OR c.payable_minutes IS DISTINCT FROM 0 OR c.absence_minutes IS DISTINCT FROM 0 OR c.absence_reason IS NOT NULL OR c.comp_off_earned IS DISTINCT FROM false
  OR c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL OR c.leave_request_id IS NOT NULL
  OR NOT EXISTS(SELECT 1 FROM public.ta_attendance_detail_view a WHERE a.emp_code=e AND a.work_date=d AND a.last_out=ci::time AND a.first_in IS NULL)
  OR public._ta_pattern_ge_neighbor_hash_v616ge(e,d) IS DISTINCT FROM h
  OR md5(ta_uta_prod_private.business_snapshot_r46(e,d-1)::text) IS DISTINCT FROM prev_hash OR md5(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text) IS DISTINCT FROM prev2_hash OR md5(ta_uta_prod_private.business_snapshot_r46(e,d+2)::text) IS DISTINCT FROM next2_hash
  OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x) IS DISTINCT FROM credit_hash
  OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date BETWEEN d-2 AND d+2 AND x.inout_date<>d) IS DISTINCT FROM log_hash
  OR md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')) IS DISTINCT FROM plan_hash
  OR (SELECT to_jsonb(x) FROM public.ta_pattern_gf_punch_days_v616gf x WHERE x.emp_code=e AND x.work_date=d-1) IS DISTINCT FROM prior_json

  THEN RAISE EXCEPTION 'R145_CANONICAL_PARITY status:% paid:% neighbor:%',c.calculation_status,c.paid_work_minutes,public._ta_pattern_ge_neighbor_hash_v616ge(e,d)=h;END IF;
  UPDATE public.ta_pattern_gf_punch_days_v616gf SET status='PROCESSED',processed_source_at=source_at,updated_at=clock_timestamp() WHERE emp_code=e AND work_date=d AND status='PENDING' AND last_source_at=source_at;
  IF NOT FOUND THEN RAISE EXCEPTION 'R145_TARGET_QUEUE_CHANGED';END IF;
  report:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ROLLED_BACK' ELSE 'COMMITTED' END,'batch_id',p_batch,'next_batch_id',src2->>'batch_id','work_date',d,'in',NULL,'out',ci,'raw_out_id',k.i,'r154_outside_early',true,'r154_evidence',ev,'paid',0,'latest_evaluation','PRELIMINARY_MISSING_IN','previous_queue_unchanged',true,'previous_snapshot_hash',prev_hash,'neighbor_unchanged',true,'schedule_unchanged',true,'credits_unchanged',true,'target_verified',true,'source_coverage_verified',false,'finalization_authorized',false);
  INSERT INTO ta_uta_prod_private.r145_single_out_audit(batch_id,emp_code,work_date,status,detail) VALUES(p_batch,e,d,'VERIFIED',report)
   ON CONFLICT(batch_id,emp_code,work_date) DO UPDATE SET status=excluded.status,detail=excluded.detail,attempted_at=clock_timestamp() WHERE r145_single_out_audit.status='HOLD';
  IF NOT FOUND THEN RAISE EXCEPTION 'R145_AUDIT_CONFLICT';END IF;
  IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.preview_email_evaluation_r91h(d,d,ARRAY[e]) x WHERE x.emp_code=e AND x.work_date=d AND x.evaluation='PRELIMINARY_MISSING_IN') THEN RAISE EXCEPTION 'R145_LATEST_EVALUATION_PARITY';END IF;
  IF p_preview THEN RAISE EXCEPTION USING ERRCODE='ZX145',MESSAGE='PREVIEW';END IF;
  RETURN report;
 EXCEPTION WHEN SQLSTATE 'ZX145' THEN RETURN report;
 WHEN OTHERS THEN GET STACKED DIAGNOSTICS err=MESSAGE_TEXT;RETURN jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,250),'sqlstate',SQLSTATE);
 END;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.outside_early_out_evidence_r154(text,date,timestamp,timestamp,uuid),ta_uta_prod_private.approved_outside_early_out_r154(text,date,timestamp,timestamp,time,time),ta_uta_prod_private.apply_outside_early_out_r154(text,date,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;

-- R154 stage 2: activate guarded route in existing bounded worker, without adding a cron or changing pay rules.
DO $$ BEGIN IF md5(pg_get_functiondef('ta_uta_prod_private.single_out_scope_r145(date,uuid)'::regprocedure)) IS DISTINCT FROM '68d4e0feb6192a77fdb6ee263da98a3f' OR md5(pg_get_functiondef('ta_uta_prod_private.run_single_out_r145(date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'f0ebcd1719c2f29def94b912cc4d605d' OR md5(pg_get_functiondef('ta_uta_prod_private.apply_outside_early_out_r154(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'b8f3434ac3cb9f8d957f8e1167a8d6ad' THEN RAISE EXCEPTION 'R154_STAGE2_BASELINE_CHANGED'; END IF; END $$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.single_out_scope_r145(p_day date, p_batch uuid)
 RETURNS TABLE(emp_code text, ci timestamp without time zone, route text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
WITH raw AS MATERIALIZED(
 SELECT public.normalize_emp_code(r.emp_code) e,max(r.punch_time) ci,min(r.batch_id::text) b,count(*) n
 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.punch_date=p_day AND r.parse_status='VALID' GROUP BY 1 HAVING (count(*)=1 AND max(r.punch_time) BETWEEN time'14:30' AND time'21:00') OR (count(*)=2 AND min(r.punch_time)>=time'02:30' AND min(r.punch_time)<time'05:30' AND max(r.punch_time) BETWEEN time'14:30' AND time'21:00' AND min(r.batch_id::text)=max(r.batch_id::text))
), eligible AS MATERIALIZED(
 SELECT r.e,r.ci,r.n FROM raw r CROSS JOIN LATERAL public._ta_resolve_effective_normal_shift_v61476(r.e,p_day) z
 WHERE r.b=p_batch::text AND r.ci BETWEEN z.shift_end_time-interval'3 hours' AND z.shift_end_time+interval'3 hours'
 AND NOT z.is_night_shift AND z.is_workday AND z.effective_shift_code IN('S043','STD') AND z.shift_start_time=time'08:30' AND public._ta_expected_workday_v61448(r.e,p_day)=1
)
SELECT r.e,p_day+r.ci,CASE
 WHEN a.source_out_date+a.last_out=p_day+r.ci AND a.first_in IS NULL THEN 'MATCHED_SINGLE_OUT'
 WHEN a.first_in IS NOT NULL AND a.last_out IS NOT NULL THEN 'EXISTING_COMPLETE'
 WHEN a.emp_code IS NOT NULL AND (a.confirmed_at IS NOT NULL OR a.locked_at IS NOT NULL OR a.first_in IS NOT NULL OR a.last_out IS NOT NULL OR c.calculation_status IS DISTINCT FROM 'COVERAGE_UNKNOWN') THEN 'EXISTING_RESULT_REVIEW'
 WHEN r.n=2 THEN 'SINGLE_OUT_PENDING_R154'
 ELSE 'SINGLE_OUT_PENDING' END
FROM eligible r LEFT JOIN public.attendance_workday a ON a.emp_code=r.e AND a.work_date=p_day LEFT JOIN public.ta_attendance_calculations c ON c.emp_code=r.e AND c.work_date=p_day
WHERE current_user='postgres';
$function$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.run_single_out_r145(p_day date, p_batch uuid, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE t timestamptz:=clock_timestamp(); today date:=(t AT TIME ZONE 'Asia/Bangkok')::date; k record;r jsonb;n int:=0;applied int:=0; routes jsonb:='{}'; classes jsonb; matched int;pending int;held int;verified int;report jsonb; x jsonb;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR p_day IS NULL OR p_batch IS NULL OR p_day<greatest(date'2026-12-02',today-62) OR p_day>=today THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_outside_early_out_r154(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'b8f3434ac3cb9f8d957f8e1167a8d6ad' THEN RETURN jsonb_build_object('status','STOP_R154_BASELINE');END IF;
 IF NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',p_day)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today) THEN RETURN jsonb_build_object('status','HOLD_PERIOD');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(p_day,p_day+1))<>2 OR NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r93_verified_exports(p_day,p_day) v WHERE v.batch=p_batch) THEN RETURN jsonb_build_object('status','HOLD_EXPORT');END IF;
 FOR k IN SELECT s.emp_code,s.route FROM ta_uta_prod_private.single_out_scope_r145(p_day,p_batch) s LEFT JOIN ta_uta_prod_private.r145_single_out_audit a ON a.batch_id=p_batch AND a.emp_code=s.emp_code AND a.work_date=p_day
 WHERE s.route IN ('SINGLE_OUT_PENDING','SINGLE_OUT_PENDING_R154') AND (a.emp_code IS NULL OR (a.status='HOLD' AND a.attempted_at<clock_timestamp()-interval'2 hours')) ORDER BY (a.emp_code IS NOT NULL),s.emp_code LIMIT 12
 LOOP
  EXIT WHEN clock_timestamp()-t>interval'14 seconds';
  r:=CASE WHEN k.route='SINGLE_OUT_PENDING_R154' THEN ta_uta_prod_private.apply_outside_early_out_r154(k.emp_code,p_day,p_batch,p_preview) ELSE ta_uta_prod_private.apply_mature_single_out_r145(k.emp_code,p_day,p_batch,p_preview) END; n:=n+1;
  routes:=jsonb_set(routes,array[r->>'status'],to_jsonb(coalesce((routes->>(r->>'status'))::int,0)+1),true);
  IF r->>'status' IN('BUSY_NO_CHANGES','YIELD_GATE','STOP_R145_BASELINE','STOP_R154_BASELINE') THEN EXIT;END IF;
  IF r->>'status' IN('COMMITTED','PREVIEW_ROLLED_BACK') THEN applied:=applied+1;
  ELSIF NOT p_preview AND r->>'status' LIKE 'HOLD%' THEN
   INSERT INTO ta_uta_prod_private.r145_single_out_audit(batch_id,emp_code,work_date,status,detail) VALUES(p_batch,k.emp_code,p_day,'HOLD',r)
   ON CONFLICT(batch_id,emp_code,work_date) DO UPDATE SET detail=excluded.detail,attempted_at=clock_timestamp() WHERE r145_single_out_audit.status='HOLD';
  END IF;
 END LOOP;
 SELECT coalesce(jsonb_object_agg(z.route,z.n),'{}'::jsonb),coalesce(sum(z.n) FILTER(WHERE z.route='MATCHED_SINGLE_OUT'),0),coalesce(sum(z.n) FILTER(WHERE z.route IN ('SINGLE_OUT_PENDING','SINGLE_OUT_PENDING_R154')),0)
 INTO classes,matched,pending FROM(SELECT route,count(*) n FROM ta_uta_prod_private.single_out_scope_r145(p_day,p_batch) GROUP BY route) z;
 SELECT count(*) FILTER(WHERE status='HOLD'),count(*) FILTER(WHERE status='VERIFIED') INTO held,verified FROM ta_uta_prod_private.r145_single_out_audit WHERE batch_id=p_batch AND work_date=p_day;
 IF NOT p_preview AND applied>0 AND clock_timestamp()-t<interval'19 seconds' THEN x:=ta_uta_prod_private.refresh_latest_email_evaluation_r95(p_day);END IF;
 report:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ONLY' WHEN pending>0 THEN 'SINGLE_OUT_PROCESSING_OR_REVIEW' ELSE 'SINGLE_OUT_SCOPE_CHECKED' END,'work_date',p_day,'batch_id',p_batch,'classes',classes,'matched',matched,'pending',pending,'held',held,'verified_r145',verified,'routes',routes,'last_tick_attempted',n,'last_tick_verified',applied,'latest_evaluation_refresh',x,'full_attendance_completion_verified',false);
 IF NOT p_preview THEN INSERT INTO ta_uta_prod_private.r145_single_out_state(batch_id,work_date,detail,last_scan_at,next_scan_at) VALUES(p_batch,p_day,report,clock_timestamp(),clock_timestamp()+CASE WHEN n>0 OR pending>held THEN interval'0 seconds' ELSE interval'30 minutes' END)
 ON CONFLICT(batch_id,work_date) DO UPDATE SET detail=excluded.detail,last_scan_at=excluded.last_scan_at,next_scan_at=excluded.next_scan_at;END IF;
 RETURN report;
END $function$;
