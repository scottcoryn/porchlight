-- Real-SQL voicemail retry races. Run only against a local disposable database.
\set ON_ERROR_STOP on

create or replace function pg_temp.assert_true(p_ok boolean, p_message text)
returns void
language plpgsql
as $$
begin
  if not p_ok then
    raise exception 'assertion failed: %', p_message;
  end if;
end;
$$;

-- Seed one family night.
insert into auth.users (id, email) values
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'parent@example.com'),
  ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'teen@example.com');

insert into public.families (id, name, home_lat, home_lng, invite_code, created_by)
values (
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  'Audit',
  37.7,
  -122.4,
  'AUDIT1',
  'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
);

insert into public.family_members (family_id, user_id, role, parent_slot)
values
  ('cccccccc-cccc-cccc-cccc-cccccccccccc', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'parent', 1),
  ('cccccccc-cccc-cccc-cccc-cccccccccccc', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'teen', null);

insert into public.teens (user_id, family_id)
values ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'cccccccc-cccc-cccc-cccc-cccccccccccc');

insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  'dddddddd-dddd-dddd-dddd-dddddddddddd',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-12-24',
  '2026-12-25T06:00:00Z',
  'escalating'
);

insert into public.escalations (night_id, started_at, push_sent_at, parent1_call_at)
values (
  'dddddddd-dddd-dddd-dddd-dddddddddddd',
  now(),
  now(),
  now()
);

-- 1. Voice callback can create the attempt before REST begin/bind.
select public.record_voice_answer('dddddddd-dddd-dddd-dddd-dddddddddddd'::uuid, 1::smallint, 1::smallint, 'CA-early', 'machine_start');
select public.begin_voice_attempt('dddddddd-dddd-dddd-dddd-dddddddddddd'::uuid, 1::smallint, 1::smallint);
select public.bind_voice_call_sid('dddddddd-dddd-dddd-dddd-dddddddddddd'::uuid, 1::smallint, 1::smallint, 'CA-late-rest');

select pg_temp.assert_true(
  (select call_sid from public.voice_call_attempts where night_id = 'dddddddd-dddd-dddd-dddd-dddddddddddd' and attempt = 1) = 'CA-early',
  'late REST bind must not replace the callback CallSid'
);
select pg_temp.assert_true(
  (select answered_by from public.voice_call_attempts where call_sid = 'CA-early') = 'machine_start',
  'late REST bind must not clear voicemail classification'
);
select pg_temp.assert_true(
  (select voicemail_recorded_at is not null from public.voice_call_attempts where call_sid = 'CA-early'),
  'voicemail flag must survive the late REST bind'
);

-- 2. Status can finish and claim a retry before the original REST bind returns.
select public.record_voice_terminal('dddddddd-dddd-dddd-dddd-dddddddddddd'::uuid, 1::smallint, 1::smallint, 'CA-early', 'completed');
select public.claim_voicemail_retry('dddddddd-dddd-dddd-dddd-dddddddddddd'::uuid, 1::smallint, 'CA-early', 'machine_start');
select public.bind_voice_call_sid('dddddddd-dddd-dddd-dddd-dddddddddddd'::uuid, 1::smallint, 2::smallint, 'CA-retry-2');
select public.bind_voice_call_sid('dddddddd-dddd-dddd-dddd-dddddddddddd'::uuid, 1::smallint, 1::smallint, 'CA-late-rest');
select public.begin_voice_attempt('dddddddd-dddd-dddd-dddd-dddddddddddd'::uuid, 1::smallint, 1::smallint);

select pg_temp.assert_true(
  (select parent1_call_attempts from public.escalations where night_id = 'dddddddd-dddd-dddd-dddd-dddddddddddd') = 2,
  'late REST writes must not lower the attempt number'
);
select pg_temp.assert_true(
  (select parent1_call_sid from public.escalations where night_id = 'dddddddd-dddd-dddd-dddd-dddddddddddd') = 'CA-retry-2',
  'late REST writes must not replace the newer CallSid'
);
select pg_temp.assert_true(
  (select parent1_retry_open from public.escalations where night_id = 'dddddddd-dddd-dddd-dddd-dddddddddddd'),
  'late REST writes must not clear retry_open'
);
select pg_temp.assert_true(
  (select call_sid from public.voice_call_attempts where attempt = 1 and night_id = 'dddddddd-dddd-dddd-dddd-dddddddddddd') = 'CA-early',
  'attempt 1 CallSid stays the callback SID'
);

-- 3. Out-of-order status before voice cannot claim until classification exists, unless status supplies it.
insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-12-23',
  '2026-12-24T06:00:00Z',
  'escalating'
);
insert into public.escalations (night_id) values ('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee');
select public.begin_voice_attempt('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee'::uuid, 1::smallint, 1::smallint);
select public.record_voice_terminal('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee'::uuid, 1::smallint, 1::smallint, 'CA-status-first', 'completed');
select pg_temp.assert_true(
  (public.claim_voicemail_retry('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee'::uuid, 1::smallint, 'CA-status-first', '') ->> 'reason') = 'not_voicemail',
  'status-before-voice without classification is not treated as voicemail'
);
select pg_temp.assert_true(
  (public.claim_voicemail_retry('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee'::uuid, 1::smallint, 'CA-status-first', 'machine_start') ->> 'retry') = 'true',
  'status classification can claim the retry before the voice callback stores AnsweredBy'
);
select pg_temp.assert_true(
  (select answered_by from public.voice_call_attempts where call_sid = 'CA-status-first') = 'machine_start',
  'claim persists status AnsweredBy when the voice callback has not stored it yet'
);

-- 4. Acknowledgement on nights or escalations blocks retry.
insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  'ffffffff-ffff-ffff-ffff-ffffffffffff',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-12-22',
  '2026-12-23T06:00:00Z',
  'acknowledged'
);
insert into public.escalations (night_id) values ('ffffffff-ffff-ffff-ffff-ffffffffffff');
select public.record_voice_answer('ffffffff-ffff-ffff-ffff-ffffffffffff'::uuid, 1::smallint, 1::smallint, 'CA-ack-night', 'machine_start');
select public.record_voice_terminal('ffffffff-ffff-ffff-ffff-ffffffffffff'::uuid, 1::smallint, 1::smallint, 'CA-ack-night', 'completed');
select pg_temp.assert_true(
  (public.claim_voicemail_retry('ffffffff-ffff-ffff-ffff-ffffffffffff'::uuid, 1::smallint, 'CA-ack-night', 'machine_start') ->> 'reason') = 'acknowledged',
  'nights.status acknowledged blocks retry'
);

insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '12121212-1212-1212-1212-121212121212',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-12-21',
  '2026-12-22T06:00:00Z',
  'escalating'
);
insert into public.escalations (night_id, acknowledged_at)
values ('12121212-1212-1212-1212-121212121212', now());
select public.record_voice_answer('12121212-1212-1212-1212-121212121212'::uuid, 1::smallint, 1::smallint, 'CA-ack-esc', 'machine_start');
select public.record_voice_terminal('12121212-1212-1212-1212-121212121212'::uuid, 1::smallint, 1::smallint, 'CA-ack-esc', 'completed');
select pg_temp.assert_true(
  (public.claim_voicemail_retry('12121212-1212-1212-1212-121212121212'::uuid, 1::smallint, 'CA-ack-esc', 'machine_start') ->> 'retry') = 'false',
  'escalations.acknowledged_at blocks retry'
);

-- 5. fax is not voicemail. Attempt cap stops at 3.
insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '13131313-1313-1313-1313-131313131313',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-12-20',
  '2026-12-21T06:00:00Z',
  'escalating'
);
insert into public.escalations (night_id) values ('13131313-1313-1313-1313-131313131313');
select public.record_voice_answer('13131313-1313-1313-1313-131313131313'::uuid, 1::smallint, 1::smallint, 'CA-fax', 'fax');
select public.record_voice_terminal('13131313-1313-1313-1313-131313131313'::uuid, 1::smallint, 1::smallint, 'CA-fax', 'completed');
select pg_temp.assert_true(
  (public.claim_voicemail_retry('13131313-1313-1313-1313-131313131313'::uuid, 1::smallint, 'CA-fax', 'fax') ->> 'reason') = 'not_voicemail',
  'fax is not voicemail'
);

insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '14141414-1414-1414-1414-141414141414',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-12-19',
  '2026-12-20T06:00:00Z',
  'escalating'
);
insert into public.escalations (night_id) values ('14141414-1414-1414-1414-141414141414');
select public.record_voice_answer('14141414-1414-1414-1414-141414141414'::uuid, 1::smallint, 3::smallint, 'CA-third', 'machine_end_other');
select public.record_voice_terminal('14141414-1414-1414-1414-141414141414'::uuid, 1::smallint, 3::smallint, 'CA-third', 'completed');
select pg_temp.assert_true(
  (public.claim_voicemail_retry('14141414-1414-1414-1414-141414141414'::uuid, 1::smallint, 'CA-third', 'machine_end_other') ->> 'reason') = 'attempt_cap',
  'third voicemail cannot place a fourth call'
);
select pg_temp.assert_true(
  (select parent1_retry_open from public.escalations where night_id = '14141414-1414-1414-1414-141414141414') = false,
  'attempt cap clears retry_open'
);
select pg_temp.assert_true(
  (select parent1_call_outcome from public.escalations where night_id = '14141414-1414-1414-1414-141414141414') = 'no_answer',
  'attempt cap records no_answer so Parent 2 can proceed'
);

-- 6. Failed and interrupted dispatch release the retry lock.
insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '15151515-1515-1515-1515-151515151515',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-12-18',
  '2026-12-19T06:00:00Z',
  'escalating'
);
insert into public.escalations (night_id) values ('15151515-1515-1515-1515-151515151515');
select public.record_voice_answer('15151515-1515-1515-1515-151515151515'::uuid, 1::smallint, 1::smallint, 'CA-fail', 'machine_start');
select public.record_voice_terminal('15151515-1515-1515-1515-151515151515'::uuid, 1::smallint, 1::smallint, 'CA-fail', 'completed');
select public.claim_voicemail_retry('15151515-1515-1515-1515-151515151515'::uuid, 1::smallint, 'CA-fail', 'machine_start');
select public.fail_voice_dispatch('15151515-1515-1515-1515-151515151515'::uuid, 1::smallint, 2::smallint);
select pg_temp.assert_true(
  (select parent1_retry_open from public.escalations where night_id = '15151515-1515-1515-1515-151515151515') = false,
  'failed dispatch clears retry_open'
);
select pg_temp.assert_true(
  (select parent1_call_outcome from public.escalations where night_id = '15151515-1515-1515-1515-151515151515') = 'failed',
  'failed dispatch records failed so Parent 2 can proceed'
);

insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '16161616-1616-1616-1616-161616161616',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-12-17',
  '2026-12-18T06:00:00Z',
  'escalating'
);
insert into public.escalations (night_id) values ('16161616-1616-1616-1616-161616161616');
select public.record_voice_answer('16161616-1616-1616-1616-161616161616'::uuid, 1::smallint, 1::smallint, 'CA-stale', 'machine_start');
select public.record_voice_terminal('16161616-1616-1616-1616-161616161616'::uuid, 1::smallint, 1::smallint, 'CA-stale', 'completed');
select public.claim_voicemail_retry('16161616-1616-1616-1616-161616161616'::uuid, 1::smallint, 'CA-stale', 'machine_start');
update public.voice_call_attempts
   set dispatch_started_at = now() - interval '46 seconds'
 where call_sid = 'CA-stale';
select public.recover_stale_voice_dispatches('16161616-1616-1616-1616-161616161616'::uuid);
select pg_temp.assert_true(
  (select parent1_retry_open from public.escalations where night_id = '16161616-1616-1616-1616-161616161616') = false,
  'stale dispatch recovery clears retry_open'
);
select pg_temp.assert_true(
  (select parent1_call_outcome from public.escalations where night_id = '16161616-1616-1616-1616-161616161616') = 'failed',
  'stale dispatch recovery records failed'
);

-- 7. Least privilege.
select pg_temp.assert_true(
  not has_function_privilege('anon', 'public.claim_voicemail_retry(uuid, smallint, text, text)', 'execute'),
  'anon cannot execute claim_voicemail_retry'
);
select pg_temp.assert_true(
  not has_function_privilege('authenticated', 'public.claim_voicemail_retry(uuid, smallint, text, text)', 'execute'),
  'authenticated cannot execute claim_voicemail_retry'
);
select pg_temp.assert_true(
  has_function_privilege('service_role', 'public.claim_voicemail_retry(uuid, smallint, text, text)', 'execute'),
  'service_role can execute claim_voicemail_retry'
);
select pg_temp.assert_true(
  not has_table_privilege('anon', 'public.voice_call_attempts', 'select'),
  'anon cannot read voice_call_attempts'
);
select pg_temp.assert_true(
  not has_table_privilege('authenticated', 'public.voice_call_attempts', 'select'),
  'authenticated cannot read voice_call_attempts'
);

select 'voicemail retry SQL checks passed' as result;
