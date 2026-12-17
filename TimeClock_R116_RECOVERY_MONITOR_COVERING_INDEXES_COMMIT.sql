-- R116: Recovery Monitor covering indexes (Production; 2026-12-17)
-- Applied individually outside an explicit transaction with CREATE INDEX CONCURRENTLY.
-- No function, role, queue, worker, Attendance or certification data changes.
-- Run each CREATE INDEX CONCURRENTLY separately in autocommit mode.
CREATE INDEX CONCURRENTLY IF NOT EXISTS ix_aw_recovery_monitor_r116 ON public.attendance_workday (work_date,emp_code) INCLUDE (first_in,last_out,actual_in_at,actual_out_at,source_in_date,source_out_date,locked_at,confirmed_at,expected_day) WHERE work_date >= DATE '2026-10-31';
CREATE INDEX CONCURRENTLY IF NOT EXISTS ix_calc_recovery_monitor_r116 ON public.ta_attendance_calculations (work_date,emp_code) INCLUDE (expected_day,day_type,planned_start_at,planned_end_at,certificate_id,time_correction_request_id,leave_request_id) WHERE work_date >= DATE '2026-11-01';

-- Postcheck: both indexes must be ready and valid, and EXPLAIN should show index-only scans.
SELECT c.relname, i.indisready, i.indisvalid, pg_size_pretty(pg_relation_size(c.oid)) AS size,
       pg_get_indexdef(c.oid) AS index_definition
FROM pg_class c JOIN pg_index i ON i.indexrelid=c.oid
WHERE c.relname IN ('ix_aw_recovery_monitor_r116','ix_calc_recovery_monitor_r116')
ORDER BY c.relname;

-- Rollback (run each line individually, autocommit; only if a verified regression occurs):
-- DROP INDEX CONCURRENTLY IF EXISTS public.ix_aw_recovery_monitor_r116;
-- DROP INDEX CONCURRENTLY IF EXISTS public.ix_calc_recovery_monitor_r116;
