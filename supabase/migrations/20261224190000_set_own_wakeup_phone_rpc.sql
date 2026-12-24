-- Save the signed-in parent's wake-up phone to profiles and caregivers
-- in one transaction. authenticated keeps SELECT-only table access.
-- The function is SECURITY DEFINER so it can write both rows, and it
-- scopes every write to auth.uid(). It never accepts a user id.

create or replace function public.set_own_wakeup_phone(p_phone_e164 text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_phone text;
  v_family_id uuid;
  v_display_name text;
begin
  if v_uid is null then
    raise exception 'Not authenticated';
  end if;

  v_phone := nullif(btrim(coalesce(p_phone_e164, '')), '');
  if v_phone is null or v_phone !~ '^\+[1-9][0-9]{7,14}$' then
    raise exception 'Enter a valid phone number in E.164 format';
  end if;

  select family_id
    into v_family_id
    from public.family_members
   where user_id = v_uid
     and role = 'parent'
   limit 1;

  if v_family_id is null then
    raise exception 'Only a parent can save a wake-up phone';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(v_uid::text, 1));

  update public.profiles
     set phone_e164 = v_phone,
         updated_at = now()
   where id = v_uid
   returning display_name into v_display_name;

  if not found then
    raise exception 'Profile not found';
  end if;

  update public.caregivers
     set phone_e164 = v_phone
   where family_id = v_family_id
     and user_id = v_uid;

  if not found then
    insert into public.caregivers (
      family_id, user_id, display_name, role, phone_e164, alert_enabled
    ) values (
      v_family_id,
      v_uid,
      coalesce(nullif(trim(v_display_name), ''), 'Parent'),
      'Parent',
      v_phone,
      true
    );
  end if;

  return jsonb_build_object('phone_e164', v_phone);
end;
$$;

revoke all on function public.set_own_wakeup_phone(text) from public, anon, authenticated;
grant execute on function public.set_own_wakeup_phone(text) to authenticated;
