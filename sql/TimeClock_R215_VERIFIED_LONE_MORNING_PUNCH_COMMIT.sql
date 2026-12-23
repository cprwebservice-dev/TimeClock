-- TimeClock R215: mature lone verified TextTime IN, with no artificial OUT.
-- Retain all R200 writer gates, ownership/neighbor postchecks, and R204 preview-first cron.
-- Scope: day shifts S043/STD only, verified date and next-date exports, adjacent certification.
DO $r215$
DECLARE evsig regprocedure:='ta_uta_prod_private.single_window_evidence_r200(text,date,timestamp,timestamp)'::regprocedure;
 insig regprocedure:='ta_uta_prod_private.apply_adjacent_single_in_r200(text,date,uuid,boolean)'::regprocedure;
 ticksig regprocedure:='ta_uta_prod_private.tick_verified_adjacent_context_r204(boolean)'::regprocedure;
 oldev text:='77bbb89ebd6ab34bd1cd37ff7d18fdf5';
 oldin text:='6f2e9e7db268522ed4dc3ac5b035f02d';
 oldtick text:='4d8cbd7beb481147e20ed70c196a7214';
 src text; newev text; newin text; rec record; result jsonb; tested int:=0; passed int:=0;
BEGIN
 IF current_user<>'postgres' OR md5(pg_get_functiondef(evsig))<>oldev OR md5(pg_get_functiondef(insig))<>oldin OR md5(pg_get_functiondef(ticksig))<>oldtick THEN RAISE EXCEPTION 'R215_BASELINE_MISMATCH'; END IF;
 IF NOT pg_try_advisory_xact_lock(616,1606) OR NOT pg_try_advisory_xact_lock(616,1601) THEN RAISE EXCEPTION 'R215_BUSY_RETRY'; END IF;
 IF EXISTS(SELECT 1 FROM pg_proc WHERE oid IN(evsig,insig,ticksig) AND (proacl::text IS DISTINCT FROM '{postgres=X/postgres}' OR prosecdef OR pg_get_userbyid(proowner)<>'postgres')) THEN RAISE EXCEPTION 'R215_ACL_MISMATCH';END IF;
 src:=pg_get_functiondef(evsig);
 src:=replace(src,'CASE WHEN k.side=''IN'' THEN ''OUTSIDE_3H_END_WINDOW'' ELSE ''OUTSIDE_3H_START_WINDOW'' END','CASE WHEN (SELECT count(*) FROM x)=1 THEN ''NO_OTHER_RAW_PUNCH'' WHEN k.side=''IN'' THEN ''OUTSIDE_3H_END_WINDOW'' ELSE ''OUTSIDE_3H_START_WINDOW'' END');
 src:=replace(src,'(SELECT count(*) FROM x) BETWEEN 2 AND 4','((SELECT count(*) FROM x) BETWEEN 2 AND 4 OR ((SELECT count(*) FROM x)=1 AND k.side=''IN''))');
 IF src=pg_get_functiondef(evsig) OR position('NO_OTHER_RAW_PUNCH' in src)=0 THEN RAISE EXCEPTION 'R215_EVIDENCE_PATCH_MISMATCH';END IF;
 EXECUTE src;
 newev:=md5(pg_get_functiondef(evsig));
 src:=pg_get_functiondef(insig);
 src:=replace(src,'ev->>''excluded_reason'' IS DISTINCT FROM ''OUTSIDE_3H_END_WINDOW''','coalesce(ev->>''excluded_reason'','''') NOT IN (''OUTSIDE_3H_END_WINDOW'',''NO_OTHER_RAW_PUNCH'')');
 src:=replace(src,'''Verified single morning punch; other raw outside capture window''','CASE WHEN ev->>''excluded_reason''=''NO_OTHER_RAW_PUNCH'' THEN ''Verified lone morning punch; no other raw punch'' ELSE ''Verified single morning punch; other raw outside capture window'' END');
 IF src=pg_get_functiondef(insig) OR position('NO_OTHER_RAW_PUNCH' in src)=0 THEN RAISE EXCEPTION 'R215_WRITER_PATCH_MISMATCH';END IF;
 EXECUTE src;
 newin:=md5(pg_get_functiondef(insig));
 src:=replace(replace(pg_get_functiondef(ticksig),oldev,newev),oldin,newin);
 EXECUTE src;
 IF EXISTS(SELECT 1 FROM pg_proc WHERE oid IN(evsig,insig,ticksig) AND (proacl::text IS DISTINCT FROM '{postgres=X/postgres}' OR prosecdef OR pg_get_userbyid(proowner)<>'postgres')) THEN RAISE EXCEPTION 'R215_ACL_CHANGED'; END IF;
 -- Actual eligible GF days only. The existing R200 preview rolls its business mutations back.
 FOR rec IN
 SELECT g.emp_code,g.work_date,ev.val
 FROM public.ta_pattern_gf_punch_days_v616gf g
 CROSS JOIN LATERAL public._ta_resolve_effective_normal_shift_v61476(g.emp_code,g.work_date) s
 CROSS JOIN LATERAL (SELECT ta_uta_prod_private.single_window_evidence_r200(g.emp_code,g.work_date,g.work_date+s.shift_start_time,g.work_date+s.shift_end_time) val) ev
 WHERE g.status='PENDING' AND g.work_date BETWEEN greatest(date'2026-12-02',(clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-62) AND (clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::date-2
 AND s.effective_shift_code IN('STD','S043') AND s.is_night_shift IS FALSE AND public._ta_expected_workday_v61448(g.emp_code,g.work_date)=1
 AND ev.val->>'excluded_reason'='NO_OTHER_RAW_PUNCH' AND ev.val->>'side'='IN'
 AND EXISTS(SELECT 1 FROM public.ta_attendance_certifications c WHERE c.emp_code=g.emp_code AND c.work_date IN(g.work_date-1,g.work_date+1) AND c.status='CERTIFIED')
 ORDER BY g.work_date,g.emp_code LIMIT 4
 LOOP
  result:=ta_uta_prod_private.apply_adjacent_single_in_r200(rec.emp_code,rec.work_date,(rec.val->>'batch_id')::uuid,true);
  tested:=tested+1;
  IF result->>'status'='PREVIEW_ROLLED_BACK' THEN passed:=passed+1; END IF;
  RAISE NOTICE 'R215 preview date %, status %',rec.work_date,result->>'status';
 END LOOP;
 IF tested>0 AND passed=0 THEN RAISE EXCEPTION 'R215_NO_REAL_PREVIEW_PASSED'; END IF;
 RAISE NOTICE 'R215 verified actual preview %/%; cron remains preview-first',passed,tested;
END
$r215$;