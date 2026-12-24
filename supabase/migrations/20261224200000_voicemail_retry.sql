-- Voicemail retry state for curfew wake-up calls.
-- Edge Functions use the service role. anon and authenticated get no access.
-- Writes are monotonic: a late REST return cannot lower attempt numbers,
-- replace a newer CallSid, or clear acknowledgement, voicemail, or retry state.
--
-- Canonical lock order for every voicemail RPC on a night:
--   1. escalations row FOR UPDATE, after inserting a placeholder if missing
--   2. nights row FOR UPDATE
--   3. voice_call_attempts rows FOR UPDATE, in parent_slot then attempt order
-- Per-slot advisory locks are not used. The escalations and nights row locks
-- already serialize Parent 1, Parent 2, retry claims, acknowledgement checks,
-- bind/fail/answer/terminal writes, and recovery for that night.
-- recover_voice_call_work and recover_stale_voice_dispatches take one night_id
-- and scan parent slots in order 1 then 2. They do not scan multiple nights.
-- Acknowledgement writers update escalations before nights, matching this order.
-- Do not take attempt-row locks, or update escalations, before this order.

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
  voicemail_recorded_at timestamptz,
  terminal_status text,
  terminal_at timestamptz,
  retry_claimed_at timestamptz,
  dispatch_status text check (dispatch_status in ('dispatching', 'placed', 'failed')),
  dispatch_started_at timestamptz,
  dispatch_token uuid,
  called_to text,
  created_at timestamptz not null default now(),
  unique (night_id, parent_slot, attempt)
);

alter table public.voice_call_attempts
  add column if not exists voicemail_recorded_at timestamptz,
  add column if not exists terminal_status text,
  add column if not exists terminal_at timestamptz,
  add column if not exists dispatch_status text,
  add column if not exists dispatch_started_at timestamptz,
  add column if not exists dispatch_token uuid,
  add column if not exists called_to text;

alter table public.voice_call_attempts enable row level security;

revoke all on table public.voice_call_attempts from anon, public, authenticated;
grant select, insert, update, delete on table public.voice_call_attempts to service_role;

create or replace function public.voice_call_is_voicemail(p_answered_by text)
returns boolean
language sql
immutable
as $$
  select lower(coalesce(p_answered_by, '')) in (
    'machine_start',
    'machine_end_beep',
    'machine_end_silence',
    'machine_end_other'
  );
$$;

create or replace function public.voice_night_acknowledged(p_night_id uuid)
returns boolean
language sql
stable
as $$
  select exists (
    select 1 from public.escalations
     where night_id = p_night_id and acknowledged_at is not null
  ) or exists (
    select 1 from public.nights
     where id = p_night_id and status = 'acknowledged'
  );
$$;

-- Only authenticated Twilio terminal statuses count as confirmed call end.
-- Synthetic values such as callback_timeout do not.
create or replace function public.voice_call_terminal_confirmed(p_status text)
returns boolean
language sql
immutable
as $$
  select lower(coalesce(p_status, '')) in (
    'completed',
    'busy',
    'failed',
    'no-answer',
    'canceled'
  );
$$;

-- Parent 2 must not start while Parent 1 still has an open retry or an
-- unfinished attempt. A confirmed terminal status, or a timeout that already
-- stamped terminal_at, means that Parent 1 attempt is no longer active.
create or replace function public.voice_parent1_blocks_parent2(p_night_id uuid)
returns boolean
language sql
stable
as $$
  select exists (
    select 1
      from public.escalations e
     where e.night_id = p_night_id
       and e.parent1_retry_open = true
  ) or exists (
    select 1
      from public.voice_call_attempts a
     where a.night_id = p_night_id
       and a.parent_slot = 1
       and (
         (a.dispatch_status = 'dispatching' and a.call_sid is null)
         or (a.call_sid is not null and a.terminal_at is null)
       )
  );
$$;

-- Parent 1 is closed once its outcome is recorded with retry_open false,
-- or once Parent 2 has started. A closed sequence must not reopen.
create or replace function public.voice_parent_sequence_closed(
  p_night_id uuid,
  p_parent_slot smallint
)
returns boolean
language sql
stable
as $$
  select exists (
    select 1
      from public.escalations e
     where e.night_id = p_night_id
       and (
         (p_parent_slot = 1 and (
           e.parent2_call_at is not null
           or e.parent2_call_attempts > 0
           or (e.parent1_call_outcome is not null and e.parent1_retry_open = false)
         ))
         or (p_parent_slot = 2 and e.parent2_call_outcome is not null and e.parent2_retry_open = false)
       )
  );
$$;

-- Lock acknowledgement stores in the canonical order: escalations, then nights.
-- Insert a placeholder escalation so the lock exists. Call this before any
-- voice_call_attempts FOR UPDATE or escalations write.
create or replace function public.voice_lock_ack_stores(p_night_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  insert into public.escalations (night_id)
  values (p_night_id)
  on conflict (night_id) do nothing;

  perform 1 from public.escalations where night_id = p_night_id for update;
  perform 1 from public.nights where id = p_night_id for update;
end;
$$;

drop function if exists public.begin_voice_attempt(uuid, smallint, smallint);

create or replace function public.begin_voice_attempt(
  p_night_id uuid,
  p_parent_slot smallint,
  p_attempt smallint,
  p_called_to text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_attempt public.voice_call_attempts%rowtype;
  v_token uuid;
  v_claimed boolean := false;
  v_called_to text := nullif(btrim(coalesce(p_called_to, '')), '');
begin
  if p_night_id is null or p_parent_slot not in (1, 2) or p_attempt not between 1 and 3 then
    return jsonb_build_object('ok', false, 'claimed', false, 'reason', 'invalid_attempt');
  end if;

  -- Serialize the initial claim with press-1, in-app acknowledgement, and recovery.
  perform public.voice_lock_ack_stores(p_night_id);

  if public.voice_night_acknowledged(p_night_id) then
    return jsonb_build_object('ok', true, 'claimed', false, 'reason', 'acknowledged', 'attempt', p_attempt);
  end if;

  if public.voice_parent_sequence_closed(p_night_id, p_parent_slot) then
    return jsonb_build_object('ok', true, 'claimed', false, 'reason', 'sequence_closed', 'attempt', p_attempt);
  end if;

  -- Parent 2 claim is mutually exclusive with an active Parent 1 call or retry.
  -- The nights and escalations rows are already locked FOR UPDATE above.
  if p_parent_slot = 2 then
    if exists (
      select 1 from public.escalations
       where night_id = p_night_id
         and parent2_call_at is not null
    ) then
      return jsonb_build_object('ok', true, 'claimed', false, 'reason', 'parent2_started', 'attempt', p_attempt);
    end if;
    if public.voice_parent1_blocks_parent2(p_night_id) then
      return jsonb_build_object('ok', true, 'claimed', false, 'reason', 'parent1_retry_active', 'attempt', p_attempt);
    end if;
  end if;

  select * into v_attempt
    from public.voice_call_attempts
   where night_id = p_night_id
     and parent_slot = p_parent_slot
     and attempt = p_attempt
   for update;

  if not found then
    v_token := gen_random_uuid();
    insert into public.voice_call_attempts (
      night_id, parent_slot, attempt, dispatch_status, dispatch_started_at, dispatch_token, called_to
    )
    values (p_night_id, p_parent_slot, p_attempt, 'dispatching', now(), v_token, v_called_to);
    v_claimed := true;
  else
    v_token := v_attempt.dispatch_token;
    if v_attempt.called_to is null and v_called_to is not null then
      update public.voice_call_attempts
         set called_to = v_called_to
       where id = v_attempt.id
         and called_to is null;
    end if;
  end if;

  update public.escalations
     set parent1_call_attempts = case
           when p_parent_slot = 1 then greatest(parent1_call_attempts, p_attempt)
           else parent1_call_attempts
         end,
         parent2_call_attempts = case
           when p_parent_slot = 2 then greatest(parent2_call_attempts, p_attempt)
           else parent2_call_attempts
         end,
         parent1_retry_open = case
           when p_parent_slot = 1 and p_attempt > 1 then true
           else parent1_retry_open
         end,
         parent2_retry_open = case
           when p_parent_slot = 2 and p_attempt > 1 then true
           else parent2_retry_open
         end
   where night_id = p_night_id;

  return jsonb_build_object(
    'ok', true,
    'claimed', v_claimed,
    'attempt', p_attempt,
    'dispatch_token', v_token
  );
end;
$$;

create or replace function public.bind_voice_call_sid(
  p_night_id uuid,
  p_parent_slot smallint,
  p_attempt smallint,
  p_call_sid text
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_sid text := nullif(btrim(coalesce(p_call_sid, '')), '');
  v_existing text;
  v_stored text;
begin
  if p_night_id is null or p_parent_slot not in (1, 2) or p_attempt not between 1 and 3 or v_sid is null then
    return jsonb_build_object('ok', false, 'reason', 'invalid_bind');
  end if;

  perform public.voice_lock_ack_stores(p_night_id);

  select call_sid into v_existing
    from public.voice_call_attempts
   where night_id = p_night_id
     and parent_slot = p_parent_slot
     and attempt = p_attempt
   for update;

  if not found then
    insert into public.voice_call_attempts (night_id, parent_slot, attempt, call_sid, dispatch_status)
    values (p_night_id, p_parent_slot, p_attempt, v_sid, 'placed')
    on conflict (night_id, parent_slot, attempt) do nothing;
  elsif v_existing is null or v_existing = v_sid then
    update public.voice_call_attempts
       set call_sid = v_sid,
           dispatch_status = case
             when dispatch_status = 'failed' then dispatch_status
             else 'placed'
           end
     where night_id = p_night_id
       and parent_slot = p_parent_slot
       and attempt = p_attempt
       and (call_sid is null or call_sid = v_sid);
  end if;

  select call_sid into v_stored
    from public.voice_call_attempts
   where night_id = p_night_id
     and parent_slot = p_parent_slot
     and attempt = p_attempt;

  -- A late REST SID must not replace a SID already recorded by an earlier callback.
  if v_stored is null then
    return jsonb_build_object('ok', false, 'reason', 'sid_conflict', 'attempt', p_attempt);
  end if;

  if p_attempt > 1 then
    update public.voice_call_attempts
       set dispatch_status = 'placed'
     where night_id = p_night_id
       and parent_slot = p_parent_slot
       and attempt = p_attempt - 1
       and retry_claimed_at is not null
       and dispatch_status = 'dispatching';
  end if;

  -- A closed Parent 1 sequence, or a started Parent 2 call, must stay closed.
  if public.voice_parent_sequence_closed(p_night_id, p_parent_slot) then
    update public.escalations
       set parent1_retry_open = case when p_parent_slot = 1 then false else parent1_retry_open end,
           parent2_retry_open = case when p_parent_slot = 2 then false else parent2_retry_open end
     where night_id = p_night_id;
    return jsonb_build_object('ok', true, 'attempt', p_attempt, 'call_sid', v_stored, 'reason', 'sequence_closed');
  end if;

  -- Only publish the stored SID onto the escalation row when it is still the latest attempt.
  update public.escalations
     set parent1_call_sid = case
           when p_parent_slot = 1 and parent1_call_attempts <= p_attempt then v_stored
           else parent1_call_sid
         end,
         parent2_call_sid = case
           when p_parent_slot = 2 and parent2_call_attempts <= p_attempt then v_stored
           else parent2_call_sid
         end,
         parent1_call_attempts = case
           when p_parent_slot = 1 then greatest(parent1_call_attempts, p_attempt)
           else parent1_call_attempts
         end,
         parent2_call_attempts = case
           when p_parent_slot = 2 then greatest(parent2_call_attempts, p_attempt)
           else parent2_call_attempts
         end,
         parent1_call_at = case
           when p_parent_slot = 1 then coalesce(parent1_call_at, now())
           else parent1_call_at
         end,
         parent2_call_at = case
           when p_parent_slot = 2 then coalesce(parent2_call_at, now())
           else parent2_call_at
         end
   where night_id = p_night_id;

  -- If a newer attempt already exists, keep its SID. Never replace it with this older SID.
  update public.escalations e
     set parent1_call_sid = latest.call_sid
    from public.voice_call_attempts latest
   where e.night_id = p_night_id
     and p_parent_slot = 1
     and latest.night_id = p_night_id
     and latest.parent_slot = 1
     and latest.attempt = e.parent1_call_attempts
     and latest.call_sid is not null
     and e.parent1_call_attempts > p_attempt;

  update public.escalations e
     set parent2_call_sid = latest.call_sid
    from public.voice_call_attempts latest
   where e.night_id = p_night_id
     and p_parent_slot = 2
     and latest.night_id = p_night_id
     and latest.parent_slot = 2
     and latest.attempt = e.parent2_call_attempts
     and latest.call_sid is not null
     and e.parent2_call_attempts > p_attempt;

  return jsonb_build_object('ok', true, 'attempt', p_attempt, 'call_sid', v_stored);
end;
$$;

create or replace function public.record_voice_answer(
  p_night_id uuid,
  p_parent_slot smallint,
  p_attempt smallint,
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
  v_answer text := nullif(btrim(coalesce(p_answered_by, '')), '');
  v_sid text := nullif(btrim(coalesce(p_call_sid, '')), '');
begin
  if p_night_id is null or p_parent_slot not in (1, 2) or v_sid is null then
    return jsonb_build_object('ok', false, 'reason', 'invalid_answer');
  end if;

  perform public.voice_lock_ack_stores(p_night_id);

  select * into v_attempt
    from public.voice_call_attempts
   where call_sid = v_sid
   for update;

  if not found and p_attempt between 1 and 3 then
    insert into public.voice_call_attempts (night_id, parent_slot, attempt)
    values (p_night_id, p_parent_slot, p_attempt)
    on conflict (night_id, parent_slot, attempt) do nothing;

    update public.voice_call_attempts
       set call_sid = v_sid
     where night_id = p_night_id
       and parent_slot = p_parent_slot
       and attempt = p_attempt
       and call_sid is null;

    select * into v_attempt
      from public.voice_call_attempts
     where night_id = p_night_id
       and parent_slot = p_parent_slot
       and attempt = p_attempt
     for update;
  end if;

  if v_attempt.id is null then
    return jsonb_build_object('ok', false, 'reason', 'unknown_call');
  end if;

  if v_attempt.call_sid is not null and v_attempt.call_sid <> v_sid then
    return jsonb_build_object('ok', false, 'reason', 'sid_mismatch', 'attempt', v_attempt.attempt);
  end if;

  update public.voice_call_attempts
     set call_sid = coalesce(call_sid, v_sid),
         answered_by = coalesce(answered_by, v_answer, 'unknown'),
         voicemail_recorded_at = case
           when public.voice_call_is_voicemail(coalesce(answered_by, v_answer)) then coalesce(voicemail_recorded_at, now())
           else voicemail_recorded_at
         end
   where id = v_attempt.id
     and (call_sid is null or call_sid = v_sid)
   returning * into v_attempt;

  if v_attempt.id is null then
    return jsonb_build_object('ok', false, 'reason', 'sid_mismatch');
  end if;

  if public.voice_night_acknowledged(p_night_id) then
    update public.escalations
       set parent1_retry_open = case when p_parent_slot = 1 then false else parent1_retry_open end,
           parent2_retry_open = case when p_parent_slot = 2 then false else parent2_retry_open end
     where night_id = p_night_id;
  end if;

  return jsonb_build_object(
    'ok', true,
    'attempt', v_attempt.attempt,
    'answered_by', v_attempt.answered_by,
    'voicemail', public.voice_call_is_voicemail(v_attempt.answered_by),
    'terminal', public.voice_call_terminal_confirmed(v_attempt.terminal_status),
    'terminal_status', v_attempt.terminal_status,
    'call_sid', v_attempt.call_sid
  );
end;
$$;

create or replace function public.record_voice_terminal(
  p_night_id uuid,
  p_parent_slot smallint,
  p_attempt smallint,
  p_call_sid text,
  p_call_status text
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_attempt public.voice_call_attempts%rowtype;
  v_sid text := nullif(btrim(coalesce(p_call_sid, '')), '');
begin
  if p_night_id is null or p_parent_slot not in (1, 2) or v_sid is null then
    return jsonb_build_object('ok', false, 'reason', 'invalid_terminal');
  end if;

  if not public.voice_call_terminal_confirmed(p_call_status) then
    return jsonb_build_object('ok', false, 'reason', 'unconfirmed_terminal');
  end if;

  perform public.voice_lock_ack_stores(p_night_id);

  select * into v_attempt
    from public.voice_call_attempts
   where call_sid = v_sid
   for update;

  if not found and p_attempt between 1 and 3 then
    insert into public.voice_call_attempts (night_id, parent_slot, attempt)
    values (p_night_id, p_parent_slot, p_attempt)
    on conflict (night_id, parent_slot, attempt) do nothing;

    update public.voice_call_attempts
       set call_sid = v_sid
     where night_id = p_night_id
       and parent_slot = p_parent_slot
       and attempt = p_attempt
       and call_sid is null;

    select * into v_attempt
      from public.voice_call_attempts
     where call_sid = v_sid
        or (night_id = p_night_id and parent_slot = p_parent_slot and attempt = p_attempt)
     order by case when call_sid = v_sid then 0 else 1 end
     limit 1
     for update;
  end if;

  if v_attempt.id is null then
    return jsonb_build_object('ok', false, 'reason', 'unknown_call');
  end if;

  if v_attempt.call_sid is not null and v_attempt.call_sid <> v_sid then
    return jsonb_build_object('ok', false, 'reason', 'sid_mismatch', 'attempt', v_attempt.attempt);
  end if;

  update public.voice_call_attempts
     set call_sid = coalesce(call_sid, v_sid),
         terminal_status = case
           when public.voice_call_terminal_confirmed(terminal_status) then terminal_status
           else lower(btrim(p_call_status))
         end,
         terminal_at = coalesce(terminal_at, now())
   where id = v_attempt.id
     and (call_sid is null or call_sid = v_sid)
   returning * into v_attempt;

  if v_attempt.id is null then
    return jsonb_build_object('ok', false, 'reason', 'sid_mismatch');
  end if;

  return jsonb_build_object(
    'ok', true,
    'attempt', v_attempt.attempt,
    'answered_by', v_attempt.answered_by,
    'voicemail', public.voice_call_is_voicemail(v_attempt.answered_by),
    'terminal_status', v_attempt.terminal_status,
    'acknowledged', public.voice_night_acknowledged(p_night_id)
  );
end;
$$;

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
  v_next smallint;
  v_sid text := nullif(btrim(coalesce(p_call_sid, '')), '');
  v_attempt_id uuid;
  v_token uuid;
begin
  if p_night_id is null or p_parent_slot not in (1, 2) or v_sid is null then
    return jsonb_build_object('retry', false, 'reason', 'invalid_claim');
  end if;

  -- Serialize retry claims with press-1, in-app acknowledgement, and recovery.
  perform public.voice_lock_ack_stores(p_night_id);

  select * into v_attempt
    from public.voice_call_attempts
   where call_sid = v_sid
   for update;

  if v_attempt.id is null then
    return jsonb_build_object('retry', false, 'reason', 'unknown_call');
  end if;

  if v_attempt.night_id <> p_night_id or v_attempt.parent_slot <> p_parent_slot then
    return jsonb_build_object('retry', false, 'reason', 'call_mismatch');
  end if;

  if v_attempt.terminal_at is null
     or not public.voice_call_terminal_confirmed(v_attempt.terminal_status) then
    return jsonb_build_object('retry', false, 'reason', 'unconfirmed_terminal', 'attempt', v_attempt.attempt);
  end if;

  if public.voice_parent_sequence_closed(p_night_id, p_parent_slot) then
    update public.escalations
       set parent1_retry_open = case when p_parent_slot = 1 then false else parent1_retry_open end,
           parent2_retry_open = case when p_parent_slot = 2 then false else parent2_retry_open end
     where night_id = p_night_id;
    return jsonb_build_object('retry', false, 'reason', 'sequence_closed', 'attempt', v_attempt.attempt);
  end if;

  if v_attempt.answered_by is null and nullif(btrim(coalesce(p_answered_by, '')), '') is not null then
    v_attempt_id := v_attempt.id;
    update public.voice_call_attempts
       set answered_by = nullif(btrim(p_answered_by), ''),
           voicemail_recorded_at = case
             when public.voice_call_is_voicemail(p_answered_by) then coalesce(voicemail_recorded_at, now())
             else voicemail_recorded_at
           end
     where id = v_attempt_id
       and answered_by is null
     returning * into v_attempt;
    if v_attempt.id is null then
      select * into v_attempt
        from public.voice_call_attempts
       where id = v_attempt_id;
    end if;
  end if;

  if public.voice_night_acknowledged(p_night_id) then
    update public.escalations
       set parent1_retry_open = case when p_parent_slot = 1 then false else parent1_retry_open end,
           parent2_retry_open = case when p_parent_slot = 2 then false else parent2_retry_open end
     where night_id = p_night_id;
    return jsonb_build_object('retry', false, 'reason', 'acknowledged', 'attempt', v_attempt.attempt);
  end if;

  if not public.voice_call_is_voicemail(coalesce(v_attempt.answered_by, p_answered_by)) then
    return jsonb_build_object('retry', false, 'reason', 'not_voicemail', 'attempt', v_attempt.attempt);
  end if;

  if v_attempt.retry_claimed_at is not null then
    if v_attempt.dispatch_status = 'dispatching'
       and v_attempt.dispatch_started_at < now() - interval '45 seconds'
       and not exists (
         select 1 from public.voice_call_attempts nxt
          where nxt.night_id = p_night_id
            and nxt.parent_slot = p_parent_slot
            and nxt.attempt = v_attempt.attempt + 1
            and nxt.call_sid is not null
       ) then
      update public.voice_call_attempts
         set dispatch_status = 'failed'
       where id = v_attempt.id;
      update public.escalations
         set parent1_retry_open = case when p_parent_slot = 1 then false else parent1_retry_open end,
             parent2_retry_open = case when p_parent_slot = 2 then false else parent2_retry_open end,
             parent1_call_outcome = case
               when p_parent_slot = 1 and parent1_call_outcome is null then 'failed'::public.call_outcome
               else parent1_call_outcome
             end,
             parent2_call_outcome = case
               when p_parent_slot = 2 and parent2_call_outcome is null then 'failed'::public.call_outcome
               else parent2_call_outcome
             end
       where night_id = p_night_id
         and acknowledged_at is null
         and not public.voice_night_acknowledged(p_night_id);
      return jsonb_build_object('retry', false, 'reason', 'dispatch_interrupted', 'attempt', v_attempt.attempt);
    end if;

    return jsonb_build_object('retry', false, 'reason', 'already_processed', 'attempt', v_attempt.attempt);
  end if;

  if v_attempt.attempt >= 3 then
    update public.voice_call_attempts
       set retry_claimed_at = now(),
           dispatch_status = 'placed'
     where id = v_attempt.id
       and retry_claimed_at is null;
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

  update public.voice_call_attempts
     set retry_claimed_at = now(),
         dispatch_status = 'dispatching',
         dispatch_started_at = now()
   where id = v_attempt.id
     and retry_claimed_at is null;

  if not found then
    return jsonb_build_object('retry', false, 'reason', 'already_processed', 'attempt', v_attempt.attempt);
  end if;

  v_next := v_attempt.attempt + 1;
  v_token := gen_random_uuid();

  insert into public.voice_call_attempts (
    night_id, parent_slot, attempt, dispatch_status, dispatch_started_at, dispatch_token
  )
  values (p_night_id, p_parent_slot, v_next, 'dispatching', now(), v_token)
  on conflict (night_id, parent_slot, attempt) do nothing;

  select dispatch_token into v_token
    from public.voice_call_attempts
   where night_id = p_night_id
     and parent_slot = p_parent_slot
     and attempt = v_next;

  update public.escalations
     set parent1_call_attempts = case when p_parent_slot = 1 then greatest(parent1_call_attempts, v_next) else parent1_call_attempts end,
         parent2_call_attempts = case when p_parent_slot = 2 then greatest(parent2_call_attempts, v_next) else parent2_call_attempts end,
         parent1_retry_open = case when p_parent_slot = 1 then true else parent1_retry_open end,
         parent2_retry_open = case when p_parent_slot = 2 then true else parent2_retry_open end
   where night_id = p_night_id;

  update public.voice_call_attempts
     set called_to = coalesce(
       called_to,
       (select orig.called_to
          from public.voice_call_attempts orig
         where orig.night_id = p_night_id
           and orig.parent_slot = p_parent_slot
           and orig.attempt = 1)
     )
   where night_id = p_night_id
     and parent_slot = p_parent_slot
     and attempt = v_next;

  return jsonb_build_object(
    'retry', true,
    'attempt', v_next,
    'reason', 'voicemail',
    'dispatch_token', v_token,
    'call_sid', v_attempt.call_sid,
    'answered_by', v_attempt.answered_by,
    'called_to', (
      select orig.called_to
        from public.voice_call_attempts orig
       where orig.night_id = p_night_id
         and orig.parent_slot = p_parent_slot
         and orig.attempt = 1
    )
  );
end;
$$;

create or replace function public.voice_retry_recipient_matches(
  p_night_id uuid,
  p_parent_slot smallint,
  p_current_phone text
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_original text;
  v_current text := nullif(btrim(coalesce(p_current_phone, '')), '');
begin
  if p_night_id is null or p_parent_slot not in (1, 2) then
    return jsonb_build_object('ok', false, 'match', false, 'reason', 'invalid_recipient');
  end if;

  perform public.voice_lock_ack_stores(p_night_id);

  select called_to into v_original
    from public.voice_call_attempts
   where night_id = p_night_id
     and parent_slot = p_parent_slot
     and attempt = 1;

  if v_original is null or v_current is null or v_original <> v_current then
    update public.escalations
       set parent1_retry_open = case when p_parent_slot = 1 then false else parent1_retry_open end,
           parent2_retry_open = case when p_parent_slot = 2 then false else parent2_retry_open end,
           parent1_call_outcome = case
             when p_parent_slot = 1 and parent1_call_outcome is null then 'failed'::public.call_outcome
             else parent1_call_outcome
           end,
           parent2_call_outcome = case
             when p_parent_slot = 2 and parent2_call_outcome is null then 'failed'::public.call_outcome
             else parent2_call_outcome
           end
     where night_id = p_night_id
       and acknowledged_at is null
       and not public.voice_night_acknowledged(p_night_id);
    return jsonb_build_object(
      'ok', true,
      'match', false,
      'reason', case
        when v_original is null then 'missing_original_recipient'
        when v_current is null then 'missing_current_recipient'
        else 'recipient_changed'
      end,
      'original_called_to', v_original
    );
  end if;

  return jsonb_build_object('ok', true, 'match', true, 'original_called_to', v_original);
end;
$$;

drop function if exists public.fail_voice_dispatch(uuid, smallint, smallint);

create or replace function public.fail_voice_dispatch(
  p_night_id uuid,
  p_parent_slot smallint,
  p_attempt smallint,
  p_dispatch_token uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_attempt public.voice_call_attempts%rowtype;
  v_latest smallint;
begin
  if p_night_id is null or p_parent_slot not in (1, 2) or p_attempt not between 1 and 3 or p_dispatch_token is null then
    return jsonb_build_object('ok', false, 'applied', false, 'reason', 'invalid_fail');
  end if;

  perform public.voice_lock_ack_stores(p_night_id);

  select * into v_attempt
    from public.voice_call_attempts
   where night_id = p_night_id
     and parent_slot = p_parent_slot
     and attempt = p_attempt
   for update;

  if not found then
    return jsonb_build_object('ok', true, 'applied', false, 'reason', 'unknown_attempt');
  end if;

  if v_attempt.dispatch_token is distinct from p_dispatch_token then
    return jsonb_build_object('ok', true, 'applied', false, 'reason', 'token_mismatch');
  end if;

  -- A late REST failure must not touch an attempt that webhooks already bound.
  if v_attempt.call_sid is not null then
    return jsonb_build_object('ok', true, 'applied', false, 'reason', 'sid_bound');
  end if;

  select max(attempt) into v_latest
    from public.voice_call_attempts
   where night_id = p_night_id
     and parent_slot = p_parent_slot;

  if v_latest > p_attempt then
    return jsonb_build_object('ok', true, 'applied', false, 'reason', 'newer_attempt');
  end if;

  if exists (
    select 1 from public.escalations
     where night_id = p_night_id
       and (
         (p_parent_slot = 1 and parent1_call_attempts > p_attempt)
         or (p_parent_slot = 2 and parent2_call_attempts > p_attempt)
       )
  ) then
    return jsonb_build_object('ok', true, 'applied', false, 'reason', 'newer_attempt');
  end if;

  update public.voice_call_attempts
     set dispatch_status = 'failed'
   where id = v_attempt.id
     and call_sid is null
     and dispatch_token = p_dispatch_token
     and dispatch_status is distinct from 'placed';

  -- A failed retry must not stay open, or Parent 2 never escalates.
  update public.escalations
     set parent1_retry_open = case
           when p_parent_slot = 1 and parent1_call_attempts <= p_attempt then false
           else parent1_retry_open
         end,
         parent2_retry_open = case
           when p_parent_slot = 2 and parent2_call_attempts <= p_attempt then false
           else parent2_retry_open
         end,
         parent1_call_outcome = case
           when p_parent_slot = 1 and parent1_call_outcome is null and parent1_call_attempts <= p_attempt
             then 'failed'::public.call_outcome
           else parent1_call_outcome
         end,
         parent2_call_outcome = case
           when p_parent_slot = 2 and parent2_call_outcome is null and parent2_call_attempts <= p_attempt
             then 'failed'::public.call_outcome
           else parent2_call_outcome
         end
   where night_id = p_night_id
     and acknowledged_at is null
     and not public.voice_night_acknowledged(p_night_id);

  return jsonb_build_object('ok', true, 'applied', true);
end;
$$;

create or replace function public.recover_stale_voice_dispatches(p_night_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_slot smallint;
  v_attempt public.voice_call_attempts%rowtype;
  v_recovered boolean := false;
begin
  if p_night_id is null then
    return jsonb_build_object('ok', false, 'recovered', false);
  end if;

  perform public.voice_lock_ack_stores(p_night_id);

  foreach v_slot in array array[1, 2]::smallint[]
  loop
    select * into v_attempt
      from public.voice_call_attempts
     where night_id = p_night_id
       and parent_slot = v_slot
       and retry_claimed_at is not null
       and dispatch_status = 'dispatching'
       and dispatch_started_at < now() - interval '45 seconds'
     order by attempt desc
     limit 1
     for update;

    if v_attempt.id is not null
       and not exists (
         select 1 from public.voice_call_attempts nxt
          where nxt.night_id = p_night_id
            and nxt.parent_slot = v_slot
            and nxt.attempt = v_attempt.attempt + 1
            and nxt.call_sid is not null
       ) then
      update public.voice_call_attempts
         set dispatch_status = 'failed'
       where id = v_attempt.id;
      update public.escalations
         set parent1_retry_open = case when v_slot = 1 then false else parent1_retry_open end,
             parent2_retry_open = case when v_slot = 2 then false else parent2_retry_open end,
             parent1_call_outcome = case
               when v_slot = 1 and parent1_call_outcome is null then 'failed'::public.call_outcome
               else parent1_call_outcome
             end,
             parent2_call_outcome = case
               when v_slot = 2 and parent2_call_outcome is null then 'failed'::public.call_outcome
               else parent2_call_outcome
             end
       where night_id = p_night_id
         and acknowledged_at is null
         and not public.voice_night_acknowledged(p_night_id);
      v_recovered := true;
    end if;
  end loop;

  return jsonb_build_object('ok', true, 'recovered', v_recovered);
end;
$$;

create or replace function public.recover_voice_call_work(p_night_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_slot smallint;
  v_attempt public.voice_call_attempts%rowtype;
  v_claim jsonb;
  v_retries jsonb := '[]'::jsonb;
  v_pending jsonb := '[]'::jsonb;
  v_recovered boolean := false;
  v_started timestamptz;
begin
  if p_night_id is null then
    return jsonb_build_object('ok', false, 'recovered', false, 'retries', '[]'::jsonb, 'pending_confirmations', '[]'::jsonb);
  end if;

  perform public.voice_lock_ack_stores(p_night_id);

  if public.voice_night_acknowledged(p_night_id) then
    update public.escalations
       set parent1_retry_open = false,
           parent2_retry_open = false
     where night_id = p_night_id;
    return jsonb_build_object('ok', true, 'recovered', false, 'retries', '[]'::jsonb, 'pending_confirmations', '[]'::jsonb, 'reason', 'acknowledged');
  end if;

  foreach v_slot in array array[1, 2]::smallint[]
  loop
    select * into v_attempt
      from public.voice_call_attempts
     where night_id = p_night_id
       and parent_slot = v_slot
     order by attempt desc
     limit 1
     for update;

    if v_attempt.id is null then
      continue;
    end if;

    v_started := coalesce(v_attempt.voicemail_recorded_at, v_attempt.dispatch_started_at, v_attempt.created_at);

    -- Missing or synthetic terminal state is not confirmed call end.
    -- Return the CallSid so the Edge Function can confirm Twilio status,
    -- unless this parent sequence is already closed.
    if v_attempt.call_sid is not null
       and not public.voice_call_terminal_confirmed(v_attempt.terminal_status)
       and public.voice_call_is_voicemail(v_attempt.answered_by)
       and not public.voice_parent_sequence_closed(p_night_id, v_slot)
       and v_started < now() - interval '90 seconds' then
      v_pending := v_pending || jsonb_build_array(jsonb_build_object(
        'parent_slot', v_slot,
        'attempt', v_attempt.attempt,
        'call_sid', v_attempt.call_sid,
        'answered_by', v_attempt.answered_by
      ));
      v_recovered := true;
    end if;

    -- Missing terminal callback with no voicemail classification: unblock Parent 2
    -- after the same bound, without placing a retry.
    if v_attempt.call_sid is not null
       and v_attempt.terminal_at is null
       and not public.voice_call_is_voicemail(v_attempt.answered_by)
       and v_started < now() - interval '90 seconds' then
      update public.voice_call_attempts
         set terminal_status = coalesce(terminal_status, 'callback_timeout'),
             terminal_at = now()
       where id = v_attempt.id
         and terminal_at is null
       returning * into v_attempt;
      update public.escalations
         set parent1_retry_open = case when v_slot = 1 then false else parent1_retry_open end,
             parent2_retry_open = case when v_slot = 2 then false else parent2_retry_open end,
             parent1_call_outcome = case
               when v_slot = 1 and parent1_call_outcome is null then 'failed'::public.call_outcome
               else parent1_call_outcome
             end,
             parent2_call_outcome = case
               when v_slot = 2 and parent2_call_outcome is null then 'failed'::public.call_outcome
               else parent2_call_outcome
             end
       where night_id = p_night_id
         and acknowledged_at is null;
      v_recovered := true;
    end if;

    -- Bound attempt completed with no voice classification. After the grace
    -- window, close retry_open without assuming voicemail or placing a retry.
    if v_attempt.call_sid is not null
       and v_attempt.terminal_at is not null
       and v_attempt.answered_by is null
       and v_attempt.retry_claimed_at is null
       and v_attempt.terminal_at < now() - interval '90 seconds' then
      update public.voice_call_attempts
         set retry_claimed_at = now(),
             dispatch_status = coalesce(dispatch_status, 'placed')
       where id = v_attempt.id
         and retry_claimed_at is null
         and answered_by is null;
      update public.escalations
         set parent1_retry_open = case when v_slot = 1 then false else parent1_retry_open end,
             parent2_retry_open = case when v_slot = 2 then false else parent2_retry_open end,
             parent1_call_outcome = case
               when v_slot = 1 and parent1_call_outcome is null then 'answered_no_ack'::public.call_outcome
               else parent1_call_outcome
             end,
             parent2_call_outcome = case
               when v_slot = 2 and parent2_call_outcome is null then 'answered_no_ack'::public.call_outcome
               else parent2_call_outcome
             end
       where night_id = p_night_id
         and acknowledged_at is null;
      v_recovered := true;
    end if;

    -- Voicemail already recorded and Twilio confirmed the call ended, but no retry was claimed.
    if public.voice_call_terminal_confirmed(v_attempt.terminal_status)
       and v_attempt.retry_claimed_at is null
       and public.voice_call_is_voicemail(v_attempt.answered_by)
       and v_attempt.call_sid is not null
       and not public.voice_parent_sequence_closed(p_night_id, v_slot) then
      v_claim := public.claim_voicemail_retry(
        p_night_id,
        v_slot,
        v_attempt.call_sid,
        v_attempt.answered_by
      );
      if coalesce((v_claim ->> 'retry')::boolean, false) then
        v_retries := v_retries || jsonb_build_array(jsonb_build_object(
          'parent_slot', v_slot,
          'attempt', (v_claim ->> 'attempt')::smallint,
          'call_sid', v_attempt.call_sid,
          'answered_by', v_attempt.answered_by,
          'dispatch_token', v_claim ->> 'dispatch_token',
          'called_to', v_claim ->> 'called_to'
        ));
        v_recovered := true;
      elsif (v_claim ->> 'reason') in ('attempt_cap', 'acknowledged') then
        v_recovered := true;
      end if;
    end if;

    -- Initial dispatch never received a CallSid or callback.
    if v_attempt.attempt = 1
       and v_attempt.call_sid is null
       and v_attempt.dispatch_status = 'dispatching'
       and v_attempt.dispatch_started_at < now() - interval '90 seconds' then
      update public.voice_call_attempts
         set dispatch_status = 'failed'
       where id = v_attempt.id
         and call_sid is null;
      update public.escalations
         set parent1_call_outcome = case
               when v_slot = 1 and parent1_call_outcome is null then 'failed'::public.call_outcome
               else parent1_call_outcome
             end,
             parent2_call_outcome = case
               when v_slot = 2 and parent2_call_outcome is null then 'failed'::public.call_outcome
               else parent2_call_outcome
             end
       where night_id = p_night_id
         and acknowledged_at is null;
      v_recovered := true;
    end if;

    -- Retry was claimed but bind_voice_call_sid never stored a SID.
    if v_attempt.attempt > 1
       and v_attempt.call_sid is null
       and coalesce(v_attempt.dispatch_started_at, v_attempt.created_at) < now() - interval '45 seconds' then
      update public.voice_call_attempts
         set dispatch_status = 'failed'
       where id = v_attempt.id
         and call_sid is null;
      update public.escalations
         set parent1_retry_open = case when v_slot = 1 then false else parent1_retry_open end,
             parent2_retry_open = case when v_slot = 2 then false else parent2_retry_open end,
             parent1_call_outcome = case
               when v_slot = 1 and parent1_call_outcome is null then 'failed'::public.call_outcome
               else parent1_call_outcome
             end,
             parent2_call_outcome = case
               when v_slot = 2 and parent2_call_outcome is null then 'failed'::public.call_outcome
               else parent2_call_outcome
             end
       where night_id = p_night_id
         and acknowledged_at is null;
      v_recovered := true;
    end if;
  end loop;

  return jsonb_build_object(
    'ok', true,
    'recovered', v_recovered,
    'retries', v_retries,
    'pending_confirmations', v_pending
  );
end;
$$;

revoke all on function public.voice_call_is_voicemail(text) from public, anon, authenticated;
revoke all on function public.voice_call_terminal_confirmed(text) from public, anon, authenticated;
revoke all on function public.voice_parent_sequence_closed(uuid, smallint) from public, anon, authenticated;
revoke all on function public.voice_parent1_blocks_parent2(uuid) from public, anon, authenticated;
revoke all on function public.voice_night_acknowledged(uuid) from public, anon, authenticated;
revoke all on function public.voice_lock_ack_stores(uuid) from public, anon, authenticated;
revoke all on function public.begin_voice_attempt(uuid, smallint, smallint, text) from public, anon, authenticated;
revoke all on function public.voice_retry_recipient_matches(uuid, smallint, text) from public, anon, authenticated;
revoke all on function public.bind_voice_call_sid(uuid, smallint, smallint, text) from public, anon, authenticated;
revoke all on function public.record_voice_answer(uuid, smallint, smallint, text, text) from public, anon, authenticated;
revoke all on function public.record_voice_terminal(uuid, smallint, smallint, text, text) from public, anon, authenticated;
revoke all on function public.claim_voicemail_retry(uuid, smallint, text, text) from public, anon, authenticated;
revoke all on function public.fail_voice_dispatch(uuid, smallint, smallint, uuid) from public, anon, authenticated;
revoke all on function public.recover_stale_voice_dispatches(uuid) from public, anon, authenticated;
revoke all on function public.recover_voice_call_work(uuid) from public, anon, authenticated;

grant execute on function public.begin_voice_attempt(uuid, smallint, smallint, text) to service_role;
grant execute on function public.voice_retry_recipient_matches(uuid, smallint, text) to service_role;
grant execute on function public.bind_voice_call_sid(uuid, smallint, smallint, text) to service_role;
grant execute on function public.record_voice_answer(uuid, smallint, smallint, text, text) to service_role;
grant execute on function public.record_voice_terminal(uuid, smallint, smallint, text, text) to service_role;
grant execute on function public.claim_voicemail_retry(uuid, smallint, text, text) to service_role;
grant execute on function public.fail_voice_dispatch(uuid, smallint, smallint, uuid) to service_role;
grant execute on function public.recover_stale_voice_dispatches(uuid) to service_role;
grant execute on function public.recover_voice_call_work(uuid) to service_role;
