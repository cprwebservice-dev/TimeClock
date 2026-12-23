-- R216: do not reject offday pair merely because CSV independently corroborates endpoints.
-- Legitimate conflicting CSV evidence still blocks. Preserve original exact TextTime and postchecks.
DO $r216$
DECLARE a regprocedure:='ta_uta_prod_private.apply_offday_intake_r164(uuid,text,date,boolean)'::regprocedure;
 b regprocedure:='ta_uta_prod_private.run_offday_r164(date,uuid,boolean)'::regprocedure;
 olda text:='91458ab1cb5d762b24a01d23fc4ee0da';oldb text:='dc878f741b2baf895f70cb4444c862b4';src text;rec record;v jsonb;tried int:=0;passed int:=0;
BEGIN
 IF current_user<>'postgres' OR md5(pg_get_functiondef(a))<>olda OR md5(pg_get_functiondef(b))<>oldb THEN RAISE EXCEPTION 'R216_BASELINE_MISMATCH';END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RAISE EXCEPTION 'R216_BUSY_RETRY';END IF;
 IF EXISTS(SELECT 1 FROM pg_proc WHERE oid IN(a,b) AND (proacl::text IS DISTINCT FROM '{postgres=X/postgres}' OR prosecdef OR pg_get_userbyid(proowner)<>'postgres')) THEN RAISE EXCEPTION 'R216_ACL_MISMATCH';END IF;
 src:=pg_get_functiondef(a);
 src:=replace(src,'ta_uta_prod_private.r90_csv_endpoint_receipts,public.ta_time_csv_import_batches','ta_uta_prod_private.r90_csv_endpoint_receipts,ta_uta_prod_private.r90_csv_finish_receipts,public.ta_time_csv_import_batches');
 src:=replace(src,' OR EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts WHERE emp_code=e AND punch_date BETWEEN d-1 AND d+1)','');
 src:=replace(src,' IF (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status=''VALID'' AND r.punch_date+r.punch_time BETWEEN ps-interval''6 hours'' AND pe+interval''8 hours'')<>2',
 $patch$ IF EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts r WHERE r.emp_code=e AND (r.punch_date=d OR r.punch_date+r.punch_time BETWEEN ps-interval'6 hours' AND pe+interval'8 hours') AND NOT (r.status='HOLD_CROSS_SOURCE_MINUTE' AND EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_finish_receipts f JOIN public.ta_time_csv_import_batches cb ON cb.id=f.batch_id AND cb.status='COMPLETED' WHERE f.batch_id=r.batch_id) AND ((upper(r.mode)='IN' AND date_trunc('minute',r.punch_date+r.punch_time)=date_trunc('minute',ci)) OR (upper(r.mode)='OUT' AND date_trunc('minute',r.punch_date+r.punch_time)=date_trunc('minute',co))))) THEN RETURN jsonb_build_object('status','HOLD_CSV_CONFLICT');END IF;
 IF (SELECT count(*) FROM public.ta_texttime_raw_punches_v616gm02 r WHERE public.normalize_emp_code(r.emp_code)=e AND r.parse_status='VALID' AND r.punch_date+r.punch_time BETWEEN ps-interval'6 hours' AND pe+interval'8 hours')<>2$patch$);
 IF position('HOLD_CSV_CONFLICT' in src)=0 OR position('r90_csv_endpoint_receipts WHERE emp_code=e AND punch_date BETWEEN d-1 AND d+1' in src)>0 THEN RAISE EXCEPTION 'R216_PATCH_MISMATCH';END IF;
 EXECUTE src;
 EXECUTE replace(pg_get_functiondef(b),olda,md5(pg_get_functiondef(a)));
 IF EXISTS(SELECT 1 FROM pg_proc WHERE oid IN(a,b) AND (proacl::text IS DISTINCT FROM '{postgres=X/postgres}' OR prosecdef OR pg_get_userbyid(proowner)<>'postgres')) THEN RAISE EXCEPTION 'R216_ACL_CHANGED';END IF;
 -- Preview only actual verified offday pairs with independent CSV IN and OUT corroboration.
 FOR rec IN
 SELECT v.export_day,v.batch,s.emp_code
 FROM ta_uta_prod_private.r93_verified_exports(greatest(date'2026-12-02',(clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-7),(clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-2) v
 CROSS JOIN LATERAL ta_uta_prod_private.offday_scope_r164(v.batch,v.export_day) s
 WHERE EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts r JOIN ta_uta_prod_private.r90_csv_finish_receipts f USING(batch_id) JOIN public.ta_time_csv_import_batches cb ON cb.id=f.batch_id AND cb.status='COMPLETED' WHERE r.emp_code=s.emp_code AND r.status='HOLD_CROSS_SOURCE_MINUTE' AND upper(r.mode)='IN' AND date_trunc('minute',r.punch_date+r.punch_time)=date_trunc('minute',s.ci))
 AND EXISTS(SELECT 1 FROM ta_uta_prod_private.r90_csv_endpoint_receipts r JOIN ta_uta_prod_private.r90_csv_finish_receipts f USING(batch_id) JOIN public.ta_time_csv_import_batches cb ON cb.id=f.batch_id AND cb.status='COMPLETED' WHERE r.emp_code=s.emp_code AND r.status='HOLD_CROSS_SOURCE_MINUTE' AND upper(r.mode)='OUT' AND date_trunc('minute',r.punch_date+r.punch_time)=date_trunc('minute',s.co))
 ORDER BY v.export_day,s.emp_code LIMIT 4
 LOOP
 v:=ta_uta_prod_private.apply_offday_intake_r164(rec.batch,rec.emp_code,rec.export_day,true);
 tried:=tried+1;
 IF v->>'status'='PREVIEW_ROLLED_BACK' THEN passed:=passed+1;END IF;
 RAISE NOTICE 'R216 preview date %, status %',rec.export_day,v->>'status';
 END LOOP;
 IF tried>0 AND passed=0 THEN RAISE EXCEPTION 'R216_NO_REAL_PREVIEW_PASSED';END IF;
 RAISE NOTICE 'R216 preview %/%',passed,tried;
END
$r216$;