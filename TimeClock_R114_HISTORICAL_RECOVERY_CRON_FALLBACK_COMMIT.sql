-- R114: fallback only when original R100 yields while a newer batch is waiting.
-- Maximum 2 candidates per tick; prior audit, worker capacity, source isolation and protected-period checks retained.
-- Existing cron schedule/role/timeout unchanged; original R100 remains first priority.
DO $$ BEGIN IF to_regprocedure('ta_uta_prod_private.discover_raw_day_pair_r114(integer)') IS NOT NULL OR to_regprocedure('ta_uta_prod_private.run_raw_day_pair_r114(integer)') IS NOT NULL OR to_regprocedure('ta_uta_prod_private.tick_supplemental_recovery_r114()') IS NOT NULL OR ta_uta_prod_private.assert_baseline_r1()<>14 OR md5(pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r100()'::regprocedure)) IS DISTINCT FROM '0caf408ca0f930d220ceed7b12fcc6c6' OR md5(pg_get_functiondef('ta_uta_prod_private.recover_missing_context_r113(text,date,boolean)'::regprocedure)) IS DISTINCT FROM '2a905efe362b37b9624e168e6b8d6108' OR NOT EXISTS(select 1 from cron.job where jobname='timeclock_r99_verified_raw_workday_10min' and active and username='postgres' and schedule='1,11,21,31,41,51 * * * *' and command=$cmd$SET statement_timeout='45s'; SET lock_timeout='1s'; SELECT pg_sleep(4); SELECT ta_uta_prod_private.tick_supplemental_recovery_r100();$cmd$) THEN RAISE EXCEPTION 'R114_BASELINE_CHANGED';END IF;END $$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.discover_raw_day_pair_r114(p_limit integer DEFAULT 6)
 RETURNS TABLE(emp_code text, work_date date, ci timestamp without time zone, co timestamp without time zone)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
with safe_days as materialized (
 select g.d::date d from generate_series(date '2026-12-02',least(date '2026-12-30',(statement_timestamp() at time zone 'Asia/Bangkok')::date-3),interval '1 day') g(d)
 where ta_uta_prod_private.r109_unrelated_waiting_batch(g.d::date)
), candidates as materialized (
 select w.emp_code,w.work_date,(w.event_evidence->'texttime_reconcile_r30c'->>'observed_first')::timestamp ci,
 (w.event_evidence->'texttime_reconcile_r30c'->>'observed_last')::timestamp co,
 case w.event_evidence->'texttime_reconcile_r30c'->>'effective_shift' when 'STD' then time '18:00' else time '17:30' end pe
 from ta_uta_prod_private.reprocessing_worklist_r1 w join safe_days sd on sd.d=w.work_date
 where current_user='postgres' and p_limit between 1 and 6
 and w.work_date between date '2026-12-02' and least(date '2026-12-30',(statement_timestamp() at time zone 'Asia/Bangkok')::date-2)
 and w.event_evidence->'texttime_reconcile_r30c'->>'discovery_version'='R45_RAW_FIRST'
 and w.event_evidence->'texttime_reconcile_r30c'->>'expected_day'='1'
 and w.event_evidence->'texttime_reconcile_r30c'->>'effective_shift' in('STD','S043')
 and w.event_evidence->'texttime_reconcile_r30c'->>'observed_punch_count'='2'
 and not exists(select 1 from public.attendance_workday a where a.emp_code=w.emp_code and a.work_date=w.work_date)
 and not exists(select 1 from public.ta_attendance_calculations c where c.emp_code=w.emp_code and c.work_date=w.work_date)
 and not exists(select 1 from public.time_logs l where l.emp_code=w.emp_code and l.inout_date=w.work_date)
 and not exists(select 1 from ta_uta_prod_private.r90_csv_endpoint_receipts c where c.emp_code=w.emp_code and c.punch_date between w.work_date-1 and w.work_date+1)
 and not exists(select 1 from public.ta_time_correction_requests c where c.emp_code=w.emp_code and c.work_date between w.work_date-1 and w.work_date+1)
 and not exists(select 1 from ta_uta_prod_private.r46_context_recovery_audit a where a.emp_code=w.emp_code and a.work_date=w.work_date and (a.status<>'HOLD' or a.attempted_at>statement_timestamp()-interval '6 hours'))
 and not exists(select 1 from public.holidays h where h.holiday_date between w.work_date-1 and w.work_date+1)
 and not exists(select 1 from public.ta_attendance_certifications a where a.emp_code=w.emp_code and a.work_date between w.work_date-1 and w.work_date+1)
 and not exists(select 1 from public.attendance_workday a where a.emp_code=w.emp_code and a.work_date between w.work_date-1 and w.work_date+1 and (a.locked_at is not null or coalesce(a.is_night_shift,false)))
 and not exists(select 1 from public.ta_attendance_calculations a where a.emp_code=w.emp_code and a.work_date between w.work_date-1 and w.work_date+1 and (a.certificate_id is not null or a.time_correction_request_id is not null or a.leave_request_id is not null or coalesce(a.leave_units,0)>0))
 and not exists(select 1 from public.ta_pattern_gf_punch_days_v616gf g where g.emp_code=w.emp_code and g.work_date between w.work_date-1 and w.work_date+1 and (g.status<>'PROCESSED' or g.processed_source_at is null or g.processed_source_at<g.last_source_at))
 ), eligible as materialized (
 select k.* from candidates k
 where k.ci between k.work_date+time '05:30' and k.work_date+time '08:30'
 and k.co between k.work_date+k.pe-interval '3 hours' and k.work_date+k.pe+interval '3 hours'
 and k.co-(k.work_date+time '08:30')>=interval '5 hours'
 and (exists(select 1 from public.attendance_workday a join public.ta_attendance_calculations c using(emp_code,work_date)
 where a.emp_code=k.emp_code and a.work_date=k.work_date-1 and a.locked_at is null
 and coalesce(c.absence_minutes,0)=0
 and ((a.first_in is not null and a.last_out is not null and c.calculation_status in('NORMAL','OVERTIME','EARLY_LEAVE') and c.paid_work_minutes>0 and a.source_in_date=a.work_date and a.source_out_date=a.work_date)
 or (a.first_in is null and a.last_out is null and c.calculation_status='COVERAGE_UNKNOWN' and coalesce(c.paid_work_minutes,0)=0)))
 or (not exists(select 1 from public.attendance_workday a where a.emp_code=k.emp_code and a.work_date=k.work_date-1)
 and not exists(select 1 from public.ta_attendance_calculations a where a.emp_code=k.emp_code and a.work_date=k.work_date-1)
 and not exists(select 1 from public.time_logs a where a.emp_code=k.emp_code and a.inout_date=k.work_date-1)))
 ), by_emp as (
 select distinct on(k.emp_code) k.emp_code,k.work_date,k.ci,k.co from eligible k
 where public._ta_expected_workday_v61448(k.emp_code,k.work_date)=1
 and public._ta_expected_workday_v61448(k.emp_code,k.work_date-1)=1
 order by k.emp_code,k.work_date
 )
 select p.emp_code,p.work_date,p.ci,p.co from by_emp p order by p.work_date,p.emp_code limit greatest(0,least(coalesce(p_limit,0),6))
$function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.discover_raw_day_pair_r114(integer) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.run_raw_day_pair_r114(p_limit integer DEFAULT 2)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
declare k record; r jsonb; v jsonb; g jsonb; t timestamptz:=clock_timestamp(); lt timestamp:=t at time zone 'Asia/Bangkok'; s text; n int:=0; attempted int:=0; held int:=0; stats jsonb:='{}'; err text; st text;
begin
 if current_user<>'postgres' or p_limit is null or p_limit not between 1 and 2 then raise exception 'R99_OWNER_OR_LIMIT';end if;
 if lt::date not between date '2026-12-16' and date '2027-01-02' or lt::time between time '20:45' and time '21:40' then return jsonb_build_object('status','YIELD_WINDOW');end if;
 if not pg_try_advisory_xact_lock(616,1606) or not pg_try_advisory_xact_lock(616,1601) then return jsonb_build_object('status','BUSY_NO_CHANGES');end if;
 if ta_uta_prod_private.assert_baseline_r1()<>14
 or md5(pg_get_functiondef('ta_uta_prod_private.recover_missing_context_r113(text,date,boolean)'::regprocedure)) is distinct from '2a905efe362b37b9624e168e6b8d6108'
 or md5(pg_get_functiondef('ta_uta_prod_private.recover_day_pair_isolated_r113(text,date)'::regprocedure)) is distinct from '3e65fc0603c1101f8157499c6ef23ec9'
 or md5(pg_get_functiondef('ta_uta_prod_private.r109_unrelated_waiting_batch(date)'::regprocedure)) is distinct from 'a99d457a02acd7ec5e3a7065dda6c6a3'
 or md5(pg_get_functiondef('ta_uta_prod_private.shared_postcheck_r70()'::regprocedure)) is distinct from 'e9cf61bb910c38bd8fbe2f4d371fdf93'
 then return jsonb_build_object('status','STOP_BASELINE_CHANGED');end if;
 g:=ta_uta_prod_private.shared_postcheck_r70();if g->>'status' is distinct from 'POSTCHECK_OK' then return g;end if;
 if not exists(select 1 from ta_uta_prod_private.r44b4_control where singleton and enabled)
 or not exists(select 1 from public.ta_texttime_auto_queue_v616gm06b where status='WAITING_ATTENDANCE')
 or exists(select 1 from public.ta_texttime_auto_queue_v616gm06b where status not in('COMPLETED','WAITING_ATTENDANCE') or status is null)
 or exists(select 1 from public.ta_time_csv_import_batches where status='PROCESSING')
 or exists(select 1 from public.ta_attendance_rebuild_tasks where status='RUNNING')
 or not exists(select 1 from public.ta_pattern_gi_control_v616gi where id=1 and is_enabled and daily_limit-day_handled>=100)
 or not exists(select 1 from public.ta_pattern_gf_control_v616gf where id=1 and is_enabled and max_total_steps-handled_steps>=100)
 or exists(select 1 from public.ta_pattern_gf_punch_days_v616gf g where g.status='PENDING' and g.work_date between date '2026-12-01' and lt::date-3 and public._ta_missing_punch_hold_r28b(g.emp_code,g.work_date))
 then return jsonb_build_object('status','YIELD_WORKER');end if;
 for k in select * from ta_uta_prod_private.discover_raw_day_pair_r114(p_limit) loop
 exit when clock_timestamp()-t>interval '20 seconds';
 begin
   r:=ta_uta_prod_private.recover_missing_context_r113(k.emp_code,k.work_date,true);
   v:=r;
   if r->>'status'='PREVIEW_ROLLED_BACK' then
     if (r->>'in')::timestamp is distinct from k.ci or (r->>'out')::timestamp is distinct from k.co or r->>'credit_unchanged' is distinct from 'true' then
       raise exception 'R99_PREVIEW_SOURCE_PARITY';
     end if;
     v:=ta_uta_prod_private.recover_missing_context_r113(k.emp_code,k.work_date,false);
     if v->>'status'='COMMITTED' and (v-array['status','punches']) is distinct from (r-array['status','punches']) then raise exception 'R99_COMMIT_PREVIEW_PARITY';end if;
   end if;
 exception when others then
   get stacked diagnostics err=message_text,st=returned_sqlstate;
   v:=jsonb_build_object('status','HOLD_ROLLED_BACK','reason',left(err,160),'sqlstate',st);
 end;
 s:=coalesce(v->>'status','UNKNOWN');attempted:=attempted+1;
 stats:=jsonb_set(stats,array[s],to_jsonb(coalesce((stats->>s)::int,0)+1),true);
 if s='COMMITTED' then
   n:=n+1;
 elsif s in ('BUSY_NO_CHANGES','YIELD_CAPACITY','YIELD_WORKER','STOP_BASELINE_CHANGED') then
   return v||jsonb_build_object('lane','R114_HISTORICAL_DAY_PAIR','attempted',attempted,'recovered',n,'routes',stats);
 else
   held:=held+1;
   insert into ta_uta_prod_private.r46_context_recovery_audit(emp_code,work_date,status,detail)
   values(k.emp_code,k.work_date,'HOLD',v||jsonb_build_object('recovery_lane','R114_HISTORICAL_DAY_PAIR'))
   on conflict(emp_code,work_date) do update set detail=excluded.detail,attempted_at=clock_timestamp() where r46_context_recovery_audit.status='HOLD';
 end if;
 end loop;
 return jsonb_build_object('status',case when n>0 then 'BATCH_COMMITTED' else 'SCAN_COMPLETE' end,'lane','R114_HISTORICAL_DAY_PAIR','attempted',attempted,'recovered',n,'held',held,'punches',n*2,'routes',stats,'runtime_ms',round(extract(epoch from clock_timestamp()-t)*1000,1));
end
$function$
;
REVOKE ALL ON FUNCTION ta_uta_prod_private.run_raw_day_pair_r114(integer) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.tick_supplemental_recovery_r114()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' AS $$
DECLARE r jsonb; t timestamptz:=clock_timestamp();
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R114_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_supplemental_recovery_r100()'::regprocedure)) IS DISTINCT FROM '0caf408ca0f930d220ceed7b12fcc6c6' OR md5(pg_get_functiondef('ta_uta_prod_private.run_raw_day_pair_r114(integer)'::regprocedure)) IS DISTINCT FROM '74b95097ff0ab8b41bf67e774e7d9e15' OR md5(pg_get_functiondef('ta_uta_prod_private.discover_raw_day_pair_r114(integer)'::regprocedure)) IS DISTINCT FROM '37938ecab9cce9b2cc003ca75bd2e6c7' THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
 r:=ta_uta_prod_private.tick_supplemental_recovery_r100();
 IF r->>'status' IS DISTINCT FROM 'YIELD_WORKER' OR clock_timestamp()-t>interval '5 seconds' OR NOT EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status='WAITING_ATTENDANCE') THEN RETURN r;END IF;
 RETURN ta_uta_prod_private.run_raw_day_pair_r114(2);
END $$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_supplemental_recovery_r114() FROM PUBLIC,anon,authenticated,service_role;
DO $$ DECLARE j bigint;BEGIN SELECT jobid INTO STRICT j FROM cron.job WHERE jobname='timeclock_r99_verified_raw_workday_10min' AND active AND username='postgres' AND schedule='1,11,21,31,41,51 * * * *' AND command=$cmd$SET statement_timeout='45s'; SET lock_timeout='1s'; SELECT pg_sleep(4); SELECT ta_uta_prod_private.tick_supplemental_recovery_r100();$cmd$;PERFORM cron.alter_job(j,command:=$cmd$SET statement_timeout='45s'; SET lock_timeout='1s'; SELECT pg_sleep(4); SELECT ta_uta_prod_private.tick_supplemental_recovery_r114();$cmd$);END $$;
