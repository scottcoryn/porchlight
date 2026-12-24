-- Voicemail retry state for curfew wake-up calls.
-- Edge Functions use the service role. anon and authenticated get no access.

alter table public.escalations
  add column if not exists parent1_call_attempts smallint not null default 0,
  add column if not exists parent2_call_attempts smallint not null default 0,
  add column if not exists parent1_retry_open boolean not null default false,
  add column if not exists parent2_retry_open boolean not null default false;

create table if not exists public.voice_call_attempts (
  id uuid primary key default gen_random_uuid(),
  night_id uuid not null references public.nights (id) on delete cascade,
  parent_slot smallint not null check (parent_slot in (1, 2)),
  attempt smallint not null check (attempt between 1 and 3),
  call_sid text unique,
  answered_by text,
  retry_claimed_at timestamptz,
  created_at timestamptz not null default now(),
  unique (night_id, parent_slot, attempt)
);

alter table public.voice_call_attempts enable row level security;

revoke all on table public.voice_call_attempts from anon, public, authenticated;
grant select, insert, update, delete on table public.voice_call_attempts to service_role;

create or replace function public.claim_voicemail_retry(
  p_night_id uuid,
  p_parent_slot smallint,
  p_call_sid text,
  p_answered_by text
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_attempt public.voice_call_attempts%rowtype;
  v_acked boolean := false;
  v_machine boolean := false;
  v_next smallint;
begin
  if p_night_id is null or p_parent_slot not in (1, 2) or nullif(btrim(coalesce(p_call_sid, '')), '') is null then
    return jsonb_build_object('retry', false, 'reason', 'invalid_claim');
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_night_id::text || ':' || p_parent_slot::text, 2));

  select exists (
    select 1
      from public.escalations
     where night_id = p_night_id
       and acknowledged_at is not null
  ) or exists (
    select 1
      from public.nights
     where id = p_night_id
       and status = 'acknowledged'
  ) into v_acked;

  select *
    into v_attempt
    from public.voice_call_attempts
   where call_sid = p_call_sid
   for update;

  if not found then
    select *
      into v_attempt
      from public.voice_call_attempts
     where night_id = p_night_id
       and parent_slot = p_parent_slot
       and call_sid is null
     order by attempt desc
     limit 1
     for update;

    if found then
      update public.voice_call_attempts
         set call_sid = p_call_sid
       where id = v_attempt.id
       returning * into v_attempt;
    end if;
  end if;

  if v_attempt.id is null then
    return jsonb_build_object('retry', false, 'reason', 'unknown_call');
  end if;

  if v_attempt.night_id <> p_night_id or v_attempt.parent_slot <> p_parent_slot then
    return jsonb_build_object('retry', false, 'reason', 'call_mismatch');
  end if;

  v_machine := lower(coalesce(p_answered_by, '')) in (
    'machine_start',
    'machine_end_beep',
    'machine_end_silence',
    'machine_end_other',
    'fax'
  ) or lower(coalesce(p_answered_by, '')) like 'machine%';

  update public.voice_call_attempts
     set answered_by = coalesce(nullif(btrim(p_answered_by), ''), answered_by)
   where id = v_attempt.id;

  if v_acked then
    update public.escalations
       set parent1_retry_open = case when p_parent_slot = 1 then false else parent1_retry_open end,
           parent2_retry_open = case when p_parent_slot = 2 then false else parent2_retry_open end
     where night_id = p_night_id;
    return jsonb_build_object('retry', false, 'reason', 'acknowledged', 'attempt', v_attempt.attempt);
  end if;

  if not v_machine then
    return jsonb_build_object('retry', false, 'reason', 'not_voicemail', 'attempt', v_attempt.attempt);
  end if;

  if v_attempt.retry_claimed_at is not null then
    return jsonb_build_object(
      'retry', false,
      'reason', 'already_processed',
      'attempt', v_attempt.attempt
    );
  end if;

  update public.voice_call_attempts
     set retry_claimed_at = now()
   where id = v_attempt.id
     and retry_claimed_at is null;

  if not found then
    return jsonb_build_object(
      'retry', false,
      'reason', 'already_processed',
      'attempt', v_attempt.attempt
    );
  end if;

  if v_attempt.attempt >= 3 then
    update public.escalations
       set parent1_retry_open = case when p_parent_slot = 1 then false else parent1_retry_open end,
           parent2_retry_open = case when p_parent_slot = 2 then false else parent2_retry_open end,
           parent1_call_outcome = case
             when p_parent_slot = 1 and parent1_call_outcome is null then 'no_answer'::public.call_outcome
             else parent1_call_outcome
           end,
           parent2_call_outcome = case
             when p_parent_slot = 2 and parent2_call_outcome is null then 'no_answer'::public.call_outcome
             else parent2_call_outcome
           end
     where night_id = p_night_id;
    return jsonb_build_object('retry', false, 'reason', 'attempt_cap', 'attempt', v_attempt.attempt);
  end if;

  v_next := v_attempt.attempt + 1;

  insert into public.voice_call_attempts (night_id, parent_slot, attempt)
  values (p_night_id, p_parent_slot, v_next)
  on conflict (night_id, parent_slot, attempt) do nothing;

  update public.escalations
     set parent1_call_attempts = case when p_parent_slot = 1 then v_next else parent1_call_attempts end,
         parent2_call_attempts = case when p_parent_slot = 2 then v_next else parent2_call_attempts end,
         parent1_retry_open = case when p_parent_slot = 1 then true else parent1_retry_open end,
         parent2_retry_open = case when p_parent_slot = 2 then true else parent2_retry_open end,
         parent1_call_at = case when p_parent_slot = 1 then now() else parent1_call_at end,
         parent2_call_at = case when p_parent_slot = 2 then now() else parent2_call_at end
   where night_id = p_night_id;

  return jsonb_build_object('retry', true, 'attempt', v_next, 'reason', 'voicemail');
end;
$$;

revoke all on function public.claim_voicemail_retry(uuid, smallint, text, text) from public, anon, authenticated;
grant execute on function public.claim_voicemail_retry(uuid, smallint, text, text) to service_role;
