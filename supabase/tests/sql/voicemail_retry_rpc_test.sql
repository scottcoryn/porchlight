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
select public.fail_voice_dispatch(
  '15151515-1515-1515-1515-151515151515'::uuid,
  1::smallint,
  2::smallint,
  (select dispatch_token from public.voice_call_attempts where night_id = '15151515-1515-1515-1515-151515151515' and attempt = 2)
);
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

-- 8. Status-before-voice persists terminal state; voice classification can then claim without replay.
insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '17171717-1717-1717-1717-171717171717',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-12-16',
  '2026-12-17T06:00:00Z',
  'escalating'
);
insert into public.escalations (night_id) values ('17171717-1717-1717-1717-171717171717');
select public.begin_voice_attempt('17171717-1717-1717-1717-171717171717'::uuid, 1::smallint, 1::smallint);
select public.record_voice_terminal('17171717-1717-1717-1717-171717171717'::uuid, 1::smallint, 1::smallint, 'CA-order', 'completed');
select pg_temp.assert_true(
  (select terminal_status from public.voice_call_attempts where call_sid = 'CA-order') = 'completed',
  'status-before-voice persists the terminal callback'
);
select pg_temp.assert_true(
  (public.record_voice_answer('17171717-1717-1717-1717-171717171717'::uuid, 1::smallint, 1::smallint, 'CA-order', 'machine_start') ->> 'terminal') = 'true',
  'later voice callback sees the call is already terminal'
);
select pg_temp.assert_true(
  (public.claim_voicemail_retry('17171717-1717-1717-1717-171717171717'::uuid, 1::smallint, 'CA-order', 'machine_start') ->> 'retry') = 'true',
  'voice-after-terminal can claim the retry without a status replay'
);

-- 9. Missing terminal callback recovers after the bounded timeout.
insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '18181818-1818-1818-1818-181818181818',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-12-15',
  '2026-12-16T06:00:00Z',
  'escalating'
);
insert into public.escalations (night_id) values ('18181818-1818-1818-1818-181818181818');
select public.begin_voice_attempt('18181818-1818-1818-1818-181818181818'::uuid, 1::smallint, 1::smallint, '+14155550100');
select public.record_voice_answer('18181818-1818-1818-1818-181818181818'::uuid, 1::smallint, 1::smallint, 'CA-missing', 'machine_start');
update public.voice_call_attempts
   set voicemail_recorded_at = now() - interval '91 seconds',
       created_at = now() - interval '91 seconds'
 where call_sid = 'CA-missing';
select pg_temp.assert_true(
  (public.recover_voice_call_work('18181818-1818-1818-1818-181818181818'::uuid) -> 'pending_confirmations' -> 0 ->> 'call_sid') = 'CA-missing',
  'missing terminal callback returns the CallSid for Twilio confirmation instead of assuming it ended'
);
select pg_temp.assert_true(
  (select terminal_at from public.voice_call_attempts where call_sid = 'CA-missing') is null,
  'missing terminal recovery does not mark the call ended before Twilio confirms status'
);
select public.record_voice_terminal('18181818-1818-1818-1818-181818181818'::uuid, 1::smallint, 1::smallint, 'CA-missing', 'completed');
select pg_temp.assert_true(
  (public.recover_voice_call_work('18181818-1818-1818-1818-181818181818'::uuid) -> 'retries' -> 0 ->> 'attempt') = '2',
  'confirmed terminal status recovers a pending voicemail retry'
);
select pg_temp.assert_true(
  (select parent1_call_attempts from public.escalations where night_id = '18181818-1818-1818-1818-181818181818') = 2,
  'missing callback recovery stays within the retry sequence'
);

insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '23232323-2323-2323-2323-232323232323',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-12-10',
  '2026-12-11T06:00:00Z',
  'escalating'
);
insert into public.escalations (night_id) values ('23232323-2323-2323-2323-232323232323');
select public.begin_voice_attempt('23232323-2323-2323-2323-232323232323'::uuid, 1::smallint, 1::smallint);
select public.bind_voice_call_sid('23232323-2323-2323-2323-232323232323'::uuid, 1::smallint, 1::smallint, 'CA-unknown-timeout');
update public.voice_call_attempts
   set dispatch_started_at = now() - interval '91 seconds',
       created_at = now() - interval '91 seconds'
 where call_sid = 'CA-unknown-timeout';
select public.recover_voice_call_work('23232323-2323-2323-2323-232323232323'::uuid);
select pg_temp.assert_true(
  (select parent1_call_outcome from public.escalations where night_id = '23232323-2323-2323-2323-232323232323') = 'failed',
  'missing callbacks without voicemail unblock Parent 2 after timeout'
);
select pg_temp.assert_true(
  (select count(*) from public.voice_call_attempts where night_id = '23232323-2323-2323-2323-232323232323') = 1,
  'missing callbacks without voicemail do not place a retry'
);

-- 10. Unbound retry SID after timeout unblocks Parent 2 and honors the cap.
insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '19191919-1919-1919-1919-191919191919',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-12-14',
  '2026-12-15T06:00:00Z',
  'escalating'
);
insert into public.escalations (night_id) values ('19191919-1919-1919-1919-191919191919');
select public.record_voice_answer('19191919-1919-1919-1919-191919191919'::uuid, 1::smallint, 1::smallint, 'CA-unbind', 'machine_start');
select public.record_voice_terminal('19191919-1919-1919-1919-191919191919'::uuid, 1::smallint, 1::smallint, 'CA-unbind', 'completed');
select public.claim_voicemail_retry('19191919-1919-1919-1919-191919191919'::uuid, 1::smallint, 'CA-unbind', 'machine_start');
update public.voice_call_attempts
   set dispatch_started_at = now() - interval '46 seconds',
       created_at = now() - interval '46 seconds'
 where night_id = '19191919-1919-1919-1919-191919191919'
   and attempt = 2;
select public.recover_voice_call_work('19191919-1919-1919-1919-191919191919'::uuid);
select pg_temp.assert_true(
  (select parent1_retry_open from public.escalations where night_id = '19191919-1919-1919-1919-191919191919') = false,
  'unbound retry SID recovery clears retry_open'
);
select pg_temp.assert_true(
  (select count(*) from public.voice_call_attempts where night_id = '19191919-1919-1919-1919-191919191919') = 2,
  'unbound retry recovery does not create a fourth attempt'
);

-- 11. Late REST failure cannot clear an active retry after the SID is bound.
insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '20202020-2020-2020-2020-202020202020',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-12-13',
  '2026-12-14T06:00:00Z',
  'escalating'
);
insert into public.escalations (night_id) values ('20202020-2020-2020-2020-202020202020');
select public.record_voice_answer('20202020-2020-2020-2020-202020202020'::uuid, 1::smallint, 1::smallint, 'CA-late-fail', 'machine_start');
select public.record_voice_terminal('20202020-2020-2020-2020-202020202020'::uuid, 1::smallint, 1::smallint, 'CA-late-fail', 'completed');
select public.claim_voicemail_retry('20202020-2020-2020-2020-202020202020'::uuid, 1::smallint, 'CA-late-fail', 'machine_start');
select public.bind_voice_call_sid('20202020-2020-2020-2020-202020202020'::uuid, 1::smallint, 2::smallint, 'CA-bound-2');
select public.fail_voice_dispatch(
  '20202020-2020-2020-2020-202020202020'::uuid,
  1::smallint,
  2::smallint,
  (select dispatch_token from public.voice_call_attempts where night_id = '20202020-2020-2020-2020-202020202020' and attempt = 2)
);
select pg_temp.assert_true(
  (select parent1_retry_open from public.escalations where night_id = '20202020-2020-2020-2020-202020202020'),
  'late REST failure must not clear retry_open after the CallSid is bound'
);
select pg_temp.assert_true(
  (select call_sid from public.voice_call_attempts where night_id = '20202020-2020-2020-2020-202020202020' and attempt = 2) = 'CA-bound-2',
  'late REST failure must not overwrite a bound CallSid'
);
select pg_temp.assert_true(
  (select parent1_call_outcome from public.escalations where night_id = '20202020-2020-2020-2020-202020202020') is null,
  'late REST failure must not mark an active retry failed'
);
select public.fail_voice_dispatch(
  '20202020-2020-2020-2020-202020202020'::uuid,
  1::smallint,
  2::smallint,
  '00000000-0000-0000-0000-000000000000'::uuid
);
select pg_temp.assert_true(
  (select parent1_retry_open from public.escalations where night_id = '20202020-2020-2020-2020-202020202020'),
  'a mismatched dispatch token cannot clear an active retry'
);

-- 12. Second begin_voice_attempt does not claim the initial call.
insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '21212121-2121-2121-2121-212121212121',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-12-12',
  '2026-12-13T06:00:00Z',
  'escalating'
);
insert into public.escalations (night_id) values ('21212121-2121-2121-2121-212121212121');
select pg_temp.assert_true(
  (public.begin_voice_attempt('21212121-2121-2121-2121-212121212121'::uuid, 1::smallint, 1::smallint) ->> 'claimed') = 'true',
  'the first initial dispatch claims attempt 1'
);
select pg_temp.assert_true(
  (public.begin_voice_attempt('21212121-2121-2121-2121-212121212121'::uuid, 1::smallint, 1::smallint) ->> 'claimed') = 'false',
  'a second initial dispatch cannot claim attempt 1'
);

-- 13. Least privilege for the new recovery and tokenized fail functions.
select pg_temp.assert_true(
  not has_function_privilege('anon', 'public.fail_voice_dispatch(uuid, smallint, smallint, uuid)', 'execute'),
  'anon cannot execute fail_voice_dispatch'
);
select pg_temp.assert_true(
  not has_function_privilege('authenticated', 'public.recover_voice_call_work(uuid)', 'execute'),
  'authenticated cannot execute recover_voice_call_work'
);
select pg_temp.assert_true(
  has_function_privilege('service_role', 'public.recover_voice_call_work(uuid)', 'execute'),
  'service_role can execute recover_voice_call_work'
);

-- 14. Bound completed retry with no AnsweredBy unblocks Parent 2 after grace, without a retry.
insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '25252525-2525-2525-2525-252525252525',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-12-08',
  '2026-12-09T06:00:00Z',
  'escalating'
);
insert into public.escalations (night_id, parent1_retry_open) values ('25252525-2525-2525-2525-252525252525', true);
select public.begin_voice_attempt('25252525-2525-2525-2525-252525252525'::uuid, 1::smallint, 1::smallint, '+14155550100');
select public.record_voice_answer('25252525-2525-2525-2525-252525252525'::uuid, 1::smallint, 1::smallint, 'CA-retry-open', 'machine_start');
select public.record_voice_terminal('25252525-2525-2525-2525-252525252525'::uuid, 1::smallint, 1::smallint, 'CA-retry-open', 'completed');
select public.claim_voicemail_retry('25252525-2525-2525-2525-252525252525'::uuid, 1::smallint, 'CA-retry-open', 'machine_start');
select public.bind_voice_call_sid('25252525-2525-2525-2525-252525252525'::uuid, 1::smallint, 2::smallint, 'CA-bound-retry');
select public.record_voice_terminal('25252525-2525-2525-2525-252525252525'::uuid, 1::smallint, 2::smallint, 'CA-bound-retry', 'completed');
select public.recover_voice_call_work('25252525-2525-2525-2525-252525252525'::uuid);
select pg_temp.assert_true(
  (select parent1_retry_open from public.escalations where night_id = '25252525-2525-2525-2525-252525252525'),
  'unclassified completed retry stays open during the grace window'
);
update public.voice_call_attempts
   set terminal_at = now() - interval '91 seconds'
 where call_sid = 'CA-bound-retry';
select public.recover_voice_call_work('25252525-2525-2525-2525-252525252525'::uuid);
select pg_temp.assert_true(
  (select parent1_retry_open from public.escalations where night_id = '25252525-2525-2525-2525-252525252525') = false,
  'unclassified completed retry closes retry_open after the grace window'
);
select pg_temp.assert_true(
  (select count(*) from public.voice_call_attempts where night_id = '25252525-2525-2525-2525-252525252525') = 2,
  'unclassified completed retry does not place another call'
);
select pg_temp.assert_true(
  (select parent1_call_outcome from public.escalations where night_id = '25252525-2525-2525-2525-252525252525') = 'answered_no_ack',
  'unclassified completed retry unblocks Parent 2 without assuming voicemail'
);

-- 15. Acknowledgement blocks the initial claim.
insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '26262626-2626-2626-2626-262626262626',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-12-07',
  '2026-12-08T06:00:00Z',
  'acknowledged'
);
insert into public.escalations (night_id, acknowledged_at)
values ('26262626-2626-2626-2626-262626262626', now());
select pg_temp.assert_true(
  (public.begin_voice_attempt('26262626-2626-2626-2626-262626262626'::uuid, 1::smallint, 1::smallint, '+14155550100') ->> 'claimed') = 'false',
  'acknowledged nights cannot claim the initial call'
);
select pg_temp.assert_true(
  (public.begin_voice_attempt('26262626-2626-2626-2626-262626262626'::uuid, 1::smallint, 1::smallint, '+14155550100') ->> 'reason') = 'acknowledged',
  'initial claim reports acknowledgement'
);
select pg_temp.assert_true(
  (select count(*) from public.voice_call_attempts where night_id = '26262626-2626-2626-2626-262626262626') = 0,
  'acknowledged initial claim does not insert a call attempt'
);

insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '28282828-2828-2828-2828-282828282828',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-12-05',
  '2026-12-06T06:00:00Z',
  'escalating'
);
insert into public.escalations (night_id, acknowledged_at)
values ('28282828-2828-2828-2828-282828282828', now());
select pg_temp.assert_true(
  (public.begin_voice_attempt('28282828-2828-2828-2828-282828282828'::uuid, 1::smallint, 1::smallint, '+14155550100') ->> 'reason') = 'acknowledged',
  'escalations.acknowledged_at blocks the initial claim'
);

-- 16. Route change fails safely and does not keep retry_open.
insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '27272727-2727-2727-2727-272727272727',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-12-06',
  '2026-12-07T06:00:00Z',
  'escalating'
);
insert into public.escalations (night_id) values ('27272727-2727-2727-2727-272727272727');
select public.begin_voice_attempt('27272727-2727-2727-2727-272727272727'::uuid, 1::smallint, 1::smallint, '+14155550100');
select public.record_voice_answer('27272727-2727-2727-2727-272727272727'::uuid, 1::smallint, 1::smallint, 'CA-route', 'machine_start');
select public.record_voice_terminal('27272727-2727-2727-2727-272727272727'::uuid, 1::smallint, 1::smallint, 'CA-route', 'completed');
select public.claim_voicemail_retry('27272727-2727-2727-2727-272727272727'::uuid, 1::smallint, 'CA-route', 'machine_start');
select pg_temp.assert_true(
  (public.voice_retry_recipient_matches('27272727-2727-2727-2727-272727272727'::uuid, 1::smallint, '+14155550100') ->> 'match') = 'true',
  'retry recipient matches the original called number'
);
select pg_temp.assert_true(
  (public.voice_retry_recipient_matches('27272727-2727-2727-2727-272727272727'::uuid, 1::smallint, '+14155550999') ->> 'reason') = 'recipient_changed',
  'route change is rejected'
);
select pg_temp.assert_true(
  (select parent1_retry_open from public.escalations where night_id = '27272727-2727-2727-2727-272727272727') = false,
  'route change closes retry_open'
);
select pg_temp.assert_true(
  (select called_to from public.voice_call_attempts where night_id = '27272727-2727-2727-2727-272727272727' and attempt = 1) = '+14155550100',
  'original called recipient is persisted'
);

select pg_temp.assert_true(
  not has_function_privilege('anon', 'public.voice_retry_recipient_matches(uuid, smallint, text)', 'execute'),
  'anon cannot execute voice_retry_recipient_matches'
);
select pg_temp.assert_true(
  has_function_privilege('service_role', 'public.begin_voice_attempt(uuid, smallint, smallint, text)', 'execute'),
  'service_role can execute begin_voice_attempt'
);

-- 17. Synthetic callback_timeout is not confirmed termination.
insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '31313131-3131-3131-3131-313131313131',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-11-30',
  '2026-12-01T06:00:00Z',
  'escalating'
);
insert into public.escalations (night_id) values ('31313131-3131-3131-3131-313131313131');
select public.begin_voice_attempt('31313131-3131-3131-3131-313131313131'::uuid, 1::smallint, 1::smallint, '+14155550100');
select public.bind_voice_call_sid('31313131-3131-3131-3131-313131313131'::uuid, 1::smallint, 1::smallint, 'CA-synth');
select public.record_voice_answer('31313131-3131-3131-3131-313131313131'::uuid, 1::smallint, 1::smallint, 'CA-synth', 'machine_start');
update public.voice_call_attempts
   set terminal_status = 'callback_timeout',
       terminal_at = now(),
       voicemail_recorded_at = now() - interval '91 seconds'
 where call_sid = 'CA-synth';
select pg_temp.assert_true(
  (public.recover_voice_call_work('31313131-3131-3131-3131-313131313131'::uuid) -> 'pending_confirmations' -> 0 ->> 'call_sid') = 'CA-synth',
  'callback_timeout voicemail returns the CallSid for Twilio confirmation'
);
select pg_temp.assert_true(
  coalesce(jsonb_array_length(public.recover_voice_call_work('31313131-3131-3131-3131-313131313131'::uuid) -> 'retries'), 0) = 0,
  'callback_timeout recovery does not claim a retry'
);
select pg_temp.assert_true(
  (public.record_voice_answer('31313131-3131-3131-3131-313131313131'::uuid, 1::smallint, 1::smallint, 'CA-synth', 'machine_start') ->> 'terminal') = 'false',
  'callback_timeout is not reported as a confirmed terminal call'
);
select pg_temp.assert_true(
  (public.claim_voicemail_retry('31313131-3131-3131-3131-313131313131'::uuid, 1::smallint, 'CA-synth', 'machine_start') ->> 'reason') = 'unconfirmed_terminal',
  'retry claim fails closed on callback_timeout'
);
select pg_temp.assert_true(
  (select count(*) from public.voice_call_attempts where night_id = '31313131-3131-3131-3131-313131313131') = 1,
  'callback_timeout does not create a retry attempt'
);
select pg_temp.assert_true(
  (public.record_voice_terminal('31313131-3131-3131-3131-313131313131'::uuid, 1::smallint, 1::smallint, 'CA-synth', 'callback_timeout') ->> 'reason') = 'unconfirmed_terminal',
  'record_voice_terminal rejects a synthetic timeout status'
);
select public.record_voice_terminal('31313131-3131-3131-3131-313131313131'::uuid, 1::smallint, 1::smallint, 'CA-synth', 'completed');
select pg_temp.assert_true(
  (select terminal_status from public.voice_call_attempts where call_sid = 'CA-synth') = 'completed',
  'a later authenticated terminal status replaces callback_timeout'
);
select pg_temp.assert_true(
  (public.claim_voicemail_retry('31313131-3131-3131-3131-313131313131'::uuid, 1::smallint, 'CA-synth', 'machine_start') ->> 'retry') = 'true',
  'confirmed Twilio completion can claim the retry after a synthetic timeout is replaced'
);

-- 18. Closed Parent 1 sequence stays closed after timeout recovery and late callbacks.
insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '32323232-3232-3232-3232-323232323232',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-11-29',
  '2026-11-30T06:00:00Z',
  'escalating'
);
insert into public.escalations (night_id) values ('32323232-3232-3232-3232-323232323232');
select public.begin_voice_attempt('32323232-3232-3232-3232-323232323232'::uuid, 1::smallint, 1::smallint, '+14155550100');
select public.bind_voice_call_sid('32323232-3232-3232-3232-323232323232'::uuid, 1::smallint, 1::smallint, 'CA-closed');
update public.voice_call_attempts
   set dispatch_started_at = now() - interval '91 seconds',
       created_at = now() - interval '91 seconds'
 where call_sid = 'CA-closed';
select public.recover_voice_call_work('32323232-3232-3232-3232-323232323232'::uuid);
select pg_temp.assert_true(
  (select terminal_status from public.voice_call_attempts where call_sid = 'CA-closed') = 'callback_timeout',
  'unclassified timeout recovery stores callback_timeout without treating it as Twilio confirmation'
);
select public.record_voice_answer('32323232-3232-3232-3232-323232323232'::uuid, 1::smallint, 1::smallint, 'CA-closed', 'machine_start');
select public.record_voice_terminal('32323232-3232-3232-3232-323232323232'::uuid, 1::smallint, 1::smallint, 'CA-closed', 'completed');
select pg_temp.assert_true(
  (public.claim_voicemail_retry('32323232-3232-3232-3232-323232323232'::uuid, 1::smallint, 'CA-closed', 'machine_start') ->> 'reason') = 'sequence_closed',
  'late confirmed voicemail cannot reopen a closed Parent 1 sequence'
);
select public.bind_voice_call_sid('32323232-3232-3232-3232-323232323232'::uuid, 1::smallint, 1::smallint, 'CA-closed');
select public.recover_voice_call_work('32323232-3232-3232-3232-323232323232'::uuid);
select pg_temp.assert_true(
  (select parent1_retry_open from public.escalations where night_id = '32323232-3232-3232-3232-323232323232') = false,
  'late bind and recovery leave Parent 1 retry_open closed'
);
select pg_temp.assert_true(
  (select count(*) from public.voice_call_attempts where night_id = '32323232-3232-3232-3232-323232323232') = 1,
  'closed Parent 1 sequence does not gain a retry attempt'
);

-- 19. Parent 2 start blocks late Parent 1 retry, bind, and recovery.
insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '33333333-3333-3333-3333-333333333333',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-11-28',
  '2026-11-29T06:00:00Z',
  'escalating'
);
insert into public.escalations (night_id, parent1_retry_open) values ('33333333-3333-3333-3333-333333333333', true);
select public.begin_voice_attempt('33333333-3333-3333-3333-333333333333'::uuid, 1::smallint, 1::smallint, '+14155550100');
select public.bind_voice_call_sid('33333333-3333-3333-3333-333333333333'::uuid, 1::smallint, 1::smallint, 'CA-p2');
select public.record_voice_answer('33333333-3333-3333-3333-333333333333'::uuid, 1::smallint, 1::smallint, 'CA-p2', 'machine_start');
select public.record_voice_terminal('33333333-3333-3333-3333-333333333333'::uuid, 1::smallint, 1::smallint, 'CA-p2', 'completed');
update public.escalations
   set parent2_call_at = now(),
       parent2_call_attempts = 1,
       parent1_retry_open = false
 where night_id = '33333333-3333-3333-3333-333333333333';
select pg_temp.assert_true(
  (public.claim_voicemail_retry('33333333-3333-3333-3333-333333333333'::uuid, 1::smallint, 'CA-p2', 'machine_start') ->> 'reason') = 'sequence_closed',
  'Parent 1 retry claim fails after Parent 2 starts'
);
select public.bind_voice_call_sid('33333333-3333-3333-3333-333333333333'::uuid, 1::smallint, 2::smallint, 'CA-late-p1');
select pg_temp.assert_true(
  coalesce(jsonb_array_length(public.recover_voice_call_work('33333333-3333-3333-3333-333333333333'::uuid) -> 'retries'), 0) = 0,
  'recovery cannot claim a Parent 1 retry after Parent 2 starts'
);
select pg_temp.assert_true(
  (select parent1_retry_open from public.escalations where night_id = '33333333-3333-3333-3333-333333333333') = false,
  'late Parent 1 bind and recovery cannot reopen retry_open after Parent 2 starts'
);
select pg_temp.assert_true(
  (select parent1_call_sid from public.escalations where night_id = '33333333-3333-3333-3333-333333333333') is distinct from 'CA-late-p1',
  'late Parent 1 bind cannot publish a new CallSid after Parent 2 starts'
);
select pg_temp.assert_true(
  (public.begin_voice_attempt('33333333-3333-3333-3333-333333333333'::uuid, 1::smallint, 2::smallint, '+14155550100') ->> 'reason') = 'sequence_closed',
  'Parent 1 cannot begin another attempt after Parent 2 starts'
);

-- 20. Order A: Parent 2 claim first blocks a later Parent 1 retry.
insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '38383838-3838-3838-3838-383838383838',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-11-15',
  '2026-11-16T06:00:00Z',
  'escalating'
);
insert into public.escalations (night_id, parent1_call_at, parent1_retry_open)
values ('38383838-3838-3838-3838-383838383838', now(), false);
select public.begin_voice_attempt('38383838-3838-3838-3838-383838383838'::uuid, 1::smallint, 1::smallint, '+14155550100');
select public.bind_voice_call_sid('38383838-3838-3838-3838-383838383838'::uuid, 1::smallint, 1::smallint, 'CA-order-a');
select public.record_voice_answer('38383838-3838-3838-3838-383838383838'::uuid, 1::smallint, 1::smallint, 'CA-order-a', 'machine_start');
select public.record_voice_terminal('38383838-3838-3838-3838-383838383838'::uuid, 1::smallint, 1::smallint, 'CA-order-a', 'completed');
select pg_temp.assert_true(
  (public.begin_voice_attempt('38383838-3838-3838-3838-383838383838'::uuid, 2::smallint, 1::smallint, '+14155550101') ->> 'claimed') = 'true',
  'Parent 2 can claim after Parent 1 finished with no retry open'
);
select pg_temp.assert_true(
  (select parent2_call_attempts from public.escalations where night_id = '38383838-3838-3838-3838-383838383838') = 1,
  'Parent 2 claim records the Parent 2 attempt before parent2_call_at is stamped'
);
select pg_temp.assert_true(
  (public.claim_voicemail_retry('38383838-3838-3838-3838-383838383838'::uuid, 1::smallint, 'CA-order-a', 'machine_start') ->> 'reason') = 'sequence_closed',
  'Parent 1 retry claim fails closed after Parent 2 starts'
);
select pg_temp.assert_true(
  (select count(*) from public.voice_call_attempts where night_id = '38383838-3838-3838-3838-383838383838' and parent_slot = 1) = 1,
  'Parent 2 first leaves no Parent 1 retry attempt'
);

-- 21. Order B: Parent 1 retry claim first blocks Parent 2.
insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '39393939-3939-3939-3939-393939393939',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-11-14',
  '2026-11-15T06:00:00Z',
  'escalating'
);
insert into public.escalations (night_id, parent1_call_at, parent1_retry_open)
values ('39393939-3939-3939-3939-393939393939', now(), false);
select public.begin_voice_attempt('39393939-3939-3939-3939-393939393939'::uuid, 1::smallint, 1::smallint, '+14155550100');
select public.bind_voice_call_sid('39393939-3939-3939-3939-393939393939'::uuid, 1::smallint, 1::smallint, 'CA-order-b');
select public.record_voice_answer('39393939-3939-3939-3939-393939393939'::uuid, 1::smallint, 1::smallint, 'CA-order-b', 'machine_start');
select public.record_voice_terminal('39393939-3939-3939-3939-393939393939'::uuid, 1::smallint, 1::smallint, 'CA-order-b', 'completed');
select pg_temp.assert_true(
  (public.claim_voicemail_retry('39393939-3939-3939-3939-393939393939'::uuid, 1::smallint, 'CA-order-b', 'machine_start') ->> 'retry') = 'true',
  'Parent 1 retry can claim while Parent 2 has not started'
);
select pg_temp.assert_true(
  (select parent1_retry_open from public.escalations where night_id = '39393939-3939-3939-3939-393939393939'),
  'Parent 1 retry claim opens the retry lock'
);
select pg_temp.assert_true(
  (public.begin_voice_attempt('39393939-3939-3939-3939-393939393939'::uuid, 2::smallint, 1::smallint, '+14155550101') ->> 'reason') = 'parent1_retry_active',
  'Parent 2 claim fails closed while a Parent 1 retry is open'
);
select pg_temp.assert_true(
  (select parent2_call_attempts from public.escalations where night_id = '39393939-3939-3939-3939-393939393939') = 0,
  'blocked Parent 2 claim does not start Parent 2'
);
select pg_temp.assert_true(
  (select parent2_call_at from public.escalations where night_id = '39393939-3939-3939-3939-393939393939') is null,
  'blocked Parent 2 claim does not stamp parent2_call_at'
);
select pg_temp.assert_true(
  (select count(*) from public.voice_call_attempts where night_id = '39393939-3939-3939-3939-393939393939' and parent_slot = 2) = 0,
  'blocked Parent 2 claim inserts no Parent 2 attempt'
);

-- 22. An unfinished Parent 1 call also blocks Parent 2.
insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '40404040-4040-4040-4040-404040404040',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '2026-11-13',
  '2026-11-14T06:00:00Z',
  'escalating'
);
insert into public.escalations (night_id, parent1_call_at) values ('40404040-4040-4040-4040-404040404040', now());
select public.begin_voice_attempt('40404040-4040-4040-4040-404040404040'::uuid, 1::smallint, 1::smallint, '+14155550100');
select public.bind_voice_call_sid('40404040-4040-4040-4040-404040404040'::uuid, 1::smallint, 1::smallint, 'CA-active-p1');
select pg_temp.assert_true(
  (public.begin_voice_attempt('40404040-4040-4040-4040-404040404040'::uuid, 2::smallint, 1::smallint, '+14155550101') ->> 'reason') = 'parent1_retry_active',
  'Parent 2 cannot claim while Parent 1 has an unfinished call'
);

select pg_temp.assert_true(
  not has_function_privilege('anon', 'public.voice_parent1_blocks_parent2(uuid)', 'execute'),
  'anon cannot execute voice_parent1_blocks_parent2'
);
select pg_temp.assert_true(
  not has_function_privilege('authenticated', 'public.voice_parent1_blocks_parent2(uuid)', 'execute'),
  'authenticated cannot execute voice_parent1_blocks_parent2'
);
select pg_temp.assert_true(
  not has_function_privilege('anon', 'public.voice_call_terminal_confirmed(text)', 'execute'),
  'anon cannot execute voice_call_terminal_confirmed'
);
select pg_temp.assert_true(
  not has_function_privilege('authenticated', 'public.voice_parent_sequence_closed(uuid, smallint)', 'execute'),
  'authenticated cannot execute voice_parent_sequence_closed'
);

select 'voicemail retry SQL checks passed' as result;
