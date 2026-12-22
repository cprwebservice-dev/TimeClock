-- Production migration 20261221083139: r164_offday_live_source_scope
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
CREATE FUNCTION ta_uta_prod_private.offday_scope_r164(p_batch uuid, p_day date)
 RETURNS TABLE(emp_code text, raw_in_id bigint, raw_out_id bigint, ci timestamp without time zone, co timestamp without time zone, target text, actionable boolean)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
WITH raw AS MATERIALIZED (
 SELECT public.normalize_emp_code(p.emp_code) e,min(p.punch_time) ci,max(p.punch_time) co,(array_agg(p.id ORDER BY p.punch_time,p.id))[1] i,(array_agg(p.id ORDER BY p.punch_time,p.id))[2] o
 FROM public.ta_texttime_raw_punches_v616gm02 p WHERE p.batch_id=p_batch AND p.punch_date=p_day AND p.parse_status='VALID' GROUP BY 1 HAVING count(*)=2 AND min(p.punch_time) BETWEEN time'05:30' AND time'11:30' AND max(p.punch_time) BETWEEN time'14:30' AND time'21:00'
), missing AS MATERIALIZED (
 SELECT r.*,CASE WHEN a.emp_code IS NULL THEN 'ABSENT_ROW' ELSE 'BLANK_ROW' END target
 FROM raw r LEFT JOIN public.attendance_workday a ON a.emp_code=r.e AND a.work_date=p_day LEFT JOIN public.ta_attendance_calculations c ON c.emp_code=r.e AND c.work_date=p_day
 WHERE a.emp_code IS NULL AND c.emp_code IS NULL
 AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=r.e AND l.inout_date=p_day)
), scope AS MATERIALIZED(
 SELECT m.* FROM missing m CROSS JOIN LATERAL public._ta_resolve_effective_normal_shift_v61476(m.e,p_day) z
 WHERE current_user='postgres' AND z.is_night_shift=false AND z.effective_shift_code IN('STD','S043','OSTD','OS043') AND z.shift_start_time=time'08:30' AND z.shift_end_time IN(time'17:30',time'18:00')
 AND m.co BETWEEN z.shift_end_time-interval'3 hours' AND z.shift_end_time+interval'3 hours' AND public._ta_expected_workday_v61448(m.e,p_day)=0
 AND m.co-greatest(m.ci,z.shift_start_time)>interval'0 minutes'
)
SELECT s.e,s.i,s.o,p_day+s.ci,p_day+s.co,s.target,NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r138_intake_pair_audit a WHERE a.batch_id=p_batch AND a.emp_code=s.e AND a.work_date=p_day AND (a.status='VERIFIED' OR (a.detail->>'r164_offday_pair'='true' AND a.attempted_at>statement_timestamp()-interval'2 hours'))) FROM scope s;
$function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.offday_scope_r164(uuid,date) FROM PUBLIC,anon,authenticated;
