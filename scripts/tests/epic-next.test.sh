#!/usr/bin/env bash
# Tests for scripts/epic-next.sh (optivem/claude-skills#939): the one next command for an epic, with expand-parent.sh,
# prework.sh and comments.sh stubbed beside a copy of the script. Ready work names implement on the epic; unrefined or
# stuck sub-issues and needs-refining root blockers name refine with their refs; a human or live-check sub-issue with a
# hand-off comment and no open blocker names `continue <ref>`, one still blocked or with no hand-off names unblock; only
# deferred work (or a deferred root blocker) names triage; a release wait names implement --after-release; work only
# in other hands prints a wait line; a hand-off is read past the outside-accounts line; no open sub-issue prints done; a failed read exits 1 with nothing on stdout. No network.
# Run: bash scripts/tests/epic-next.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
eq() { if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  want: $2"; echo "  got:  $3"; fi; }
d="$tmp/s"; mkdir -p "$d"
cp "$scripts/epic-next.sh" "$scripts/lib.sh" "$d/"
export STUB="$tmp/stub"
# expand-parent.sh prints $STUB/expand (exit $STUB/expand.rc, default 0); prework.sh prints $STUB/prework; comments.sh
# <ref> prints $STUB/c-<N> (none: no comment).
cat > "$d/expand-parent.sh" <<'SH'
#!/usr/bin/env bash
cat "$STUB/expand" 2>/dev/null; exit "$(cat "$STUB/expand.rc" 2>/dev/null || echo 0)"
SH
cat > "$d/prework.sh" <<'SH'
#!/usr/bin/env bash
cat "$STUB/prework"
SH
cat > "$d/comments.sh" <<'SH'
#!/usr/bin/env bash
f="$STUB/c-${1##*#}"; [ -f "$f" ] && cat "$f"; exit 0
SH
E=o/r#1
pw() { # <N> <labels json> <refined> <blocked_kind>
  printf '{"ref":"o/r#%s","state":"open","labels":%s,"refined":%s,"blocked_kind":"%s"}\n' "$1" "$2" "$3" "$4"
}
setup() { rm -rf "$STUB"; mkdir -p "$STUB"; }
run() { bash "$d/epic-next.sh" "$E" 2>"$tmp/err"; }

setup; printf 'o/r#8\n' > "$STUB/expand"
pw 8 '["pending-verification"]' true none > "$STUB/prework"
eq "only a ticket waiting for its reporter: no work is named (optivem/claude-skills#960)" "wait o/r#1: o/r#8 waits for its reporter" "$(run)"

# In review is coded and waiting, never ready work (optivem/claude-skills#1103).
rv() { pw "$@" | sed 's/}$/,"status":"In review"}/'; }
held() { pw "$1" '[]' true outside-wait | sed "s|}$|,\"blocker_kinds\":[{\"ref\":\"o/r#$2\",\"kind\":\"outside-wait\"}]}|"; }
W='In review (waits outside the run)'
setup; printf 'o/r#2\no/r#3\n' > "$STUB/expand"
{ rv 2 '[]' true none; held 3 2; } > "$STUB/prework"
eq "In review and a sub-issue blocked by it: both waits" "wait o/r#1: o/r#2 $W, o/r#3 blocked by o/r#2 (In review)" "$(run)"

setup; printf 'root o/r#9 outside-wait frees=1 P2 2026-12-01 blocks=o/r#4 via=- t\no/r#4\n' > "$STUB/expand"
held 4 9 > "$STUB/prework"
eq "outside-wait root: named as a wait" "wait o/r#1: o/r#4 blocked by o/r#9 (In review), o/r#9 blocker $W" "$(run)"

setup; printf 'o/r#2\no/r#3\n' > "$STUB/expand"
{ rv 2 '[]' true none; pw 3 '[]' true none; } > "$STUB/prework"
eq "work that can be done comes before a wait" "Next: /clear, then /optivem:implement o/r#1" "$(run)"

setup; printf 'o/r#2\no/r#3\n' > "$STUB/expand"
{ pw 2 '[]' true none; pw 3 '[]' false none; } > "$STUB/prework"
eq "ready sub-issue: implement the epic" "Next: /clear, then /optivem:implement o/r#1" "$(run)"

setup; printf 'root o/r#9 queue-wait frees=1 P2 2026-12-01 blocks=o/r#2 via=- t\no/r#2\n' > "$STUB/expand"
pw 2 '[]' true queue-wait > "$STUB/prework"
eq "queue-wait root: implement the epic" "Next: /clear, then /optivem:implement o/r#1" "$(run)"

setup; printf 'root o/r#9 needs-refining frees=1 P2 2026-12-01 blocks=o/r#4 via=- t\no/r#2\no/r#3\no/r#4\n' > "$STUB/expand"
{ pw 2 '[]' false none; pw 3 '["stuck"]' true none; pw 4 '[]' true needs-refining; } > "$STUB/prework"
eq "unrefined, stuck and needs-refining root: refine them" "Next: /clear, then /optivem:refine o/r#2 o/r#3 o/r#9" "$(run)"

setup; printf 'o/r#5\n' > "$STUB/expand"
pw 5 '["live-check"]' true none > "$STUB/prework"
echo '{"user":"me","body":"Hand-off: continue at step 3 in a fresh session"}' > "$STUB/c-5"
eq "trial with hand-off, blockers closed: continue it" "Next: /clear, then continue o/r#5" "$(run)"

setup; printf 'o/r#5\no/r#6\n' > "$STUB/expand"
{ pw 5 '["live-check"]' true queue-wait; pw 6 '[]' true none; } > "$STUB/prework"
echo '{"user":"me","body":"Hand-off: continue at step 3"}' > "$STUB/c-5"
eq "trial still waiting on ready work: implement first" "Next: /clear, then /optivem:implement o/r#1" "$(run)"

setup; printf 'o/r#5\no/r#7\n' > "$STUB/expand"
{ pw 5 '["human"]' true none; pw 7 '["decision"]' true none; } > "$STUB/prework"
echo '{"user":"me","body":"Started the check."}' > "$STUB/c-5"
eq "a decision comes to refine before human work" "Next: /clear, then /optivem:refine o/r#7" "$(run)"

setup; printf 'o/r#5\n' > "$STUB/expand"
pw 5 '["human"]' true none > "$STUB/prework"
echo '{"user":"me","body":"Started the check."}' > "$STUB/c-5"
eq "human work with no hand-off: unblock" "Next: /clear, then /optivem:unblock o/r#5" "$(run)"

setup; printf 'root o/r#9 needs-you frees=1 P2 2026-12-01 blocks=o/r#4 via=- t\no/r#4\n' > "$STUB/expand"
{ pw 4 '[]' true needs-you; pw 9 '["human"]' true none; } > "$STUB/prework"
eq "human root blocker: unblock" "Next: /clear, then /optivem:unblock o/r#9" "$(run)"

setup; printf 'root o/r#9 needs-you frees=1 P2 2026-12-01 blocks=o/r#4 via=- t\no/r#4\n' > "$STUB/expand"
{ pw 4 '[]' true needs-you; pw 9 '["decision"]' true none; } > "$STUB/prework"
eq "decision root blocker: refine" "Next: /clear, then /optivem:refine o/r#9" "$(run)"

setup; printf 'o/r#8\n' > "$STUB/expand"
pw 8 '["deferred"]' true none > "$STUB/prework"
eq "only deferred work: triage" "Next: /clear, then /optivem:triage o/r#8" "$(run)"

setup; printf 'o/r#1\n' > "$STUB/expand"
eq "no open sub-issue: done" "done o/r#1: no open sub-issue" "$(run)"

setup; echo 1 > "$STUB/expand.rc"
got="$(run)"; rc=$?
eq "failed read: nothing on stdout" "" "$got"
eq "failed read: exit 1" "1" "$rc"

setup; printf 'o/r#2\n' > "$STUB/expand"; echo '{"ref":"o/r#2","error":"timed out"}' > "$STUB/prework"
got="$(run)"; rc=$?
eq "prework error line: exit 1" "1:" "$rc:$got"

setup; printf 'o/r#5\n' > "$STUB/expand"
pw 5 '["human"]' true none > "$STUB/prework"
printf '{"user":"me","body":"Hand-off: continue in a fresh session"}\n2 comments from outside accounts left out\n' > "$STUB/c-5"
eq "hand-off read past the outside-accounts line" "Next: /clear, then continue o/r#5" "$(run)"

setup; printf 'o/r#5\n' > "$STUB/expand"
pw 5 '["live-check"]' true live-check > "$STUB/prework"
echo '{"user":"me","body":"Hand-off: continue at step 3"}' > "$STUB/c-5"
eq "hand check with an open blocker: not continued yet" "Next: /clear, then /optivem:unblock o/r#5" "$(run)"

setup; printf 'o/r#2\no/r#3\n' > "$STUB/expand"
{ printf '{"ref":"o/r#2","state":"open","labels":[],"refined":true,"blocked_kind":"none","not_before":{"verdict":"waiting"}}\n'
  printf '{"ref":"o/r#3","state":"open","labels":[],"refined":true,"blocked_kind":"none","assignees":["bob"],"stale_claim":null}\n'; } > "$STUB/prework"
eq "waiting on a release: implement --after-release" "Next: /clear, then /optivem:implement --after-release o/r#2" "$(run)"

setup; printf 'o/r#3\no/r#4\n' > "$STUB/expand"
{ printf '{"ref":"o/r#3","state":"open","labels":[],"refined":true,"blocked_kind":"none","assignees":["bob"],"stale_claim":null}\n'
  printf '{"ref":"o/r#4","state":"open","labels":[],"refined":true,"blocked_kind":"none","autonomous":"handled by gh optivem orchestrate (ATDD repo): a story/bug"}\n'; } > "$STUB/prework"
eq "only work in other hands: wait line, no command" "wait o/r#1: o/r#3 assigned to bob, o/r#4 handled by gh optivem orchestrate" "$(run)"

setup; printf 'root o/r#9 parked frees=1 P2 2026-12-01 blocks=o/r#2 via=- t\no/r#2\n' > "$STUB/expand"
pw 2 '[]' true parked > "$STUB/prework"
eq "deferred root blocker: triage it" "Next: /clear, then /optivem:triage o/r#9" "$(run)"

setup; printf 'o/r#5\n' > "$STUB/expand"
pw 5 '["live-check"]' true none > "$STUB/prework"
echo '3 comments from outside accounts left out' > "$STUB/c-5"
eq "hand check with no kept comment: unblock, not an error" "Next: /clear, then /optivem:unblock o/r#5" "$(run)"

setup; printf 'o/r#5\n' > "$STUB/expand"
printf '{"ref":"o/r#5","state":"open","labels":["live-check"],"refined":true,"blocked_kind":"none","assignees":["me"],"stale_claim":null}\n' > "$STUB/prework"
echo '{"user":"me","body":"Hand-off: continue at step 3"}' > "$STUB/c-5"
eq "own assigned hand check still continued" "Next: /clear, then continue o/r#5" "$(run)"


# Assigned to this account alone with no live claim (claim-rule.sh, optivem/claude-skills#1055): holds nothing.
setup; printf 'o/r#3\n' > "$STUB/expand"
printf '{"ref":"o/r#3","state":"open","labels":[],"refined":true,"blocked_kind":"none","assignees":["me"],"own_free":true,"stale_claim":null}\n' > "$STUB/prework"
eq "own_free assignment is ready work, never a wait line" "" "$(run | grep '^wait ' || true)"
eq "own_free assignment: implement it" 1 "$(run | grep -c 'optivem:implement')"
echo "epic-next: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
