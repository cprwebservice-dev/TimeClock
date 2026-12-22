-- Production migration 20261222071805: r188_weekly_off_night_before_public_holiday
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
DO $g$ BEGIN IF ta_uta_prod_private.assert_baseline_r1()<>14 OR EXISTS(SELECT 1 FROM (VALUES ('ta_uta_prod_private.default_weekly_off_night_context_r175(text,date)','cba7408e8422dfa0b15efc9561e72f00'),('ta_uta_prod_private.apply_weekly_off_night_r175(text,date,uuid,boolean)','364c8c37cf220410be629acb7aa8c136'),('ta_uta_prod_private.run_night_r175(date,uuid,boolean)','a77e1ed91c034115dd13ac6e3395ae6f'),('ta_uta_prod_private.run_night_r177(date,uuid,boolean)','6a487c574836c95eb3327427e620b28c'),('ta_uta_prod_private.tick_texttime_scheduled_r175()','b5eda0778e087ac5b87d33f1c21b84e7'),('ta_uta_prod_private.tick_texttime_scheduled_r177()','26de7af851ab4221e4078890ed4a4384')) v(sig,h) WHERE md5(pg_get_functiondef(to_regprocedure(v.sig))) IS DISTINCT FROM v.h) THEN RAISE EXCEPTION 'R188_BASELINE_CHANGED';END IF;END $g$;CREATE OR REPLACE FUNCTION ta_uta_prod_private.default_weekly_off_night_context_r175(p_emp text, p_day date)
 RETURNS TABLE(effective_shift_code text, schedule_source text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
WITH s AS MATERIALIZED (
 SELECT z.effective_shift_code,z.schedule_source,p_day+z.shift_start_time ps,p_day+1+z.shift_end_time pe
 FROM public._ta_resolve_effective_normal_shift_v61476(p_emp,p_day) z
 WHERE current_user='postgres' AND p_day>=date'2026-12-01' AND p_day<(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date
 AND z.effective_shift_code IN('S134','S135') AND z.is_workday AND z.is_night_shift AND z.shift_start_time=time'19:30'
 AND z.shift_end_time=CASE z.effective_shift_code WHEN 'S134' THEN time'05:00' ELSE time'04:30' END
 AND z.schedule_source IN('EMPLOYEE_DEFAULT_SHIFT','WORK_PATTERN_DEFAULT_SHIFT')
 AND public._ta_expected_workday_v61448(p_emp,p_day)=0
 AND EXISTS(SELECT 1 FROM public.ta_resolve_employee_work_pattern_v651(p_emp,p_day) p WHERE extract(dow FROM p_day)::int=any(p.weekly_off_dows))
 AND NOT EXISTS(SELECT 1 FROM public.shift_calendar sc WHERE sc.emp_code=public.normalize_emp_code(p_emp) AND sc.work_date=p_day)
 AND NOT EXISTS(SELECT 1 FROM public.holidays h WHERE h.holiday_date BETWEEN p_day-1 AND p_day)
 AND NOT EXISTS(SELECT 1 FROM generate_series(-1,1) g(i) WHERE public._ta_missing_punch_hold_r28b(p_emp,p_day+i) IS DISTINCT FROM true OR public._ta_is_employee_suspended_v616az(p_emp,p_day+i) IS DISTINCT FROM false)
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_certifications c WHERE c.emp_code=public.normalize_emp_code(p_emp) AND c.work_date BETWEEN p_day-1 AND p_day+1)
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=public.normalize_emp_code(p_emp) AND a.work_date BETWEEN p_day-1 AND p_day+1 AND (a.confirmed_at IS NOT NULL OR a.locked_at IS NOT NULL))
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_calculations c WHERE c.emp_code=public.normalize_emp_code(p_emp) AND c.work_date BETWEEN p_day-1 AND p_day+1 AND (c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL OR c.leave_request_id IS NOT NULL OR coalesce(c.leave_units,0)>0))
 AND NOT EXISTS(SELECT 1 FROM public.ta_leave_requests l JOIN public.ta_leave_request_days ld ON ld.request_id=l.id WHERE l.emp_code=public.normalize_emp_code(p_emp) AND ld.leave_date BETWEEN p_day-1 AND p_day+1)
 AND NOT EXISTS(SELECT 1 FROM public.ta_time_correction_requests c WHERE c.emp_code=public.normalize_emp_code(p_emp) AND c.work_date BETWEEN p_day-1 AND p_day+1)
 AND EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(p_emp,p_day-1) z1 WHERE (z1.is_night_shift AND z1.shift_start_time=time'19:30' AND z1.shift_end_time IN(time'04:30',time'05:00')) OR (z1.is_workday AND NOT z1.is_night_shift AND z1.effective_shift_code IN('STD','S043') AND z1.shift_start_time=time'08:30' AND z1.shift_end_time IN(time'17:30',time'18:00') AND p_day-1+z1.shift_end_time+interval'3 hours'<p_day+z.shift_start_time-interval'3 hours'))
 AND EXISTS(SELECT 1 FROM public._ta_resolve_effective_normal_shift_v61476(p_emp,p_day+1) z2 WHERE z2.is_night_shift AND z2.shift_start_time=time'19:30' AND z2.shift_end_time IN(time'04:30',time'05:00'))
), pair AS MATERIALIZED (
 SELECT s.*,l.n,l.ni,l.no,l.ci,l.co FROM s CROSS JOIN LATERAL(
 SELECT count(*) n,count(*) FILTER(WHERE normalized_mode='IN' AND inout_date+inout_time BETWEEN s.ps-interval'3 hours' AND s.ps+interval'3 hours') ni,
 count(*) FILTER(WHERE normalized_mode='OUT' AND inout_date+inout_time BETWEEN s.pe-interval'3 hours' AND s.pe+interval'3 hours') no,
 min(inout_date+inout_time) FILTER(WHERE normalized_mode='IN') ci,max(inout_date+inout_time) FILTER(WHERE normalized_mode='OUT') co
 FROM public.time_logs l WHERE public.normalize_emp_code(l.emp_code)=public.normalize_emp_code(p_emp) AND l.inout_date+l.inout_time BETWEEN s.ps-interval'6 hours' AND s.pe+interval'8 hours'
 ) l
)
SELECT p.effective_shift_code,p.schedule_source FROM pair p WHERE p.n=2 AND p.ni=1 AND p.no=1 AND p.ci::date=p_day AND p.co::date=p_day+1 AND p.co>p.ci
 AND p.pe+interval'3 hours'<=statement_timestamp() AT TIME ZONE 'Asia/Bangkok'
 AND ta_uta_prod_private.default_night_plan_guard_r40c(p_emp,p_day,p.ci,p.co)
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=public.normalize_emp_code(p_emp) AND a.work_date IN(p_day-1,p_day+1) AND (a.source_in_date+a.first_in IN(p.ci,p.co) OR a.source_out_date+a.last_out IN(p.ci,p.co) OR a.actual_in_at IN(p.ci,p.co) OR a.actual_out_at IN(p.ci,p.co)))
 AND NOT EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(p_emp,p_day) x WHERE x.previous_cross_midnight AND x.previous_owned_until_at>=p.ci)
$function$
;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.apply_weekly_off_night_r175(p_emp text, p_day date, p_batch uuid, p_preview boolean DEFAULT true)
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
 paid numeric;reg numeric;ot numeric;late numeric;early numeric;expected_status text;expected_credit int;v jsonb;report jsonb;err text;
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
 LOCK TABLE public.time_logs,public.attendance_workday,public.ta_attendance_calculations,public.ta_attendance_segment_results,public.ta_pattern_gf_punch_days_v616gf,public.ta_comp_off_credits,ta_uta_prod_private.r140_night_audit IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 LOCK TABLE public.employees,public.ta_employee_work_patterns,public.ta_work_patterns,public.ta_work_pattern_default_shifts,public.shift_master,public.shift_calendar,public.holidays,public.ta_system_periods,public.ta_attendance_certifications,public.ta_daily_work_plans,public.ta_schedule_rule_assignments,public.ta_portal_partial_leave_overlays_v61511,public.ta_leave_requests,public.ta_leave_request_days,public.ta_texttime_raw_punches_v616gm02,public.ta_texttime_import_batches_v616gm02,public.ta_texttime_auto_queue_v616gm06b,public.ta_master_schedule_outbox_m02j,ta_uta_private.raw_rows_v1,ta_uta_private.raw_batches_v1,ta_uta_prod_private.intake_receipts_r1,ta_uta_prod_private.r90_csv_endpoint_receipts,ta_uta_prod_private.r90_csv_finish_receipts,public.ta_time_csv_import_batches,public.ta_time_correction_requests IN SHARE MODE NOWAIT;
 IF NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',d)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today)
 OR EXISTS(SELECT 1 FROM generate_series(-1,1) g(i) WHERE public._ta_missing_punch_hold_r28b(e,d+i) IS DISTINCT FROM true)
 OR public._ta_expected_workday_v61448(e,d) IS DISTINCT FROM 0
 OR EXISTS(SELECT 1 FROM public.shift_calendar WHERE emp_code=e AND work_date=d)
 OR NOT EXISTS(SELECT 1 FROM public.ta_resolve_employee_work_pattern_v651(e,d) p WHERE extract(dow FROM d)::int=any(p.weekly_off_dows))
 OR NOT coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d)->>'configured')::boolean,false) OR NOT coalesce((public.ta_get_employee_pattern_effective_guard_v61417(d)->>'allowed')::boolean,false)
 THEN RETURN jsonb_build_object('status','HOLD_PERIOD_OR_EXPECTED');END IF;
 SELECT * INTO z FROM public._ta_resolve_effective_normal_shift_v61476(e,d);
 IF NOT FOUND OR z.is_workday IS DISTINCT FROM true OR z.is_night_shift IS DISTINCT FROM true OR z.effective_shift_code NOT IN('S134','S135') OR z.shift_start_time IS DISTINCT FROM time'19:30' OR z.shift_end_time IS DISTINCT FROM (CASE WHEN z.effective_shift_code='S135' THEN time'04:30' ELSE time'05:00' END) THEN RETURN jsonb_build_object('status','HOLD_SHIFT');END IF;
 ps:=d+z.shift_start_time;pe:=d+1+z.shift_end_time;
 SELECT * INTO prevz FROM public._ta_resolve_effective_normal_shift_v61476(e,d-1);
 IF NOT FOUND OR NOT coalesce((prevz.is_night_shift AND prevz.shift_start_time=time'19:30' AND prevz.shift_end_time IN(time'04:30',time'05:00')) OR (NOT prevz.is_night_shift AND prevz.effective_shift_code IN('S043','STD','OS043','OSTD') AND prevz.shift_start_time=time'08:30' AND prevz.shift_end_time IN(time'17:30',time'18:00') AND d-1+prevz.shift_end_time+interval'3 hours'<ps-interval'3 hours'),false) THEN RETURN jsonb_build_object('status','HOLD_PREVIOUS_OWNERSHIP');END IF;
 SELECT * INTO nextz FROM public._ta_resolve_effective_normal_shift_v61476(e,d+1);
 IF NOT FOUND OR NOT coalesce((nextz.is_night_shift AND nextz.shift_start_time=time'19:30' AND nextz.shift_end_time IN(time'04:30',time'05:00')) OR (NOT nextz.is_night_shift AND nextz.effective_shift_code IN('S043','STD','OS043','OSTD') AND nextz.shift_start_time=time'08:30' AND nextz.shift_end_time IN(time'17:30',time'18:00')),false) THEN RETURN jsonb_build_object('status','HOLD_NEXT_OWNERSHIP');END IF;
 IF NOT coalesce(nextz.is_night_shift AND (prevz.is_night_shift OR (prevz.is_workday AND NOT prevz.is_night_shift AND prevz.effective_shift_code IN('STD','S043') AND prevz.shift_start_time=time'08:30' AND prevz.shift_end_time IN(time'17:30',time'18:00') AND d-1+prevz.shift_end_time+interval'3 hours'<ps-interval'3 hours')),false) THEN RETURN jsonb_build_object('status','HOLD_R173_NOT_CONTINUOUS_NIGHT'); END IF;
 IF (SELECT count(*) FROM public.employees x WHERE public.normalize_emp_code(x."EmployeeId")=e AND x.start_date<=d-1 AND coalesce(x.resign_date,'infinity')>=d+1)<>1
 OR EXISTS(SELECT 1 FROM generate_series(-1,1) g(i) WHERE public._ta_is_employee_suspended_v616az(e,d+i) IS DISTINCT FROM false)
 OR (SELECT count(*) FROM public.ta_resolve_employee_work_pattern_v651(e,d) p WHERE p.break_minutes=60 AND p.standard_work_minutes IN(480,510))<>1
 OR EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date BETWEEN d-1 AND d)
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
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r140_night_audit WHERE batch_id=p_batch AND emp_code=e AND work_date=d AND status='VERIFIED')
 THEN RETURN jsonb_build_object('status','HOLD_PROTECTED_CONTEXT');END IF;
 IF EXISTS(SELECT 1 FROM public.ta_daily_work_plans p WHERE p.emp_code=e AND p.work_date BETWEEN d-1 AND d+1 AND p.status<>'CANCELLED' AND (p.status IS DISTINCT FROM 'CONFIRMED' OR p.template_code NOT IN('ST5','ST6') OR p.calculation_note IS DISTINCT FROM 'V6.14.4 NORMAL' OR p.day_override_type IS NOT NULL OR p.custom_segments IS NOT NULL OR p.customer_window_start IS NOT NULL OR p.customer_window_end IS NOT NULL OR p.source_leave_request_id IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments p WHERE p.emp_code=e AND p.work_date BETWEEN d-1 AND d+1 AND (p.work_date=d OR p.work_mode_code IS DISTINCT FROM 'DYNAMIC_OFF' OR p.generated_shift_code IS NOT NULL OR p.first_segment_end IS NOT NULL OR p.second_segment_start IS NOT NULL OR p.second_segment_planned_end IS NOT NULL OR p.custom_start_time IS NOT NULL OR p.custom_end_time IS NOT NULL OR p.planned_minutes IS DISTINCT FROM 0))
 OR EXISTS(SELECT 1 FROM public.shift_calendar WHERE emp_code=e AND work_date BETWEEN d-1 AND d+1 GROUP BY work_date HAVING count(*)>1)
 THEN RETURN jsonb_build_object('status','HOLD_SPECIAL_PLAN');END IF;
 -- Allow an absent target or a precisely neutral blank target, not a certified/decided or partial result.
 IF EXISTS(SELECT 1 FROM public.attendance_workday WHERE emp_code=e AND work_date=d) THEN RETURN jsonb_build_object('status','HOLD_TARGET_EXISTS');
 ELSIF EXISTS(SELECT 1 FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d) OR EXISTS(SELECT 1 FROM public.ta_attendance_segment_results WHERE emp_code=e AND work_date=d) THEN RETURN jsonb_build_object('status','HOLD_ORPHAN_TARGET');END IF;
 SELECT count(*) n,min(r.punch_date+r.punch_time) ci,max(r.punch_date+r.punch_time) co,(array_agg(r.id ORDER BY r.punch_date,r.punch_time,r.id))[1] i,(array_agg(r.id ORDER BY r.punch_date,r.punch_time,r.id))[2] o,(array_agg(r.batch_id::text ORDER BY r.punch_date,r.punch_time,r.id))[1] ib,(array_agg(r.batch_id::text ORDER BY r.punch_date,r.punch_time,r.id))[2] ob INTO k
 FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date+r.punch_time BETWEEN ps-interval'6 hours' AND pe+interval'8 hours';
 ci:=k.ci;co:=k.co;
 IF k.n<>2 OR ci IS NULL OR co IS NULL OR ci NOT BETWEEN ps-interval'3 hours' AND ps+interval'3 hours' OR co NOT BETWEEN pe-interval'3 hours' AND pe+interval'3 hours' OR ci::date<>d OR co::date<>d+1 OR co-greatest(ci,ps)<interval'5 hours' THEN RETURN jsonb_build_object('status','HOLD_RAW_WINDOW');END IF;
 IF NOT nextz.is_night_shift AND co>=d+1+nextz.shift_start_time-interval'3 hours' THEN RETURN jsonb_build_object('status','HOLD_R163_NEXT_WINDOW_OVERLAP');END IF;
 src:=ta_uta_prod_private.export_evidence_r1(d);src2:=ta_uta_prod_private.export_evidence_r1(d+1);
 IF src->>'exact_copy_match' IS DISTINCT FROM 'true' OR src->>'metadata_match' IS DISTINCT FROM 'true' OR (src->>'raw_mismatches')::int IS DISTINCT FROM 0 OR (src->>'normalized_mismatches')::int IS DISTINCT FROM 0
 OR src2->>'exact_copy_match' IS DISTINCT FROM 'true' OR src2->>'metadata_match' IS DISTINCT FROM 'true' OR (src2->>'raw_mismatches')::int IS DISTINCT FROM 0 OR (src2->>'normalized_mismatches')::int IS DISTINCT FROM 0
 OR src2->>'batch_id' IS DISTINCT FROM p_batch::text OR k.ib IS NULL OR k.ib NOT IN(src->>'batch_id',src2->>'batch_id') OR k.ob IS DISTINCT FROM p_batch::text
 OR (SELECT count(*) FROM ta_uta_prod_private.r93_verified_exports(d,d+1))<>2
 OR (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.id IN(k.i,k.o) AND r.parse_status='VALID' AND r.punch_at AT TIME ZONE 'Asia/Bangkok'=r.punch_date+r.punch_time)<>2 THEN RETURN jsonb_build_object('status','HOLD_SOURCE_EVIDENCE');END IF;
 IF EXISTS(SELECT 1 FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date+x.inout_time BETWEEN ps-interval'6 hours' AND pe+interval'8 hours')
 OR EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=e AND a.work_date IN(d-2,d-1,d+1,d+2) AND (a.source_in_date+a.first_in IN(ci,co) OR a.source_out_date+a.last_out IN(ci,co) OR a.actual_in_at IN(ci,co) OR a.actual_out_at IN(ci,co) OR a.actual_out_at IN(ci,co) OR (((a.first_in IS NULL)<>(a.last_out IS NULL)) AND (coalesce(a.actual_in_at,a.source_in_date+a.first_in,a.actual_out_at,a.source_out_date+a.last_out) IS NULL OR coalesce(a.actual_in_at,a.source_in_date+a.first_in,a.actual_out_at,a.source_out_date+a.last_out) BETWEEN ps-interval'6 hours' AND pe+interval'8 hours'))))
 OR EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(e,d) x WHERE x.previous_owned_until_at>=ci)
 THEN RETURN jsonb_build_object('status','HOLD_OWNERSHIP');END IF;
 SELECT * INTO prior_g FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d-1 FOR UPDATE NOWAIT;
 prior_exists:=FOUND;prior_json:=CASE WHEN prior_exists THEN to_jsonb(prior_g) ELSE NULL END;
 SELECT * INTO next_g FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d+1 FOR UPDATE NOWAIT;
 next_exists:=FOUND;next_json:=CASE WHEN next_exists THEN to_jsonb(next_g) ELSE NULL END;
 h:=public._ta_pattern_ge_neighbor_hash_v616ge(e,d);
 prev_hash:=md5((ta_uta_prod_private.business_snapshot_r46(e,d-1)-'logs')::text);next_hash:=md5((ta_uta_prod_private.business_snapshot_r46(e,d+1)-'logs')::text);
 prev2_hash:=md5(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text);
 next2_hash:=md5(ta_uta_prod_private.business_snapshot_r46(e,d+2)::text);
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO credit_hash FROM public.ta_comp_off_credits x WHERE NOT(x.emp_code=e AND x.earned_from_date=d);
 SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) INTO log_hash FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date BETWEEN d-2 AND d+2 AND (x.inout_date+x.inout_time) NOT IN(ci,co);
 SELECT md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')) INTO plan_hash;
 paid:=round(extract(epoch FROM(co-greatest(ci,ps)))/60-60,2);
 ot:=0;reg:=0;late:=round(greatest(0,extract(epoch FROM(ci-ps))/60),2);early:=round(greatest(0,extract(epoch FROM(pe-co))/60),2);
 expected_status:='WORKED_ON_WEEKLY_OFF';
 BEGIN
  INSERT INTO public.time_logs(emp_code,inout_date,inout_time,inout_mode,verify_mode,reader_name,remarks,source_sheet,source_file,source_row_no,raw_data,source_hash)
  SELECT e,r.punch_date,r.punch_time,CASE WHEN r.id=k.i THEN 'IN' ELSE 'OUT' END,'TEXTTIME_R140','TEXTTIME_EMAIL','Verified overnight pair at intake','TEXTTIME','TEXTTIME_R140_NIGHT',r.line_no,jsonb_build_object('intake_version','R173_WEEKLY_OFF_NIGHT','batch_id',r.batch_id,'raw_punch_id',r.id,'work_date',d,'source_coverage_verified',false),'TEXTTIME_R140:'||md5(e||'|'||d||'|'||r.id)
  FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.id IN(k.i,k.o) AND r.parse_status='VALID';
  GET DIAGNOSTICS n=ROW_COUNT;IF n<>2 THEN RAISE EXCEPTION 'R140_INSERT_SCOPE';END IF;
  SELECT count(*) INTO qn FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date IN(d-1,d,d+1) AND status='PENDING' AND last_source_at>=statement_timestamp();
  IF qn<>3 THEN RAISE EXCEPTION 'R140_QUEUE_SCOPE';END IF;
  SELECT last_source_at INTO STRICT source_at FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d AND status='PENDING';
  IF prior_exists THEN UPDATE public.ta_pattern_gf_punch_days_v616gf SET event_count=prior_g.event_count,last_source_at=prior_g.last_source_at,processed_source_at=prior_g.processed_source_at,status=prior_g.status,last_error=prior_g.last_error,updated_at=prior_g.updated_at WHERE emp_code=e AND work_date=d-1 AND status='PENDING' AND event_count=prior_g.event_count+1 AND last_source_at>=statement_timestamp();
  ELSE DELETE FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d-1 AND status='PENDING' AND event_count=1 AND processed_source_at IS NULL AND last_source_at>=statement_timestamp();END IF;
  GET DIAGNOSTICS n=ROW_COUNT;IF n<>1 THEN RAISE EXCEPTION 'R140_PREVIOUS_QUEUE';END IF;
  IF next_exists THEN UPDATE public.ta_pattern_gf_punch_days_v616gf SET event_count=next_g.event_count,last_source_at=next_g.last_source_at,processed_source_at=next_g.processed_source_at,status=next_g.status,last_error=next_g.last_error,updated_at=next_g.updated_at WHERE emp_code=e AND work_date=d+1 AND status='PENDING' AND event_count=next_g.event_count+1 AND last_source_at>=statement_timestamp();
  ELSE DELETE FROM public.ta_pattern_gf_punch_days_v616gf WHERE emp_code=e AND work_date=d+1 AND status='PENDING' AND event_count=1 AND processed_source_at IS NULL AND last_source_at>=statement_timestamp();END IF;
  GET DIAGNOSTICS n=ROW_COUNT;IF n<>1 THEN RAISE EXCEPTION 'R140_NEXT_QUEUE';END IF;
  v:=public._ta_rebuild_recalculate_schedule_v616ba(d,d,ARRAY[e]);
  SELECT * INTO STRICT aw FROM public.attendance_workday WHERE emp_code=e AND work_date=d;
  SELECT * INTO STRICT c FROM public.ta_attendance_calculations WHERE emp_code=e AND work_date=d;
  IF v->>'recalculated' IS DISTINCT FROM 'true' OR v->>'attendance_workday_rebuilt' IS DISTINCT FROM 'true'
  OR aw.source_in_date+aw.first_in IS DISTINCT FROM ci OR aw.source_out_date+aw.last_out IS DISTINCT FROM co OR aw.is_night_shift IS DISTINCT FROM true OR aw.expected_day IS DISTINCT FROM 0 OR aw.locked_at IS NOT NULL OR aw.confirmed_at IS NOT NULL
  OR c.expected_day IS DISTINCT FROM 0 OR c.day_type IS DISTINCT FROM 'WEEKLY_OFF' OR c.planned_start_at IS DISTINCT FROM ps OR c.planned_end_at IS DISTINCT FROM pe OR c.calculation_status IS DISTINCT FROM expected_status OR c.paid_work_minutes IS DISTINCT FROM paid
  OR c.regular_minutes IS NULL OR abs(c.regular_minutes-reg)>0.01 OR c.overtime_minutes IS NULL OR abs(c.overtime_minutes-ot)>0.01 OR c.break_deducted_minutes IS DISTINCT FROM 60 OR c.late_minutes IS DISTINCT FROM late OR c.early_leave_minutes IS DISTINCT FROM early OR c.absence_minutes IS DISTINCT FROM 0 OR c.absence_reason IS NOT NULL OR c.offday_work_minutes IS DISTINCT FROM paid OR c.comp_off_earned IS DISTINCT FROM c.allow_comp_off
  OR c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL OR c.leave_request_id IS NOT NULL
  OR NOT EXISTS(SELECT 1 FROM public.ta_attendance_segment_results s WHERE s.emp_code=e AND s.work_date=d AND s.segment_type='WORK' AND s.actual_start_at IS NOT NULL AND s.actual_end_at IS NOT NULL)
  OR NOT EXISTS(SELECT 1 FROM public.ta_attendance_detail_view a WHERE a.emp_code=e AND a.work_date=d AND a.first_in=ci::time AND a.last_out=co::time)
  OR public._ta_pattern_ge_neighbor_hash_v616ge(e,d) IS DISTINCT FROM h
  OR md5((ta_uta_prod_private.business_snapshot_r46(e,d-1)-'logs')::text) IS DISTINCT FROM prev_hash OR md5((ta_uta_prod_private.business_snapshot_r46(e,d+1)-'logs')::text) IS DISTINCT FROM next_hash OR md5(ta_uta_prod_private.business_snapshot_r46(e,d-2)::text) IS DISTINCT FROM prev2_hash OR md5(ta_uta_prod_private.business_snapshot_r46(e,d+2)::text) IS DISTINCT FROM next2_hash
  OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.ta_comp_off_credits x WHERE NOT(x.emp_code=e AND x.earned_from_date=d)) IS DISTINCT FROM credit_hash
  OR (SELECT md5(coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id)::text,'[]')) FROM public.time_logs x WHERE x.emp_code=e AND x.inout_date BETWEEN d-2 AND d+2 AND (x.inout_date+x.inout_time) NOT IN(ci,co)) IS DISTINCT FROM log_hash
  OR md5(coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.shift_calendar x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_daily_work_plans x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.work_date)::text FROM public.ta_schedule_rule_assignments x WHERE x.emp_code=e AND x.work_date BETWEEN d-2 AND d+2),'[]')) IS DISTINCT FROM plan_hash
  OR (SELECT to_jsonb(x) FROM public.ta_pattern_gf_punch_days_v616gf x WHERE x.emp_code=e AND x.work_date=d-1) IS DISTINCT FROM prior_json OR (SELECT to_jsonb(x) FROM public.ta_pattern_gf_punch_days_v616gf x WHERE x.emp_code=e AND x.work_date=d+1) IS DISTINCT FROM next_json
  THEN RAISE EXCEPTION 'R173_PARITY status:% paid:%/% late:% early:% break:% absence:% off:% credit:%/% schedule:%/% aw:%/% segment:%',c.calculation_status,paid,c.paid_work_minutes,c.late_minutes,c.early_leave_minutes,c.break_deducted_minutes,c.absence_minutes,c.offday_work_minutes,c.comp_off_earned,c.allow_comp_off,c.planned_start_at=ps,c.planned_end_at=pe,aw.source_in_date+aw.first_in=ci,aw.source_out_date+aw.last_out=co,(SELECT count(*) FROM public.ta_attendance_segment_results s WHERE s.emp_code=e AND s.work_date=d AND s.segment_type='WORK' AND s.actual_start_at IS NOT NULL AND s.actual_end_at IS NOT NULL);END IF;
  expected_credit:=CASE WHEN c.comp_off_earned THEN 1 ELSE 0 END;
  IF (SELECT count(*) FROM public.ta_comp_off_credits WHERE emp_code=e AND earned_from_date=d)<>expected_credit OR (expected_credit=1 AND NOT EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE emp_code=e AND earned_from_date=d AND earned_units=1 AND used_units=0 AND status='AVAILABLE' AND source_type='AUTO_WEEKLY_OFF_WORK')) THEN RAISE EXCEPTION 'R173_CREDIT_PARITY';END IF;
  UPDATE public.ta_pattern_gf_punch_days_v616gf SET status='PROCESSED',processed_source_at=source_at,updated_at=clock_timestamp()
   WHERE emp_code=e AND work_date=d AND status='PENDING' AND last_source_at=source_at;
  IF NOT FOUND THEN RAISE EXCEPTION 'R140_TARGET_QUEUE_CHANGED';END IF;
  report:=jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ROLLED_BACK' ELSE 'COMMITTED' END,'batch_id',p_batch,'in_batch_id',k.ib,'out_batch_id',k.ob,'work_date',d,'in',ci,'out',co,'raw_in_id',k.i,'raw_out_id',k.o,'paid',paid,'regular',reg,'ot',ot,'calculation_status',c.calculation_status,'context_rule',CASE WHEN EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date=d+1) THEN 'R188_WEEKLY_OFF_BEFORE_PUBLIC_HOLIDAY' WHEN prevz.is_night_shift THEN 'R175_WEEKLY_OFF_CONTINUOUS_NIGHT' ELSE 'R187_WEEKLY_OFF_PREVIOUS_DAY_SHIFT' END,'comp_off_earned',c.comp_off_earned,'previous_shift',prevz.effective_shift_code,'next_shift',nextz.effective_shift_code,'previous_queue_existed',prior_exists,'previous_queue_unchanged',true,'next_queue_unchanged',true,'next_snapshot_hash',next_hash,'previous_snapshot_hash',prev_hash,'neighbor_unchanged',true,'schedule_unchanged',true,'other_credits_unchanged',true,'source_exports_verified',true,'target_verified',true,'source_coverage_verified',false,'finalization_authorized',false);
  INSERT INTO ta_uta_prod_private.r140_night_audit(batch_id,emp_code,work_date,status,detail) VALUES(p_batch,e,d,'VERIFIED',report)
   ON CONFLICT(batch_id,emp_code,work_date) DO UPDATE SET status=excluded.status,detail=excluded.detail,attempted_at=clock_timestamp() WHERE r140_night_audit.status='HOLD';
  IF NOT FOUND THEN RAISE EXCEPTION 'R140_AUDIT_CONFLICT';END IF;
  IF p_preview THEN RAISE EXCEPTION USING ERRCODE='ZX140',MESSAGE='PREVIEW';END IF;
  RETURN report;
 EXCEPTION WHEN SQLSTATE 'ZX140' THEN RETURN report;
 WHEN OTHERS THEN GET STACKED DIAGNOSTICS err=MESSAGE_TEXT;RETURN jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,250),'sqlstate',SQLSTATE);
 END;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$function$
;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.run_night_r175(p_day date, p_batch uuid, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE t timestamptz:=clock_timestamp();today date:=(t at time zone 'Asia/Bangkok')::date; k record; r jsonb; gate jsonb; routes jsonb:='{}'; n int:=0; ok int:=0; pending int; actionable int;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR p_day IS NULL OR p_batch IS NULL OR p_day<greatest(date'2026-12-02',today-62) OR p_day>today-1 THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_weekly_off_night_r175(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'f1eaa5457b34898253635295b878e279' OR md5(pg_get_functiondef('ta_uta_prod_private.apply_workday_night_r175(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '37148e8ab1cbff3ae148a45a3b054af5' OR md5(pg_get_functiondef('ta_uta_prod_private.default_night_context_r30k(text,date)'::regprocedure)) IS DISTINCT FROM 'bcc61f499dd870f220ba6ae042542349' OR md5(pg_get_functiondef('ta_uta_prod_private.default_weekly_off_night_context_r175(text,date)'::regprocedure)) IS DISTINCT FROM '0181f1ce7aaa5c8761efb1f61381f076' THEN RETURN jsonb_build_object('status','STOP_R175_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r93_verified_exports(p_day+1,p_day+1) z WHERE z.batch=p_batch) OR NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',p_day)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today) THEN RETURN jsonb_build_object('status','HOLD_SOURCE_OR_PERIOD');END IF;
 IF (t at time zone 'Asia/Bangkok')::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED')) OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN jsonb_build_object('status','YIELD_IMPORT_PRIORITY');END IF;
 gate:=ta_uta_prod_private.shared_postcheck_r70();IF gate->>'status' IS DISTINCT FROM 'POSTCHECK_OK' THEN RETURN gate||jsonb_build_object('r175_yield',true);END IF;
 FOR k IN SELECT s.emp_code,public._ta_expected_workday_v61448(s.emp_code,p_day) expected FROM ta_uta_prod_private.night_scope_r140(p_day) s LEFT JOIN ta_uta_prod_private.r140_night_audit a ON a.batch_id=p_batch AND a.emp_code=s.emp_code AND a.work_date=p_day
 WHERE s.route='NIGHT_PAIR_PENDING' AND public._ta_expected_workday_v61448(s.emp_code,p_day) IN(0,1) AND (a.emp_code IS NULL OR (a.status='HOLD' AND (a.detail->>'r175_night' IS DISTINCT FROM 'true' OR a.attempted_at<clock_timestamp()-interval'2 hours'))) ORDER BY s.emp_code LIMIT 12 LOOP
 EXIT WHEN n>0 AND clock_timestamp()-t>interval'18 seconds';
 r:=CASE WHEN k.expected=0 THEN ta_uta_prod_private.apply_weekly_off_night_r175(k.emp_code,p_day,p_batch,p_preview) ELSE ta_uta_prod_private.apply_workday_night_r175(k.emp_code,p_day,p_batch,p_preview) END;n:=n+1;
 routes:=jsonb_set(routes,array[r->>'status'],to_jsonb(coalesce((routes->>(r->>'status'))::int,0)+1),true);
 IF r->>'status' IN('BUSY_NO_CHANGES','YIELD_GATE','STOP_R140_BASELINE') THEN EXIT;END IF;
 IF r->>'status' IN('COMMITTED','PREVIEW_ROLLED_BACK') THEN ok:=ok+1;
 ELSIF NOT p_preview AND r->>'status' LIKE 'HOLD%' THEN INSERT INTO ta_uta_prod_private.r140_night_audit(batch_id,emp_code,work_date,status,detail) VALUES(p_batch,k.emp_code,p_day,'HOLD',r||jsonb_build_object('r175_night',true)) ON CONFLICT(batch_id,emp_code,work_date) DO UPDATE SET detail=excluded.detail,attempted_at=clock_timestamp() WHERE r140_night_audit.status='HOLD';
 END IF;
 END LOOP;
 SELECT count(*),count(*) filter(where a.emp_code is null OR (a.status='HOLD' AND (a.detail->>'r175_night' IS DISTINCT FROM 'true' OR a.attempted_at<clock_timestamp()-interval'2 hours'))) INTO pending,actionable FROM ta_uta_prod_private.night_scope_r140(p_day) s LEFT JOIN ta_uta_prod_private.r140_night_audit a ON a.batch_id=p_batch AND a.emp_code=s.emp_code AND a.work_date=p_day WHERE s.route='NIGHT_PAIR_PENDING' AND public._ta_expected_workday_v61448(s.emp_code,p_day) IN(0,1);
 RETURN jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ONLY' WHEN actionable>0 THEN 'R175_PROCESSING' WHEN pending>0 THEN 'R175_REVIEW_REQUIRED' ELSE 'R175_SCOPE_CHECKED' END,'work_date',p_day,'batch_id',p_batch,'pending',pending,'actionable',actionable,'last_tick_attempted',n,'last_tick_verified',ok,'routes',routes,'full_attendance_completion_verified',false);
END $function$
;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.run_night_r177(p_day date, p_batch uuid, p_preview boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
 SET lock_timeout TO '1s'
AS $function$
DECLARE t timestamptz:=clock_timestamp();today date:=(t at time zone 'Asia/Bangkok')::date; k record; r jsonb; gate jsonb; routes jsonb:='{}'; n int:=0; ok int:=0; pending int; actionable int;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR p_day IS NULL OR p_batch IS NULL OR p_day<greatest(date'2026-12-01',today-62) OR p_day>today-1 THEN RETURN jsonb_build_object('status','HOLD_SCOPE');END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_weekly_off_night_r175(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'f1eaa5457b34898253635295b878e279' OR md5(pg_get_functiondef('ta_uta_prod_private.apply_workday_night_r179(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '4bbac93fb0677e0964e37d67a5048df4' OR md5(pg_get_functiondef('ta_uta_prod_private.default_night_context_r30k(text,date)'::regprocedure)) IS DISTINCT FROM 'bcc61f499dd870f220ba6ae042542349' OR md5(pg_get_functiondef('ta_uta_prod_private.default_weekly_off_night_context_r175(text,date)'::regprocedure)) IS DISTINCT FROM '0181f1ce7aaa5c8761efb1f61381f076' OR md5(pg_get_functiondef('ta_uta_prod_private.apply_holiday_night_r179(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '06549623d1ab72a7cc2f59ff17ad1033' OR md5(pg_get_functiondef('ta_uta_prod_private.default_holiday_night_context_r179(text,date)'::regprocedure)) IS DISTINCT FROM '3336104032a3ee7314864f7ae822a255' OR md5(pg_get_functiondef('ta_uta_prod_private.apply_workday_night_r181(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'f462a9f80092673c403dafcd37e57f36' OR md5(pg_get_functiondef('ta_uta_prod_private.apply_workday_night_before_off_r184(text,date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '0e0c144c6a70da129b6604fd667e677b' THEN RETURN jsonb_build_object('status','STOP_R177_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r93_verified_exports(p_day+1,p_day+1) z WHERE z.batch=p_batch) OR NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',p_day)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=today AND p.attendance_certify_deadline>=today) THEN RETURN jsonb_build_object('status','HOLD_SOURCE_OR_PERIOD');END IF;
 IF (t at time zone 'Asia/Bangkok')::time BETWEEN time'20:45' AND time'21:40' OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED')) OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN jsonb_build_object('status','YIELD_IMPORT_PRIORITY');END IF;
 gate:=ta_uta_prod_private.shared_postcheck_r70();IF gate->>'status' IS DISTINCT FROM 'POSTCHECK_OK' THEN RETURN gate||jsonb_build_object('r175_yield',true);END IF;
 FOR k IN SELECT s.emp_code,public._ta_expected_workday_v61448(s.emp_code,p_day) expected FROM ta_uta_prod_private.night_scope_r140(p_day) s LEFT JOIN ta_uta_prod_private.r140_night_audit a ON a.batch_id=p_batch AND a.emp_code=s.emp_code AND a.work_date=p_day
 WHERE s.route='NIGHT_PAIR_PENDING' AND public._ta_expected_workday_v61448(s.emp_code,p_day) IN(0,1) AND (a.emp_code IS NULL OR (a.status='HOLD' AND (a.detail->>'r181_night' IS DISTINCT FROM 'true' OR a.attempted_at<clock_timestamp()-interval'2 hours'))) ORDER BY s.emp_code LIMIT 12 LOOP
 EXIT WHEN n>0 AND clock_timestamp()-t>interval'18 seconds';
 r:=CASE WHEN k.expected=0 AND EXISTS(SELECT 1 FROM public.holidays WHERE holiday_date=p_day) THEN ta_uta_prod_private.apply_holiday_night_r179(k.emp_code,p_day,p_batch,p_preview) WHEN k.expected=0 THEN ta_uta_prod_private.apply_weekly_off_night_r175(k.emp_code,p_day,p_batch,p_preview) ELSE ta_uta_prod_private.apply_workday_night_r179(k.emp_code,p_day,p_batch,p_preview) END;
 IF k.expected=1 AND r->>'status'='HOLD_OWNERSHIP' THEN r:=ta_uta_prod_private.apply_workday_night_r181(k.emp_code,p_day,p_batch,p_preview);END IF;
 IF k.expected=1 AND r->>'status'='HOLD_NEXT_OWNERSHIP' THEN r:=ta_uta_prod_private.apply_workday_night_before_off_r184(k.emp_code,p_day,p_batch,p_preview);END IF;
 n:=n+1;
 routes:=jsonb_set(routes,array[r->>'status'],to_jsonb(coalesce((routes->>(r->>'status'))::int,0)+1),true);
 IF r->>'status' IN('BUSY_NO_CHANGES','YIELD_GATE','STOP_R140_BASELINE') THEN EXIT;END IF;
 IF r->>'status' IN('COMMITTED','PREVIEW_ROLLED_BACK') THEN ok:=ok+1;
 ELSIF NOT p_preview AND r->>'status' LIKE 'HOLD%' THEN INSERT INTO ta_uta_prod_private.r140_night_audit(batch_id,emp_code,work_date,status,detail) VALUES(p_batch,k.emp_code,p_day,'HOLD',r||jsonb_build_object('r179_night',true,'r181_night',true,'r184_night',true)) ON CONFLICT(batch_id,emp_code,work_date) DO UPDATE SET detail=excluded.detail,attempted_at=clock_timestamp() WHERE r140_night_audit.status='HOLD';
 END IF;
 END LOOP;
 SELECT count(*),count(*) filter(where a.emp_code is null OR (a.status='HOLD' AND (a.detail->>'r181_night' IS DISTINCT FROM 'true' OR a.attempted_at<clock_timestamp()-interval'2 hours'))) INTO pending,actionable FROM ta_uta_prod_private.night_scope_r140(p_day) s LEFT JOIN ta_uta_prod_private.r140_night_audit a ON a.batch_id=p_batch AND a.emp_code=s.emp_code AND a.work_date=p_day WHERE s.route='NIGHT_PAIR_PENDING' AND public._ta_expected_workday_v61448(s.emp_code,p_day) IN(0,1);
 RETURN jsonb_build_object('status',CASE WHEN p_preview THEN 'PREVIEW_ONLY' WHEN actionable>0 THEN 'R177_PROCESSING' WHEN pending>0 THEN 'R177_REVIEW_REQUIRED' ELSE 'R177_SCOPE_CHECKED' END,'work_date',p_day,'batch_id',p_batch,'pending',pending,'actionable',actionable,'last_tick_attempted',n,'last_tick_verified',ok,'routes',routes,'full_attendance_completion_verified',false);
END $function$
;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_texttime_scheduled_r175()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET lock_timeout TO '1s'
 SET statement_timeout TO '240s'
AS $function$
DECLARE r jsonb;n jsonb;t timestamptz:=clock_timestamp();
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R175_OWNER'; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r173()'::regprocedure)) IS DISTINCT FROM 'b92c38cc34c3c5fc3e55dceac1c0521f' OR md5(pg_get_functiondef('ta_uta_prod_private.run_night_r175(date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'b742db33ce7c7adf13766d7d1b4e0c82' THEN RETURN jsonb_build_object('status','STOP_R175_BASELINE'); END IF;
 r:=ta_uta_prod_private.tick_texttime_scheduled_r173();
 IF r->>'status' NOT IN('R172_DAY_SCOPE_CHECKED','R172_DAY_REVIEW_REQUIRED') OR clock_timestamp()-t>interval'20 seconds' OR r->>'batch_id' IS NULL OR r->>'work_date' IS NULL THEN RETURN r;END IF;
 BEGIN n:=ta_uta_prod_private.run_night_r175((r->>'work_date')::date-1,(r->>'batch_id')::uuid,false);
 EXCEPTION WHEN OTHERS THEN n:=jsonb_build_object('status','R175_DEFERRED_ERROR','sqlstate',SQLSTATE);END;
 RETURN r||jsonb_build_object('r175_night',n);
END $function$
;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_texttime_scheduled_r177()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET lock_timeout TO '1s'
 SET statement_timeout TO '240s'
AS $function$
DECLARE t timestamptz:=clock_timestamp();today date:=(t at time zone 'Asia/Bangkok')::date;m int:=extract(minute from t at time zone 'Asia/Bangkok')::int;r jsonb;n jsonb;k record;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R177_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r175()'::regprocedure))<>'77962d12d677e1b4904f8a9e7d43d290' OR md5(pg_get_functiondef('ta_uta_prod_private.run_night_r177(date,uuid,boolean)'::regprocedure))<>'30004d1afb96c3a9850ec585dadc9351' OR md5(pg_get_functiondef('ta_uta_prod_private.run_mixed_offday_r182(integer,boolean)'::regprocedure)) IS DISTINCT FROM '33914cc0cac237c04b4e93298f9c2277' THEN RETURN jsonb_build_object('status','STOP_R177_BASELINE');END IF;
 r:=ta_uta_prod_private.tick_texttime_scheduled_r175();
 IF m%10=4 AND clock_timestamp()-t<interval'5 seconds' AND r->>'status'='NO_LIVE_BATCH' THEN BEGIN n:=ta_uta_prod_private.run_mixed_offday_r182(3,false);EXCEPTION WHEN OTHERS THEN n:=jsonb_build_object('status','R182_DEFERRED_ERROR','sqlstate',SQLSTATE);END;RETURN r||jsonb_build_object('r182_mixed_offday',n);END IF;
 IF m%10 NOT IN(1,7) OR clock_timestamp()-t>interval'12 seconds' OR r->>'status' IS DISTINCT FROM 'NO_LIVE_BATCH' THEN RETURN r;END IF;
 SELECT v.export_day,v.batch INTO k FROM (SELECT z.*,row_number() over(order by export_day)-1 rn,count(*) over() cnt FROM ta_uta_prod_private.r93_verified_exports(greatest(date'2026-12-02',today-61),today) z) v WHERE v.rn=mod(floor(extract(epoch from t)/300)::bigint,v.cnt);
 IF NOT FOUND THEN RETURN r;END IF;
 BEGIN n:=ta_uta_prod_private.run_night_r177(k.export_day-1,k.batch,false);EXCEPTION WHEN OTHERS THEN n:=jsonb_build_object('status','R177_DEFERRED_ERROR','sqlstate',SQLSTATE);END;
 RETURN r||jsonb_build_object('r177_historical_night',n);
END $function$
;

