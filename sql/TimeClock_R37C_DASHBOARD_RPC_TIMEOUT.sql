-- R37C: bound the expensive Dashboard RPC to 20 seconds without altering auth defaults.
DO $r37c$
BEGIN
  PERFORM set_config('lock_timeout','3s',true);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE pronamespace='public'::regnamespace AND proname='ta_get_manager_dashboard_v616eq') IS DISTINCT FROM '69d243df2bea8917ef8417fdc67923fb' THEN
    RAISE EXCEPTION 'R37C_LIVE_SOURCE_CHANGED';
  END IF;
  ALTER FUNCTION public.ta_get_manager_dashboard_v616eq(date,date,uuid,uuid,text,uuid) SET statement_timeout TO '20s';
END;
$r37c$;
