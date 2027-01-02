#!/usr/bin/env bash
# Tests for scripts/ticket-lock.sh: races for a lock, run liveness and the choosing lock
# (the other cases: ticket-lock.test.sh). Run: bash scripts/tests/ticket-lock-race.test.sh
# Also named, so that run.sh selects this part for them: run-ticket.sh, ticket-lock-stub.sh.
set -uo pipefail
. "$(dirname "$0")/ticket-lock-lib.sh"

race() { # <rounds> <setup command> [<command of process 1>]
  local round i rcs bad=0
  for round in $(seq "$1"); do
    reset; $2
    for i in 1 2 3 4 5 6; do
      ( c=take; [ "$i" != 1 ] || c="${3:-take}"
        STUB_BARRIER=6 COMPUTERNAME="pc$i" bash "$scripts/ticket-lock.sh" "$c" o/r#1 --run "run$i" >/dev/null 2>"$tmp/err$i"; echo $? > "$tmp/rc$i" ) &
    done
    wait
    rcs="$(cat "$tmp"/rc[1-6] | sort | tr '\n' ' ')"
    [ "$rcs" = "0 4 4 4 4 4 " ] || { bad=$((bad + 1)); echo "round $round: exit codes $rcs"; cat "$tmp"/err[1-6]; }
  done
  ok "exactly one of six wins, $1 times over ($bad bad rounds)" "$bad"
}
free_lock() { :; }
stale_lock() { plant ticket-1 4 gone "$old"; }
released_lock() { bash "$scripts/ticket-lock.sh" take o/r#1 --run x >/dev/null && bash "$scripts/ticket-lock.sh" release o/r#1 --any >/dev/null; }
case="race for a free lock"; race 8 free_lock
case="race to take over a stale lock"; race 8 stale_lock
case="race for a released lock"; race 2 released_lock
# The holder renews while five others take its stale lock over: exactly one of the six gets it.
mine_stale() { plant ticket-1 4 run1 "$old"; }
case="renew races a takeover"; race 3 mine_stale renew

case="written past meanwhile"; reset; plant ticket-1 7 r9 "$(now)"
git --git-dir="$LOCK_GIT" rev-parse refs/optivem/locks/ticket-1/7 > "$LOCK_GIT/overtake"; git --git-dir="$LOCK_GIT" update-ref -d refs/optivem/locks/ticket-1/7
STUB_OVERTAKE=7 lock take o/r#1 --run r1
ok "a write below a later generation is lost (got $rc: $err)" "$([ "$rc" = 4 ] && [[ "$err" == *"run r9"* ]]; echo $?)"
ok "its own reference deleted, the later one kept" "$([ "$(lrefs)" = refs/optivem/locks/ticket-1/7 ]; echo $?)"

# Run liveness (claim-rule.sh, lock_holds): <run> <renewed> <exit of another run's take> <what>
for t in "o/home#1 $old 4 live, not renewed: held" "o/home#5 $old 4 paused, not renewed: held" "o/home#3 $old 0 dead, not renewed: taken over" \
  "o/home#3 NOW 4 dead, renewed now: held" "o/home#2 NOW 0 closed: taken over" "o/home#4 NOW 1 unreadable run: an error, not free" \
  "plain NOW 4 no run ticket, renewed now: held" "plain $old 0 no run ticket, not renewed: taken over"; do
  read -r r at want what <<<"$t"; [ "$at" != NOW ] || at="$(now)"
  case="$what"; reset; plant ticket-1 1 "$r" "$at"; lock take o/r#1 --run r1
  ok "exit $want (got $rc: $err)" "$([ "$rc" = "$want" ]; echo $?)"
done

case="choosing lock"; reset; lock take 'o/r#choose' --run a; ok "computer a chooses (got $rc: $err)" "$rc"
COMPUTERNAME=pc2 lock take 'o/r#choose' --run b; ok "computer b is refused while a chooses (got $rc: $err)" "$([ "$rc" = 4 ] && [[ "$err" == *"run a "* ]]; echo $?)"
lock take o/r#5 --run a; lock release 'o/r#choose' --run a
COMPUTERNAME=pc2 lock take 'o/r#choose' --run b; ok "then b chooses (got $rc: $err)" "$rc"
lock list o/r; ok "and sees what a took (got $out)" "$([[ "$out" == *"o/r#5 "*" pc1 a"* && "$out" == *"o/r#choose "*" pc2 b"* ]]; echo $?)"
OPTIVEM_CHOOSE_LOCK_SECONDS=0 lock take 'o/r#choose' --run c; ok "a choosing lock left behind is soon taken over (got $rc: $err)" "$rc"
reset; plant choose 1 a "$old"; lock take 'o/r#choose' --run b; ok "an old one is taken over (got $rc: $err)" "$rc"
two_choose() { bash "$scripts/ticket-lock.sh" take 'o/r#choose' --run "$1" >/dev/null 2>&1; echo $? > "$tmp/rc$1"; }
case="five computers choose at once"; reset
for i in 1 2 3 4 5; do STUB_BARRIER=5 two_choose "$i" & done; wait
ok "exactly one chooses" "$([ "$(cat "$tmp"/rc[1-5] | sort | tr '\n' ' ')" = "0 4 4 4 4 " ]; echo $?)"

printf 'ticket-lock-race: %d passed, %d failed\n' "$pass" "$fail"; [ "$fail" -eq 0 ]
