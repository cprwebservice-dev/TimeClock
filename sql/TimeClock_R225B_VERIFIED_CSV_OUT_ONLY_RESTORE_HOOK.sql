-- R225B: permit verified OUT-only restoration when every target CSV receipt is completed and corroborates the exact minute and direction. Existing permit, lock, period, source and shift checks remain.
BEGIN;
SET LOCAL lock_timeout='1s';
DO $g$ BEGIN IF md5(pg_get_functiondef('ta_uta_prod_private.restore_mature_single_out_r145()'::regprocedure)) IS DISTINCT FROM '69cdcd01018b2fe781e4ea56dd867734' THEN RAISE EXCEPTION 'R225B_BASELINE';END IF;END $g$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.restore_mature_single_out_r145()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
DECLARE k ta_uta_prod_private.r145_out_permits%rowtype; d date:=NEW.work_date; e text:=NEW.emp_code;z record;
BEGIN
 IF current_user<>'postgres' OR NEW.first_in IS NOT NULL OR NEW.last_out IS NOT NULL OR NEW.locked_at IS NOT NULL OR NEW.confirmed_at IS NOT NULL OR NEW.expected_day IS DISTINCT FROM 1 OR NEW.is_night_shift IS DISTINCT FROM false THEN RETURN NEW;END IF;
 SELECT * INTO k FROM ta_uta_prod_private.r145_out_permits p WHERE p.emp_code=e AND p.work_date=d;
 IF NOT FOUND THEN RETURN NEW;END IF;
 IF TG_OP='UPDATE' THEN
 IF OLD.locked_at IS NOT NULL OR OLD.confirmed_at IS NOT NULL OR OLD.first_in IS NOT NULL OR (OLD.last_out IS NOT NULL AND (OLD.source_out_date+OLD.last_out IS DISTINCT FROM k.punch_at)) THEN RETURN NEW;END IF;
 END IF;
 IF NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',d)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=(clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::date AND p.attendance_certify_deadline>=(clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::date)
 OR public._ta_expected_workday_v61448(e,d) IS DISTINCT FROM 1 OR public._ta_missing_punch_hold_r28b(e,d) IS DISTINCT FROM true OR public._ta_is_employee_suspended_v616az(e,d) IS DISTINCT FROM false
 OR EXISTS(SELECT 1 FROM public.ta_attendance_certifications WHERE emp_code=e AND work_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_time_correction_requests WHERE emp_code=e AND work_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_portal_partial_leave_overlays_v61511 WHERE emp_code=e AND work_date=d AND is_active)
 OR EXISTS(SELECT 1 FROM public.ta_leave_requests l JOIN public.ta_leave_request_days ld ON ld.request_id=l.id WHERE l.emp_code=e AND ld.leave_date=d)
 OR EXISTS(SELECT 1 FROM public.ta_daily_work_plans p WHERE p.emp_code=e AND p.work_date=d AND p.status<>'CANCELLED' AND (p.status IS DISTINCT FROM 'CONFIRMED' OR p.template_code NOT IN('ST5','ST6','SINGLE_0830','SINGLE_0830_1730','SINGLE_0830_1800') OR p.calculation_note IS DISTINCT FROM 'V6.14.4 NORMAL' OR p.day_override_type IS NOT NULL OR p.custom_segments IS NOT NULL OR p.customer_window_start IS NOT NULL OR p.customer_window_end IS NOT NULL OR p.source_leave_request_id IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.ta_schedule_rule_assignments WHERE emp_code=e AND work_date=d)
 OR EXISTS(SELECT 1 FROM public._ta_previous_cross_midnight_context_v61450(e,d) p WHERE p.previous_cross_midnight OR p.previous_owned_until_at>=k.punch_at)
 OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts r WHERE r.emp_code=e AND r.punch_date=d AND NOT (r.status='HOLD_CROSS_SOURCE_MINUTE' AND upper(r.mode)='OUT' AND date_trunc('minute',r.punch_date+r.punch_time)=date_trunc('minute',k.punch_at) AND EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_finish_receipts f JOIN public.ta_time_csv_import_batches b ON b.id=f.batch_id AND b.status='COMPLETED' WHERE f.batch_id=r.batch_id)))
 OR (SELECT count(*) FROM public.time_logs WHERE emp_code=e AND inout_date=d)<>1
 THEN RETURN NEW;END IF;
 SELECT * INTO z FROM public._ta_resolve_effective_normal_shift_v61476(e,d);
 IF NOT FOUND OR z.is_night_shift IS DISTINCT FROM false OR z.is_workday IS DISTINCT FROM true OR z.effective_shift_code IS DISTINCT FROM k.shift_code OR z.shift_start_time IS DISTINCT FROM time'08:30' OR z.shift_end_time IS DISTINCT FROM (CASE WHEN k.shift_code='STD' THEN time'18:00' ELSE time'17:30' END) OR k.punch_at NOT BETWEEN d+z.shift_end_time-interval'3 hours' AND d+z.shift_end_time+interval'3 hours' THEN RETURN NEW;END IF;
 IF NOT EXISTS(SELECT 1 FROM public.time_logs l JOIN public.ta_texttime_raw_punches_v616gm02 r ON r.id=k.raw_punch_id AND r.batch_id=k.batch_id AND r.parse_status='VALID' AND public.normalize_emp_code(r.emp_code)=e AND r.punch_date=d AND r.punch_date+r.punch_time=k.punch_at
 WHERE l.emp_code=e AND l.inout_date=d AND l.inout_date+l.inout_time=k.punch_at AND l.normalized_mode='OUT' AND l.source_file='TEXTTIME_R145_SINGLE_OUT' AND l.raw_data->>'raw_punch_id'=k.raw_punch_id::text AND l.raw_data->>'batch_id'=k.batch_id::text AND l.raw_data->>'intake_version'='R145_SINGLE_OUT')
 THEN RETURN NEW;END IF;
 NEW.last_out:=k.punch_at::time;NEW.source_out_date:=d;
 NEW.raw_meta:=coalesce(NEW.raw_meta,'{}'::jsonb)||jsonb_build_object('r145_verified_single_out',true,'matched_out_at',k.punch_at,'out_match_type','R145_VERIFIED_OUT_ONLY','source_coverage_verified',false);
 RETURN NEW;
END $function$
;
COMMIT;