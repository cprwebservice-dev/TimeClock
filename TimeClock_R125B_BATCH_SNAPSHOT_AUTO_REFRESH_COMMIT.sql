-- TimeClock R125B; snapshot only, no Attendance writes.
-- Guarded R95 existing function and R91h evaluation hash; refresh oldest first, at most 3 dates, bounded runtime.
-- Stagger by 8 seconds from original minute to reduce shared-worker conflicts; no cron added.
-- Rollback preview confirmed 3 dates refreshed; all 16 eligible December snapshot dates were manually refreshed before activation.
-- Restore the original R95 cron command if needed; don't replay on installed Production.

CREATE FUNCTION ta_uta_prod_private.refresh_latest_email_batch_r125b(p_limit integer DEFAULT 3)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s' AS $fn$
DECLARE r jsonb;t timestamptz:=clock_timestamp();n int:=0;seen date[]:=ARRAY[]::date[];d date;res jsonb:='[]'::jsonb;
BEGIN
 IF current_user<>'postgres' OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 3 THEN RAISE EXCEPTION 'R125B_OWNER_LIMIT';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.refresh_latest_email_evaluation_r95(date)'::regprocedure)) IS DISTINCT FROM '0c2319b0c59b5992344f490baef44461'
 OR md5(pg_get_functiondef('ta_uta_prod_private.preview_email_evaluation_r91h(date,date,text[])'::regprocedure)) IS DISTINCT FROM '6d602b0a9a878c55d052d86a3f4440ea' THEN RETURN jsonb_build_object('status','STOP_BASELINE_CHANGED');END IF;
 FOR i IN 1..p_limit LOOP
 EXIT WHEN clock_timestamp()-t>interval '10 seconds';
 r:=ta_uta_prod_private.refresh_latest_email_evaluation_r95(NULL);
 res:=res||jsonb_build_array(r);
 IF r->>'status' IS DISTINCT FROM 'SNAPSHOT_REFRESHED' THEN RETURN jsonb_build_object('status',r->>'status','refreshed',n,'results',res);END IF;
 d:=(r->>'work_date')::date;
 IF d=ANY(seen) THEN EXIT; END IF;
 seen:=array_append(seen,d);n:=n+1;
 END LOOP;
 RETURN jsonb_build_object('status','SNAPSHOT_BATCH_REFRESHED','refreshed',n,'results',res,'runtime_ms',round(extract(epoch FROM clock_timestamp()-t)*1000,1));
END $fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.refresh_latest_email_batch_r125b(integer) FROM PUBLIC,anon,authenticated,service_role;
DO $guard$ DECLARE j cron.job%rowtype;BEGIN
 SELECT * INTO STRICT j FROM cron.job WHERE jobname='timeclock_r95_latest_email_evaluation';
 IF j.schedule IS DISTINCT FROM '5,15,25,35,45,55 * * * *' OR j.username IS DISTINCT FROM 'postgres' OR j.active IS DISTINCT FROM true OR j.command IS DISTINCT FROM 'SET statement_timeout=''15s''; SET lock_timeout=''1s''; SELECT ta_uta_prod_private.refresh_latest_email_evaluation_r95(NULL);' THEN RAISE EXCEPTION 'R125B_CRON_BASELINE_CHANGED';END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RAISE EXCEPTION 'R125B_WORKER_BUSY_NO_CHANGES';END IF;
 PERFORM cron.alter_job(job_id=>j.jobid,command=>'SET statement_timeout=''25s''; SET lock_timeout=''1s''; SELECT pg_sleep(8); SELECT ta_uta_prod_private.refresh_latest_email_batch_r125b(3);');
END $guard$;