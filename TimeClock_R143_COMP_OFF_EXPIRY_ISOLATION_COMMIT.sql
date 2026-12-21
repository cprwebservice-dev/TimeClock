CREATE TABLE ta_uta_prod_private.r143_comp_off_expiry_audit(
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 run_id uuid NOT NULL, credit_id uuid NOT NULL, as_of_date date NOT NULL,
 previous_row jsonb NOT NULL, new_row jsonb NOT NULL, expired_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(run_id,credit_id)
);
ALTER TABLE ta_uta_prod_private.r143_comp_off_expiry_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE ta_uta_prod_private.r143_comp_off_expiry_audit FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.expire_mature_comp_off_r143(p_preview boolean DEFAULT true,p_limit integer DEFAULT 1000)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC' SET lock_timeout TO '1s'
AS $fn$
DECLARE n integer; changed integer; audited integer; bad integer; rid uuid:=gen_random_uuid(); cutoff date:=current_date; t timestamptz:=clock_timestamp(); remaining integer; totals jsonb;
BEGIN
 IF current_user<>'postgres' OR p_preview IS NULL OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 1000 THEN RAISE EXCEPTION 'R143_OWNER_LIMIT';END IF;
 -- Same expiration predicate as the existing attendance calculation; never invent or revoke unexpired credits.
 IF md5(pg_get_functiondef('public._ta_refresh_attendance_calc_core_v630(date,date,text[])'::regprocedure)) IS DISTINCT FROM 'e87569855fc6d4edd6ab257df9a092fa'
 OR md5(pg_get_functiondef('ta_uta_prod_private.tick_gi_r142()'::regprocedure)) IS DISTINCT FROM '68f779d0c550687f22fc45b8551a5c63'
 OR ta_uta_prod_private.assert_baseline_r1()<>14
 OR EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='public.ta_comp_off_credits'::regclass AND NOT tgisinternal AND tgenabled<>'D') THEN RETURN jsonb_build_object('status','STOP_R143_BASELINE');END IF;
 IF NOT EXISTS(SELECT 1 FROM public.ta_comp_off_credits WHERE status IN('AVAILABLE','PARTIAL') AND expires_on IS NOT NULL AND expires_on<cutoff)
 THEN RETURN jsonb_build_object('status','NO_EXPIRED_CREDITS','as_of_date',cutoff,'changed',0);END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 IF NOT EXISTS(SELECT 1 FROM public.ta_pattern_gi_control_v616gi WHERE id=1 AND is_enabled AND last_status NOT LIKE 'STOP_%' AND last_status NOT LIKE 'MANUAL_%')
 OR NOT EXISTS(SELECT 1 FROM public.ta_texttime_auto_control_v616gm06b WHERE id=1 AND is_enabled AND arm_mode='LIVE')
 OR (t AT TIME ZONE 'Asia/Bangkok')::time BETWEEN time'20:45' AND time'21:40'
 OR EXISTS(SELECT 1 FROM public.ta_texttime_auto_queue_v616gm06b WHERE status IN('PENDING','RESOLVING','WAITING_ATTENDANCE','FAILED'))
 OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING')
 OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING')
 THEN RETURN jsonb_build_object('status','YIELD_ACTIVE_OR_PAUSED');END IF;
 LOCK TABLE public.ta_comp_off_credits IN SHARE ROW EXCLUSIVE MODE NOWAIT;
 SELECT count(*),jsonb_build_object('earned_units',coalesce(sum(earned_units),0),'used_units',coalesce(sum(used_units),0),'earliest_expiry',min(expires_on),'latest_expiry',max(expires_on))
 INTO n,totals FROM (SELECT earned_units,used_units,expires_on FROM public.ta_comp_off_credits WHERE status IN('AVAILABLE','PARTIAL') AND expires_on IS NOT NULL AND expires_on<cutoff ORDER BY expires_on,id LIMIT p_limit) s;
 IF p_preview THEN RETURN jsonb_build_object('status','PREVIEW_EXPIRY','as_of_date',cutoff,'selected',n,'totals',totals,'attendance_changes',0,'earned_or_used_units_changed',false);END IF;
 WITH selected AS MATERIALIZED (
  SELECT c.id,to_jsonb(c) old_row FROM public.ta_comp_off_credits c
  WHERE c.status IN('AVAILABLE','PARTIAL') AND c.expires_on IS NOT NULL AND c.expires_on<cutoff ORDER BY c.expires_on,c.id LIMIT p_limit FOR UPDATE
 ), updated AS (
  UPDATE public.ta_comp_off_credits c SET status='EXPIRED',updated_at=clock_timestamp()
  FROM selected s WHERE c.id=s.id AND to_jsonb(c)=s.old_row RETURNING c.id,to_jsonb(c) new_row
 ), audit AS (
  INSERT INTO ta_uta_prod_private.r143_comp_off_expiry_audit(run_id,credit_id,as_of_date,previous_row,new_row)
  SELECT rid,s.id,cutoff,s.old_row,u.new_row FROM selected s JOIN updated u USING(id) RETURNING 1
 )
 SELECT (SELECT count(*) FROM updated),(SELECT count(*) FROM audit),
 (SELECT count(*) FROM selected s JOIN updated u USING(id) WHERE u.new_row->>'status' IS DISTINCT FROM 'EXPIRED'
   OR (u.new_row-ARRAY['status','updated_at']) IS DISTINCT FROM (s.old_row-ARRAY['status','updated_at']))
 INTO changed,audited,bad;
 IF changed<>n OR audited<>n OR bad<>0 THEN RAISE EXCEPTION 'R143_EXPIRY_PARITY_ROLLBACK';END IF;
 SELECT count(*) INTO remaining FROM public.ta_comp_off_credits WHERE status IN('AVAILABLE','PARTIAL') AND expires_on IS NOT NULL AND expires_on<cutoff;
 RETURN jsonb_build_object('status','EXPIRED_PER_EXISTING_POLICY','as_of_date',cutoff,'run_id',rid,'selected',n,'changed',changed,'audited',audited,'remaining',remaining,'totals',totals,'attendance_changes',0,'earned_or_used_units_changed',false);
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END;
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.expire_mature_comp_off_r143(boolean,integer) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ta_uta_prod_private.tick_gi_r143()
RETURNS jsonb LANGUAGE plpgsql SET search_path TO 'pg_catalog','public' SET "TimeZone" TO 'UTC'
AS $fn$
DECLARE x jsonb;r jsonb;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R143_OWNER';END IF;
 BEGIN x:=ta_uta_prod_private.expire_mature_comp_off_r143(false,1000);
 EXCEPTION WHEN OTHERS THEN x:=jsonb_build_object('status','EXPIRY_DEFERRED_ERROR','sqlstate',SQLSTATE);END;
 r:=ta_uta_prod_private.tick_gi_r142();
 RETURN r||jsonb_build_object('r143_expiry',x);
END;
$fn$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_gi_r143() FROM PUBLIC,anon,authenticated,service_role;

-- Verify preview, commit expiry according to established rule, then activate.
DO $guard$
DECLARE j record;
BEGIN
 SELECT * INTO STRICT j FROM cron.job WHERE jobname='timeclock_fix16gi_staging_5min';
 IF NOT j.active OR j.schedule IS DISTINCT FROM '*/5 * * * *' OR j.command IS DISTINCT FROM 'SELECT ta_uta_prod_private.tick_gi_r142();'
 THEN RAISE EXCEPTION 'R143_CRON_BASELINE';END IF;
 IF NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r143_comp_off_expiry_audit WHERE new_row->>'status'='EXPIRED' AND (new_row-ARRAY['status','updated_at'])=(previous_row-ARRAY['status','updated_at'])) THEN RAISE EXCEPTION 'R143_VERIFY_EXPIRY_FIRST';END IF;
 PERFORM cron.alter_job(j.jobid,command:='SELECT ta_uta_prod_private.tick_gi_r143();');
END;
$guard$;