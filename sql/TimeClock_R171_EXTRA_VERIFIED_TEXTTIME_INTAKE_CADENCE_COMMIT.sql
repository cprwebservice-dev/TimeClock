-- Production migration 20261221171207: r171_extra_verified_texttime_intake_cadence
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
CREATE FUNCTION ta_uta_prod_private.tick_texttime_live_r171() RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog,public SET lock_timeout='1s' SET statement_timeout='240s' AS $f$
DECLARE k record; s record;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R171_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_r169()'::regprocedure)) IS DISTINCT FROM '28f77d13a48c3526dc763470c2ae9ae0' OR md5(pg_get_functiondef('ta_uta_prod_private.live_batch_r165()'::regprocedure)) IS DISTINCT FROM '9dec9c9f0407be14c167ff297cd3d9fd' OR md5(pg_get_functiondef('ta_uta_prod_private.gate_source_r166(uuid)'::regprocedure)) IS DISTINCT FROM 'a1422675ff8ac5a12319a9e98db95e5d' THEN RETURN jsonb_build_object('status','STOP_R171_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 SELECT * INTO k FROM ta_uta_prod_private.live_batch_r165(); IF NOT FOUND THEN RETURN jsonb_build_object('status','NO_LIVE_BATCH');END IF;
 SELECT * INTO s FROM ta_uta_prod_private.gate_source_r166(k.batch_id); IF NOT FOUND THEN RETURN jsonb_build_object('status','NO_EXACT_LIVE_BATCH');END IF;
 RETURN ta_uta_prod_private.tick_texttime_r169()||jsonb_build_object('r171_extra_verified_intake',true);
END $f$;
CREATE FUNCTION ta_uta_prod_private.tick_texttime_scheduled_r171() RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog,public SET lock_timeout='1s' AS $f$
DECLARE m integer:=extract(minute from clock_timestamp() at time zone 'Asia/Bangkok')::integer;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R171_OWNER';END IF;
 IF m%10 IN(1,7) THEN RETURN ta_uta_prod_private.tick_texttime_r169();END IF;
 IF m%10 IN(4,9) THEN RETURN ta_uta_prod_private.tick_texttime_live_r171();END IF;
 RETURN jsonb_build_object('status','OUTSIDE_R171_SCHEDULE');
END $f$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_texttime_live_r171(),ta_uta_prod_private.tick_texttime_scheduled_r171() FROM PUBLIC,anon,authenticated,service_role;
