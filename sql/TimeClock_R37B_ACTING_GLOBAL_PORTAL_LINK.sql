-- R37B: access to the existing public employee Portal link for effective Acting Managers.
-- HR-only rotation and the existing per-employee scope checks are preserved.
DO $r37b$
BEGIN
  PERFORM set_config('lock_timeout','3s',true);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE pronamespace='public'::regnamespace AND proname='ta_portal_get_global_link_v616aa') IS DISTINCT FROM '1dbd4e1f276be9b35a0376baf023a78a' THEN
    RAISE EXCEPTION 'R37B_LIVE_SOURCE_CHANGED';
  END IF;
  EXECUTE $ddl$
CREATE OR REPLACE FUNCTION public.ta_portal_get_global_link_v616aa(p_rotate boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions', 'pg_catalog'
AS $function$
declare
  v_actor record;
  v_role text;
  v_token text;
  v_rotated timestamptz;
begin
  select *
  into v_actor
  from public._ta_portal_actor_v61482()
  limit 1;

  if not found or v_actor.user_id is null then
    raise exception 'PORTAL_ACTOR_NOT_FOUND';
  end if;

  v_role:=upper(trim(coalesce(v_actor.role,'')));

  -- R37B: Acting may read the existing shared Portal link only while delegated.
  if v_role not in ('MANAGER','HR_ADMIN')
     and not coalesce(public._ta_is_acting_manager_v616cb(timezone('Asia/Bangkok',now())::date),false) then
    raise exception 'MANAGER_OR_HR_ADMIN_REQUIRED';
  end if;

  if coalesce(p_rotate,false) and v_role<>'HR_ADMIN' then
    raise exception 'HR_ADMIN_REQUIRED_TO_ROTATE_GLOBAL_PORTAL_LINK';
  end if;

  if coalesce(p_rotate,false) then
    update public.ta_employee_portal_global_link_v616aa
    set
      public_token=encode(gen_random_bytes(24),'hex'),
      is_active=true,
      rotated_at=now(),
      updated_at=now(),
      updated_by=auth.uid()
    where link_key='GLOBAL';
  end if;

  select g.public_token,g.rotated_at
  into v_token,v_rotated
  from public.ta_employee_portal_global_link_v616aa g
  where g.link_key='GLOBAL'
    and g.is_active
  limit 1;

  if nullif(trim(coalesce(v_token,'')),'') is null then
    -- Do not let delegated actors initialize or replace a missing global link.
    if v_role not in ('MANAGER','HR_ADMIN') then
      raise exception 'GLOBAL_PORTAL_LINK_NOT_AVAILABLE';
    end if;
    v_token:=encode(gen_random_bytes(24),'hex');

    insert into public.ta_employee_portal_global_link_v616aa(
      link_key,public_token,is_active,created_by,updated_by
    )
    values(
      'GLOBAL',v_token,true,auth.uid(),auth.uid()
    )
    on conflict(link_key) do update set
      public_token=excluded.public_token,
      is_active=true,
      updated_at=now(),
      updated_by=auth.uid();

    v_rotated:=null;
  end if;

  return jsonb_build_object(
    'link_scope','GLOBAL',
    'public_token',v_token,
    'can_rotate',(v_role='HR_ADMIN'),
    'rotated_at',v_rotated,
    'version','V6.15.29 FIX16AA'
  );
end $function$
$ddl$;
END;
$r37b$;
