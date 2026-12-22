-- Production migration 20261221164907: r167_detail_view_canonical_punch_timestamp_fallback
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
DO $guard$ BEGIN IF md5(pg_get_viewdef('public.ta_attendance_detail_view'::regclass,true)) IS DISTINCT FROM 'efc44985de4e8c0ead912e6eb69ee1e7' OR NOT EXISTS(SELECT 1 FROM pg_class WHERE oid='public.ta_attendance_detail_view'::regclass AND reloptions @> ARRAY['security_invoker=true']) THEN RAISE EXCEPTION 'R167 view baseline changed';END IF;END $guard$;
CREATE OR REPLACE VIEW public.ta_attendance_detail_view WITH(security_invoker=true) AS  SELECT aw.work_date,
    aw.display_date,
    aw.emp_code,
    aw.full_name,
    aw.position_name,
    aw.department,
    aw.zone,
    aw.area,
    aw.sub_area,
    aw.car_team,
    aw.manager_department,
    aw.manager_division,
    aw.pc,
    aw.auto_shift_code,
    aw.suggested_shift_code,
    aw.suggestion_confidence,
    aw.suggestion_reason,
    aw.assigned_shift_code,
    aw.effective_shift_code,
    aw.effective_shift_source,
    sm.shift_name AS effective_shift_name,
    sm.start_time AS effective_shift_start,
    sm.end_time AS effective_shift_end,
    sm.is_night_shift AS effective_is_night_shift,
    sm.is_workday AS effective_is_workday,
    aw.scheduled_start_at,
    aw.scheduled_end_at,
    aw.scheduled_minutes,
    aw.first_in,
    aw.last_out,
    aw.source_in_date,
    aw.source_out_date,
    COALESCE(aw.actual_in_at, CASE WHEN aw.work_date>=DATE '2026-12-01' THEN aw.source_in_date+aw.first_in END) AS actual_in_at,
    COALESCE(aw.actual_out_at, CASE WHEN aw.work_date>=DATE '2026-12-01' THEN aw.source_out_date+aw.last_out END) AS actual_out_at,
    aw.gross_work_minutes,
        CASE
            WHEN COALESCE(aw.actual_in_at, CASE WHEN aw.work_date>=DATE '2026-12-01' THEN aw.source_in_date+aw.first_in END) IS NOT NULL AND COALESCE(aw.actual_out_at, CASE WHEN aw.work_date>=DATE '2026-12-01' THEN aw.source_out_date+aw.last_out END) IS NOT NULL THEN 'COMPLETE'::text
            WHEN COALESCE(aw.actual_in_at, CASE WHEN aw.work_date>=DATE '2026-12-01' THEN aw.source_in_date+aw.first_in END) IS NOT NULL AND COALESCE(aw.actual_out_at, CASE WHEN aw.work_date>=DATE '2026-12-01' THEN aw.source_out_date+aw.last_out END) IS NULL THEN 'MISSING_OUT'::text
            WHEN COALESCE(aw.actual_in_at, CASE WHEN aw.work_date>=DATE '2026-12-01' THEN aw.source_in_date+aw.first_in END) IS NULL AND COALESCE(aw.actual_out_at, CASE WHEN aw.work_date>=DATE '2026-12-01' THEN aw.source_out_date+aw.last_out END) IS NOT NULL THEN 'MISSING_IN'::text
            ELSE 'NO_TIME'::text
        END AS time_pair_status,
        CASE
            WHEN aw.attendance_result = 'NEED_REVIEW'::text THEN 'NEED_REVIEW'::text
            WHEN aw.attendance_result = 'WORKED_ON_OFFDAY'::text THEN 'WORKED_ON_OFFDAY'::text
            WHEN aw.attendance_result = 'ABSENT'::text THEN 'ABSENT'::text
            WHEN aw.attendance_result = ANY (ARRAY['MISSING_IN'::text, 'MISSING_OUT'::text, 'INVALID_TIME'::text]) THEN 'INCOMPLETE_TIME'::text
            ELSE 'NORMAL'::text
        END AS attendance_status,
    aw.expected_day,
    aw.schedule_status,
    aw.calculation_status,
    h.holiday_name,
        CASE
            WHEN h.holiday_date IS NOT NULL THEN true
            ELSE false
        END AS is_public_holiday,
    aw.confirmed_by,
    aw.confirmed_at,
    aw.locked_at,
    aw.updated_at,
    aw.applied_break_minutes,
    aw.net_work_minutes,
    aw.late_minutes,
    aw.early_leave_minutes,
    aw.worked_on_offday,
    aw.attendance_result,
    aw.calculation_note,
    aw.calculated_at
   FROM attendance_workday aw
     LEFT JOIN shift_master sm ON sm.shift_code = aw.effective_shift_code
     LEFT JOIN holidays h ON h.holiday_date = aw.work_date;
