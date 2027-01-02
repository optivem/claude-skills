#!/usr/bin/env bash
# Tests for scripts/ticket-lock.sh (optivem/claude-skills#1084): the lock as git references, with the references in a
# local bare repo (ticket-lock-stub.sh). Covers take, renew, release, read and list, at least five processes taking or
# taking over one lock at the same moment (exactly one wins), run liveness, the choosing lock, and failures that must
# never read as free. No network. Run: bash scripts/tests/ticket-lock.test.sh
# More cases: ticket-lock-race.test.sh, ticket-lock-fails.test.sh; the shared set-up: ticket-lock-lib.sh.
# Also named, so that run.sh selects this part for them: claim-rule.sh, run-ticket.sh.
set -uo pipefail
. "$(dirname "$0")/ticket-lock-lib.sh"

case="take a free lock"; reset; lock take o/r#1 --run r1
ok "exit 0 (got $rc: $err)" "$rc"; ok "says locked" "$([ "$out" = "locked o/r#1 (run r1)" ]; echo $?)"
ok "one reference, outside heads and tags" "$([ "$(lrefs)" = refs/optivem/locks/ticket-1/1 ]; echo $?)"
lock read o/r#1
ok "names run, computer, login and renewal (got $out)" "$([[ "$out" =~ ^held\ o/r#1\ [0-9T:Z-]+\ [0-9T:Z-]+\ me\ pc1\ r1$ ]]; echo $?)"
lock take o/r#10 --run r2; ok "ticket 10 is not ticket 1 (got $rc: $err)" "$rc"
case="same run takes again"; lock take o/r#1 --run r1
ok "exit 0 (got $rc: $err)" "$rc"; ok "next generation, the older one deleted" "$([ "$(lrefs | grep ticket-1/)" = refs/optivem/locks/ticket-1/2 ]; echo $?)"
case="another run"; lock take o/r#1 --run r2
ok "exit 4 (got $rc)" "$([ "$rc" = 4 ]; echo $?)"; ok "names the holder (got $err)" "$([[ "$err" == *"o/r#1 is locked by run r1 (me on pc1) since "* ]]; echo $?)"
case="renew"; reset; plant ticket-1 1 r1 "$old"; lock renew o/r#1 --run r1
ok "exit 0 (got $rc: $err)" "$rc"; lock read o/r#1
ok "renewed now, taken kept (got $out)" "$([[ "$out" == "held o/r#1 $old "* && "$out" != "held o/r#1 $old $old "* ]]; echo $?)"
lock renew o/r#1 --run r2; ok "another run can't renew (got $rc)" "$([ "$rc" = 4 ]; echo $?)"
lock renew o/r#2 --run r1; ok "nothing to renew: exit 4 (got $rc)" "$([ "$rc" = 4 ] && [[ "$err" == *"is not locked"* ]]; echo $?)"

case="release"; reset; lock take o/r#1 --run r1
lock release o/r#1 --run r2; ok "not another run's (got $rc)" "$([ "$rc" = 4 ]; echo $?)"
lock release o/r#1 --login other; ok "not another login's (got $rc)" "$([ "$rc" = 4 ]; echo $?)"
lock release o/r#1 --run r1; ok "its run releases it (got $rc: $err)" "$([ "$rc" = 0 ] && [ "$out" = "released o/r#1" ]; echo $?)"
lock read o/r#1; ok "read says free (got $out)" "$([ "$out" = "free o/r#1" ]; echo $?)"
lock release o/r#1 --any; ok "again: not locked (got $rc: $out)" "$([ "$rc" = 0 ] && [ "$out" = "not locked o/r#1" ]; echo $?)"
lock take o/r#1 --run r2; ok "another run takes a released lock (got $rc: $err)" "$rc"
lock release o/r#1 --login ME; ok "released by login, any case (got $rc: $err)" "$rc"
lock release o/r#1; ok "release needs a selector (got $rc)" "$([ "$rc" = 2 ]; echo $?)"

case="list"; reset; lock take o/r#2 --run r1; lock take o/r#10 --run r2; lock take o/r#3 --run r3; lock release o/r#3 --any
export STUB_LOCK_CALLS="$tmp/calls"; : > "$STUB_LOCK_CALLS"; lock list o/r; unset STUB_LOCK_CALLS
ok "the held ones only (got $out)" "$([ "$(awk '{print $1, $4, $5, $6}' <<<"$out")" = "$(printf 'o/r#2 me pc1 r1\no/r#10 me pc1 r2')" ]; echo $?)"
ok "one list call, no read of the released one" "$([ "$(grep -c matching-refs "$tmp/calls")" = 1 ] && [ "$(grep -c 'GET .*commits' "$tmp/calls")" = 2 ]; echo $?)"
reset; lock list o/r; ok "no locks: nothing (got $rc: $out $err)" "$([ "$rc" = 0 ] && [ -z "$out" ]; echo $?)"
# A lock's commit never changes, so it is read once (optivem/claude-skills#1141); the references are always read fresh.
case="list twice"; export OPTIVEM_LOCK_CACHE="$tmp/lock-cache"
reset; plant ticket-1 1 r1 "$old"; plant ticket-2 1 r2 "$old"; lock list o/r; first="$out"
export STUB_LOCK_CALLS="$tmp/calls"; : > "$STUB_LOCK_CALLS"; lock list o/r; unset STUB_LOCK_CALLS
ok "the same lines (got $out)" "$([ "$out" = "$first" ] && [ -n "$out" ]; echo $?)"
ok "no commit is read again" "$([ "$(grep -c matching-refs "$tmp/calls")" = 1 ] && [ "$(grep -c 'GET .*commits' "$tmp/calls")" = 0 ]; echo $?)"
lock take o/r#1 --run r9; lock list o/r; ok "a new holder is seen at once (got $out)" "$([[ "$out" == *"o/r#1 "*" r9"* ]]; echo $?)"
for f in "$OPTIVEM_LOCK_CACHE"/*; do echo broken > "$f"; done
lock list o/r; ok "a broken kept text is read again (got $rc: $err)" "$([ "$rc" = 0 ] && [[ "$out" == *"o/r#2 "*" r2"* ]]; echo $?)"
unset OPTIVEM_LOCK_CACHE

# Six processes at the same moment: each waits at its reference create until all six are there, so all of them have
# read the old state. Exactly one wins.

printf 'ticket-lock: %d passed, %d failed\n' "$pass" "$fail"; [ "$fail" -eq 0 ]
