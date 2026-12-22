-- Production migration 20261222074122; already applied. Retained for source history; do not re-run.
-- R191: read-only Monitor query performance; preserves R86 candidate semantics and worker functions.
SET LOCAL lock_timeout='2s';
DO $guard$
BEGIN
 IF ta_uta_prod_private.assert_baseline_r1() IS DISTINCT FROM 14 OR
 md5(pg_get_functiondef('ta_uta_prod_private.attendance_recovery_monitor_r88(date,date)'::regprocedure)) IS DISTINCT FROM 'bd8be76dedd63fc70cc99703fc1012a2' OR
 md5(pg_get_functiondef('public.ta_get_attendance_recovery_monitor_r98(date,date)'::regprocedure)) IS DISTINCT FROM '2a1467514175ec66cbb13d61330e264f' OR
 md5(pg_get_functiondef('ta_uta_prod_private.discover_blank_attendance_r86d(text)'::regprocedure)) IS DISTINCT FROM '370618144d8ea1b6066daacffd79060d' THEN
 RAISE EXCEPTION 'R191_BASELINE_CHANGED';
 END IF;
END $guard$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.attendance_recovery_monitor_r88(p_start date, p_end date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
DECLARE result jsonb;
BEGIN
 EXECUTE $query$WITH a AS MATERIALIZED (SELECT emp_code,work_date,first_in,last_out,actual_in_at,actual_out_at,source_in_date,source_out_date,locked_at,confirmed_at,expected_day FROM public.attendance_workday WHERE work_date BETWEEN $1-1 AND $2+1),
c AS MATERIALIZED (SELECT emp_code,work_date,expected_day,day_type,planned_start_at,planned_end_at,certificate_id,time_correction_request_id,leave_request_id FROM public.ta_attendance_calculations WHERE work_date BETWEEN $1 AND $2),
base AS MATERIALIZED (
 SELECT coalesce(a.emp_code,c.emp_code) emp_code,coalesce(a.work_date,c.work_date) work_date,a.emp_code IS NOT NULL has_aw,c.emp_code IS NOT NULL has_calc,
 coalesce(c.expected_day,a.expected_day,0) expected_day,coalesce(c.day_type,'UNKNOWN') day_type,c.planned_start_at,c.planned_end_at,
 (a.first_in IS NOT NULL OR a.actual_in_at IS NOT NULL) has_in,(a.last_out IS NOT NULL OR a.actual_out_at IS NOT NULL) has_out,
 (a.locked_at IS NOT NULL OR a.confirmed_at IS NOT NULL OR c.certificate_id IS NOT NULL OR c.time_correction_request_id IS NOT NULL OR c.leave_request_id IS NOT NULL OR coalesce(c.day_type,'') IN ('LEAVE','SUSPENSION','SUSPENDED')
 OR EXISTS(SELECT 1 FROM public.ta_attendance_certifications t WHERE t.emp_code=coalesce(a.emp_code,c.emp_code) AND t.work_date=coalesce(a.work_date,c.work_date))
 OR NOT EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',coalesce(a.work_date,c.work_date))::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date AND p.attendance_certify_deadline>=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date)) protected
 FROM a FULL JOIN c USING(emp_code,work_date) WHERE coalesce(a.work_date,c.work_date) BETWEEN $1 AND $2),
raw AS MATERIALIZED(SELECT DISTINCT public.normalize_emp_code(r.emp_code) emp_code,r.punch_date d,r.punch_date+r.punch_time ts FROM public.ta_texttime_raw_punches_v616gm02 r WHERE r.parse_status='VALID' AND r.punch_date BETWEEN $1-1 AND $2+1),
owned AS MATERIALIZED(SELECT emp_code,source_in_date+first_in ts FROM a WHERE source_in_date IS NOT NULL AND first_in IS NOT NULL UNION SELECT emp_code,source_out_date+last_out FROM a WHERE source_out_date IS NOT NULL AND last_out IS NOT NULL),
raw_flags AS MATERIALIZED(
 SELECT b.emp_code,b.work_date,bool_or(r.d=b.work_date) same_day,
 bool_or(((NOT b.has_in AND r.ts BETWEEN b.planned_start_at-interval '3 hours' AND b.planned_start_at+interval '3 hours') OR (NOT b.has_out AND r.ts BETWEEN b.planned_end_at-interval '3 hours' AND b.planned_end_at+interval '3 hours')) AND o.ts IS NULL) window_candidate
 FROM base b CROSS JOIN LATERAL (VALUES (b.work_date-1),(b.work_date),(b.work_date+1)) dd(d) JOIN raw r ON r.emp_code=b.emp_code AND r.d=dd.d LEFT JOIN owned o ON o.emp_code=r.emp_code AND o.ts=r.ts WHERE NOT(b.has_in AND b.has_out) GROUP BY b.emp_code,b.work_date),
facts AS MATERIALIZED(SELECT b.*,coalesce(r.same_day,false) same_day,coalesce(r.window_candidate,false) window_candidate,coalesce(g.status,'NO_QUEUE') worker_status FROM base b LEFT JOIN raw_flags r USING(emp_code,work_date) LEFT JOIN public.ta_pattern_gf_punch_days_v616gf g USING(emp_code,work_date)),
daily AS MATERIALIZED(SELECT work_date,count(*) FILTER(WHERE true) total_employee_days,count(*) FILTER(WHERE has_in AND has_out) complete_pair,count(*) FILTER(WHERE NOT has_in AND NOT has_out) blank_both,count(*) FILTER(WHERE has_in<>has_out) partial,count(*) FILTER(WHERE NOT has_aw) missing_aw,count(*) FILTER(WHERE NOT has_calc) missing_calc,count(*) FILTER(WHERE NOT(has_in AND has_out) AND same_day) raw_same_day,count(*) FILTER(WHERE NOT(has_in AND has_out) AND window_candidate AND NOT protected) window_review,count(*) FILTER(WHERE NOT(has_in AND has_out) AND same_day AND NOT window_candidate AND NOT protected) raw_same_day_only_review,count(*) FILTER(WHERE NOT(has_in AND has_out) AND (same_day OR window_candidate) AND protected) protected_raw,count(*) FILTER(WHERE NOT(has_in AND has_out) AND expected_day=1 AND NOT(same_day OR window_candidate) AND NOT protected) workday_no_raw_signal,count(*) FILTER(WHERE NOT(has_in AND has_out) AND day_type IN('WEEKLY_OFF','COMP_OFF','HOLIDAY','PUBLIC_HOLIDAY','DAY_OFF') AND same_day AND NOT protected) offday_raw_review,count(*) FILTER(WHERE worker_status='PENDING') gf_pending FROM facts GROUP BY work_date),
audit AS MATERIALIZED(SELECT emp_code,work_date,status,attempted_at,verified_at,coalesce(detail->>'recovery_lane','R44B4') lane FROM ta_uta_prod_private.r44b4_recovery_audit WHERE work_date BETWEEN $1 AND $2
UNION ALL
SELECT emp_code,work_date,status,attempted_at,verified_at,coalesce(detail->>'recovery_lane','R44B5') lane FROM ta_uta_prod_private.r44b5_recovery_audit WHERE work_date BETWEEN $1 AND $2
UNION ALL
SELECT emp_code,work_date,status,attempted_at,verified_at,coalesce(detail->>'recovery_lane','R44S043') lane FROM ta_uta_prod_private.r44s043_recovery_audit WHERE work_date BETWEEN $1 AND $2
UNION ALL
SELECT emp_code,work_date,status,attempted_at,verified_at,coalesce(detail->>'recovery_lane','R45_CONTEXT') lane FROM ta_uta_prod_private.r45_context_recovery_audit WHERE work_date BETWEEN $1 AND $2
UNION ALL
SELECT emp_code,work_date,status,attempted_at,verified_at,coalesce(detail->>'recovery_lane','R45_RAWPAIR') lane FROM ta_uta_prod_private.r45_rawpair_recovery_audit WHERE work_date BETWEEN $1 AND $2
UNION ALL
SELECT emp_code,work_date,status,attempted_at,verified_at,coalesce(detail->>'recovery_lane','R46_CONTEXT') lane FROM ta_uta_prod_private.r46_context_recovery_audit WHERE work_date BETWEEN $1 AND $2
UNION ALL
SELECT emp_code,work_date,status,attempted_at,verified_at,coalesce(detail->>'recovery_lane','R46_NATURAL_OFF') lane FROM ta_uta_prod_private.r46_natural_off_audit WHERE work_date BETWEEN $1 AND $2
UNION ALL
SELECT emp_code,work_date,status,attempted_at,verified_at,coalesce(detail->>'recovery_lane','R58_WORKED_OFF') lane FROM ta_uta_prod_private.r58_worked_off_audit WHERE work_date BETWEEN $1 AND $2
UNION ALL
SELECT emp_code,work_date,status,attempted_at,verified_at,coalesce(detail->>'recovery_lane','R60_SINGLE_IN') lane FROM ta_uta_prod_private.r60_single_in_audit WHERE work_date BETWEEN $1 AND $2
UNION ALL
SELECT emp_code,work_date,status,attempted_at,verified_at,coalesce(detail->>'recovery_lane','R64_WORKDAY_IN') lane FROM ta_uta_prod_private.r64_workday_single_audit WHERE work_date BETWEEN $1 AND $2
UNION ALL
SELECT emp_code,work_date,status,attempted_at,verified_at,coalesce(detail->>'recovery_lane','R66_WORKDAY_OUT') lane FROM ta_uta_prod_private.r66_single_out_audit WHERE work_date BETWEEN $1 AND $2
UNION ALL
SELECT emp_code,work_date,status,attempted_at,verified_at,coalesce(detail->>'recovery_lane','R75B_NIGHT') lane FROM ta_uta_prod_private.r75b_night_audit WHERE work_date BETWEEN $1 AND $2
UNION ALL
SELECT emp_code,work_date,status,attempted_at,verified_at,coalesce(detail->>'recovery_lane','R79_HOLIDAY') lane FROM ta_uta_prod_private.r79_holiday_audit WHERE work_date BETWEEN $1 AND $2),
audit_days AS MATERIALIZED(SELECT emp_code,work_date,bool_or(status='VERIFIED') verified,bool_or(status='PENDING_POSTCHECK') pending,bool_or(status='POSTCHECK_FAILED') failed,max(verified_at) last_verified_at FROM audit GROUP BY emp_code,work_date),
audit_daily AS MATERIALIZED(SELECT work_date,count(*) FILTER(WHERE verified) recovered_verified,count(*) FILTER(WHERE pending) pending_postcheck,count(*) FILTER(WHERE failed) postcheck_failed FROM audit_days GROUP BY work_date),
unrepresented AS MATERIALIZED(SELECT w.work_date,count(*) n FROM ta_uta_prod_private.reprocessing_worklist_r1 w WHERE w.work_date BETWEEN $1 AND $2 AND coalesce(w.event_evidence->'texttime_reconcile_r30c'->>'observed_punch_count','0') ~ '^[1-9][0-9]*$' AND NOT EXISTS(SELECT 1 FROM base b WHERE b.emp_code=w.emp_code AND b.work_date=w.work_date) GROUP BY w.work_date),
ready AS MATERIALIZED(SELECT x.lane,count(*) n FROM (WITH potential AS MATERIALIZED (
 SELECT a.emp_code,a.work_date,c.planned_end_at
 FROM public.attendance_workday a JOIN public.ta_attendance_calculations c USING(emp_code,work_date)
 WHERE a.first_in IS NULL AND a.last_out IS NULL AND a.actual_in_at IS NULL AND a.actual_out_at IS NULL AND a.source_in_date IS NULL AND a.source_out_date IS NULL AND a.locked_at IS NULL AND a.confirmed_at IS NULL
 AND c.expected_day=1 AND c.day_type='WORKDAY' AND c.calculation_status='COVERAGE_UNKNOWN' AND c.paid_work_minutes=0 AND c.payable_minutes=0 AND c.actual_elapsed_minutes=0 AND c.absence_minutes=0 AND c.certificate_id IS NULL AND c.time_correction_request_id IS NULL AND c.leave_request_id IS NULL AND c.segment_count=1
 AND c.planned_start_at=a.work_date+time '08:30' AND c.planned_end_at IN(a.work_date+time '17:30',a.work_date+time '18:00')
 AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=a.emp_code AND l.inout_date=a.work_date)
 AND NOT EXISTS(SELECT 1 FROM public.ta_attendance_certifications t WHERE t.emp_code=a.emp_code AND t.work_date BETWEEN a.work_date-1 AND a.work_date+1)
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday x WHERE x.emp_code=a.emp_code AND x.work_date BETWEEN a.work_date-1 AND a.work_date+1 AND (x.locked_at IS NOT NULL OR x.confirmed_at IS NOT NULL))
 AND EXISTS(SELECT 1 FROM public.ta_system_periods p WHERE p.period_month=date_trunc('month',a.work_date)::date AND p.schedule_open AND p.certification_open AND p.schedule_edit_deadline>=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date AND p.attendance_certify_deadline>=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date)
 AND a.work_date BETWEEN greatest($1,date '2026-12-02') AND least($2,date '2026-12-30',(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-2)
), candidates AS MATERIALIZED (
 SELECT b.emp_code,b.work_date,CASE WHEN r.n=2 AND r.lo BETWEEN time '05:30' AND time '08:30' AND r.hi BETWEEN b.planned_end_at::time-interval '3 hours' AND b.planned_end_at::time+interval '3 hours' AND r.hi-time '08:30'>=interval '5 hours' THEN 'PAIR'
 WHEN r.n=1 AND r.lo BETWEEN time '05:30' AND time '08:30' THEN 'IN'
 WHEN r.n=1 AND r.lo BETWEEN b.planned_end_at::time-interval '3 hours' AND b.planned_end_at::time+interval '3 hours' THEN 'OUT' END lane

 FROM potential b CROSS JOIN LATERAL (
 SELECT count(*) n,min(r.punch_time) lo,max(r.punch_time) hi
 FROM public.ta_texttime_raw_punches_v616gm02 r
 WHERE r.parse_status='VALID' AND public.normalize_emp_code(r.emp_code)=b.emp_code AND r.punch_date=b.work_date
 HAVING count(*) IN(1,2)
 ) r
)
SELECT c.emp_code,c.work_date,c.lane FROM candidates c WHERE c.lane IS NOT NULL
 AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r86_batch_attempts x WHERE x.emp_code=c.emp_code AND x.work_date=c.work_date AND x.lane=c.lane AND x.attempted_at>statement_timestamp()-interval '6 hours')
 AND ((c.lane='PAIR' AND EXISTS(SELECT 1 FROM ta_uta_prod_private.reprocessing_worklist_r1 w WHERE w.emp_code=c.emp_code AND w.work_date=c.work_date AND w.event_evidence->'texttime_reconcile_r30c'->>'discovery_version'='R45_RAW_FIRST'))
 OR (c.lane IN('IN','OUT') AND EXISTS(SELECT 1 FROM public.attendance_workday p JOIN public.ta_attendance_calculations pc USING(emp_code,work_date) WHERE p.emp_code=c.emp_code AND p.work_date=c.work_date-1 AND p.first_in IS NOT NULL AND p.last_out IS NOT NULL AND p.source_in_date=p.work_date AND p.source_out_date=p.work_date AND NOT p.is_night_shift AND p.locked_at IS NULL AND pc.expected_day=1 AND pc.calculation_status IN('NORMAL','OVERTIME','EARLY_LEAVE','LATE','LATE_AND_EARLY_LEAVE') AND pc.certificate_id IS NULL AND pc.time_correction_request_id IS NULL AND pc.leave_request_id IS NULL)
 AND NOT EXISTS(SELECT 1 FROM public.shift_calendar s WHERE s.emp_code=c.emp_code AND s.work_date BETWEEN c.work_date-1 AND c.work_date+1)
 AND NOT EXISTS(SELECT 1 FROM public.holidays h WHERE h.holiday_date BETWEEN c.work_date-1 AND c.work_date+1)))
) x WHERE x.work_date BETWEEN $1 AND $2 GROUP BY x.lane),
holds AS MATERIALIZED(SELECT h.lane,h.status,coalesce(h.detail->>'reason',h.status) reason,count(*) n FROM ta_uta_prod_private.r86_batch_attempts h JOIN facts f USING(emp_code,work_date) WHERE h.status<>'COMMITTED' AND NOT(f.has_in AND f.has_out) AND h.work_date BETWEEN $1 AND $2 GROUP BY 1,2,3),
dates AS MATERIALIZED(SELECT generate_series($1,$2,interval '1 day')::date work_date),
day_json AS MATERIALIZED(SELECT d.work_date,coalesce(s.total_employee_days,0) total_employee_days,coalesce(s.complete_pair,0) complete_pair,coalesce(s.blank_both,0) blank_both,coalesce(s.partial,0) partial,coalesce(s.missing_aw,0) missing_aw,coalesce(s.missing_calc,0) missing_calc,coalesce(s.raw_same_day,0) raw_same_day,coalesce(s.window_review,0) window_review,coalesce(s.raw_same_day_only_review,0) raw_same_day_only_review,coalesce(s.protected_raw,0) protected_raw,coalesce(s.workday_no_raw_signal,0) workday_no_raw_signal,coalesce(s.offday_raw_review,0) offday_raw_review,coalesce(s.gf_pending,0) gf_pending,coalesce(u.n,0) raw_worklist_no_rows,coalesce(a.recovered_verified,0) recovered_verified,coalesce(a.pending_postcheck,0) pending_postcheck,coalesce(a.postcheck_failed,0) postcheck_failed FROM dates d LEFT JOIN daily s USING(work_date) LEFT JOIN audit_daily a USING(work_date) LEFT JOIN unrepresented u USING(work_date))
SELECT jsonb_build_object('version','R88','as_of',statement_timestamp(),'start_date',$1,'end_date',$2,'unit','EMPLOYEE_DAY','coverage_finalized',false,
'summary',(SELECT to_jsonb(s) FROM (SELECT sum(total_employee_days) total_employee_days,sum(complete_pair) complete_pair,sum(blank_both) blank_both,sum(partial) partial,sum(missing_aw) missing_aw,sum(missing_calc) missing_calc,sum(raw_same_day) raw_same_day,sum(window_review) window_review,sum(raw_same_day_only_review) raw_same_day_only_review,sum(protected_raw) protected_raw,sum(workday_no_raw_signal) workday_no_raw_signal,sum(offday_raw_review) offday_raw_review,sum(gf_pending) gf_pending,sum(raw_worklist_no_rows) raw_worklist_no_rows,sum(recovered_verified) recovered_verified,sum(pending_postcheck) pending_postcheck,sum(postcheck_failed) postcheck_failed FROM day_json)s),
'daily',(SELECT coalesce(jsonb_agg(to_jsonb(d) ORDER BY d.work_date),'[]') FROM day_json d),
'recovery_lanes',(SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.lane,x.status),'[]') FROM (SELECT lane,status,count(*) n,max(attempted_at) last_attempt_at,max(verified_at) last_verified_at FROM audit GROUP BY lane,status)x),
'r86_ready',(SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.lane),'[]') FROM ready r),
'r86_holds',(SELECT coalesce(jsonb_agg(to_jsonb(h) ORDER BY h.n DESC),'[]') FROM holds h),
'health',jsonb_build_object(
'recovery_enabled',coalesce((SELECT enabled FROM ta_uta_prod_private.r44b4_control WHERE singleton),false),
'cron_active',coalesce((SELECT active FROM cron.job WHERE jobid=17),false),
'r86_cron_configured',coalesce((SELECT active AND command LIKE '%tick_blank_attendance_r86d()%' FROM cron.job WHERE jobid=17),false),
'last_cron_run',(SELECT jsonb_build_object('status',j.status,'started_at',j.start_time,'ended_at',j.end_time) FROM cron.job_run_details j WHERE j.jobid=17 ORDER BY j.start_time DESC LIMIT 1),
'last_r86_cron_run',(SELECT jsonb_build_object('status',j.status,'started_at',j.start_time,'ended_at',j.end_time) FROM cron.job_run_details j WHERE j.jobid=17 AND j.command LIKE '%tick_blank_attendance_r86d()%' ORDER BY j.start_time DESC LIMIT 1),
'gi_enabled',coalesce((SELECT is_enabled FROM public.ta_pattern_gi_control_v616gi WHERE id=1),false),
'gf_enabled',coalesce((SELECT is_enabled FROM public.ta_pattern_gf_control_v616gf WHERE id=1),false),
'gi_last_tick_at',(SELECT last_tick_at FROM public.ta_pattern_gi_control_v616gi WHERE id=1),
'gi_last_status',(SELECT last_status FROM public.ta_pattern_gi_control_v616gi WHERE id=1),
'gi_daily_handled',(SELECT day_handled FROM public.ta_pattern_gi_control_v616gi WHERE id=1),
'gi_daily_limit',(SELECT daily_limit FROM public.ta_pattern_gi_control_v616gi WHERE id=1),
'import_pending',(SELECT count(*) FROM public.ta_texttime_auto_queue_v616gm06b WHERE status<>'COMPLETED'),
'last_verified_at',(SELECT max(last_verified_at) FROM audit_days)))$query$ INTO result USING p_start,p_end;
 RETURN result;
END $function$;
-- Bound only this HR-admin read-only RPC; no role/global setting change.
ALTER FUNCTION public.ta_get_attendance_recovery_monitor_r98(date,date) SET statement_timeout TO '20s';
DO $post$
BEGIN
 IF ta_uta_prod_private.assert_baseline_r1() IS DISTINCT FROM 14 OR
 md5(pg_get_functiondef('ta_uta_prod_private.discover_blank_attendance_r86d(text)'::regprocedure)) IS DISTINCT FROM '370618144d8ea1b6066daacffd79060d' THEN
 RAISE EXCEPTION 'R191_POSTCHECK_FAILED';
 END IF;
END $post$;
