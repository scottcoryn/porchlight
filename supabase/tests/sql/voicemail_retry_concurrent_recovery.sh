#!/usr/bin/env bash
# Concurrent recovery versus retry/initial claims against local PostgreSQL 16.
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

assert_no_deadlock() {
  local label="$1"
  shift
  local file
  for file in "$@"; do
    if grep -Eqi 'deadlock detected|40P01' "$file"; then
      echo "assertion failed: $label hit a deadlock" >&2
      cat "$file" >&2
      exit 1
    fi
  done
}

seed_night() {
  local night_id="$1"
  local night_date="$2"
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
SQL
}

seed_finished_voicemail() {
  local night_id="$1"
  local night_date="$2"
  local call_sid="$3"
  seed_night "$night_id" "$night_date"
  "${PSQL[@]}" <<SQL
select public.begin_voice_attempt('$night_id'::uuid, 1::smallint, 1::smallint, '+14155550100');
select public.bind_voice_call_sid('$night_id'::uuid, 1::smallint, 1::smallint, '$call_sid');
select public.record_voice_answer('$night_id'::uuid, 1::smallint, 1::smallint, '$call_sid', 'machine_start');
select public.record_voice_terminal('$night_id'::uuid, 1::smallint, 1::smallint, '$call_sid', 'completed');
SQL
}

hold_sql() {
  local outfile="$1"
  local sql="$2"
  "${PSQL[@]}" > "$outfile" 2>&1 <<SQL &
begin;
$sql
select pg_sleep(2);
commit;
SQL
}

# 1. Recovery holds the night lock, then a retry claim waits.
NIGHT_RECOVER_THEN_CLAIM="71717171-7171-7171-7171-717171717171"
seed_finished_voicemail "$NIGHT_RECOVER_THEN_CLAIM" "2026-10-16" "CA-rec-claim-a"
hold_sql /tmp/porchlight_recover_then_claim_hold.txt "select public.recover_voice_call_work('$NIGHT_RECOVER_THEN_CLAIM'::uuid);"
hold_pid=$!
sleep 0.3
set +e
"${PSQL[@]}" -Atc "select public.claim_voicemail_retry('$NIGHT_RECOVER_THEN_CLAIM'::uuid, 1::smallint, 'CA-rec-claim-a', 'machine_start');" > /tmp/porchlight_recover_then_claim_wait.txt 2>&1
wait_status=$?
wait "$hold_pid"
hold_status=$?
set -e
if [[ "$hold_status" -ne 0 || "$wait_status" -ne 0 ]]; then
  echo "assertion failed: recovery-then-claim session failed" >&2
  cat /tmp/porchlight_recover_then_claim_hold.txt /tmp/porchlight_recover_then_claim_wait.txt >&2
  exit 1
fi
assert_no_deadlock "recovery holds, claim waits" /tmp/porchlight_recover_then_claim_hold.txt /tmp/porchlight_recover_then_claim_wait.txt
assert_contains "$(cat /tmp/porchlight_recover_then_claim_hold.txt)" '"attempt": 2' "recovery claims the pending voicemail retry"
assert_contains "$(cat /tmp/porchlight_recover_then_claim_wait.txt)" '"reason": "already_processed"' "waiting retry claim sees the recovery claim"
STATE="$("${PSQL[@]}" -Atc "select parent1_call_attempts::text || ',' || (select count(*) from public.voice_call_attempts where night_id = '$NIGHT_RECOVER_THEN_CLAIM' and parent_slot = 1)::text from public.escalations where night_id = '$NIGHT_RECOVER_THEN_CLAIM';")"
if [[ "$STATE" != "2,2" ]]; then
  echo "assertion failed: recovery-then-claim left one retry attempt, got $STATE" >&2
  exit 1
fi

# 2. Retry claim holds the night lock, then recovery waits.
NIGHT_CLAIM_THEN_RECOVER="72727272-7272-7272-7272-727272727272"
seed_finished_voicemail "$NIGHT_CLAIM_THEN_RECOVER" "2026-10-15" "CA-rec-claim-b"
hold_sql /tmp/porchlight_claim_then_recover_hold.txt "select public.claim_voicemail_retry('$NIGHT_CLAIM_THEN_RECOVER'::uuid, 1::smallint, 'CA-rec-claim-b', 'machine_start');"
hold_pid=$!
sleep 0.3
set +e
"${PSQL[@]}" -Atc "select public.recover_voice_call_work('$NIGHT_CLAIM_THEN_RECOVER'::uuid);" > /tmp/porchlight_claim_then_recover_wait.txt 2>&1
wait_status=$?
wait "$hold_pid"
hold_status=$?
set -e
if [[ "$hold_status" -ne 0 || "$wait_status" -ne 0 ]]; then
  echo "assertion failed: claim-then-recovery session failed" >&2
  cat /tmp/porchlight_claim_then_recover_hold.txt /tmp/porchlight_claim_then_recover_wait.txt >&2
  exit 1
fi
assert_no_deadlock "claim holds, recovery waits" /tmp/porchlight_claim_then_recover_hold.txt /tmp/porchlight_claim_then_recover_wait.txt
assert_contains "$(cat /tmp/porchlight_claim_then_recover_hold.txt)" '"retry": true' "held retry claim succeeds"
assert_contains "$(cat /tmp/porchlight_claim_then_recover_wait.txt)" '"retries": []' "waiting recovery does not claim a second retry"
STATE="$("${PSQL[@]}" -Atc "select parent1_retry_open::text || ',' || parent1_call_attempts::text || ',' || (select count(*) from public.voice_call_attempts where night_id = '$NIGHT_CLAIM_THEN_RECOVER' and parent_slot = 1)::text from public.escalations where night_id = '$NIGHT_CLAIM_THEN_RECOVER';")"
if [[ "$STATE" != "true,2,2" ]]; then
  echo "assertion failed: claim-then-recovery left one open retry, got $STATE" >&2
  exit 1
fi

# 3. Recovery holds the night lock, then an initial claim waits.
NIGHT_RECOVER_THEN_BEGIN="73737373-7373-7373-7373-737373737373"
seed_night "$NIGHT_RECOVER_THEN_BEGIN" "2026-10-14"
hold_sql /tmp/porchlight_recover_then_begin_hold.txt "select public.recover_voice_call_work('$NIGHT_RECOVER_THEN_BEGIN'::uuid);"
hold_pid=$!
sleep 0.3
set +e
"${PSQL[@]}" -Atc "select public.begin_voice_attempt('$NIGHT_RECOVER_THEN_BEGIN'::uuid, 1::smallint, 1::smallint, '+14155550100');" > /tmp/porchlight_recover_then_begin_wait.txt 2>&1
wait_status=$?
wait "$hold_pid"
hold_status=$?
set -e
if [[ "$hold_status" -ne 0 || "$wait_status" -ne 0 ]]; then
  echo "assertion failed: recovery-then-begin session failed" >&2
  cat /tmp/porchlight_recover_then_begin_hold.txt /tmp/porchlight_recover_then_begin_wait.txt >&2
  exit 1
fi
assert_no_deadlock "recovery holds, begin waits" /tmp/porchlight_recover_then_begin_hold.txt /tmp/porchlight_recover_then_begin_wait.txt
assert_contains "$(cat /tmp/porchlight_recover_then_begin_wait.txt)" '"claimed": true' "waiting initial claim succeeds after recovery"
STATE="$("${PSQL[@]}" -Atc "select parent1_call_attempts::text || ',' || (select count(*) from public.voice_call_attempts where night_id = '$NIGHT_RECOVER_THEN_BEGIN' and parent_slot = 1)::text from public.escalations where night_id = '$NIGHT_RECOVER_THEN_BEGIN';")"
if [[ "$STATE" != "1,1" ]]; then
  echo "assertion failed: recovery-then-begin left one initial attempt, got $STATE" >&2
  exit 1
fi

# 4. Initial claim holds the night lock, then recovery waits.
NIGHT_BEGIN_THEN_RECOVER="74747474-7474-7474-7474-747474747474"
seed_night "$NIGHT_BEGIN_THEN_RECOVER" "2026-10-13"
hold_sql /tmp/porchlight_begin_then_recover_hold.txt "select public.begin_voice_attempt('$NIGHT_BEGIN_THEN_RECOVER'::uuid, 1::smallint, 1::smallint, '+14155550100');"
hold_pid=$!
sleep 0.3
set +e
"${PSQL[@]}" -Atc "select public.recover_voice_call_work('$NIGHT_BEGIN_THEN_RECOVER'::uuid);" > /tmp/porchlight_begin_then_recover_wait.txt 2>&1
wait_status=$?
wait "$hold_pid"
hold_status=$?
set -e
if [[ "$hold_status" -ne 0 || "$wait_status" -ne 0 ]]; then
  echo "assertion failed: begin-then-recovery session failed" >&2
  cat /tmp/porchlight_begin_then_recover_hold.txt /tmp/porchlight_begin_then_recover_wait.txt >&2
  exit 1
fi
assert_no_deadlock "begin holds, recovery waits" /tmp/porchlight_begin_then_recover_hold.txt /tmp/porchlight_begin_then_recover_wait.txt
assert_contains "$(cat /tmp/porchlight_begin_then_recover_hold.txt)" '"claimed": true' "held initial claim succeeds"
assert_contains "$(cat /tmp/porchlight_begin_then_recover_wait.txt)" '"retries": []' "waiting recovery places no retry for a fresh initial claim"
STATE="$("${PSQL[@]}" -Atc "select dispatch_status || ',' || coalesce(call_sid, '') || ',' || (select count(*) from public.voice_call_attempts where night_id = '$NIGHT_BEGIN_THEN_RECOVER' and parent_slot = 1)::text from public.voice_call_attempts where night_id = '$NIGHT_BEGIN_THEN_RECOVER' and parent_slot = 1 and attempt = 1;")"
if [[ "$STATE" != "dispatching,,1" ]]; then
  echo "assertion failed: begin-then-recovery left the fresh initial dispatch open, got $STATE" >&2
  exit 1
fi

echo "concurrent recovery lock-order checks passed"
