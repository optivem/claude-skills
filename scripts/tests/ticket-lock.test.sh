#!/usr/bin/env bash
# Tests for scripts/ticket-lock.sh (optivem/claude-skills#1084): the lock as git references, with the references in a
# local bare repo (ticket-lock-stub.sh). Covers take, renew, release, read and list, at least five processes taking or
# taking over one lock at the same moment (exactly one wins), run liveness, the choosing lock, and failures that must
# never read as free. No network. Run: bash scripts/tests/ticket-lock.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)" || exit 1; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export PATH="$tmp/bin:$PATH" HOME="$tmp/home" LOCK_GIT="$tmp/locks.git" LOCK_STUB="$scripts/tests/ticket-lock-stub.sh"
export OPTIVEM_RUN_TICKET_SH="$tmp/run-ticket.sh" COMPUTERNAME=pc1
mkdir -p "$tmp/bin" "$HOME"
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi; }

cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *"/git/"*) exec bash "$LOCK_STUB" "$@" ;;
  "api user --jq .login") echo "${STUB_LOGIN:-me}" ;;
  "api repos/o/r --jq .visibility") echo private ;;
  *) echo "gh stub: unexpected $*" >&2; exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"
cat > "$tmp/run-ticket.sh" <<'SH'
case "${!#}" in o/home#1) echo "live o/home#1 x" ;; o/home#2) echo "closed o/home#2" ;; o/home#3) echo "dead o/home#3 x" ;; o/home#5) echo "paused o/home#5 x" ;; *) exit 1 ;; esac
SH

lock() { out="$(bash "$scripts/ticket-lock.sh" "$@" 2>"$tmp/err")"; rc=$?; err="$(cat "$tmp/err")"; }
reset() { rm -rf "$LOCK_GIT"; git init -q --bare "$LOCK_GIT"; }
lrefs() { git --git-dir="$LOCK_GIT" for-each-ref --format='%(refname)'; }
now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
# A lock written by hand: <name> <generation> <run> <renewed> [<text>]
plant() {
  local tree sha blob text="${5:-$(printf 'optivem-lock\nrun: %s\ncomputer: pc9\nlogin: me\ntaken: %s\nrenewed: %s\n' "$3" "$4" "$4")}"
  blob="$(printf optivem-lock | git --git-dir="$LOCK_GIT" hash-object -w --stdin)"
  tree="$(printf '100644 blob %s\tlock\n' "$blob" | git --git-dir="$LOCK_GIT" mktree)"
  sha="$(printf 'tree %s\nauthor t <t@t> 0 +0000\ncommitter t <t@t> 0 +0000\n\n%s' "$tree" "$text" | git --git-dir="$LOCK_GIT" hash-object -t commit -w --stdin)"
  git --git-dir="$LOCK_GIT" update-ref "refs/optivem/locks/$1/$2" "$sha"
}
old=2020-01-01T00:00:00Z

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

printf 'ticket-lock: %d passed, %d failed\n' "$pass" "$fail"; [ "$fail" -eq 0 ]
