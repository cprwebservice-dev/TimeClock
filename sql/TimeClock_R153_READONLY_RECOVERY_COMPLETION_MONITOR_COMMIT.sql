-- R153: read-only current recovery inventory. Bounded seven-day slices, no write/cron.
-- Every recovery cohort item is an employee/work-date key; classifications are mutually exclusive.
-- Source signals are review candidates, not validated missing attendance. Prior audit is separate.
CREATE FUNCTION ta_uta_prod_private.recovery_completion_r153(p_start date,p_end date)
RETURNS jsonb LANGUAGE plpgsql STABLE
SET search_path TO 'pg_catalog'
SET "TimeZone" TO 'UTC'
AS $r153$
DECLARE result jsonb;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R153_OWNER' USING ERRCODE='42501'; END IF;
 IF p_start IS NULL OR p_end IS NULL OR NOT isfinite(p_start) OR NOT isfinite(p_end)
 OR p_start<date'2026-11-01' OR p_end<p_start OR p_end-p_start>6 OR p_end>=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date
 THEN RAISE EXCEPTION 'R153_RANGE_7_DAYS_ONLY' USING ERRCODE='22023'; END IF;
 WITH dates AS MATERIALIZED (
 SELECT g.d::date d FROM generate_series(greatest(p_start,date'2026-12-01'),p_end,interval '1 day') g(d)
), exports AS MATERIALIZED (
 SELECT * FROM ta_uta_prod_private.r93_verified_exports(greatest(p_start,date'2026-12-01'),p_end+1)
), mature AS MATERIALIZED (
 SELECT d.d FROM dates d JOIN exports e ON e.export_day=d.d JOIN exports n ON n.export_day=d.d+1
), master AS MATERIALIZED (
 SELECT DISTINCT public.normalize_emp_code(e."EmployeeId") emp_code,d.d work_date FROM mature d JOIN public.employees e ON e.start_date<=d.d AND coalesce(e.resign_date,'infinity'::date)>=d.d
 WHERE nullif(public.normalize_emp_code(e."EmployeeId"),'') IS NOT NULL
), aw AS MATERIALIZED (
 SELECT emp_code,work_date,first_in,last_out,actual_in_at,actual_out_at,source_in_date,source_out_date,expected_day,locked_at,confirmed_at
 FROM public.attendance_workday WHERE work_date BETWEEN p_start-1 AND p_end+1
), ca AS MATERIALIZED (
 SELECT emp_code,work_date,expected_day,day_type,planned_start_at ps,planned_end_at pe,certificate_id,time_correction_request_id,leave_request_id
 FROM public.ta_attendance_calculations WHERE work_date BETWEEN p_start AND p_end AND work_date>=date'2026-11-01'
), calc_status AS MATERIALIZED (
 SELECT emp_code,work_date,calculation_status FROM public.ta_attendance_calculations WHERE work_date BETWEEN p_start AND p_end
), owned AS MATERIALIZED (
 SELECT emp_code,coalesce(source_in_date+first_in,actual_in_at) ts FROM aw WHERE first_in IS NOT NULL OR actual_in_at IS NOT NULL
 UNION SELECT emp_code,coalesce(source_out_date+last_out,actual_out_at) FROM aw WHERE last_out IS NOT NULL OR actual_out_at IS NOT NULL
), stamps AS MATERIALIZED (
 SELECT DISTINCT public.normalize_emp_code(r.emp_code) emp_code,r.punch_date d,r.punch_date+r.punch_time ts
 FROM public.ta_texttime_raw_punches_v616gm02 r JOIN public.ta_texttime_import_batches_v616gm02 b ON b.id=r.batch_id AND b.source='EMAIL'
 WHERE r.parse_status='VALID' AND r.punch_date BETWEEN p_start-1 AND p_end+1 AND r.punch_time IS NOT NULL
 UNION
 SELECT DISTINCT public.normalize_emp_code(l.emp_code),l.inout_date,l.inout_date+l.inout_time FROM public.time_logs l
 WHERE l.inout_date BETWEEN p_start-1 AND p_end+1 AND l.verify_mode='CSV_EXPLICIT_MODE' AND l.inout_time IS NOT NULL
), free AS MATERIALIZED (
 SELECT s.* FROM stamps s WHERE nullif(s.emp_code,'') IS NOT NULL AND NOT EXISTS(SELECT 1 FROM owned o WHERE o.emp_code=s.emp_code AND o.ts=s.ts)
), audit_rows AS MATERIALIZED (
 SELECT 'r138_intake_pair_audit' lane,emp_code,work_date,status,attempted_at FROM ta_uta_prod_private.r138_intake_pair_audit WHERE work_date BETWEEN p_start AND p_end
 UNION ALL
 SELECT 'r139_csv_boundary_audit' lane,emp_code,work_date,status,attempted_at FROM ta_uta_prod_private.r139_csv_boundary_audit WHERE work_date BETWEEN p_start AND p_end
 UNION ALL
 SELECT 'r140_night_audit' lane,emp_code,work_date,status,attempted_at FROM ta_uta_prod_private.r140_night_audit WHERE work_date BETWEEN p_start AND p_end
 UNION ALL
 SELECT 'r144_single_in_audit' lane,emp_code,work_date,status,attempted_at FROM ta_uta_prod_private.r144_single_in_audit WHERE work_date BETWEEN p_start AND p_end
 UNION ALL
 SELECT 'r145_single_out_audit' lane,emp_code,work_date,status,attempted_at FROM ta_uta_prod_private.r145_single_out_audit WHERE work_date BETWEEN p_start AND p_end
 UNION ALL
 SELECT 'r149_night_in_audit' lane,emp_code,work_date,status,attempted_at FROM ta_uta_prod_private.r149_night_in_audit WHERE work_date BETWEEN p_start AND p_end
 UNION ALL
 SELECT 'r44b4_recovery_audit' lane,emp_code,work_date,status,attempted_at FROM ta_uta_prod_private.r44b4_recovery_audit WHERE work_date BETWEEN p_start AND p_end
 UNION ALL
 SELECT 'r44b5_recovery_audit' lane,emp_code,work_date,status,attempted_at FROM ta_uta_prod_private.r44b5_recovery_audit WHERE work_date BETWEEN p_start AND p_end
 UNION ALL
 SELECT 'r44s043_recovery_audit' lane,emp_code,work_date,status,attempted_at FROM ta_uta_prod_private.r44s043_recovery_audit WHERE work_date BETWEEN p_start AND p_end
 UNION ALL
 SELECT 'r45_context_recovery_audit' lane,emp_code,work_date,status,attempted_at FROM ta_uta_prod_private.r45_context_recovery_audit WHERE work_date BETWEEN p_start AND p_end
 UNION ALL
 SELECT 'r45_rawpair_recovery_audit' lane,emp_code,work_date,status,attempted_at FROM ta_uta_prod_private.r45_rawpair_recovery_audit WHERE work_date BETWEEN p_start AND p_end
 UNION ALL
 SELECT 'r46_context_recovery_audit' lane,emp_code,work_date,status,attempted_at FROM ta_uta_prod_private.r46_context_recovery_audit WHERE work_date BETWEEN p_start AND p_end
 UNION ALL
 SELECT 'r46_natural_off_audit' lane,emp_code,work_date,status,attempted_at FROM ta_uta_prod_private.r46_natural_off_audit WHERE work_date BETWEEN p_start AND p_end
 UNION ALL
 SELECT 'r58_worked_off_audit' lane,emp_code,work_date,status,attempted_at FROM ta_uta_prod_private.r58_worked_off_audit WHERE work_date BETWEEN p_start AND p_end
 UNION ALL
 SELECT 'r60_single_in_audit' lane,emp_code,work_date,status,attempted_at FROM ta_uta_prod_private.r60_single_in_audit WHERE work_date BETWEEN p_start AND p_end
 UNION ALL
 SELECT 'r64_workday_single_audit' lane,emp_code,work_date,status,attempted_at FROM ta_uta_prod_private.r64_workday_single_audit WHERE work_date BETWEEN p_start AND p_end
 UNION ALL
 SELECT 'r66_single_out_audit' lane,emp_code,work_date,status,attempted_at FROM ta_uta_prod_private.r66_single_out_audit WHERE work_date BETWEEN p_start AND p_end
 UNION ALL
 SELECT 'r75b_night_audit' lane,emp_code,work_date,status,attempted_at FROM ta_uta_prod_private.r75b_night_audit WHERE work_date BETWEEN p_start AND p_end
 UNION ALL
 SELECT 'r79_holiday_audit' lane,emp_code,work_date,status,attempted_at FROM ta_uta_prod_private.r79_holiday_audit WHERE work_date BETWEEN p_start AND p_end
 UNION ALL
 SELECT 'r136_finished_day_audit',emp_code,work_date,'VERIFIED',verified_at FROM ta_uta_prod_private.r136_finished_day_audit WHERE work_date BETWEEN p_start AND p_end AND verified_at IS NOT NULL AND detail->>'status'='COMMITTED'
 UNION ALL
 SELECT 'r48_main_std_audit',emp_code,work_date,'VERIFIED',attempted_at FROM ta_uta_prod_private.r48_main_std_audit WHERE work_date BETWEEN p_start AND p_end AND detail->>'status'='COMMITTED'
), audit_lane AS MATERIALIZED (
 SELECT DISTINCT ON(emp_code,work_date,lane) emp_code,work_date,lane,status,attempted_at FROM audit_rows ORDER BY emp_code,work_date,lane,attempted_at DESC NULLS LAST,status
), audited AS MATERIALIZED (
 SELECT emp_code,work_date,max(attempted_at) FILTER(WHERE status='VERIFIED') last_verified,
 max(attempted_at) FILTER(WHERE status='HOLD' OR status LIKE 'HOLD_%') last_hold,
 max(attempted_at) FILTER(WHERE status='PENDING_POSTCHECK') last_pending,
 max(attempted_at) FILTER(WHERE status='POSTCHECK_FAILED') last_failed
 FROM audit_lane GROUP BY 1,2
), keys AS MATERIALIZED (
 SELECT emp_code,work_date FROM master
 UNION SELECT emp_code,work_date FROM aw WHERE work_date IN(SELECT d FROM mature)
 UNION SELECT emp_code,work_date FROM ca WHERE work_date IN(SELECT d FROM mature)
 UNION SELECT emp_code,work_date FROM audited WHERE work_date IN(SELECT d FROM mature)
 UNION SELECT emp_code,d FROM free WHERE d IN(SELECT d FROM mature)
), cert AS MATERIALIZED (
 SELECT DISTINCT emp_code,work_date FROM public.ta_attendance_certifications WHERE work_date BETWEEN p_start AND p_end
), eligible_gf AS MATERIALIZED (
 SELECT emp_code,work_date FROM public.ta_pattern_gf_punch_days_v616gf g WHERE g.work_date BETWEEN p_start AND p_end AND g.status='PENDING' AND public._ta_missing_punch_hold_r28b(g.emp_code,g.work_date)
), facts AS MATERIALIZED (
 SELECT k.*,m.emp_code IS NOT NULL in_master,a.emp_code IS NOT NULL has_aw,c.emp_code IS NOT NULL has_calc,
 (a.first_in IS NOT NULL OR a.actual_in_at IS NOT NULL) has_in,(a.last_out IS NOT NULL OR a.actual_out_at IS NOT NULL) has_out,
 coalesce(a.source_in_date+a.first_in,a.actual_in_at) ai,coalesce(a.source_out_date+a.last_out,a.actual_out_at) ao,
 c.ps,c.pe,coalesce(c.expected_day,a.expected_day,0) expected_day,coalesce(c.day_type,'UNKNOWN') day_type,cs.calculation_status,
 (a.locked_at IS NOT NULL OR a.confirmed_at IS NOT NULL OR c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL OR c.leave_request_id IS NOT NULL OR cert.emp_code IS NOT NULL OR coalesce(c.day_type,'') IN('LEAVE','SUSPENSION','SUSPENDED')
 OR NOT coalesce(p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date AND p.attendance_certify_deadline>=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date,false)) protected,
 u.last_verified,u.last_hold,u.last_pending,u.last_failed,g.emp_code IS NOT NULL gf_pending,
 coalesce(e.active,false) snapshot_active
 FROM keys k LEFT JOIN master m USING(emp_code,work_date) LEFT JOIN aw a USING(emp_code,work_date) LEFT JOIN ca c USING(emp_code,work_date)
 LEFT JOIN calc_status cs USING(emp_code,work_date) LEFT JOIN cert USING(emp_code,work_date) LEFT JOIN audited u USING(emp_code,work_date) LEFT JOIN eligible_gf g USING(emp_code,work_date)
 LEFT JOIN public.ta_system_periods p ON p.period_month=date_trunc('month',k.work_date)::date
 LEFT JOIN ta_uta_prod_private.latest_email_evaluation_r95 e USING(emp_code,work_date)
), signal AS MATERIALIZED (
 SELECT f.emp_code,f.work_date,
 bool_or(z.d=f.work_date) same_day,
 bool_or((NOT f.has_in AND z.ts BETWEEN f.ps-interval '3h' AND f.ps+interval '3h') OR (NOT f.has_out AND z.ts BETWEEN f.pe-interval '3h' AND f.pe+interval '3h')) window_signal,
 bool_or(f.has_in AND f.has_out AND ((z.ts<f.ai AND z.ts BETWEEN f.ps-interval '3h' AND f.ps+interval '3h') OR (z.ts>f.ao AND z.ts BETWEEN f.pe-interval '3h' AND f.pe+interval '3h'))) extra_window
 FROM facts f JOIN free z ON z.emp_code=f.emp_code AND z.d BETWEEN f.work_date-1 AND f.work_date+1 GROUP BY 1,2
), flags AS MATERIALIZED (
 SELECT f.*,coalesce(s.same_day,false) same_day,coalesce(s.window_signal,false) window_signal,coalesce(s.extra_window,false) extra_window,
 coalesce(f.last_failed>coalesce(f.last_verified,'-infinity'::timestamptz),false) postcheck_failed,
 coalesce(f.last_pending>coalesce(f.last_verified,'-infinity'::timestamptz),false) postcheck_pending,
 coalesce(f.last_hold>coalesce(f.last_verified,'-infinity'::timestamptz),false) hold_open
 FROM facts f LEFT JOIN signal s USING(emp_code,work_date)
), classified AS MATERIALIZED (
 SELECT f.*,CASE
 WHEN (postcheck_failed OR postcheck_pending) THEN 'POSTCHECK_REVIEW'
 WHEN protected AND (window_signal OR extra_window OR (same_day AND NOT(has_in AND has_out)) OR gf_pending OR hold_open OR (last_verified IS NOT NULL AND NOT(has_aw AND has_calc))) THEN 'PROTECTED'
 WHEN NOT in_master AND (same_day OR window_signal OR extra_window OR gf_pending OR hold_open) THEN 'OUTSIDE_MASTER_REVIEW'
 WHEN gf_pending THEN 'GF_PENDING'
 WHEN window_signal THEN 'WINDOW_REVIEW'
 WHEN extra_window THEN 'ADDITIONAL_PUNCH_REVIEW'
 WHEN hold_open OR (same_day AND NOT(has_in AND has_out)) OR (last_verified IS NOT NULL AND NOT(has_aw AND has_calc)) THEN 'CONTEXT_REVIEW'
 WHEN last_verified IS NOT NULL AND has_aw AND has_calc AND (has_in OR has_out OR expected_day=0 OR snapshot_active) THEN 'VERIFIED_CURRENT'
 WHEN last_verified IS NOT NULL THEN 'AUDIT_CONTEXT_REVIEW'
 ELSE 'NOT_IN_RECOVERY_COHORT' END bucket
 FROM flags f
), daily AS MATERIALIZED (
 SELECT d.d work_date,(d.d IN(SELECT d FROM mature)) mature,
 count(c.emp_code) FILTER(WHERE in_master) master_employee_days,
 count(c.emp_code) FILTER(WHERE last_verified IS NOT NULL) audit_verified,
 count(c.emp_code) FILTER(WHERE bucket='VERIFIED_CURRENT') verified_current,
 count(c.emp_code) FILTER(WHERE bucket='WINDOW_REVIEW') window_review,
 count(c.emp_code) FILTER(WHERE bucket='CONTEXT_REVIEW' OR bucket='AUDIT_CONTEXT_REVIEW') context_review,
 count(c.emp_code) FILTER(WHERE bucket='ADDITIONAL_PUNCH_REVIEW') additional_punch_review,
 count(c.emp_code) FILTER(WHERE bucket='GF_PENDING') gf_pending,
 count(c.emp_code) FILTER(WHERE bucket='POSTCHECK_REVIEW' AND postcheck_failed) postcheck_failed,
 count(c.emp_code) FILTER(WHERE bucket='POSTCHECK_REVIEW' AND NOT postcheck_failed) postcheck_pending,
 count(c.emp_code) FILTER(WHERE bucket='PROTECTED') protected,
 count(c.emp_code) FILTER(WHERE bucket='OUTSIDE_MASTER_REVIEW') outside_master_review,
 count(c.emp_code) FILTER(WHERE in_master AND NOT protected AND NOT has_aw AND NOT has_calc AND NOT(same_day OR window_signal)) master_no_rows_no_signal,
 count(c.emp_code) FILTER(WHERE in_master AND NOT protected AND has_aw<>has_calc) one_row_missing,
 count(c.emp_code) FILTER(WHERE in_master AND NOT protected AND expected_day=1 AND NOT(has_in AND has_out) AND NOT(same_day OR window_signal) AND NOT snapshot_active AND calculation_status IS DISTINCT FROM 'ABSENT') incomplete_no_evaluation,
 count(c.emp_code) FILTER(WHERE in_master AND snapshot_active AND NOT(has_in AND has_out) AND NOT(same_day OR window_signal)) missing_evaluated
 FROM dates d LEFT JOIN classified c ON d.d=c.work_date GROUP BY d.d
), totals AS MATERIALIZED (
 SELECT count(*) requested_days,count(*) FILTER(WHERE mature) mature_days,coalesce(sum(master_employee_days),0) master_employee_days,
 coalesce(sum(audit_verified),0) audit_verified,coalesce(sum(verified_current),0) verified_current,
 coalesce(sum(window_review),0) window_review,coalesce(sum(context_review),0) context_review,coalesce(sum(additional_punch_review),0) additional_punch_review,
 coalesce(sum(gf_pending),0) gf_pending,coalesce(sum(postcheck_failed),0) postcheck_failed,coalesce(sum(postcheck_pending),0) postcheck_pending,coalesce(sum(protected),0) protected,coalesce(sum(outside_master_review),0) outside_master_review,
 coalesce(sum(master_no_rows_no_signal),0) master_no_rows_no_signal,coalesce(sum(one_row_missing),0) one_row_missing,
 coalesce(sum(incomplete_no_evaluation),0) incomplete_no_evaluation,coalesce(sum(missing_evaluated),0) missing_evaluated
 FROM daily
), agg AS (
 SELECT t.*,window_review+context_review+additional_punch_review+gf_pending+postcheck_failed+postcheck_pending remaining,
 (SELECT count(*) FROM public.ta_texttime_auto_queue_v616gm06b WHERE status<>'COMPLETED') import_pending,
 (SELECT count(*) FROM dates d JOIN ta_uta_prod_private.assurance_snapshot_r91 a ON a.work_date=d.d WHERE d.d IN(SELECT d FROM mature) AND a.checked_at>=statement_timestamp()-interval'24 hours') independent_fresh_days,
 (SELECT count(*) FROM dates d JOIN ta_uta_prod_private.assurance_snapshot_r91 a ON a.work_date=d.d WHERE d.d IN(SELECT d FROM mature) AND coalesce((a.report->'attendance'->>'stored_view_mismatch')::int,0)>0) independent_mismatch_days,
 (SELECT count(*) FROM ta_uta_prod_private.r90_csv_endpoint_receipts WHERE punch_date BETWEEN p_start AND p_end AND status='HOLD_MODE_CONFLICT') csv_mode_conflict_receipts,
 (SELECT count(*) FROM cron.job WHERE jobid IN (6,7,13,14,17,19,21) AND active) active_jobs,
 (SELECT count(*) FROM cron.job_run_details WHERE jobid IN (6,7,13,14,17,19,21) AND start_time>statement_timestamp()-interval '30 minutes' AND status='failed') recent_cron_failures
 FROM totals t
)
SELECT jsonb_build_object('version','R153','as_of',statement_timestamp(),'start_date',p_start,'end_date',p_end,
'unit','EMPLOYEE_DAY','selected_days',p_end-p_start+1,'summary',to_jsonb(a)||jsonb_build_object('tracked_total',a.verified_current+a.remaining,
'tracked_progress_pct',CASE WHEN a.verified_current+a.remaining>0 THEN round(100.0*a.verified_current/(a.verified_current+a.remaining),2) END,
'status',CASE WHEN a.requested_days=0 THEN 'OUTSIDE_PRODUCTION_SCOPE' WHEN a.mature_days=0 THEN 'WAIT_VERIFIED_EXPORTS' WHEN a.remaining>0 THEN 'REVIEW_REQUIRED' WHEN a.mature_days<>a.requested_days OR p_start<date'2026-12-01' THEN 'WAIT_VERIFIED_EXPORTS' WHEN a.protected>0 OR a.outside_master_review>0 OR a.master_no_rows_no_signal>0 OR a.one_row_missing>0 OR a.incomplete_no_evaluation>0 OR a.import_pending>0 OR a.active_jobs<>7 OR a.recent_cron_failures>0 OR a.independent_fresh_days<>a.mature_days OR a.independent_mismatch_days>0 OR a.csv_mode_conflict_receipts>0 THEN 'SCOPE_REVIEW_REQUIRED' ELSE 'CHECKED_SCOPE_CLEAR' END),
'daily',(SELECT coalesce(jsonb_agg(to_jsonb(d) ORDER BY work_date),'[]'::jsonb) FROM daily d),
'coverage_note','TRACKED_SCOPE_NOT_FULL_SYSTEM_CERTIFICATION','full_e2e_certification_required',true) INTO result FROM agg a;
 RETURN result;
END $r153$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.recovery_completion_r153(date,date) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.ta_get_attendance_recovery_completion_r153(p_start_date date,p_end_date date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path TO ''
AS $r153_api$
BEGIN
 IF auth.uid() IS NULL OR NOT public.ta_is_hr_admin() THEN RAISE EXCEPTION 'HR_ADMIN_REQUIRED' USING ERRCODE='42501'; END IF;
 RETURN ta_uta_prod_private.recovery_completion_r153(p_start_date,p_end_date);
END $r153_api$;
REVOKE ALL ON FUNCTION public.ta_get_attendance_recovery_completion_r153(date,date) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ta_get_attendance_recovery_completion_r153(date,date) TO authenticated;
