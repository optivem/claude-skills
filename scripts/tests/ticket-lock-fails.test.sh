#!/usr/bin/env bash
# Tests for scripts/ticket-lock.sh: failures that must never read as free: failed calls, timeouts and refusals
# (the other cases: ticket-lock.test.sh). Run: bash scripts/tests/ticket-lock-fails.test.sh
# Also named, so that run.sh selects this part for them: claim-rule.sh, run-ticket.sh, ticket-lock-stub.sh.
set -uo pipefail
. "$(dirname "$0")/ticket-lock-lib.sh"

# Never read as free: every failure stops with a message and takes nothing.
for f in read create; do
  case="$f fails"; reset; STUB_LOCK_FAIL=$f lock take o/r#1 --run r1
  ok "exit 1, says what failed (got $rc: $err)" "$([ "$rc" = 1 ] && [[ "$err" == *"lock of o/r#1"* && "$out" != *locked* ]]; echo $?)"
  ok "nothing taken" "$([ -z "$(lrefs)" ]; echo $?)"
done
# A timeout or a blocked session inside a call whose stderr is captured: the message still reaches stderr, the exit code
# stays, and the same run can simply run it again (optivem/claude-skills#1084 review).
hung() { STUB_LOCK_FAIL="$1" OPTIVEM_GH_TIMEOUT=8 lock "${@:2}"; }
case="the create times out"; reset; hung hang-create take o/r#1 --run r1
ok "exit 124, says so (got $rc: $err)" "$([ "$rc" = 124 ] && [[ "$err" == *"timed out"*"may or may not"*"run it again"* ]]; echo $?)"
lock take o/r#1 --run r1; ok "the same run takes it again (got $rc: $err)" "$rc"
hung hang-create release o/r#1 --run r1
ok "release: exit 124, says so (got $rc: $err)" "$([ "$rc" = 124 ] && [[ "$err" == *"timed out"*"may or may not"* ]]; echo $?)"
lock release o/r#1 --run r1; ok "release again is fine (got $rc: $err)" "$rc"
case="the delete of the old reference times out"; reset; lock take o/r#1 --run r1; hung hang-delete take o/r#1 --run r1
ok "exit 124, says so (got $rc: $err)" "$([ "$rc" = 124 ] && [[ "$err" == *"timed out"*"is written"*"run it again"* ]]; echo $?)"
lock take o/r#1 --run r1; ok "the same run takes it again (got $rc: $err)" "$rc"
case="the create is blocked by the session"; reset; STUB_LOCK_FAIL=blocked lock take o/r#1 --run r1
ok "exit 5, says so (got $rc: $err)" "$([ "$rc" = 5 ] && [[ "$err" == *"from this session"* && "$out" != *locked* ]]; echo $?)"
case="the lock text can't be read"; reset; plant ticket-1 1 r9 "$(now)"; STUB_LOCK_FAIL=commit lock take o/r#1 --run r1
ok "exit 1 (got $rc: $err)" "$([ "$rc" = 1 ] && [[ "$err" == *"could not read the lock of o/r#1"* ]]; echo $?)"
case="not a lock text"; reset; plant ticket-1 1 r9 "$old" "hello"; lock take o/r#1 --run r1
ok "exit 1, never free (got $rc: $err)" "$([ "$rc" = 1 ] && [[ "$err" == *"is not a lock text"* ]]; echo $?)"
case="list fails"; reset; STUB_LOCK_FAIL=list lock list o/r; ok "exit 1 (got $rc: $err)" "$([ "$rc" = 1 ] && [[ "$err" == *"could not list"* ]]; echo $?)"
case="lock text is data"; reset; plant ticket-1 1 "\$(touch $tmp/pwned)" "$(now)"; lock take o/r#1 --run r1; lock list o/r
ok "never evaluated (got $out)" "$([ ! -e "$tmp/pwned" ] && [[ "$out" == *'$(touch '* ]]; echo $?)"
case="bad target"; lock take o/r --run r1; ok "exit 2 (got $rc)" "$([ "$rc" = 2 ]; echo $?)"
lock take o/r#1; ok "take needs a run: exit 2 (got $rc)" "$([ "$rc" = 2 ]; echo $?)"

printf 'ticket-lock-fails: %d passed, %d failed\n' "$pass" "$fail"; [ "$fail" -eq 0 ]
