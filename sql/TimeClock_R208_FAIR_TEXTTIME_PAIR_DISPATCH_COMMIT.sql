-- R208: eliminate starvation in the existing TextTime scheduler; no new cron or new Attendance writer.
BEGIN;
SET LOCAL lock_timeout='1s';SET LOCAL statement_timeout='30s';
DO $pre$ BEGIN
IF current_user<>'postgres' OR ta_uta_prod_private.assert_baseline_r1()<>14 THEN RAISE EXCEPTION 'R208_OWNER';END IF;
IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RAISE EXCEPTION 'R208_BUSY';END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r172()'::regprocedure)) IS DISTINCT FROM '491084c99ad28ed67392f935579067cb' THEN RAISE EXCEPTION 'R208_BASELINE_tick_texttime_scheduled_r172';END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r173()'::regprocedure)) IS DISTINCT FROM 'b92c38cc34c3c5fc3e55dceac1c0521f' THEN RAISE EXCEPTION 'R208_BASELINE_tick_texttime_scheduled_r173';END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r175()'::regprocedure)) IS DISTINCT FROM '77962d12d677e1b4904f8a9e7d43d290' THEN RAISE EXCEPTION 'R208_BASELINE_tick_texttime_scheduled_r175';END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r177()'::regprocedure)) IS DISTINCT FROM 'a1d7cd2a5bc03790b190808a93410d7e' THEN RAISE EXCEPTION 'R208_BASELINE_tick_texttime_scheduled_r177';END IF;
IF md5(pg_get_functiondef('ta_uta_prod_private.run_day_r172(date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '3610a13f0b2c1ac98383a64b445dca83' OR md5(pg_get_functiondef('ta_uta_prod_private.run_night_r177(date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM 'c51dd8df270cbb7c5dbbb8e4efddd469' THEN RAISE EXCEPTION 'R208_WRITER_BASELINE';END IF;
END $pre$;
CREATE TABLE IF NOT EXISTS ta_uta_prod_private.r208_pair_scan_state(
 lane text NOT NULL CHECK(lane IN('DAY','NIGHT')),
 export_day date NOT NULL,
 batch_id uuid NOT NULL,
 last_scan_at timestamptz NOT NULL,
 last_status text NOT NULL,
 last_attempted integer NOT NULL DEFAULT 0,
 last_verified integer NOT NULL DEFAULT 0,
 last_pending integer NOT NULL DEFAULT 0,
 last_actionable integer NOT NULL DEFAULT 0,
 scan_count bigint NOT NULL DEFAULT 1,
 PRIMARY KEY(lane,export_day)
);
ALTER TABLE ta_uta_prod_private.r208_pair_scan_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ta_uta_prod_private.r208_pair_scan_state FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.select_pair_export_r208(p_lane text,p_now timestamptz)
RETURNS TABLE(export_day date,batch uuid)
LANGUAGE sql STABLE SET search_path TO pg_catalog,public SET "TimeZone" TO 'UTC'
AS $f$
WITH t AS MATERIALIZED(SELECT (p_now AT TIME ZONE 'Asia/Bangkok')::date today WHERE current_user='postgres' AND p_lane IN('DAY','NIGHT')),
 v AS MATERIALIZED(
 SELECT z.export_day,z.batch FROM t CROSS JOIN LATERAL ta_uta_prod_private.r93_verified_exports(greatest(CASE WHEN p_lane='DAY' THEN date'2026-12-01' ELSE date'2026-12-02' END,t.today-62),CASE WHEN p_lane='DAY' THEN t.today-2 ELSE t.today END) z
 JOIN public.ta_system_periods sp ON sp.period_month=date_trunc('month',CASE WHEN p_lane='DAY' THEN z.export_day ELSE z.export_day-1 END)::date
 WHERE sp.schedule_open AND sp.certification_open AND sp.schedule_edit_deadline>=t.today AND sp.attendance_certify_deadline>=t.today),
 raw_day AS MATERIALIZED(
 SELECT v.export_day,v.batch,public.normalize_emp_code(r.emp_code) emp,min(r.punch_time) ci,max(r.punch_time) co
 FROM v JOIN public.ta_texttime_raw_punches_v616gm02 r ON r.batch_id=v.batch AND r.punch_date=v.export_day AND r.parse_status='VALID'
 WHERE p_lane='DAY' GROUP BY 1,2,3 HAVING count(*)=2 AND min(r.punch_time) BETWEEN time'05:30' AND time'11:30' AND max(r.punch_time) BETWEEN time'14:30' AND time'21:00'),
 hint AS MATERIALIZED(
 SELECT r.export_day,count(*) n FROM raw_day r
 LEFT JOIN public.attendance_workday a ON a.emp_code=r.emp AND a.work_date=r.export_day
 LEFT JOIN public.ta_attendance_calculations c ON c.emp_code=r.emp AND c.work_date=r.export_day
 WHERE (a.emp_code IS NULL OR (a.first_in IS NULL AND a.last_out IS NULL AND a.confirmed_at IS NULL AND a.locked_at IS NULL AND c.calculation_status='COVERAGE_UNKNOWN'))
 AND NOT EXISTS(SELECT 1 FROM public.time_logs l WHERE l.emp_code=r.emp AND l.inout_date=r.export_day)
 AND NOT EXISTS(SELECT 1 FROM ta_uta_prod_private.r138_intake_pair_audit a WHERE a.batch_id=r.batch AND a.emp_code=r.emp AND a.work_date=r.export_day AND (a.status='VERIFIED' OR (a.detail->>'r172_exact_day_pair'='true' AND a.attempted_at>p_now-interval'2 hours')))
 GROUP BY r.export_day),
 hist AS MATERIALIZED(
 SELECT v.export_day,v.batch,CASE WHEN p_lane='DAY' THEN (SELECT max(a.attempted_at) FROM ta_uta_prod_private.r138_intake_pair_audit a WHERE a.batch_id=v.batch AND a.work_date=v.export_day)
 ELSE (SELECT max(a.attempted_at) FROM ta_uta_prod_private.r140_night_audit a WHERE a.batch_id=v.batch AND a.work_date=v.export_day-1) END last_attempt
 FROM v)
SELECT h.export_day,h.batch FROM hist h
LEFT JOIN ta_uta_prod_private.r208_pair_scan_state s ON s.lane=p_lane AND s.export_day=h.export_day AND s.batch_id=h.batch
LEFT JOIN hint x ON x.export_day=h.export_day
WHERE (p_lane='NIGHT' OR coalesce(x.n,0)>0) AND (s.last_scan_at IS NULL OR s.last_scan_at<p_now-interval'2 minutes')
ORDER BY coalesce(s.last_scan_at,h.last_attempt) ASC NULLS FIRST,coalesce(x.n,0) DESC,h.export_day LIMIT 1
$f$;
CREATE OR REPLACE FUNCTION ta_uta_prod_private.record_pair_scan_r208(p_lane text,p_export_day date,p_batch uuid,p_result jsonb)
RETURNS void LANGUAGE plpgsql SET search_path TO pg_catalog,public SET "TimeZone" TO 'UTC'
AS $f$
BEGIN
 IF current_user<>'postgres' OR p_lane NOT IN('DAY','NIGHT') OR p_export_day IS NULL OR p_batch IS NULL THEN RAISE EXCEPTION 'R208_OWNER_SCOPE';END IF;
 -- A BUSY, YIELD, STOP, import or failed attempt does not consume the slot.
 IF p_result->>'status' NOT IN('PROCESSING_R172_DAY_PAIRS','R172_DAY_SCOPE_CHECKED','R172_DAY_REVIEW_REQUIRED','R177_PROCESSING','R177_SCOPE_CHECKED','R177_REVIEW_REQUIRED') OR p_result->>'status' IS NULL THEN RETURN;END IF;
 INSERT INTO ta_uta_prod_private.r208_pair_scan_state(lane,export_day,batch_id,last_scan_at,last_status,last_attempted,last_verified,last_pending,last_actionable)
 VALUES(p_lane,p_export_day,p_batch,clock_timestamp(),p_result->>'status',coalesce((p_result->>'last_tick_attempted')::int,0),coalesce((p_result->>'last_tick_verified')::int,0),coalesce((p_result->>'pending')::int,0),coalesce((p_result->>'actionable')::int,0))
 ON CONFLICT(lane,export_day) DO UPDATE SET batch_id=excluded.batch_id,last_scan_at=excluded.last_scan_at,last_status=excluded.last_status,last_attempted=excluded.last_attempted,last_verified=excluded.last_verified,last_pending=excluded.last_pending,last_actionable=excluded.last_actionable,scan_count=ta_uta_prod_private.r208_pair_scan_state.scan_count+1;
END $f$;
REVOKE ALL ON FUNCTION ta_uta_prod_private.select_pair_export_r208(text,timestamptz),ta_uta_prod_private.record_pair_scan_r208(text,date,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
DO $link$
DECLARE f text;hs text:=md5(pg_get_functiondef('ta_uta_prod_private.select_pair_export_r208(text,timestamptz)'::regprocedure));hr text:=md5(pg_get_functiondef('ta_uta_prod_private.record_pair_scan_r208(text,date,uuid,jsonb)'::regprocedure));hashes jsonb:='{}';kv record;
BEGIN
f:=$d208$CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_texttime_scheduled_r172()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET lock_timeout TO '1s'
 SET statement_timeout TO '240s'
AS $function$
DECLARE t timestamp:=clock_timestamp() at time zone 'Asia/Bangkok'; m int:=extract(minute from t)::int; r jsonb;k record;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R172_OWNER'; END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.select_pair_export_r208(text,timestamp with time zone)'::regprocedure)) IS DISTINCT FROM '__R208_SELECT_HASH__' OR md5(pg_get_functiondef('ta_uta_prod_private.record_pair_scan_r208(text,date,uuid,jsonb)'::regprocedure)) IS DISTINCT FROM '__R208_RECORD_HASH__' THEN RETURN jsonb_build_object('status','STOP_R208_BASELINE'); END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r171()'::regprocedure)) IS DISTINCT FROM '7548ac715bceb1971eab41cf1ae4afe8' OR md5(pg_get_functiondef('ta_uta_prod_private.run_day_r172(date,uuid,boolean)'::regprocedure)) IS DISTINCT FROM '3610a13f0b2c1ac98383a64b445dca83' THEN RETURN jsonb_build_object('status','STOP_R172_BASELINE'); END IF;
 r:=ta_uta_prod_private.tick_texttime_scheduled_r171();
 IF m%10 NOT IN(4,9) OR r->>'status' IS DISTINCT FROM 'NO_LIVE_BATCH' THEN RETURN r;END IF;
 IF m%10=4 THEN
 SELECT * INTO k FROM ta_uta_prod_private.r93_verified_exports(t::date-2,t::date) ORDER BY export_day DESC LIMIT 1;
 ELSE
 SELECT * INTO k FROM ta_uta_prod_private.select_pair_export_r208('DAY',clock_timestamp());
 END IF;
 IF NOT FOUND THEN RETURN r; END IF;
 r:=ta_uta_prod_private.run_day_r172(k.export_day,k.batch,false);
 PERFORM ta_uta_prod_private.record_pair_scan_r208('DAY',k.export_day,k.batch,r);
 RETURN r||jsonb_build_object('r172_scheduled',true,'r208_fair_dispatch',true);
END $function$
$d208$;
f:=replace(replace(f,'__R208_SELECT_HASH__',hs),'__R208_RECORD_HASH__',hr);
FOR kv IN SELECT key,value FROM jsonb_each_text(hashes) LOOP f:=replace(f,kv.key,kv.value);END LOOP;
EXECUTE f;
hashes:=hashes||jsonb_build_object('491084c99ad28ed67392f935579067cb',md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r172()'::regprocedure)));
f:=pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r173()'::regprocedure);
f:=replace(replace(f,'__R208_SELECT_HASH__',hs),'__R208_RECORD_HASH__',hr);
FOR kv IN SELECT key,value FROM jsonb_each_text(hashes) LOOP f:=replace(f,kv.key,kv.value);END LOOP;
EXECUTE f;
hashes:=hashes||jsonb_build_object('b92c38cc34c3c5fc3e55dceac1c0521f',md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r173()'::regprocedure)));
f:=pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r175()'::regprocedure);
f:=replace(replace(f,'__R208_SELECT_HASH__',hs),'__R208_RECORD_HASH__',hr);
FOR kv IN SELECT key,value FROM jsonb_each_text(hashes) LOOP f:=replace(f,kv.key,kv.value);END LOOP;
EXECUTE f;
hashes:=hashes||jsonb_build_object('77962d12d677e1b4904f8a9e7d43d290',md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r175()'::regprocedure)));
f:=$n208$CREATE OR REPLACE FUNCTION ta_uta_prod_private.tick_texttime_scheduled_r177()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
 SET lock_timeout TO '1s'
 SET statement_timeout TO '240s'
AS $function$
DECLARE t timestamptz:=clock_timestamp();today date:=(t at time zone 'Asia/Bangkok')::date;m int:=extract(minute from t at time zone 'Asia/Bangkok')::int;r jsonb;n jsonb;k record;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'R177_OWNER';END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.select_pair_export_r208(text,timestamp with time zone)'::regprocedure)) IS DISTINCT FROM '__R208_SELECT_HASH__' OR md5(pg_get_functiondef('ta_uta_prod_private.record_pair_scan_r208(text,date,uuid,jsonb)'::regprocedure)) IS DISTINCT FROM '__R208_RECORD_HASH__' THEN RETURN jsonb_build_object('status','STOP_R208_BASELINE'); END IF;
 IF md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r175()'::regprocedure))<>'77962d12d677e1b4904f8a9e7d43d290' OR md5(pg_get_functiondef('ta_uta_prod_private.run_night_r177(date,uuid,boolean)'::regprocedure))<>'c51dd8df270cbb7c5dbbb8e4efddd469' OR md5(pg_get_functiondef('ta_uta_prod_private.run_mixed_offday_r182(integer,boolean)'::regprocedure)) IS DISTINCT FROM '33914cc0cac237c04b4e93298f9c2277' THEN RETURN jsonb_build_object('status','STOP_R177_BASELINE');END IF;
 r:=ta_uta_prod_private.tick_texttime_scheduled_r175();
 IF m%10=4 AND clock_timestamp()-t<interval'5 seconds' AND r->>'status'='NO_LIVE_BATCH' THEN BEGIN n:=ta_uta_prod_private.run_mixed_offday_r182(3,false);EXCEPTION WHEN OTHERS THEN n:=jsonb_build_object('status','R182_DEFERRED_ERROR','sqlstate',SQLSTATE);END;RETURN r||jsonb_build_object('r182_mixed_offday',n);END IF;
 IF m%10 NOT IN(1,7) OR clock_timestamp()-t>interval'12 seconds' OR r->>'status' IS DISTINCT FROM 'NO_LIVE_BATCH' THEN RETURN r;END IF;
 SELECT * INTO k FROM ta_uta_prod_private.select_pair_export_r208('NIGHT',clock_timestamp());
 IF NOT FOUND THEN RETURN r;END IF;
 BEGIN n:=ta_uta_prod_private.run_night_r177(k.export_day-1,k.batch,false);EXCEPTION WHEN OTHERS THEN n:=jsonb_build_object('status','R177_DEFERRED_ERROR','sqlstate',SQLSTATE);END;
 PERFORM ta_uta_prod_private.record_pair_scan_r208('NIGHT',k.export_day,k.batch,n);
 RETURN r||jsonb_build_object('r177_historical_night',n,'r208_fair_dispatch',true);
END $function$
$n208$;
f:=replace(replace(f,'__R208_SELECT_HASH__',hs),'__R208_RECORD_HASH__',hr);
FOR kv IN SELECT key,value FROM jsonb_each_text(hashes) LOOP f:=replace(f,kv.key,kv.value);END LOOP;
EXECUTE f;
hashes:=hashes||jsonb_build_object('a1d7cd2a5bc03790b190808a93410d7e',md5(pg_get_functiondef('ta_uta_prod_private.tick_texttime_scheduled_r177()'::regprocedure)));
END $link$;
-- Busy result must not consume a date. The test uses actual verified export metadata.
DO $verify$
DECLARE k record;n bigint;
BEGIN
 SELECT * INTO k FROM ta_uta_prod_private.select_pair_export_r208('DAY',clock_timestamp());
 IF FOUND THEN
 SELECT count(*) INTO n FROM ta_uta_prod_private.r208_pair_scan_state;
 PERFORM ta_uta_prod_private.record_pair_scan_r208('DAY',k.export_day,k.batch,jsonb_build_object('status','BUSY_NO_CHANGES'));
 IF (SELECT count(*) FROM ta_uta_prod_private.r208_pair_scan_state)<>n THEN RAISE EXCEPTION 'R208_BUSY_CONSUMED';END IF;
 END IF;
END $verify$;
COMMIT;
