#!/usr/bin/env bash
# Concurrent Parent 1 / Parent 2 claim orders against local PostgreSQL 16.
# Run only on a disposable database that already has the voicemail retry migration.
set -euo pipefail

DB="${1:-porchlight_audit}"
PSQL=(sudo -u postgres psql -d "$DB" -v ON_ERROR_STOP=1 -q)

assert_contains() {
  local haystack="$1"
  local needle="$2"
  local message="$3"
  if [[ "$haystack" != *"$needle"* ]]; then
    echo "assertion failed: $message" >&2
    echo "$haystack" >&2
    exit 1
  fi
}

seed_finished_parent1() {
  local night_id="$1"
  local night_date="$2"
  local call_sid="$3"
  "${PSQL[@]}" <<SQL
insert into public.nights (id, teen_id, family_id, night_date, effective_curfew_at, status)
values (
  '$night_id',
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  'cccccccc-cccc-cccc-cccc-cccccccccccc',
  '$night_date',
  '${night_date}T06:00:00Z'::timestamptz + interval '1 day',
  'escalating'
);
insert into public.escalations (night_id, parent1_call_at, parent1_retry_open)
values ('$night_id', now(), false);
select public.begin_voice_attempt('$night_id'::uuid, 1::smallint, 1::smallint, '+14155550100');
select public.bind_voice_call_sid('$night_id'::uuid, 1::smallint, 1::smallint, '$call_sid');
select public.record_voice_answer('$night_id'::uuid, 1::smallint, 1::smallint, '$call_sid', 'machine_start');
select public.record_voice_terminal('$night_id'::uuid, 1::smallint, 1::smallint, '$call_sid', 'completed');
SQL
}

# Order A: Parent 2 holds the nights/escalations lock, then Parent 1 retry waits and fails closed.
ORDER_A_NIGHT="51515151-5151-5151-5151-515151515151"
seed_finished_parent1 "$ORDER_A_NIGHT" "2026-10-20" "CA-lock-a"
"${PSQL[@]}" > /tmp/porchlight_order_a_p2.txt <<SQL &
begin;
select public.begin_voice_attempt('$ORDER_A_NIGHT'::uuid, 2::smallint, 1::smallint, '+14155550101');
select pg_sleep(2);
commit;
SQL
sleep 0.3
ORDER_A_RETRY="$("${PSQL[@]}" -Atc "select public.claim_voicemail_retry('$ORDER_A_NIGHT'::uuid, 1::smallint, 'CA-lock-a', 'machine_start');")"
wait
ORDER_A_P2="$(cat /tmp/porchlight_order_a_p2.txt)"
assert_contains "$ORDER_A_P2" '"claimed": true' "Order A Parent 2 claim succeeds while holding the row lock"
assert_contains "$ORDER_A_RETRY" '"reason": "sequence_closed"' "Order A Parent 1 retry fails closed after Parent 2 claimed first"
ORDER_A_STATE="$("${PSQL[@]}" -Atc "select parent2_call_attempts::text || ',' || (select count(*) from public.voice_call_attempts where night_id = '$ORDER_A_NIGHT' and parent_slot = 1)::text from public.escalations where night_id = '$ORDER_A_NIGHT';")"
if [[ "$ORDER_A_STATE" != "1,1" ]]; then
  echo "assertion failed: Order A left Parent 2 claimed and no Parent 1 retry attempt, got $ORDER_A_STATE" >&2
  exit 1
fi

# Order B: Parent 1 retry holds the lock, then Parent 2 waits and fails closed.
ORDER_B_NIGHT="52525252-5252-5252-5252-525252525252"
seed_finished_parent1 "$ORDER_B_NIGHT" "2026-10-19" "CA-lock-b"
"${PSQL[@]}" > /tmp/porchlight_order_b_p1.txt <<SQL &
begin;
select public.claim_voicemail_retry('$ORDER_B_NIGHT'::uuid, 1::smallint, 'CA-lock-b', 'machine_start');
select pg_sleep(2);
commit;
SQL
sleep 0.3
ORDER_B_P2="$("${PSQL[@]}" -Atc "select public.begin_voice_attempt('$ORDER_B_NIGHT'::uuid, 2::smallint, 1::smallint, '+14155550101');")"
wait
ORDER_B_P1="$(cat /tmp/porchlight_order_b_p1.txt)"
assert_contains "$ORDER_B_P1" '"retry": true' "Order B Parent 1 retry claim succeeds while holding the row lock"
assert_contains "$ORDER_B_P2" '"reason": "parent1_retry_active"' "Order B Parent 2 claim fails closed after Parent 1 retry claimed first"
ORDER_B_STATE="$("${PSQL[@]}" -Atc "select parent1_retry_open::text || ',' || parent2_call_attempts::text || ',' || (select count(*) from public.voice_call_attempts where night_id = '$ORDER_B_NIGHT' and parent_slot = 2)::text from public.escalations where night_id = '$ORDER_B_NIGHT';")"
if [[ "$ORDER_B_STATE" != "true,0,0" ]]; then
  echo "assertion failed: Order B left Parent 1 retry open and Parent 2 unclaimed, got $ORDER_B_STATE" >&2
  exit 1
fi

echo "concurrent Parent 1 / Parent 2 overlap checks passed"
