CREATE TABLE ta_uta_prod_private.r138_intake_batch_state(
 batch_id uuid PRIMARY KEY, export_date date NOT NULL, attendance_status text NOT NULL,
 detail jsonb NOT NULL DEFAULT '{}'::jsonb, last_scan_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 next_scan_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE ta_uta_prod_private.r138_intake_batch_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE ta_uta_prod_private.r138_intake_batch_state FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION ta_uta_prod_private.intake_pair_scope_r138(p_batch uuid,p_day date)
RETURNS TABLE(emp_code text,raw_in_id bigint,raw_out_id bigint,in_at timestamp,out_at timestamp,expected_day int,shift_code text,matched boolean,actionable boolean)
LANGUAGE sql STABLE SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC'
AS $fn$
WITH raw AS MATERIALIZED (
 SELECT public.normalize_emp_code(r.emp_code) e,min(r.punch_time) ci,max(r.punch_time) co,
 (array_agg(r.id ORDER BY r.punch_time,r.id))[1] i,(array_agg(r.id ORDER BY r.punch_time,r.id))[2] o
 FROM public.ta_texttime_raw_punches_v616gm02 r
 WHERE r.batch_id=p_batch AND r.punch_date=p_day AND r.parse_status='VALID'
 GROUP BY 1 HAVING count(*)=2
), potential AS MATERIALIZED (
 SELECT r.*,z.effective_shift_code sc,z.shift_start_time st,z.shift_end_time en,public._ta_expected_workday_v61448(r.e,p_day) ex
 FROM raw r CROSS JOIN LATERAL public._ta_resolve_effective_normal_shift_v61476(r.e,p_day) z
 WHERE r.ci BETWEEN time'05:30' AND time'11:30' AND r.co BETWEEN time'14:30' AND time'21:00'
 AND z.effective_shift_code IN('S043','STD') AND NOT z.is_night_shift AND z.shift_start_time=time'08:30'
 AND z.shift_end_time IN(time'17:30',time'18:00')
 AND p_day+r.ci BETWEEN p_day+z.shift_start_time-interval'3 hours' AND p_day+z.shift_start_time+interval'3 hours'
 AND p_day+r.co BETWEEN p_day+z.shift_end_time-interval'3 hours' AND p_day+z.shift_end_time+interval'3 hours'
 AND r.co-greatest(r.ci,z.shift_start_time)>=interval'5 hours'
)
SELECT r.e,r.i,r.o,p_day+r.ci,p_day+r.co,r.ex,r.sc,
 EXISTS(SELECT 1 FROM public.attendance_workday a JOIN public.ta_attendance_calculations c USING(emp_code,work_date) WHERE a.emp_code=r.e AND a.work_date=p_day AND a.source_in_date+a.first_in=p_day+r.ci AND a.source_out_date+a.last_out=p_day+r.co AND c.expected_day=r.ex),
 (r.ex=0 OR (r.ex=1 AND r.ci<r.st+interval'30 minutes' AND NOT(r.ci>=r.st+interval'1 minute' AND r.co<r.en)))
 AND NOT EXISTS(SELECT 1 FROM public.attendance_workday a WHERE a.emp_code=r.e AND a.work_date=p_day)
 AND NOT EXISTS(SELECT 1 FROM public.time_logs x WHERE x.emp_code=r.e AND x.inout_date=p_day)
 AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r138_intake_pair_audit a WHERE a.batch_id=p_batch AND a.emp_code=r.e AND a.work_date=p_day AND (a.status='VERIFIED' OR a.attempted_at>statement_timestamp()-interval'45 minutes'))
FROM potential r WHERE r.ex IN(0,1);
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.intake_pair_scope_r138(uuid,date) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION ta_uta_prod_private.run_intake_pair_r138(p_batch uuid,p_preview boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s'
AS $fn$
DECLARE t timestamptz:=clock_timestamp(); today date:=(t AT TIME ZONE 'Asia/Bangkok')::date; d date; k record; v jsonb; gate jsonb; routes jsonb:='{}'; route text;
 attempted int:=0; recovered int:=0; passed int:=0; held int:=0; scope_n int; matched_n int; actionable_n int; remaining int; other_groups int; total_groups int; verified_n int; review_n int; summary jsonb; stage text;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR p_batch IS NULL THEN RAISE EXCEPTION 'R138_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.apply_intake_pair_r138(uuid,text,date,boolean)'::regprocedure)) IS DISTINCT FROM '8805e76f0d8bb61e3bd07980522296ef' THEN RETURN jsonb_build_object('status','STOP_R138_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 SELECT i.export_date INTO d FROM ta_uta_prod_private.intake_receipts_r1 i JOIN public.ta_texttime_auto_queue_v616gm06b q ON q.batch_id=i.batch_id AND q.status='COMPLETED'
 WHERE i.batch_id=p_batch AND i.source_kind='TEXTTIME' AND i.export_date BETWEEN today-1 AND today;
 IF NOT FOUND OR (t AT TIME ZONE 'Asia/Bangkok')<d+time'21:00' THEN RETURN jsonb_build_object('status','HOLD_BATCH_SCOPE');END IF;
 IF EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED')) THEN RETURN jsonb_build_object('status','YIELD_GATE');END IF;
 gate:=ta_uta_prod_private.shared_postcheck_r70();
 IF gate->>'status' IS DISTINCT FROM 'POSTCHECK_OK' THEN RETURN gate;END IF;
 -- Prioritize ordinary workdays; every write has independent source, policy, canonical math and neighbor checks.
 FOR k IN SELECT * FROM ta_uta_prod_private.intake_pair_scope_r138(p_batch,d) x WHERE NOT x.matched AND x.actionable ORDER BY x.expected_day DESC,x.emp_code LIMIT 12 LOOP
  EXIT WHEN attempted>0 AND clock_timestamp()-t>interval'15 seconds';
  v:=ta_uta_prod_private.apply_intake_pair_r138(p_batch,k.emp_code,d,p_preview);
  route:=coalesce(v->>'status','UNKNOWN');attempted:=attempted+1;
  routes:=jsonb_set(routes,ARRAY[route],to_jsonb(coalesce((routes->>route)::int,0)+1),true);
  IF route='COMMITTED' THEN recovered:=recovered+1;
  ELSIF route='PREVIEW_ROLLED_BACK' THEN passed:=passed+1;
  ELSIF route IN('BUSY_NO_CHANGES','YIELD_GATE','STOP_R138_BASELINE') THEN EXIT;
  ELSE held:=held+1;
   IF NOT p_preview THEN
    INSERT INTO ta_uta_prod_private.r138_intake_pair_audit(batch_id,emp_code,work_date,raw_in_id,raw_out_id,status,detail)
    VALUES(p_batch,k.emp_code,d,k.raw_in_id,k.raw_out_id,'HOLD',v)
    ON CONFLICT(batch_id,emp_code,work_date) DO UPDATE SET raw_in_id=excluded.raw_in_id,raw_out_id=excluded.raw_out_id,detail=excluded.detail,attempted_at=clock_timestamp() WHERE r138_intake_pair_audit.status='HOLD';
   END IF;
  END IF;
 END LOOP;
 IF p_preview THEN RETURN jsonb_build_object('status','PREVIEW_COMPLETE','attempted',attempted,'preview_passed',passed,'held',held,'routes',routes);END IF;
 SELECT count(*),count(*) FILTER(WHERE matched),count(*) FILTER(WHERE NOT matched AND actionable) INTO scope_n,matched_n,actionable_n FROM ta_uta_prod_private.intake_pair_scope_r138(p_batch,d);
 SELECT count(*) INTO total_groups FROM (SELECT public.normalize_emp_code(emp_code),punch_date FROM public.ta_texttime_raw_punches_v616gm02 WHERE batch_id=p_batch AND parse_status='VALID' GROUP BY 1,2) r;
 SELECT count(*) FILTER(WHERE status='VERIFIED'),count(*) FILTER(WHERE status='HOLD') INTO verified_n,review_n FROM ta_uta_prod_private.r138_intake_pair_audit WHERE batch_id=p_batch;
 remaining:=scope_n-matched_n;other_groups:=greatest(0,total_groups-scope_n);
 stage:=CASE WHEN actionable_n>0 THEN 'PROCESSING_NORMAL_PAIRS' WHEN remaining>0 THEN 'REVIEW_REQUIRED_NORMAL_PAIRS' WHEN other_groups>0 THEN 'NORMAL_PAIRS_COMPLETE_OTHER_CONTEXT_REVIEW' ELSE 'NORMAL_PAIRS_SCOPE_COMPLETE' END;
 summary:=jsonb_build_object('status',stage,'export_date',d,'source_import_completed',true,'normal_pair_scope',scope_n,'normal_pairs_matched',matched_n,'normal_pairs_remaining',remaining,'normal_pairs_actionable',actionable_n,'source_employee_date_groups',total_groups,'other_context_groups_not_assessed',other_groups,'verified_r138',verified_n,'hold_r138',review_n,'last_tick_recovered',recovered,'last_tick_attempted',attempted,'routes',routes,'full_attendance_completion_verified',false);
 INSERT INTO ta_uta_prod_private.r138_intake_batch_state(batch_id,export_date,attendance_status,detail,next_scan_at)
 VALUES(p_batch,d,stage,summary,clock_timestamp()+CASE WHEN actionable_n>0 THEN interval'0' ELSE interval'10 minutes' END)
 ON CONFLICT(batch_id) DO UPDATE SET attendance_status=excluded.attendance_status,detail=excluded.detail,last_scan_at=clock_timestamp(),next_scan_at=excluded.next_scan_at;
 UPDATE public.ta_texttime_auto_queue_v616gm06b SET last_apply_result=coalesce(last_apply_result,'{}'::jsonb)||jsonb_build_object('r138_attendance',summary)
 WHERE batch_id=p_batch AND status='COMPLETED';
 RETURN summary;
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.run_intake_pair_r138(uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION ta_uta_prod_private.tick_texttime_r138()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' SET statement_timeout TO '240s'
AS $fn$
DECLARE r jsonb;s jsonb;b uuid;t timestamptz:=clock_timestamp();today date:=(t AT TIME ZONE 'Asia/Bangkok')::date;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R138_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_r136()'::regprocedure)) IS DISTINCT FROM '16c9f92ecb9ea4a263e3dc9b466eab6c' THEN RETURN jsonb_build_object('status','STOP_R138_BASELINE');END IF;
 -- Keep the established import/resolver lanes and R136 current-date drain unchanged.
 r:=ta_uta_prod_private.tick_texttime_r136();
 IF r->>'status'='COMPLETED_BATCH' AND r->>'batch_id' IS NOT NULL THEN b:=(r->>'batch_id')::uuid;
 ELSIF r->>'status'='IDLE' AND clock_timestamp()-t<interval'5 seconds' THEN
  SELECT i.batch_id INTO b FROM ta_uta_prod_private.intake_receipts_r1 i
  JOIN public.ta_texttime_auto_queue_v616gm06b q ON q.batch_id=i.batch_id AND q.status='COMPLETED'
  LEFT JOIN ta_uta_prod_private.r138_intake_batch_state x ON x.batch_id=i.batch_id
  WHERE i.source_kind='TEXTTIME' AND i.export_date BETWEEN today-1 AND today AND (x.batch_id IS NULL OR x.next_scan_at<=clock_timestamp())
  ORDER BY i.export_date DESC LIMIT 1;
 END IF;
 IF b IS NOT NULL AND clock_timestamp()-t<interval'25 seconds' THEN
  s:=ta_uta_prod_private.run_intake_pair_r138(b,false);
  RETURN r||jsonb_build_object('r138_intake',s);
 END IF;
 RETURN r;
END;
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_texttime_r138() FROM PUBLIC,anon,authenticated,service_role;

DO $guard$
BEGIN
 IF md5(pg_get_functiondef('public.ta_get_texttime_monitor_v616gm06e(integer)'::regprocedure)) IS DISTINCT FROM '166e1f3c2b74405fd8ceb0cd1b48f5d7' THEN RAISE EXCEPTION 'R138_MONITOR_BASELINE';END IF;
END
$guard$;
CREATE OR REPLACE FUNCTION public.ta_get_texttime_monitor_v616gm06e(p_limit integer DEFAULT 30)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_limit integer:=greatest(1,least(coalesce(p_limit,30),100));
  v_result jsonb;
begin
  perform public._ta_require_role_v680(array['HR_ADMIN']::text[]);

  with
  ctl as materialized (
    select *
    from public.ta_texttime_auto_control_v616gm06b
    where id=1
  ),
  settings as materialized (
    select *
    from public.ta_texttime_settings_v616gm02
    where singleton=true
  ),
  queue_stats as materialized (
    select
      count(*)::integer as total,
      count(*) filter(where status='PENDING')::integer as pending,
      count(*) filter(where status='RESOLVING')::integer as resolving,
      count(*) filter(where status='WAITING_ATTENDANCE')::integer as waiting_attendance,
      count(*) filter(where status='RESOLVED_ONLY')::integer as resolved_only,
      count(*) filter(where status='COMPLETED')::integer as completed,
      count(*) filter(where status='FAILED')::integer as failed
    from public.ta_texttime_auto_queue_v616gm06b
  ),
  import_failures as materialized (
    select count(*)::integer as failed
    from public.ta_texttime_import_batches_v616gm02 b
    where b.status='FAILED'
      and not exists(select 1 from public.ta_texttime_auto_queue_v616gm06b q
                     where q.batch_id=b.id and q.status='FAILED')
  ),
  gf as materialized (
    select
      count(*) filter(where status='PENDING')::integer as pending,
      count(*) filter(where status='PROCESSED')::integer as processed,
      count(*) filter(where status='SKIPPED_CERTIFIED')::integer as skipped_certified,
      count(*) filter(where status='BLOCKED')::integer as blocked
    from public.ta_pattern_gf_punch_days_v616gf
  ),
  infra as materialized (
    select
      exists(
        select 1 from pg_trigger
        where tgrelid='public.ta_texttime_import_batches_v616gm02'::regclass
          and tgname='trg_ta_texttime_enqueue_ready_batch_v616gm06b'
          and tgenabled='O'
      ) as trigger_active,
      coalesce((
        select bool_or(active)
        from cron.job
        where jobname='timeclock_texttime_gm06b_5min'
      ),false) as cron_active
  ),
  base_batches as materialized (
    select b.*
    from public.ta_texttime_import_batches_v616gm02 b
    order by b.created_at desc,b.id desc
    limit v_limit
  ),
  batches as materialized (
    select
      b.id,
      b.attachment_name,
      b.status as import_status,
      b.raw_rows,
      b.valid_rows,
      b.invalid_rows,
      b.created_at,
      b.finished_at,
      q.status as queue_status,
      q.attempt_count,
      q.gm04h_run_id,
      q.gm04t_run_id,
      q.explicit_candidates_remaining,
      q.pattern_candidates_remaining,
      q.last_apply_lane,
      q.last_apply_result,
      coalesce(q.last_error,b.error_message) as last_error,
      q.enqueued_at,
      q.started_at,
      q.completed_at,
      q.updated_at as queue_updated_at,
      h.status as gm04h_status,
      h.started_at as gm04h_started_at,
      h.finished_at as gm04h_finished_at,
      t.status as gm04t_status,
      t.started_at as gm04t_started_at,
      t.finished_at as gm04t_finished_at,
      (select pilot_target_batch_id from ctl)=b.id as is_pilot_target
    from base_batches b
    left join public.ta_texttime_auto_queue_v616gm06b q
      on q.batch_id=b.id
    left join lateral (
      select r.status,r.started_at,r.finished_at
      from public.ta_texttime_system_resolver_runs_v616gm04h r
      where r.batch_id=b.id
      order by r.started_at desc,r.id desc
      limit 1
    ) h on true
    left join lateral (
      select r.status,r.started_at,r.finished_at
      from public.ta_texttime_resolver_v3_runs_v616gm04t r
      where r.batch_id=b.id
      order by r.started_at desc,r.id desc
      limit 1
    ) t on true
  ),
  latest_import as materialized (
    select *
    from batches
    order by created_at desc,id desc
    limit 1
  ),
  latest_completed as materialized (
    select b.*
    from public.ta_texttime_auto_queue_v616gm06b q
    join public.ta_texttime_import_batches_v616gm02 b on b.id=q.batch_id
    where q.status='COMPLETED'
    order by q.completed_at desc nulls last,b.created_at desc
    limit 1
  ),
  recent_actions as materialized (
    select
      coalesce(
        jsonb_agg(
          jsonb_build_object(
            'id',a.id,
            'action_type',a.action_type,
            'reason',a.reason,
            'performed_by',a.performed_by,
            'performed_at',a.performed_at
          )
          order by a.performed_at desc,a.id desc
        ),
        '[]'::jsonb
      ) as rows
    from (
      select *
      from public.ta_texttime_ops_actions_v616gm06e
      order by performed_at desc,id desc
      limit 10
    ) a
  ),
  batch_json as materialized (
    select coalesce(
      jsonb_agg(
        jsonb_build_object(
          'batch_id',b.id,
          'file_name',b.attachment_name,
          'import_status',b.import_status,
          'raw_rows',b.raw_rows,
          'valid_rows',b.valid_rows,
          'invalid_rows',b.invalid_rows,
          'created_at',b.created_at,
          'finished_at',b.finished_at,
          'queue_status',b.queue_status,
          'attempt_count',b.attempt_count,
          'gm04h_status',b.gm04h_status,
          'gm04h_started_at',b.gm04h_started_at,
          'gm04h_finished_at',b.gm04h_finished_at,
          'gm04t_status',b.gm04t_status,
          'gm04t_started_at',b.gm04t_started_at,
          'gm04t_finished_at',b.gm04t_finished_at,
          'explicit_candidates_remaining',b.explicit_candidates_remaining,
          'pattern_candidates_remaining',b.pattern_candidates_remaining,
          'last_apply_lane',b.last_apply_lane,
          'last_apply_result',b.last_apply_result,
          'attendance_stage',b.last_apply_result->'r138_attendance',
          'last_error',b.last_error,
          'enqueued_at',b.enqueued_at,
          'started_at',b.started_at,
          'completed_at',b.completed_at,
          'queue_updated_at',b.queue_updated_at,
          'is_pilot_target',b.is_pilot_target,
          'latency_seconds',
            greatest(
              0,
              extract(epoch from (coalesce(b.completed_at,clock_timestamp())-b.created_at))
            )::bigint,
          'pipeline_stage',
            case
              when b.import_status='FAILED' or b.queue_status='FAILED' then 'FAILED'
              when b.queue_status='COMPLETED' and b.last_apply_result#>>'{r138_attendance,full_attendance_completion_verified}'='false' then 'ATTENDANCE'
              when b.queue_status='COMPLETED' then 'COMPLETED'
              when b.queue_status='WAITING_ATTENDANCE' then 'ATTENDANCE'
              when b.last_apply_lane is not null then 'APPLIED'
              when b.gm04t_status='SHADOW_READY' then 'RESOLVED'
              when b.queue_status is not null then 'QUEUED'
              when b.import_status='SHADOW_READY' then 'IMPORTED'
              else 'RECEIVED'
            end
        )
        order by b.created_at desc,b.id desc
      ),
      '[]'::jsonb
    ) as rows
    from batches b
  )
  select jsonb_build_object(
    'version','FIX16GM06E',
    'server_now',clock_timestamp(),
    'server_now_bangkok',to_char(clock_timestamp() at time zone 'Asia/Bangkok','YYYY-MM-DD HH24:MI:SS'),
    'health_status',
      case
        when coalesce(q.failed,0)+coalesce(f.failed,0)>0
          or coalesce(g.blocked,0)>0
          or not i.trigger_active
          or not i.cron_active
          or upper(coalesce(s.mode,''))<>'ACTIVE'
          or not coalesce(s.import_enabled,false)
          then 'FAIL'
        when not coalesce(c.is_enabled,false) then 'PAUSED'
        when coalesce(c.arm_mode,'')='PILOT_NEXT_BATCH' then 'PILOT'
        when coalesce(q.pending,0)+coalesce(q.resolving,0)+coalesce(q.waiting_attendance,0)+coalesce(g.pending,0)>0
          then 'PROCESSING'
        else 'HEALTHY'
      end,
    'settings',jsonb_build_object(
      'mode',s.mode,
      'import_enabled',s.import_enabled,
      'auto_apply_enabled',s.auto_apply_enabled,
      'source_timezone',s.source_timezone,
      'cluster_window_seconds',s.cluster_window_seconds
    ),
    'automation',jsonb_build_object(
      'is_enabled',c.is_enabled,
      'arm_mode',c.arm_mode,
      'max_apply_segments_per_tick',c.max_apply_segments_per_tick,
      'last_status',c.last_status,
      'last_run_at',c.last_run_at,
      'updated_at',c.updated_at,
      'pilot_target_batch_id',c.pilot_target_batch_id,
      'pilot_expires_at',c.pilot_expires_at,
      'pilot_max_apply_chunks',c.pilot_max_apply_chunks,
      'pilot_apply_chunks_done',c.pilot_apply_chunks_done,
      'pilot_started_at',c.pilot_started_at,
      'pilot_completed_at',c.pilot_completed_at
    ),
    'queue',jsonb_build_object(
      'total',q.total,
      'pending',q.pending,
      'resolving',q.resolving,
      'waiting_attendance',q.waiting_attendance,
      'resolved_only',q.resolved_only,
      'completed',q.completed,
      'failed',q.failed+f.failed,
      'queue_failed',q.failed,
      'import_failed_without_failed_queue',f.failed
    ),
    'attendance',jsonb_build_object(
      'pending',g.pending,
      'processed',g.processed,
      'skipped_certified',g.skipped_certified,
      'blocked',g.blocked
    ),
    'infrastructure',jsonb_build_object(
      'trigger_active',i.trigger_active,
      'cron_active',i.cron_active
    ),
    'latest_import',
      case when li.id is null then null else jsonb_build_object(
        'batch_id',li.id,
        'file_name',li.attachment_name,
        'status',li.import_status,
        'raw_rows',li.raw_rows,
        'valid_rows',li.valid_rows,
        'invalid_rows',li.invalid_rows,
        'created_at',li.created_at,
        'finished_at',li.finished_at,
        'attendance_stage',li.last_apply_result->'r138_attendance',
        'pipeline_stage',
          case
            when li.import_status='FAILED' or li.queue_status='FAILED' then 'FAILED'
            when li.queue_status='COMPLETED' and li.last_apply_result#>>'{r138_attendance,full_attendance_completion_verified}'='false' then 'ATTENDANCE'
            when li.queue_status='COMPLETED' then 'COMPLETED'
            when li.queue_status='WAITING_ATTENDANCE' then 'ATTENDANCE'
            when li.last_apply_lane is not null then 'APPLIED'
            when li.gm04t_status='SHADOW_READY' then 'RESOLVED'
            when li.queue_status is not null then 'QUEUED'
            when li.import_status='SHADOW_READY' then 'IMPORTED'
            else 'RECEIVED'
          end
      ) end,
    'latest_completed',
      case when lc.id is null then null else jsonb_build_object(
        'batch_id',lc.id,
        'file_name',lc.attachment_name,
        'created_at',lc.created_at,
        'finished_at',lc.finished_at,
        'source_import_only',true
      ) end,
    'batches',bj.rows,
    'recovery', (select jsonb_build_object('enabled',r.enabled,'status',r.status,'last_error',r.last_error,
       'updated_at',r.updated_at,'targets',(select coalesce(jsonb_agg(to_jsonb(t) order by t.work_date),'[]'::jsonb)
          from public.ta_tt_full_loop_targets_r1 t))
       from public.ta_tt_full_loop_control_r1 r where r.id=1),
    'recent_actions',ra.rows
  )
  into v_result
  from ctl c
  cross join settings s
  cross join queue_stats q
  cross join import_failures f
  cross join gf g
  cross join infra i
  cross join batch_json bj
  cross join recent_actions ra
  left join latest_import li on true
  left join latest_completed lc on true;

  return coalesce(v_result,'{}'::jsonb);
end
$function$
;
DO $guard$
DECLARE j record;
BEGIN
 SELECT * INTO STRICT j FROM cron.job WHERE jobname='timeclock_texttime_gm06b_5min';
 IF NOT j.active OR j.schedule IS DISTINCT FROM '1,7,11,17,21,27,31,37,41,47,51,57 * * * *' OR j.command IS DISTINCT FROM 'select ta_uta_prod_private.tick_texttime_r137();' THEN RAISE EXCEPTION 'R138_CRON_BASELINE';END IF;
 PERFORM cron.alter_job(j.jobid,command:='select ta_uta_prod_private.tick_texttime_r138();');
END
$guard$;
