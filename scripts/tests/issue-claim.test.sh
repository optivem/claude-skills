#!/usr/bin/env bash
# Tests for `scripts/issue.sh claim` (optivem/claude-skills#555, #1084): the claim takes the ticket's lock. A stateful
# `gh` stub holds the issue's assignees, native status, claim comments (plugin 2.66.0), events and locks. Covers a free ticket, an already assigned or
# in-progress one (exit 4), a rival claim posted first (only one wins), two concurrent claims (exactly one wins),
# a stale claim comment (older than the last unassignment) that never wins,
# the lock held, taken over, released or unreadable, a re-claim by the same run, and a
# pipeline Bug assigned only by its filer, which counts as unclaimed (optivem/claude-skills#636), and an In progress
# ticket marked only by this run's own `In run` comment, which a retry takes (optivem/claude-skills#658). Also: the
# claim sets In progress itself and `--verify` repairs it (optivem/claude-skills#1052).
# No network. Run: bash scripts/tests/issue-claim.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export LOCK_GIT="$tmp/locks.git" LOCK_STUB="$(cd "$(dirname "$0")" && pwd)/ticket-lock-stub.sh"
pass=0; fail=0
export STUB_DIR="$tmp/stub" PATH="$tmp/bin:$PATH" HOME="$tmp/home"
mkdir -p "$STUB_DIR" "$tmp/bin" "$HOME"
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi; }

cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in *"/git/"*) exec bash "$LOCK_STUB" "$@" ;; esac   # ticket locks (#1084)
d="$STUB_DIR"; printf '%s\n' "$*" >> "$d/calls"
lock() { until mkdir "$d/lock" 2>/dev/null; do sleep 0.05; done; }
unlock() { rmdir "$d/lock"; }
filter="" method=GET path="" fields=()
while [ $# -gt 0 ]; do case "$1" in
  api|--paginate) shift ;; -H) shift 2 ;; --jq) filter="$2"; shift 2 ;; -X) method="$2"; shift 2 ;;
  -f|-F) fields+=("$2"); shift 2 ;; *) path="$1"; shift ;; esac; done
out() { if [ -n "$filter" ]; then jq -r "$filter"; else cat; fi; }
now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
[ "$method" != GET ] || [ ${#fields[@]} -eq 0 ] || [ "$path" = graphql ] || method=POST  # gh posts when given fields
case "$method $path" in
  "GET repos/o/r") echo '{"visibility":"private"}' | out ;;   # the claim comment's public-text check (#973)
  "GET user") echo '{"login":"'"${STUB_LOGIN:-me}"'"}' | out ;;
  "GET repos/o/r/issues/1") jq -n --slurpfile a "$d/assignees" --arg s "$(cat "$d/status" 2>/dev/null)" --arg u "$(cat "$d/author" 2>/dev/null || echo someone)" --arg b "$(cat "$d/body" 2>/dev/null)" \
    '{assignees: ($a[0] | map({login: .})), status: (if $s == "" then null else {name: $s} end), user: {login: $u}, body: $b}' | out ;;
  "POST repos/o/r/issues/1/assignees") lock
    if [ -n "${STUB_RIVAL:-}" ]; then  # a claim comment of plugin 2.66.0 lands just as this one assigns
      n=$(( $(cat "$d/next") )); echo $((n + 1)) > "$d/next"
      jq -c --argjson i "$n" --arg t "$(now)" --arg b "optivem-claim: run $STUB_RIVAL" '. + [{id: $i, user: {login: "other"}, body: $b, created_at: $t}]' "$d/comments" > "$d/c.tmp" && mv "$d/c.tmp" "$d/comments"
    fi
    jq -c --arg u "${STUB_LOGIN:-me}" '(. + [$u]) | unique' "$d/assignees" > "$d/a.tmp" && mv "$d/a.tmp" "$d/assignees"; unlock; echo '{"number":1}' | out ;;
  "DELETE repos/o/r/issues/1/assignees") lock; jq -c --arg u "${STUB_LOGIN:-me}" 'map(select(. != $u))' "$d/assignees" > "$d/a.tmp" && mv "$d/a.tmp" "$d/assignees"
    jq -c --arg t "$(now)" --arg u "${STUB_LOGIN:-me}" '. + [{event: "unassigned", assignee: {login: $u}, created_at: $t}]' "$d/events" > "$d/e.tmp" && mv "$d/e.tmp" "$d/events"; unlock; echo '{"number":1}' | out ;;
  "GET repos/o/r/issues/1/events") cat "$d/events" | out ;;
  "GET repos/o/r/issues/1/comments") cat "$d/comments" | out ;;
  *) echo "gh stub: unexpected $method $path" >&2; exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"

# gh-optivem.sh, stubbed: `tickets -R o/r move o/r#1 inProgress|ready` sets the status the gh stub reads; STUB_MOVE_FAIL: it fails.
export OPTIVEM_GHO_SH="$tmp/gho.sh"
cat > "$OPTIVEM_GHO_SH" <<'SH'
printf '%s\n' "$*" >> "$STUB_DIR/gho.log"
[ -z "${STUB_MOVE_FAIL:-}" ] || { echo "board down" >&2; exit 1; }
case "${!#}" in ready) echo Ready > "$STUB_DIR/status" ;; *) echo 'In progress' > "$STUB_DIR/status" ;; esac
SH

reset() { rm -rf "$STUB_DIR"/* "$LOCK_GIT"; echo '[]' > "$STUB_DIR/assignees"; echo '[]' > "$STUB_DIR/labels"; echo '[]' > "$STUB_DIR/comments"
  echo '[]' > "$STUB_DIR/events"; echo 100 > "$STUB_DIR/next"; : > "$STUB_DIR/status"; }
run() { out="$(bash "$scripts/issue.sh" claim o/r#1 "$@" 2>"$tmp/err")"; rc=$?; err="$(cat "$tmp/err")"; }
verify() { out="$(bash "$scripts/issue.sh" claim o/r#1 --verify "$@" 2>"$tmp/err")"; rc=$?; err="$(cat "$tmp/err")"; }
claims() { jq '[.[] | select(.body | startswith("optivem-claim: run "))] | length' "$STUB_DIR/comments"; }
holder() { bash "$scripts/ticket-lock.sh" read o/r#1 | awk '$1 == "held" { sub(/^([^ ]+ ){6}/, ""); print }'; }
no_writes() { ! grep -q -- "-X\|-f " "$STUB_DIR/calls"; }
mine() { reset; echo '["me"]' > "$STUB_DIR/assignees"; }
ready() { : > "$STUB_DIR/status"; }   # the hand-back's move to Ready
moved() { grep -qx "tickets -R o/r move o/r#1 inProgress" "$STUB_DIR/gho.log" 2>/dev/null; }
not_moved() { [ ! -s "$STUB_DIR/gho.log" ]; }
status() { cat "$STUB_DIR/status"; }
unassigned() { [ "$(jq -c . "$STUB_DIR/assignees")" = "[]" ]; }
# A claim handed back (optivem/claude-skills#1127): out of In progress, unassigned, unlocked, and claimable again.
handed_back() {
  ok "moved to Ready (status: $(status))" "$([ "$(status)" = Ready ]; echo $?)"
  ok "unassigned, lock released" "$(unassigned && [ -z "$(holder)" ]; echo $?)"
  run --run "$1"; ok "the same run claims it again (got $rc: $err)" "$rc"
}

# The claim sets In progress itself, and --verify repairs a ticket that is not (optivem/claude-skills#1052).
case="claim sets In progress"; reset; run --run r1
ok "moved to In progress (got $rc: $err)" "$([ "$rc" = 0 ] && moved; echo $?)"
case="a refused claim moves nothing"; reset; echo '["other"]' > "$STUB_DIR/assignees"; run --run r1
ok "exit 4, not moved (got $rc: $err)" "$([ "$rc" = 4 ] && not_moved; echo $?)"
case="the move fails"; reset; STUB_MOVE_FAIL=1 run --run r1
ok "exit 1, never reported as claimed (got $rc: $out)" "$([ "$rc" = 1 ] && [ -z "$out" ]; echo $?)"
ok "says what failed and the retry (got $err)" "$([[ "$err" == *"could not set o/r#1 to In progress"*"claim o/r#1 --run r1"* ]]; echo $?)"
run --run r1; ok "the retry finishes the claim (got $rc: $err)" "$([ "$rc" = 0 ] && moved && grep -q "In progress" "$STUB_DIR/status"; echo $?)"
case="verify: held but not In progress"; reset; run --run r1; ready; : > "$STUB_DIR/gho.log"; verify --run r1
ok "exit 0, repaired (got $rc: $out)" "$([ "$rc" = 0 ] && [ "$out" = "holds o/r#1 (run r1)" ] && moved; echo $?)"
ok "says so (got $err)" "$([[ "$err" == *"was not In progress"*"set it now"* ]]; echo $?)"
case="verify: held and In progress"; : > "$STUB_DIR/gho.log"; verify --run r1
ok "exit 0, nothing moved (got $rc: $err)" "$([ "$rc" = 0 ] && not_moved && [ -z "$err" ]; echo $?)"
case="verify: the repair fails"; ready; STUB_MOVE_FAIL=1 verify --run r1
ok "exit 1, never holds (got $rc: $out $err)" "$([ "$rc" = 1 ] && [ -z "$out" ] && [[ "$err" == *"could not set o/r#1 to In progress"* ]]; echo $?)"
case="verify: not held moves nothing"; reset; verify --run r1
ok "exit 4, not moved (got $rc: $err)" "$([ "$rc" = 4 ] && not_moved; echo $?)"

case="free ticket"; reset; run --run r1
ok "exit 0 (got $rc: $err)" "$rc"; ok "assigned" "$(jq -e 'index("me")' "$STUB_DIR/assignees" >/dev/null; echo $?)"
ok "the lock names the run" "$([ "$(holder)" = r1 ]; echo $?)"; ok "no claim comment" "$([ "$(claims)" = 0 ]; echo $?)"
ok "prints claim" "$([[ "$out" == "claim o/r#1 (me, run r1)" ]]; echo $?)"

case="same run again"; run --run r1; ok "exit 0, already this run's (got $rc: $out)" "$([ "$rc" = 0 ] && [[ "$out" == *"already this run's"* ]]; echo $?)"
ok "still this run's lock" "$([ "$(holder)" = r1 ]; echo $?)"
case="assigned to the same login, another run"; run --run r2; ok "exit 4 (got $rc)" "$([ "$rc" = 4 ]; echo $?)"
ok "message says taken" "$([[ "$err" == *"is taken: assigned to me"* ]]; echo $?)"

# A retry after a claim that stopped half way (lock taken, not assigned): it assigns and checks before it says claimed.
case="same run, lock held but not assigned"; reset; bash "$scripts/ticket-lock.sh" take o/r#1 --run r1 >/dev/null; run --run r1
ok "exit 0 (got $rc: $err)" "$rc"; ok "assigned now" "$(jq -e 'index("me")' "$STUB_DIR/assignees" >/dev/null; echo $?)"
for st in "lock" "claim comment"; do
  case="this run's $st, another run's live 2.66.0 claim"; reset
  jq -nc --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '[["rX", 5], ["r1", 6]] | map({id: .[1], user: {login: "other"}, body: "optivem-claim: run \(.[0])", created_at: $t})' > "$STUB_DIR/comments"
  if [ "$st" = lock ]; then bash "$scripts/ticket-lock.sh" take o/r#1 --run r1 >/dev/null; else echo '["me"]' > "$STUB_DIR/assignees"; fi
  run --run r1; ok "exit 4, never reported as claimed (got $rc: $out $err)" "$([ "$rc" = 4 ] && [[ "$err" == *"run (rX"* || "$err" == *"rX, other"* ]]; echo $?)"
  ok "this run's lock released" "$([ -z "$(holder)" ]; echo $?)"
done

# Assigned to this account alone: only a live claim holds it (claim-rule.sh, optivem/claude-skills#1055).
# run-ticket.sh alive, stubbed: o/home#1 is live, o/home#2 closed, o/home#3 dead, o/home#4 can't be read.
cat > "$tmp/run-ticket.sh" <<'SH'
cat >/dev/null  # a reader of stdin must not eat the claim lines still to be judged
case "${!#}" in o/home#1) echo "live o/home#1 x" ;; o/home#2) echo "closed o/home#2" ;; o/home#3) echo "dead o/home#3 x" ;; *) exit 1 ;; esac
SH
export OPTIVEM_RUN_TICKET_SH="$tmp/run-ticket.sh"
case="another run holds the lock, nothing on the issue"; reset; bash "$scripts/ticket-lock.sh" take o/r#1 --run o/home#1 >/dev/null; run --run r1
ok "exit 4, names the holder (got $rc: $err)" "$([ "$rc" = 4 ] && [[ "$err" == *"claimed by another run (o/home#1, me)"* ]]; echo $?)"
ok "not assigned" "$(jq -e 'index("me") | not' "$STUB_DIR/assignees" >/dev/null; echo $?)"
case="the lock of a closed run is taken over"; reset; bash "$scripts/ticket-lock.sh" take o/r#1 --run o/home#2 >/dev/null; run --run r1
ok "exit 0 (got $rc: $err)" "$rc"; ok "the lock is this run's" "$([ "$(holder)" = r1 ]; echo $?)"
case="unclaim releases the lock"; reset; run --run r1; out="$(bash "$scripts/issue.sh" unclaim o/r#1 2>"$tmp/err")"; rc=$?
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"; ok "lock free" "$([ -z "$(holder)" ]; echo $?)"
ready; run --run r2; ok "another run claims it then (got $rc: $err)" "$rc"
# Another computer of this account took the stale lock over: the old run's hand-back leaves it (--run or OPTIVEM_RUN_ID).
unclaim() { out="$(bash "$scripts/issue.sh" unclaim o/r#1 "$@" 2>"$tmp/err")"; rc=$?; err="$(cat "$tmp/err")"; }
assigned_me() { jq -e 'index("me")' "$STUB_DIR/assignees" >/dev/null; }
for how in flag env; do
  case="unclaim by a run that lost the lock ($how)"; reset; run --run r2
  if [ "$how" = flag ]; then unclaim --run r1; else OPTIVEM_RUN_ID=r1 unclaim; fi
  ok "exit 4, names the holder (got $rc: $err)" "$([ "$rc" = 4 ] && [[ "$err" == *"r2"* ]]; echo $?)"
  ok "assignment and lock kept" "$(assigned_me && [ "$(holder)" = r2 ]; echo $?)"
done
case="unclaim by the run that holds it"; reset; run --run r1; unclaim --run r1
ok "exit 0, unassigned and released (got $rc: $err)" "$([ "$rc" = 0 ] && ! assigned_me && [ -z "$(holder)" ]; echo $?)"
case="unclaim by a run, nothing locked"; mine; unclaim --run r1
ok "exit 0, unassigned (got $rc: $err)" "$([ "$rc" = 0 ] && ! assigned_me; echo $?)"
case="the lock can't be read"; reset; STUB_LOCK_FAIL=read run --run r1
ok "exit 1, never read as free (got $rc: $err)" "$([ "$rc" = 1 ] && [[ "$err" == *"could not read the lock"* ]] && no_writes; echo $?)"
claim_of() { echo '[{"id":5,"user":{"login":"me"},"body":"optivem-claim: run '"$1"'","created_at":"'"${2:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}"'"}]' > "$STUB_DIR/comments"; }
case="own assignment, no claim"; mine; run --run r1
ok "exit 0, claimed (got $rc: $err)" "$rc"; ok "says it is this account's only" "$([[ "$err" == *"assigned to me only, with no live claim"* ]]; echo $?)"
ok "the lock names the run" "$([ "$(holder)" = r1 ]; echo $?)"
verify --run r1; ok "verify holds it (got $rc: $err)" "$rc"
case="own assignment, live claim"; mine; claim_of o/home#1; run --run r1
ok "exit 4 (got $rc: $err)" "$([ "$rc" = 4 ] && [[ "$err" == *"assigned to me, held by the claim of run o/home#1"* ]]; echo $?)"
ok "nothing written" "$([ -z "$(holder)" ] && no_writes; echo $?)"
for closed in o/home#2 o/home#3; do
  case="own assignment, claim of the run $closed (closed or dead)"; mine; claim_of "$closed"; run --run r1
  ok "exit 0, the old claim does not win (got $rc: $err)" "$rc"
  verify --run r1; ok "verify holds it past the old claim (got $rc: $err)" "$rc"
done
case="own assignment, old claim of a run that is no issue ref"; mine; claim_of rOld 2020-01-01T00:00:00Z; run --run r1
ok "exit 0 (got $rc: $err)" "$rc"; ok "named, never silent" "$([[ "$err" == *"run rOld"*"older than runStaleHours"* ]]; echo $?)"
case="own assignment, run state unreadable"; mine; claim_of o/home#4; run --run r1
ok "exit 1, an error: neither taken nor free (got $rc: $err)" "$([ "$rc" = 1 ] && [[ "$err" == *"could not read whether the run o/home#4"* ]]; echo $?)"
ok "nothing written" "$(no_writes; echo $?)"
case="own assignment, a closed run's claim then a live one"; mine
jq -nc --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '[["o/home#2", 5], ["o/home#1", 6]] | map({id: .[1], user: {login: "me"}, body: "optivem-claim: run \(.[0])", created_at: $t})' > "$STUB_DIR/comments"
run --run r1; ok "exit 4, the live claim holds it (got $rc: $err)" "$([ "$rc" = 4 ] && [[ "$err" == *"run o/home#1"* ]]; echo $?)"
case="assigned to this account and another"; reset; echo '["me","other"]' > "$STUB_DIR/assignees"; run --run r1
ok "exit 4 (got $rc)" "$([ "$rc" = 4 ] && [[ "$err" == *"assigned to me, other"* ]]; echo $?)"
case="two runs of one account race for an already assigned ticket"; mine
( bash "$scripts/issue.sh" claim o/r#1 --run a >/dev/null 2>&1; echo $? > "$tmp/rc-a" ) &
( bash "$scripts/issue.sh" claim o/r#1 --run b >/dev/null 2>&1; echo $? > "$tmp/rc-b" ) &
wait
rcs="$(cat "$tmp/rc-a" "$tmp/rc-b" | sort | tr '\n' ' ')"
ok "exactly one wins (exit codes: $rcs)" "$([ "$rcs" = "0 4 " ]; echo $?)"
ok "locked, still assigned" "$([[ "$(holder)" =~ ^[ab]$ ]] && jq -e 'index("me")' "$STUB_DIR/assignees" >/dev/null; echo $?)"
case="rival claim first, already assigned"; mine; STUB_RIVAL=rX run --run r1
ok "exit 4 (got $rc: $err)" "$([ "$rc" = 4 ] && [[ "$err" == *"claimed by another run (rX, other)"* ]]; echo $?)"

case="assigned to someone else"; reset; echo '["other"]' > "$STUB_DIR/assignees"; run --run r1
ok "exit 4 (got $rc)" "$([ "$rc" = 4 ]; echo $?)"; ok "no assignment, no lock" "$([ -z "$(holder)" ] && no_writes; echo $?)"

case="native status In progress"; reset; echo 'In progress' > "$STUB_DIR/status"; run --run r1
ok "exit 4 (got $rc)" "$([ "$rc" = 4 ]; echo $?)"; ok "says in progress" "$([[ "$err" == *"already in progress"* ]]; echo $?)"

# A stray In progress left by this run after a failed claim (optivem/claude-skills#658): its own `In run` marker only.
case="own stray marker"; reset; echo 'In progress' > "$STUB_DIR/status"
echo '[{"id":1,"user":{"login":"me"},"body":"In run o/home#9\n\nmore","created_at":"2026-01-01T00:00:00Z"}]' > "$STUB_DIR/comments"
run --run o/home#9
ok "exit 0, claimed (got $rc: $err)" "$rc"; ok "says it is this run's own marker" "$([[ "$err" == *"only this run's own marker"* ]]; echo $?)"
ok "assigned and locked" "$(jq -e 'index("me")' "$STUB_DIR/assignees" >/dev/null && [ -n "$(holder)" ]; echo $?)"
case="another run's marker"; reset; echo 'In progress' > "$STUB_DIR/status"
echo '[{"id":1,"user":{"login":"me"},"body":"In run o/home#8","created_at":"2026-01-01T00:00:00Z"}]' > "$STUB_DIR/comments"
run --run o/home#9; ok "exit 4 (got $rc)" "$([ "$rc" = 4 ]; echo $?)"
case="own marker but assigned"; reset; echo 'In progress' > "$STUB_DIR/status"; echo '["other"]' > "$STUB_DIR/assignees"
echo '[{"id":1,"user":{"login":"me"},"body":"In run o/home#9","created_at":"2026-01-01T00:00:00Z"}]' > "$STUB_DIR/comments"
run --run o/home#9; ok "exit 4 (got $rc)" "$([ "$rc" = 4 ]; echo $?)"

case="native status In review"; reset; echo 'In review' > "$STUB_DIR/status"; run --run r1
ok "exit 4 (got $rc)" "$([ "$rc" = 4 ]; echo $?)"

case="rival claim first"; reset; STUB_RIVAL=rX run --run r1
ok "exit 4 (got $rc)" "$([ "$rc" = 4 ]; echo $?)"; ok "names the winning run" "$([[ "$err" == *"claimed by another run (rX, other)"* ]]; echo $?)"
ok "own lock released" "$([ -z "$(holder)" ]; echo $?)"
ok "unassigned (the winner is another login)" "$(jq -e 'index("me") | not' "$STUB_DIR/assignees" >/dev/null; echo $?)"

case="stale claim comment"; reset
echo '[{"id":5,"user":{"login":"me"},"body":"optivem-claim: run old","created_at":"2020-01-01T00:00:00Z"}]' > "$STUB_DIR/comments"
echo '[{"event":"unassigned","assignee":{"login":"Me"},"created_at":"2020-01-02T00:00:00Z"}]' > "$STUB_DIR/events"; run --run r1
ok "a claim older than the last unassignment never wins (got $rc: $err)" "$rc"

case="a losing rival of another account took itself off"; reset; run --run r1
ok "the winner claims it (got $rc: $err)" "$rc"
jq -c '. + [{event: "unassigned", assignee: {login: "other"}, created_at: "2099-01-01T00:00:00Z"}]' "$STUB_DIR/events" > "$tmp/e" && mv "$tmp/e" "$STUB_DIR/events"
run --run r2; ok "another run of the winner's account does not get it (got $rc)" "$([ "$rc" = 4 ]; echo $?)"
verify --run r1; ok "the winner still holds it (got $rc: $err)" "$rc"

case="two concurrent claims"; reset
( bash "$scripts/issue.sh" claim o/r#1 --run a >/dev/null 2>&1; echo $? > "$tmp/rc-a" ) &
( bash "$scripts/issue.sh" claim o/r#1 --run b >/dev/null 2>&1; echo $? > "$tmp/rc-b" ) &
wait
rcs="$(cat "$tmp/rc-a" "$tmp/rc-b" | sort | tr '\n' ' ')"
ok "exactly one wins (exit codes: $rcs)" "$([ "$rcs" = "0 4 " ]; echo $?)"
ok "still assigned to the winner's login" "$(jq -e 'index("me")' "$STUB_DIR/assignees" >/dev/null; echo $?)"
ok "one holds the lock" "$([[ "$(holder)" =~ ^[ab]$ ]]; echo $?)"

# A pipeline Bug (github-actions[bot] with the marker) the filer assigned to the repo owner (optivem/claude-skills#636).
pbug() { reset; echo 'github-actions[bot]' > "$STUB_DIR/author"; printf 'Pipeline red\n<!-- pipeline-bug state=open -->\n' > "$STUB_DIR/body"
  echo '["owner"]' > "$STUB_DIR/assignees"
  echo '[{"event":"assigned","assignee":{"login":"owner"},"actor":{"login":"'"$1"'"},"created_at":"2020-01-01T00:00:00Z"}]' > "$STUB_DIR/events"; }
case="pipeline Bug assigned by its filer"; pbug 'github-actions[bot]'; run --run r1
ok "exit 0, counts as unclaimed (got $rc: $err)" "$rc"
ok "assigned to this login too" "$(jq -e 'index("me")' "$STUB_DIR/assignees" >/dev/null; echo $?)"
ok "the lock names the run" "$([ "$(holder)" = r1 ]; echo $?)"

case="pipeline Bug assigned by a person"; pbug owner; run --run r1
ok "exit 4 (got $rc)" "$([ "$rc" = 4 ] && [[ "$err" == *"assigned to owner"* ]]; echo $?)"

case="pipeline Bug assigned by its filer, then by a person"; pbug 'github-actions[bot]'
jq -c '. + [{event: "assigned", assignee: {login: "owner"}, actor: {login: "owner"}, created_at: "2020-01-03T00:00:00Z"}]' "$STUB_DIR/events" > "$tmp/e" && mv "$tmp/e" "$STUB_DIR/events"; run --run r1
ok "exit 4: the latest assignment is a person's (got $rc)" "$([ "$rc" = 4 ]; echo $?)"

case="pipeline Bug assigned by its filer, live claim by another run"; pbug 'github-actions[bot]'
echo '[{"id":5,"user":{"login":"other"},"body":"optivem-claim: run rX","created_at":"2020-01-02T00:00:00Z"}]' > "$STUB_DIR/comments"; run --run r1
ok "exit 4 (got $rc)" "$([ "$rc" = 4 ]; echo $?)"

case="pipeline Bug assigned by its filer, in progress"; pbug 'github-actions[bot]'; echo 'In progress' > "$STUB_DIR/status"; run --run r1
ok "exit 4 (got $rc)" "$([ "$rc" = 4 ]; echo $?)"

case="bot issue without the marker, assigned by the bot"; pbug 'github-actions[bot]'; echo 'no marker' > "$STUB_DIR/body"; run --run r1
ok "exit 4: not a pipeline Bug (got $rc)" "$([ "$rc" = 4 ]; echo $?)"

# claim --verify (optivem/claude-skills#832): the re-check right before a ticket's work starts, read-only.
case="verify: two runs race for one ticket"; reset
( bash "$scripts/issue.sh" claim o/r#1 --run a >/dev/null 2>&1 ) &
( bash "$scripts/issue.sh" claim o/r#1 --run b >/dev/null 2>&1 ) &
wait
verify --run a; rca=$rc; verify --run b; rcb=$rc
rcs="$(printf '%s\n' "$rca" "$rcb" | sort | tr '\n' ' ')"
ok "only one run may start it (verify exit codes: $rcs)" "$([ "$rcs" = "0 4 " ]; echo $?)"
case="verify: this run holds it"; reset; run --run r1; verify --run r1
ok "exit 0, holds (got $rc: $out $err)" "$([ "$rc" = 0 ] && [ "$out" = "holds o/r#1 (run r1)" ]; echo $?)"
calls_before="$(grep -c . "$STUB_DIR/calls")"; verify --run r1
ok "writes the lock only" "$(! tail -n +"$((calls_before + 1))" "$STUB_DIR/calls" | grep -- "-X\|-f " | grep -qv /git/; echo $?)"
case="verify: a 2.66.0 claim by this run, no lock yet"; reset
echo '[{"id":5,"user":{"login":"me"},"body":"optivem-claim: run r1","created_at":"'"$(date -u +%Y-%m-%dT%H:%M:%SZ)"'"}]' > "$STUB_DIR/comments"
verify --run r1; ok "holds it, and locks it now (got $rc: $err)" "$([ "$rc" = 0 ] && [ "$(holder)" = r1 ]; echo $?)"
case="verify: another session claimed it first"; reset
at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo '[{"id":5,"user":{"login":"other"},"body":"optivem-claim: run rX","created_at":"'"$at"'"}]' > "$STUB_DIR/comments"
echo '["other"]' > "$STUB_DIR/assignees"; verify --run r1
ok "exit 4, claimed by who at when (got $rc: $err)" "$([ "$rc" = 4 ] && [[ "$err" == *"claimed by other (run rX) at $at"* ]]; echo $?)"
case="verify: another person assigned after the claim"; reset; run --run r1; echo '["me","other"]' > "$STUB_DIR/assignees"; verify --run r1
ok "exit 4 (got $rc: $err)" "$([ "$rc" = 4 ] && [[ "$err" == *"claimed by other"* ]]; echo $?)"
ok "another holds it: not moved" "$([ "$(status)" = "In progress" ]; echo $?)"
ok "the skipped ticket's lock is released" "$([ -z "$(holder)" ]; echo $?)"
case="verify: a 2.66.0 claim against this run's lock"; reset; run --run r1
echo '[{"id":5,"user":{"login":"other"},"body":"optivem-claim: run rX","created_at":"'"$(date -u +%Y-%m-%dT%H:%M:%SZ)"'"}]' > "$STUB_DIR/comments"
verify --run r1; ok "exit 4, lock released (got $rc: $err)" "$([ "$rc" = 4 ] && [ -z "$(holder)" ]; echo $?)"
ok "another run holds it: not moved" "$([ "$(status)" = "In progress" ]; echo $?)"
case="verify: a later In run marker of another run"; reset; run --run o/home#9
jq -c '. + [{id: 900, user: {login: "me"}, body: "In run o/home#8", created_at: "2999-01-01T00:00:00Z"}]' "$STUB_DIR/comments" > "$tmp/c" && mv "$tmp/c" "$STUB_DIR/comments"
verify --run o/home#9; ok "exit 4, names the other run (got $rc: $err)" "$([ "$rc" = 4 ] && [[ "$err" == *"claimed by run o/home#8 at 2999-01-01T00:00:00Z"* ]]; echo $?)"
ok "lock released" "$([ -z "$(holder)" ]; echo $?)"
case="verify: this run's own In run marker"; reset; run --run o/home#9
jq -c '. + [{id: 900, user: {login: "me"}, body: "In run o/home#9", created_at: "2999-01-01T00:00:00Z"}]' "$STUB_DIR/comments" > "$tmp/c" && mv "$tmp/c" "$STUB_DIR/comments"
verify --run o/home#9; ok "exit 0 (got $rc: $err)" "$rc"
case="verify: never claimed"; reset; verify --run r1; ok "exit 4 (got $rc)" "$([ "$rc" = 4 ] && [[ "$err" == *"never claimed by this run"*"no live claim by run r1"* ]]; echo $?)"
# optivem/claude-skills#887: a later-wave ticket whose lane starts after the first batch is claimed, then worked.
case="verify: later-wave ticket, claim missed"; reset; verify --run o/home#9
ok "exit 4, says never claimed by this run (got $rc: $err)" "$([ "$rc" = 4 ] && [[ "$err" == *"never claimed by this run"* ]]; echo $?)"
case="verify: later-wave ticket claimed as its lane starts"; run --run o/home#9
ok "claimed (got $rc: $err)" "$rc"
verify --run o/home#9; ok "worked, never skipped (got $rc: $err)" "$([ "$rc" = 0 ] && [ "$out" = "holds o/r#1 (run o/home#9)" ]; echo $?)"
case="verify: another session's uncommitted diff names it"; reset; run --run r1
git init -q "$tmp/clone" && git -C "$tmp/clone" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
echo "work on o/r#1" > "$tmp/clone/notes.md"; git -C "$tmp/clone" -c core.autocrlf=false add notes.md
verify --run r1 -C "$tmp/clone"; ok "exit 4 (got $rc: $err)" "$([ "$rc" = 4 ] && [[ "$err" == *"claimed by another session at "* ]]; echo $?)"
handed_back r1
# optivem/claude-skills#858: the diff of this run's own lane workers (the clone's owner marker is this run's) is no claim.
case="verify: this run's own uncommitted diff"
bash "$scripts/claimed.sh" --own "implement run r1" -C "$tmp/clone" >/dev/null
verify --run r1 -C "$tmp/clone"; ok "owner marker of this run: exit 0 (got $rc: $err)" "$rc"
bash "$scripts/claimed.sh" --release "implement run r1" -C "$tmp/clone" >/dev/null
bash "$scripts/claimed.sh" --own "my session" -C "$tmp/clone" >/dev/null
OPTIVEM_OWNER="my session" verify --run r1 -C "$tmp/clone"; ok "owner marker is OPTIVEM_OWNER: exit 0 (got $rc: $err)" "$rc"
bash "$scripts/claimed.sh" --release "my session" -C "$tmp/clone" >/dev/null
bash "$scripts/claimed.sh" --own "implement run r2" -C "$tmp/clone" >/dev/null
verify --run r1 -C "$tmp/clone"; ok "owner marker of another run: exit 4 (got $rc: $err)" "$([ "$rc" = 4 ] && [[ "$err" == *"claimed by another session at "* ]]; echo $?)"
bash "$scripts/claimed.sh" --release "implement run r2" -C "$tmp/clone" >/dev/null
case="verify: own diff, but another run's claim holds it"; reset
printf '[{"id":5,"body":"optivem-claim: run rX","created_at":"%s","user":{"login":"other"}}]\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$STUB_DIR/comments"
bash "$scripts/claimed.sh" --own "implement run r1" -C "$tmp/clone" >/dev/null
verify --run r1 -C "$tmp/clone"; ok "exit 4, names the other run (got $rc: $err)" "$([ "$rc" = 4 ] && [[ "$err" == *"run rX"* ]]; echo $?)"
case="verify: own diff, but another run's later In run marker"; reset; run --run r1
jq '. + [{"id":99,"body":"In run o/home#8","created_at":"2999-01-01T00:00:00Z","user":{"login":"me"}}]' "$STUB_DIR/comments" > "$tmp/c" && mv "$tmp/c" "$STUB_DIR/comments"
verify --run r1 -C "$tmp/clone"; ok "exit 4, names the other run (got $rc: $err)" "$([ "$rc" = 4 ] && [[ "$err" == *"claimed by run o/home#8"* ]]; echo $?)"
bash "$scripts/claimed.sh" --release "implement run r1" -C "$tmp/clone" >/dev/null
rm -f "$tmp/clone/notes.md"; git -C "$tmp/clone" rm -q --cached notes.md
# optivem/claude-skills#1127: a lane clone (lane-clone.sh's marker) of this run holds its own workers' files.
echo "work on o/r#1" > "$tmp/clone/notes.md"; git -C "$tmp/clone" -c core.autocrlf=false add notes.md
lane_of() { printf 'path\t%s\nrun\t%s\nheartbeat\t1\n' "$tmp/clone" "$1" > "$tmp/clone/.git/optivem-lane"; }
case="verify: uncommitted files in this run's lane clone"; reset; run --run o/home#9; lane_of o/home#9; : > "$STUB_DIR/gho.log"
verify --run o/home#9 -C "$tmp/clone"; ok "exit 0 (got $rc: $err)" "$([ "$rc" = 0 ] && [ "$out" = "holds o/r#1 (run o/home#9)" ]; echo $?)"
ok "the claim is kept" "$(not_moved && [ "$(holder)" = o/home#9 ] && ! unassigned; echo $?)"
for who in "another run's lane clone:o/home#90" "a lane clone whose run cannot be read:"; do
  case="verify: uncommitted files in ${who%%:*}"; reset; run --run r1; lane_of "${who#*:}"
  verify --run r1 -C "$tmp/clone"; ok "exit 4 (got $rc: $err)" "$([ "$rc" = 4 ] && [[ "$err" == *"claimed by another session at "* ]]; echo $?)"
  handed_back r1
done
rm -f "$tmp/clone/.git/optivem-lane"
case="verify: hand-back, the move fails"; reset; run --run r1; STUB_MOVE_FAIL=1 verify --run r1 -C "$tmp/clone"
ok "exit 4, names the failed move (got $rc: $err)" "$([ "$rc" = 4 ] && [[ "$err" == *"could not move o/r#1 to Ready"* ]]; echo $?)"
ok "still assigned, lock released" "$(! unassigned && [ -z "$(holder)" ]; echo $?)"
case="verify: hand-back of a ticket that is not In progress"; reset; run --run r1; echo 'In review' > "$STUB_DIR/status"; : > "$STUB_DIR/gho.log"
verify --run r1 -C "$tmp/clone"; ok "exit 4, status kept (got $rc: $err)" "$([ "$rc" = 4 ] && not_moved && unassigned; echo $?)"
# Another run takes the lock after verify read it: the ticket is its own by then.
cat > "$tmp/lock.sh" <<SH
[ "\$1" != renew ] || { echo "held by another run" >&2; exit 4; }
exec bash "$scripts/ticket-lock.sh" "\$@"
SH
case="verify: hand-back, another run holds the lock by then"; reset; run --run r1; : > "$STUB_DIR/gho.log"
OPTIVEM_TICKET_LOCK_SH="$tmp/lock.sh" verify --run r1 -C "$tmp/clone"
ok "exit 4, nothing moved (got $rc: $err)" "$([ "$rc" = 4 ] && not_moved && ! unassigned; echo $?)"
rm -f "$tmp/clone/notes.md"; git -C "$tmp/clone" rm -q --cached notes.md
case="verify: clean clone"; reset; run --run r1; verify --run r1 -C "$tmp/clone"; ok "clean clone: exit 0 (got $rc: $err)" "$rc"
case="verify: no run id"; reset; OPTIVEM_RUN_ID="" verify; ok "exit 2 (got $rc)" "$([ "$rc" = 2 ]; echo $?)"

case="bad flag"; reset; run --nope; ok "exit 2 (got $rc)" "$([ "$rc" = 2 ]; echo $?)"

printf 'issue-claim: %d passed, %d failed\n' "$pass" "$fail"; [ "$fail" -eq 0 ]
