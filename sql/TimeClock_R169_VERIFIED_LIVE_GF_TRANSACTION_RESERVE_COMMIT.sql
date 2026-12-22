-- Production migration 20261221165346: r169_verified_live_gf_transaction_reserve
-- Already applied in Production; retained for source history. Do not re-run on Production.
-- Original migration statements follow unchanged (transaction managed by migration runner).
CREATE FUNCTION ta_uta_prod_private.tick_texttime_r169() RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog,public SET TimeZone='UTC' SET lock_timeout='1s' AS $f$
DECLARE k record;s record;g public.ta_pattern_gf_control_v616gf%rowtype;r jsonb;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R169_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_r168()'::regprocedure)) IS DISTINCT FROM '33ecd5325d33075de3c5dd5dad0a91b5' THEN RETURN jsonb_build_object('status','STOP_R169_BASELINE');END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');END IF;
 SELECT * INTO k FROM ta_uta_prod_private.live_batch_r165();
 IF NOT FOUND THEN RETURN ta_uta_prod_private.tick_texttime_r168();END IF;
 SELECT * INTO s FROM ta_uta_prod_private.gate_source_r166(k.batch_id);
 IF NOT FOUND THEN RETURN ta_uta_prod_private.tick_texttime_r168();END IF;
 SELECT * INTO STRICT g FROM public.ta_pattern_gf_control_v616gf WHERE id=1 FOR UPDATE NOWAIT;
 IF g.is_enabled IS DISTINCT FROM true OR g.expires_at IS NULL OR g.expires_at<=clock_timestamp() OR g.max_total_steps<>5000 OR g.handled_steps>=g.max_total_steps OR g.max_total_steps-g.handled_steps>=100 OR g.last_status~'^(STOP_|GI_STOP_|MANUAL_|PAUSED)' OR EXISTS(SELECT 1 FROM public.ta_time_csv_import_batches WHERE status='PROCESSING') OR EXISTS(SELECT 1 FROM public.ta_attendance_rebuild_tasks WHERE status='RUNNING') THEN RETURN ta_uta_prod_private.tick_texttime_r168();END IF;
 UPDATE public.ta_pattern_gf_control_v616gf SET max_total_steps=5100 WHERE id=1;
 r:=ta_uta_prod_private.tick_texttime_r168();
 UPDATE public.ta_pattern_gf_control_v616gf SET max_total_steps=5000 WHERE id=1 AND max_total_steps=5100 AND handled_steps=g.handled_steps AND is_enabled=g.is_enabled AND expires_at=g.expires_at;
 IF NOT FOUND THEN RAISE EXCEPTION 'R169_GF_CONTROL_CHANGED_ROLLBACK';END IF;
 RETURN r||jsonb_build_object('r169_live_gf_reserve',100,'r169_gf_limit_restored',5000);
EXCEPTION WHEN lock_not_available THEN RETURN jsonb_build_object('status','BUSY_NO_CHANGES');
END $f$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.tick_texttime_r169() FROM PUBLIC,anon,authenticated,service_role;
