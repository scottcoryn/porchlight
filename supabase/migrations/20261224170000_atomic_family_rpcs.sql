-- Atomic family create/join. Each RPC runs in one PostgreSQL transaction.
-- SECURITY INVOKER: the Edge Function calls these as service_role after JWT auth.
-- anon and authenticated cannot execute them.

create or replace function public.create_family_atomic(
  p_user_id uuid,
  p_name text,
  p_home_address text,
  p_home_lat double precision,
  p_home_lng double precision,
  p_geofence_radius_m integer,
  p_grace_minutes integer,
  p_timezone text,
  p_twilio_alert_number text,
  p_display_name text,
  p_phone_e164 text
)
returns jsonb
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  v_invite text := '';
  v_family public.families%rowtype;
  v_display_name text;
  v_phone text;
  v_attempt integer;
begin
  if p_user_id is null then
    raise exception 'Missing user';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text, 0));

  if exists (select 1 from public.family_members where user_id = p_user_id) then
    return jsonb_build_object('status', 'already_in_family');
  end if;

  if not exists (select 1 from public.profiles where id = p_user_id) then
    raise exception 'Profile not found';
  end if;

  for v_attempt in 1..8 loop
    v_invite := public.generate_invite_code();
    exit when length(v_invite) = 6
      and not exists (select 1 from public.families where invite_code = v_invite);
    v_invite := '';
  end loop;
  if length(v_invite) <> 6 then
    raise exception 'Could not allocate invite code';
  end if;

  v_display_name := coalesce(nullif(btrim(coalesce(p_display_name, '')), ''), 'Parent');
  v_phone := nullif(btrim(coalesce(p_phone_e164, '')), '');
  if v_phone is null then
    select nullif(btrim(coalesce(phone_e164, '')), '')
      into v_phone
      from public.profiles
     where id = p_user_id;
  end if;

  insert into public.families (
    name,
    home_address,
    home_lat,
    home_lng,
    geofence_radius_m,
    grace_minutes,
    timezone,
    invite_code,
    twilio_alert_number,
    created_by
  ) values (
    coalesce(nullif(btrim(coalesce(p_name, '')), ''), 'Our family'),
    p_home_address,
    p_home_lat,
    p_home_lng,
    coalesce(p_geofence_radius_m, 150),
    coalesce(p_grace_minutes, 8),
    coalesce(nullif(btrim(coalesce(p_timezone, '')), ''), 'America/Los_Angeles'),
    v_invite,
    p_twilio_alert_number,
    p_user_id
  )
  returning * into v_family;

  insert into public.family_members (family_id, user_id, role, parent_slot)
  values (v_family.id, p_user_id, 'parent', 1);

  if v_family.home_lat is not null and v_family.home_lng is not null then
    insert into public.home_locations (
      family_id, label, address, lat, lng, radius_m, is_primary
    ) values (
      v_family.id,
      'Primary Home',
      v_family.home_address,
      v_family.home_lat,
      v_family.home_lng,
      v_family.geofence_radius_m,
      true
    );
  end if;

  insert into public.caregivers (
    family_id, user_id, display_name, role, phone_e164, alert_enabled
  ) values (
    v_family.id, p_user_id, v_display_name, 'Parent', v_phone, true
  );

  update public.profiles
     set display_name = v_display_name,
         phone_e164 = case
           when nullif(btrim(coalesce(p_phone_e164, '')), '') is null then phone_e164
           else btrim(p_phone_e164)
         end,
         updated_at = now()
   where id = p_user_id;
  if not found then
    raise exception 'Profile not found';
  end if;

  return jsonb_build_object('status', 'created', 'family', to_jsonb(v_family));
end;
$$;

create or replace function public.join_family_atomic(
  p_user_id uuid,
  p_invite_code text,
  p_role text,
  p_display_name text,
  p_phone_e164 text,
  p_weeknight_curfew time,
  p_weekend_curfew time
)
returns jsonb
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  v_code text;
  v_role public.member_role;
  v_family public.families%rowtype;
  v_member public.family_members%rowtype;
  v_parent_slot smallint;
  v_display_name text;
  v_phone text;
begin
  if p_user_id is null then
    raise exception 'Missing user';
  end if;

  v_code := upper(btrim(coalesce(p_invite_code, '')));
  if length(v_code) <> 6 then
    raise exception 'Invite code must be 6 characters';
  end if;

  if p_role = 'teen' then
    v_role := 'teen';
  else
    v_role := 'parent';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text, 0));

  select * into v_family
    from public.families
   where invite_code = v_code;
  if not found then
    return jsonb_build_object('status', 'not_found');
  end if;

  perform pg_advisory_xact_lock(hashtextextended(v_family.id::text, 1));

  if not exists (select 1 from public.profiles where id = p_user_id) then
    raise exception 'Profile not found';
  end if;

  select * into v_member
    from public.family_members
   where user_id = p_user_id
   limit 1;

  if found and v_member.family_id <> v_family.id then
    return jsonb_build_object('status', 'already_in_other_family');
  end if;

  v_display_name := nullif(btrim(coalesce(p_display_name, '')), '');
  v_phone := nullif(btrim(coalesce(p_phone_e164, '')), '');

  if found and v_member.family_id = v_family.id then
    if v_member.role = 'teen' then
      insert into public.teens (user_id, family_id, weeknight_curfew, weekend_curfew)
      values (
        p_user_id,
        v_family.id,
        coalesce(p_weeknight_curfew, '22:00'::time),
        coalesce(p_weekend_curfew, '23:30'::time)
      )
      on conflict (user_id) do nothing;
    end if;

    update public.profiles
       set display_name = coalesce(v_display_name, display_name),
           phone_e164 = coalesce(v_phone, phone_e164),
           updated_at = now()
     where id = p_user_id;

    return jsonb_build_object(
      'status', 'already_member',
      'already_member', true,
      'family', to_jsonb(v_family),
      'role', v_member.role,
      'parent_slot', v_member.parent_slot
    );
  end if;

  if v_role = 'parent' then
    if not exists (
      select 1 from public.family_members
       where family_id = v_family.id and role = 'parent' and parent_slot = 1
    ) then
      v_parent_slot := 1;
    elsif not exists (
      select 1 from public.family_members
       where family_id = v_family.id and role = 'parent' and parent_slot = 2
    ) then
      v_parent_slot := 2;
    else
      return jsonb_build_object('status', 'parents_full');
    end if;
  else
    v_parent_slot := null;
  end if;

  insert into public.family_members (family_id, user_id, role, parent_slot)
  values (v_family.id, p_user_id, v_role, v_parent_slot);

  if v_role = 'teen' then
    insert into public.teens (user_id, family_id, weeknight_curfew, weekend_curfew)
    values (
      p_user_id,
      v_family.id,
      coalesce(p_weeknight_curfew, '22:00'::time),
      coalesce(p_weekend_curfew, '23:30'::time)
    )
    on conflict (user_id) do update
      set family_id = excluded.family_id,
          weeknight_curfew = excluded.weeknight_curfew,
          weekend_curfew = excluded.weekend_curfew;
  end if;

  update public.profiles
     set display_name = coalesce(v_display_name, display_name),
         phone_e164 = coalesce(v_phone, phone_e164),
         updated_at = now()
   where id = p_user_id;
  if not found then
    raise exception 'Profile not found';
  end if;

  return jsonb_build_object(
    'status', 'joined',
    'family', to_jsonb(v_family),
    'role', v_role,
    'parent_slot', v_parent_slot
  );
end;
$$;

revoke all on function public.create_family_atomic(
  uuid, text, text, double precision, double precision, integer, integer, text, text, text, text
) from public, anon, authenticated;

grant execute on function public.create_family_atomic(
  uuid, text, text, double precision, double precision, integer, integer, text, text, text, text
) to service_role;

revoke all on function public.join_family_atomic(
  uuid, text, text, text, text, time, time
) from public, anon, authenticated;

grant execute on function public.join_family_atomic(
  uuid, text, text, text, text, time, time
) to service_role;
