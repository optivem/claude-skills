#!/usr/bin/env bash
# Tests for scripts/next-refine.sh (optivem/claude-skills#367) with gh-optivem.sh and priority.sh stubbed
# (OPTIVEM_GHO_SH, OPTIVEM_PRIORITY_SH): workable only, priority then oldest, the --top and refineLimit cut, the
# priority fallback on board exit 5, a failing script is an error, and the first pass that drops split parents and
# blocked tickets (transitively) before the cut, with gh stubbed on PATH (optivem/claude-skills#437). No network. Run: bash scripts/tests/next-refine.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export LOCK_GIT="$tmp/locks.git" LOCK_STUB="$(cd "$(dirname "$0")" && pwd)/ticket-lock-stub.sh"
pass=0; fail=0
tab=$'\t'
export HOME="$tmp/home"; mkdir -p "$HOME"
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export OPTIVEM_GHO_SH="$tmp/bin/gho.sh" OPTIVEM_PRIORITY_SH="$tmp/bin/priority.sh"

cat > "$OPTIVEM_GHO_SH" <<'SH'
#!/usr/bin/env bash
[ "${1:-}" = tickets ] || exit 9; shift
[ "${1:-}" = -C ] && shift 2
if [ "$*" = "list ready" ]; then [ -z "${STUB_READY_RC:-}" ] || exit "$STUB_READY_RC"; cat "$STUB_DIR/ready.txt" 2>/dev/null; exit 0; fi
[ -z "${STUB_BOARD_RC:-}" ] || exit "$STUB_BOARD_RC"
echo "$*" > "$STUB_DIR/board.args"
cat "$STUB_DIR/board.jsonl"
SH
cat > "$OPTIVEM_PRIORITY_SH" <<'SH'
#!/usr/bin/env bash
[ -z "${STUB_PRIORITY_RC:-}" ] || exit "$STUB_PRIORITY_RC"
if [ "${3:-}" = open-list ] && [ "${4:-}" = --body ]; then echo "$*" > "$STUB_DIR/openlist.args"; cp "$STUB_DIR/open-list.jsonl" "$6"; [ ! -f "$STUB_DIR/counts" ] || cp "$STUB_DIR/counts" "$OPTIVEM_COUNTS_OUT"; echo "stub: summary"; exit 0; fi
cat "$STUB_DIR/open-list.jsonl"
SH
cat > "$tmp/bin/fingerprints.sh" <<'SH'
#!/usr/bin/env bash
[ ! -f "$STUB_DIR/fp-fail" ] || exit 1
cat "$STUB_DIR/unchanged.jsonl" 2>/dev/null
exit 0
SH
export OPTIVEM_FINGERPRINTS_SH="$tmp/bin/fingerprints.sh"
# gh stub: `api repos/<r>/issues/<N>` prints "<open sub-issues> <open blockers>" from $STUB_DIR/issue-<N> (default
# "0 0"); `api --paginate repos/<r>/issues/<N>/dependencies/blocked_by` prints $STUB_DIR/blockers-<N> (one ref per line,
# as the real --jq filter does); $STUB_DIR/gh-fail makes every call fail.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in *"/git/"*) exec bash "$LOCK_STUB" "$@" ;; esac   # ticket locks (#1084)
[ ! -f "$STUB_DIR/gh-fail" ] || { echo "stub: failed" >&2; exit 1; }
for a in "$@"; do
  case "$a" in
    repos/*/issues/*/dependencies/blocked_by) n="${a%/dependencies/blocked_by}"; n="${n##*/}"; cat "$STUB_DIR/blockers-$n" 2>/dev/null; exit 0 ;;
    repos/*/issues/*) n="${a##*/}"; if [ -f "$STUB_DIR/issue-$n" ]; then cat "$STUB_DIR/issue-$n"; else echo "0 0"; fi; exit 0 ;;
  esac
done
exit 1
SH
chmod +x "$OPTIVEM_GHO_SH" "$OPTIVEM_PRIORITY_SH" "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH"

repo="$tmp/repo"; mkdir -p "$repo/.claude"
git -C "$repo" init -q; git -C "$repo" remote add origin https://github.com/o/r.git

# Board order is not the sort order: #1 P2 old, #2 P0 new, #3 P1 not workable, #4 P0 old, #5 none-label P2 newer, #6 P1.
cat > "$STUB_DIR/board.jsonl" <<'J'
{"number":1,"title":"one","priority":"P2","created_at":"2026-01-01T00:00:00Z","ref":"o/r#1","workable":true}
{"number":2,"title":"two","priority":"P0","created_at":"2026-03-01T00:00:00Z","ref":"o/r#2","workable":true}
{"number":3,"title":"three","priority":"P1","created_at":"2026-01-01T00:00:00Z","ref":"o/r#3","workable":false}
{"number":4,"title":"four","priority":"P0","created_at":"2026-02-01T00:00:00Z","ref":"o/r#4","workable":true}
{"number":5,"title":"five","priority":"P2","created_at":"2026-02-01T00:00:00Z","ref":"o/r#5","workable":true}
{"number":6,"title":"six","priority":"P1","created_at":"2026-01-01T00:00:00Z","ref":"o/r#6","workable":true}
{"number":10,"title":"Refine run","priority":"P0","created_at":"2025-01-01T00:00:00Z","ref":"o/r#10","workable":true,"labels":["Run"]}
J
cat > "$STUB_DIR/open-list.jsonl" <<'J'
{"number":7,"title":"seven","priority":"P1","created_at":"2026-01-01T00:00:00Z","workable":true}
{"number":8,"title":"eight","priority":"P0","created_at":"2026-01-01T00:00:00Z","workable":true}
{"number":9,"title":"nine","priority":"P0","created_at":"2026-01-01T00:00:00Z","workable":false}
J

want() {  # $1 description, $2 expected output (printf %b)
  local exp; exp="$(printf '%b' "$2")"
  if [ "$out" = "$exp" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n--- got\n%s\n--- want\n%s\n' "$1" "$out" "$exp"; fi
}
run() { out="$(bash "$scripts/next-refine.sh" -C "$repo" "$@" 2>"$tmp/err")"; rc=$?; }
rc_is() { if [ "$rc" -eq "$1" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s: exit %s, want %s (%s)\n' "$2" "$rc" "$1" "$(cat "$tmp/err")"; fi; }

all="o/r#4${tab}P0${tab}four\no/r#2${tab}P0${tab}two\no/r#6${tab}P1${tab}six\no/r#1${tab}P2${tab}one\no/r#5${tab}P2${tab}five"
run; rc_is 0 "no limit"; want "workable only, priority then oldest, all" "$all"
grep -qx "list intake --json" "$STUB_DIR/board.args" && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: reads list intake --json (no-status items), got: $(cat "$STUB_DIR/board.args")"; }
run --top 2; rc_is 0 "--top"; want "--top 2 cuts" "o/r#4${tab}P0${tab}four\no/r#2${tab}P0${tab}two"
echo '{"refineLimit": 3}' > "$repo/.claude/optivem.json"
run; rc_is 0 "refineLimit"; want "refineLimit 3 cuts" "o/r#4${tab}P0${tab}four\no/r#2${tab}P0${tab}two\no/r#6${tab}P1${tab}six"
run --top 1; want "--top overrides refineLimit" "o/r#4${tab}P0${tab}four"
rm "$repo/.claude/optivem.json"
# The tickets list's order (optivem/claude-skills#805): #5 (P2, in the in-flight epic) took the epic place of #2 (P0, another
# epic); the tickets outside any epic (#4, #6, #1) keep their priority places.
cp "$STUB_DIR/board.jsonl" "$tmp/board.keep"
jq -c --argjson o '{"4":1,"5":2,"6":3,"1":4,"2":5,"3":6,"10":7}' '. + {order: $o["\(.number)"]}' "$tmp/board.keep" | tr -d '\r' > "$STUB_DIR/board.jsonl"
run; rc_is 0 "board order"
want "board order: the in-flight epic's sub-issue before another epic's, the others by priority" "o/r#4${tab}P0${tab}four\no/r#5${tab}P2${tab}five\no/r#6${tab}P1${tab}six\no/r#1${tab}P2${tab}one\no/r#2${tab}P0${tab}two"
cp "$tmp/board.keep" "$STUB_DIR/board.jsonl"
for rcb in 5; do
  STUB_BOARD_RC=$rcb run; rc_is 0 "board exit $rcb falls back"
  want "board exit $rcb: open-list, ref from the origin" "o/r#8${tab}P0${tab}eight\no/r#7${tab}P1${tab}seven"
done
STUB_BOARD_RC=1 run; rc_is 1 "board error"
STUB_BOARD_RC=5 STUB_PRIORITY_RC=1 run; rc_is 1 "fallback error"
run --top 0; rc_is 2 "--top 0"
run --top x; rc_is 2 "--top x"
# First pass: #2 is a split parent, #6 is blocked by an open issue outside the run, #1 by #6 (itself dropped), #5 by #4
# (a candidate that stays), so #5 is kept.
echo "2 0" > "$STUB_DIR/issue-2"
echo "0 1" > "$STUB_DIR/issue-6"; echo "o/x#99" > "$STUB_DIR/blockers-6"
echo "0 1" > "$STUB_DIR/issue-1"; echo "o/r#6" > "$STUB_DIR/blockers-1"
echo "0 1" > "$STUB_DIR/issue-5"; echo "o/r#4" > "$STUB_DIR/blockers-5"
run; rc_is 0 "first pass"; want "split parents and blocked tickets dropped" "o/r#4${tab}P0${tab}four
o/r#5${tab}P2${tab}five"
# The counts of the one list read (OPTIVEM_COUNTS_OUT, optivem/claude-skills#1136) give the same result: a ticket with a
# count and no blocker is not read (its own read would say 9 blockers here), one without a count is.
mv "$STUB_DIR/issue-2" "$STUB_DIR/issue-2.keep"; echo "0 9" > "$STUB_DIR/issue-4"
printf '1 0 1\n2 2 0\n4 0 0\n5 0 1\n' > "$STUB_DIR/counts"
run; rc_is 0 "counts from the list"; want "counts from the list: the same tickets dropped" "o/r#4${tab}P0${tab}four
o/r#5${tab}P2${tab}five"
mv "$STUB_DIR/issue-2.keep" "$STUB_DIR/issue-2"; rm -f "$STUB_DIR/counts" "$STUB_DIR/issue-4"
run --top 1; want "the cut comes after the drop" "o/r#4${tab}P0${tab}four"
run --with-skipped; rc_is 0 "--with-skipped"
want "--with-skipped lists the dropped ones with the reason" "o/r#4${tab}P0${tab}four
o/r#5${tab}P2${tab}five
o/r#2${tab}P0${tab}two${tab}skipped: split parent (2 open sub-issues)
o/r#6${tab}P1${tab}six${tab}skipped: blocked by o/x#99
o/r#1${tab}P2${tab}one${tab}skipped: blocked by o/r#6, itself skipped"
# Chains (optivem/claude-skills#736): an open blocker that is Ready or In progress does not block; a decision, spike or
# human blocker, an unready one and one in a repo outside the run still do.
printf 'o/r#50\tTodo\t\n' > "$STUB_DIR/blockers-5"
run; want "a Ready blocker chains" "o/r#4${tab}P0${tab}four
o/r#5${tab}P2${tab}five"
printf 'o/r#50\tIn progress\tbug\n' > "$STUB_DIR/blockers-6"
run --with-skipped; want "an In progress blocker chains (#6 and so #1 are kept)" "o/r#4${tab}P0${tab}four
o/r#6${tab}P1${tab}six
o/r#1${tab}P2${tab}one
o/r#5${tab}P2${tab}five
o/r#2${tab}P0${tab}two${tab}skipped: split parent (2 open sub-issues)"
printf 'o/r#50\tTodo\tdecision\n' > "$STUB_DIR/blockers-5"
run --with-skipped; want "a decision blocker stays in Backlog" "o/r#4${tab}P0${tab}four
o/r#6${tab}P1${tab}six
o/r#1${tab}P2${tab}one
o/r#2${tab}P0${tab}two${tab}skipped: split parent (2 open sub-issues)
o/r#5${tab}P2${tab}five${tab}skipped: blocked by o/r#50"
printf 'o/r#50\tTodo\tSpike\n' > "$STUB_DIR/blockers-5"; run; want "a spike blocker blocks" "o/r#4${tab}P0${tab}four
o/r#6${tab}P1${tab}six
o/r#1${tab}P2${tab}one"
printf 'o/r#50\tTodo\thuman\n' > "$STUB_DIR/blockers-5"; run; want "a human blocker blocks" "o/r#4${tab}P0${tab}four
o/r#6${tab}P1${tab}six
o/r#1${tab}P2${tab}one"
printf 'o/r#50\tBacklog\t\n' > "$STUB_DIR/blockers-5"; run; want "a Backlog non-candidate blocker blocks" "o/r#4${tab}P0${tab}four
o/r#6${tab}P1${tab}six
o/r#1${tab}P2${tab}one"
printf 'o/x#50\tTodo\t\n' > "$STUB_DIR/blockers-5"; run; want "a Ready blocker in another repo blocks outside the scope" "o/r#4${tab}P0${tab}four
o/r#6${tab}P1${tab}six
o/r#1${tab}P2${tab}one"
run --run-repos o/r,o/x; want "a Ready blocker in another repo of the run chains (--run-repos, optivem/claude-skills#927)" "o/r#4${tab}P0${tab}four
o/r#6${tab}P1${tab}six
o/r#1${tab}P2${tab}one
o/r#5${tab}P2${tab}five"
# A live check never blocks (optivem/claude-skills#812): a Backlog live-check (human) blocker, even in a repo outside the run.
printf 'o/x#50\tBacklog\thuman,live-check\n' > "$STUB_DIR/blockers-5"; run; want "a live-check blocker never blocks: #5 is workable" "o/r#4${tab}P0${tab}four
o/r#6${tab}P1${tab}six
o/r#1${tab}P2${tab}one
o/r#5${tab}P2${tab}five"
printf 'o/r#50\tBacklog\tlive-check\no/r#51\tBacklog\t\n' > "$STUB_DIR/blockers-5"; run; want "a live check next to a Backlog blocker still blocks" "o/r#4${tab}P0${tab}four
o/r#6${tab}P1${tab}six
o/r#1${tab}P2${tab}one"
echo "o/r#4" > "$STUB_DIR/blockers-5"; rm -f "$STUB_DIR/blockers-6"; echo "o/x#99" > "$STUB_DIR/blockers-6"
# Deferred tickets (optivem/claude-skills#610): never candidates, never read; --with-skipped lists them as
# "skipped: deferred" (the old `parked` too), after the first pass's skips; an outside account's is left out.
cp "$STUB_DIR/board.jsonl" "$STUB_DIR/board.keep"
cat >> "$STUB_DIR/board.jsonl" <<'J'
{"number":20,"title":"later","priority":"P1","created_at":"2026-01-01T00:00:00Z","ref":"o/r#20","workable":false,"labels":["Deferred"]}
{"number":21,"title":"old label","priority":"P3","created_at":"2026-01-01T00:00:00Z","ref":"o/r#21","workable":false,"labels":["parked"]}
{"number":22,"title":"outsider","priority":"P2","created_at":"2026-01-01T00:00:00Z","ref":"o/r#22","workable":false,"outside":true,"labels":["deferred"]}
J
echo "9 9" > "$STUB_DIR/issue-20"
run --with-skipped; rc_is 0 "--with-skipped with deferred tickets"
want "deferred tickets are skipped with the reason, never read" "o/r#4${tab}P0${tab}four
o/r#5${tab}P2${tab}five
o/r#2${tab}P0${tab}two${tab}skipped: split parent (2 open sub-issues)
o/r#6${tab}P1${tab}six${tab}skipped: blocked by o/x#99
o/r#1${tab}P2${tab}one${tab}skipped: blocked by o/r#6, itself skipped
o/r#20${tab}P1${tab}later${tab}skipped: deferred
o/r#21${tab}P3${tab}old label${tab}skipped: deferred"
run; want "without --with-skipped deferred tickets are not printed" "o/r#4${tab}P0${tab}four
o/r#5${tab}P2${tab}five"
mv "$STUB_DIR/board.keep" "$STUB_DIR/board.jsonl"; rm -f "$STUB_DIR/issue-20"
echo "0 1" > "$STUB_DIR/issue-4"; : > "$STUB_DIR/blockers-4"
run; want "a closed blocker (not in the open list) does not drop" "o/r#4${tab}P0${tab}four
o/r#5${tab}P2${tab}five"
touch "$STUB_DIR/gh-fail"; run; rc_is 1 "a failed first-pass read is an error"; rm -f "$STUB_DIR/gh-fail"
# --to-target (optivem/claude-skills#489): the cut is readyTarget minus the ready count; a full queue reads nothing.
printf 'PVTI_a #10 a\nPVTI_b #11 b\nPVTI_c #12 c\nPVTI_d #13 d\n' > "$STUB_DIR/ready.txt"
run --to-target; rc_is 0 "--to-target with room 1"; want "default readyTarget 5, 4 ready: 1 needed" "o/r#4${tab}P0${tab}four"
echo '{"readyTarget": 6}' > "$repo/.claude/optivem.json"
run --to-target; want "readyTarget 6, 4 ready: 2 needed" "o/r#4${tab}P0${tab}four
o/r#5${tab}P2${tab}five"
run --to-target --top 1; want "a smaller --top wins" "o/r#4${tab}P0${tab}four"
echo '{"readyTarget": 4}' > "$repo/.claude/optivem.json"
rm -f "$STUB_DIR/board.args"; touch "$STUB_DIR/gh-fail"
run --to-target; rc_is 0 "full queue"; want "full queue prints nothing" ""
grep -q "ready queue full (4 of 4)" "$tmp/err" && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: full queue says so on stderr, got: $(cat "$tmp/err")"; }
[ ! -f "$STUB_DIR/board.args" ] && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: full queue must not list the backlog"; }
rm -f "$STUB_DIR/gh-fail" "$repo/.claude/optivem.json"
STUB_READY_RC=5 run --to-target; rc_is 0 "--to-target with the repo not attached"; want "not attached: the cut is readyTarget" "o/r#4${tab}P0${tab}four
o/r#5${tab}P2${tab}five"
STUB_READY_RC=1 run --to-target; rc_is 1 "a failed ready count is an error"
echo '{"readyTarget": 0}' > "$repo/.claude/optivem.json"; run --to-target; rc_is 1 "readyTarget 0 is an error"; rm "$repo/.claude/optivem.json"
# --skip-unchanged (optivem/claude-skills#547): #2 and #1 are unchanged: set aside before the per-candidate reads and
# the cut, printed last with the stored questions; the others go through as before.
rm -f "$STUB_DIR"/issue-* "$STUB_DIR"/blockers-*
echo '{"number":2,"questions":[{"s":"later","t":"Which scope?"}]}' > "$STUB_DIR/unchanged.jsonl"
echo '{"number":1,"questions":[]}' >> "$STUB_DIR/unchanged.jsonl"
q2='[{"s":"later","t":"Which scope?"}]'
run --skip-unchanged; rc_is 0 "--skip-unchanged"
want "unchanged candidates are set aside, printed last with their questions" "o/r#4${tab}P0${tab}four\no/r#6${tab}P1${tab}six\no/r#5${tab}P2${tab}five\no/r#2${tab}P0${tab}two${tab}unchanged${tab}${q2}\no/r#1${tab}P2${tab}one${tab}unchanged${tab}[]"
run --skip-unchanged --top 2; want "the cut counts only the changed ones" "o/r#4${tab}P0${tab}four\no/r#6${tab}P1${tab}six\no/r#2${tab}P0${tab}two${tab}unchanged${tab}${q2}\no/r#1${tab}P2${tab}one${tab}unchanged${tab}[]"
run; want "without the flag nothing is set aside" "$all"
touch "$STUB_DIR/fp-fail"; run --skip-unchanged; rc_is 0 "fingerprints unreadable"; want "unreadable fingerprints: nothing set aside, all printed" "$all"
grep -q "could not read the stored fingerprints" "$tmp/err" && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: unreadable fingerprints say so on stderr"; }
rm "$STUB_DIR/fp-fail"
: > "$STUB_DIR/unchanged.jsonl"; run --skip-unchanged; want "none unchanged: as without the flag" "$all"
for n in 1 2 4 5 6; do echo "{\"number\":$n,\"questions\":[]}"; done > "$STUB_DIR/unchanged.jsonl"
run --skip-unchanged; rc_is 0 "all unchanged"
[ "$(grep -c "${tab}unchanged${tab}" <<<"$out")" -eq 5 ] && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: all five candidates are listed as unchanged: $out"; }
# A busy repo (optivem/claude-skills#845): stored questions over 32k characters go to jq as a file, never as an argument.
big="$(head -c 40000 /dev/zero | tr '\0' 'x')"
echo "{\"number\":2,\"questions\":[{\"s\":\"later\",\"t\":\"$big\"}]}" > "$STUB_DIR/unchanged.jsonl"
run --skip-unchanged; rc_is 0 "--skip-unchanged with over 32k characters of stored questions"
[ "$(grep -c "o/r#2${tab}P0${tab}two${tab}unchanged${tab}" <<<"$out")" -eq 1 ] && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: busy repo: #2 is still set aside as unchanged"; }
# An unchanged ticket that waits for nobody is a candidate again (optivem/claude-skills#962): a Done when, no open or
# stored question, no draft design, no Not before line, no open blocker (also not a queue wait) and no open sub-issue.
cp "$STUB_DIR/open-list.jsonl" "$STUB_DIR/open-list.keep"
for n in 1 2 4 5 6; do echo "{\"number\":$n,\"body\":\"## Done when\n\n- a test passes\"}"; done > "$STUB_DIR/open-list.jsonl"
for n in 1 2 4 5 6; do echo "{\"number\":$n,\"questions\":[]}"; done > "$STUB_DIR/unchanged.jsonl"
run --skip-unchanged; rc_is 0 "complete unchanged tickets"; want "complete and waiting for nobody: candidates again" "$all"
run --skip-unchanged --top 2; want "they count for the cut" "o/r#4${tab}P0${tab}four\no/r#2${tab}P0${tab}two"
# Translated headings (optivem/claude-skills#1071): read with the `headings` setting.
for n in 1 2 4 5 6; do echo "{\"number\":$n,\"body\":\"## Fertig wenn\n\n- a test passes\"}"; done > "$STUB_DIR/open-list.jsonl"
echo '{"headings":{"doneWhen":["Fertig wenn"],"openQuestions":["Offene Fragen"]}}' > "$repo/.claude/optivem.json"
run --skip-unchanged; want "headings: a translated Done when counts" "$all"
echo '{"number":4,"body":"## Offene Fragen\n- [ ] Which scope?"}' > "$STUB_DIR/open-list.jsonl"; : > "$STUB_DIR/unchanged.jsonl"
run; want "headings: a translated open question waits" "o/r#2${tab}P0${tab}two\no/r#6${tab}P1${tab}six\no/r#1${tab}P2${tab}one\no/r#5${tab}P2${tab}five"
rm "$repo/.claude/optivem.json"
for n in 1 2 4 5 6; do echo "{\"number\":$n,\"questions\":[]}"; done > "$STUB_DIR/unchanged.jsonl"
cat > "$STUB_DIR/open-list.jsonl" <<'J'
{"number":1,"body":"## Done when\n\n- x\n\nNot before: o/x 2.0.0"}
{"number":2,"body":"## Why\n\nno criteria"}
{"number":4,"body":"**Done when:** the script exits 0"}
{"number":5,"body":"## Done when\n\n- x"}
{"number":6,"body":"## Done when\n\n- x"}
J
echo '{"number":1,"questions":[]}
{"number":2,"questions":[]}
{"number":4,"questions":[]}
{"number":5,"questions":[]}
{"number":6,"questions":[{"s":"deferred","t":"Which scope?"}]}' > "$STUB_DIR/unchanged.jsonl"
q6='[{"s":"deferred","t":"Which scope?"}]'
echo "0 1" > "$STUB_DIR/issue-5"; printf 'o/r#80\tReady\t\n' > "$STUB_DIR/blockers-5"
run --skip-unchanged; rc_is 0 "waiting unchanged tickets"
want "no Done when, Not before, a stored question or an open blocker: still unchanged" "o/r#4${tab}P0${tab}four\no/r#2${tab}P0${tab}two${tab}unchanged${tab}[]\no/r#6${tab}P1${tab}six${tab}unchanged${tab}${q6}\no/r#1${tab}P2${tab}one${tab}unchanged${tab}[]\no/r#5${tab}P2${tab}five${tab}unchanged${tab}[]"
echo "2 0" > "$STUB_DIR/issue-5"; rm "$STUB_DIR/blockers-5"; echo '{"number":5,"questions":[]}' > "$STUB_DIR/unchanged.jsonl"
run --skip-unchanged; want "a split parent stays unchanged" "o/r#4${tab}P0${tab}four\no/r#2${tab}P0${tab}two\no/r#6${tab}P1${tab}six\no/r#1${tab}P2${tab}one\no/r#5${tab}P2${tab}five${tab}unchanged${tab}[]"
rm "$STUB_DIR/issue-5"
echo '{"number":5,"body":"## Design\n\nDesign status: draft (2026-01-01)\n\n## Done when\n\n- x"}' > "$STUB_DIR/open-list.jsonl"
run --skip-unchanged; want "a draft design waits for its approval" "o/r#4${tab}P0${tab}four\no/r#2${tab}P0${tab}two\no/r#6${tab}P1${tab}six\no/r#1${tab}P2${tab}one\no/r#5${tab}P2${tab}five${tab}unchanged${tab}[]"
# A page wait (optivem/claude-skills#1051): an unanswered "Accept the mockup/decisions page?" line, or a stored pending
# question naming such a page, keeps the ticket a candidate: not dropped as waiting for the topics, not `unchanged`.
cat > "$STUB_DIR/open-list.jsonl" <<'J'
{"number":1,"body":"## Open questions\n\n- [ ] Accept the mockup page? `docs/mockups/x.html` - Recommended: accept, because it matches\n\n## Done when\n\n- x"}
{"number":2,"body":"## Open questions\n\n- [ ] Accept the decisions page? (not built yet)\n- [ ] Which scope?"}
{"number":4,"body":"## Done when\n\n- x"}
{"number":5,"body":"## Why\n\nstored question only"}
{"number":6,"body":"## Open questions\n\n- [ ] Which scope?"}
J
echo '{"number":1,"questions":[]}
{"number":2,"questions":[]}
{"number":5,"questions":[{"s":"later","t":"Accept the before/after page?"}]}' > "$STUB_DIR/unchanged.jsonl"
run --skip-unchanged; rc_is 0 "page waits"
want "a page wait is a candidate, never unchanged; another open question still waits for the topics" "o/r#4${tab}P0${tab}four\no/r#2${tab}P0${tab}two\no/r#1${tab}P2${tab}one\no/r#5${tab}P2${tab}five"
echo '{"number":5,"questions":[{"s":"deferred","t":"Accept the before/after page?"}]}' > "$STUB_DIR/unchanged.jsonl"
run --skip-unchanged; want "a deferred page question stays unchanged" "o/r#4${tab}P0${tab}four\no/r#2${tab}P0${tab}two\no/r#1${tab}P2${tab}one\no/r#5${tab}P2${tab}five${tab}unchanged${tab}[{\"s\":\"deferred\",\"t\":\"Accept the before/after page?\"}]"
echo '{"readyTarget": 20}' > "$repo/.claude/optivem.json"
run --to-target --skip-unchanged; rc_is 0 "page waits under --to-target"
want "--to-target (unattended): a page wait stays out, nobody is there to accept" "o/r#4${tab}P0${tab}four\no/r#5${tab}P2${tab}five${tab}unchanged${tab}[{\"s\":\"deferred\",\"t\":\"Accept the before/after page?\"}]"
# A draft mockup still to be prepared (the optivem/claude-skills#1009 review): its open questions don't keep it from an
# unattended run, unless that run already marked it `Not built:` or wrote its page line.
cat > "$STUB_DIR/open-list.jsonl" <<'J'
{"number":1,"body":"## Open questions\n\n- [ ] Which retry count?\n\n## Mockup\n\nMockup status: draft"}
{"number":2,"body":"## Open questions\n\n- [ ] Which scope?\n\n## Mockup\n\nMockup status: draft\nNot built: an open question could change the screen"}
{"number":4,"body":"## Done when\n\n- x"}
{"number":5,"body":"## Open questions\n\n- [ ] Which colour?\n\n## Mockup\n\nMockup status: approved (2026-01-01)"}
{"number":6,"body":"## Open questions\n\n- [ ] Accept the mockup page? `docs/mockups/x.html`\n\n## Mockup\n\nMockup status: draft"}
J
rm -f "$STUB_DIR/unchanged.jsonl"
run --to-target --skip-unchanged; rc_is 0 "a mockup still to be prepared under --to-target"
want "--to-target: a mockup still to be prepared is a candidate; one marked Not built, accepted or waiting for its page answer is not" "o/r#4${tab}P0${tab}four\no/r#1${tab}P2${tab}one"
run --skip-unchanged; rc_is 0 "a mockup still to be prepared, plain run"
want "a plain run leaves its question to the topics" "o/r#4${tab}P0${tab}four\no/r#6${tab}P1${tab}six"
rm "$repo/.claude/optivem.json"
mv "$STUB_DIR/open-list.keep" "$STUB_DIR/open-list.jsonl"
rm -f "$STUB_DIR/unchanged.jsonl"

# An open mockup comment (optivem/claude-skills#1144): first, never cut, dropped or set aside; also on a full queue.
cat > "$STUB_DIR/open-list.jsonl" <<'J'
{"number":1,"priority":"P2","title":"one","body":"## Open questions\n\n- [ ] Accept the mockup page? x\n- [ ] Which scope?\n\n## Mockup\n\nMockup status: draft\n- [ ] Mockup comment (2027-01-01): bigger - Revision failed (2027-01-01): timeout"}
{"number":2,"priority":"P0","title":"two","body":"## Mockup\n\nMockup status: draft\nNot built: x\n- [x] Mockup comment (2027-01-01): red - Changed: red\n\n## Open questions\n\n- [ ] Which scope?"}
{"number":4,"priority":"P0","title":"four","body":"## Done when\n\n- x"}
J
echo '{"number":1,"questions":[]}' > "$STUB_DIR/unchanged.jsonl"
c1="o/r#1${tab}P2${tab}one"
echo '{"readyTarget": 5}' > "$repo/.claude/optivem.json"
run --to-target --skip-unchanged --top 1; rc_is 0 "open mockup comment, unattended"
want "unattended: a failed revision is picked up, past the cut; a revised one is not" "$c1
o/r#4${tab}P0${tab}four"
run --skip-unchanged --top 1; want "plain run: shown too" "$c1
o/r#4${tab}P0${tab}four"
echo '{"readyTarget": 4}' > "$repo/.claude/optivem.json"
run --to-target; rc_is 0 "open mockup comment, full queue"; want "a full queue still prints it" "$c1"
rm -f "$STUB_DIR/unchanged.jsonl" "$repo/.claude/optivem.json"
# stuck (optivem/claude-skills#624): implement couldn't work it, so refine takes it (not workable for implement); a stuck
# ticket that is also deferred, assigned or outside is not a candidate.
cat > "$STUB_DIR/board.jsonl" <<'J'
{"number":21,"title":"stuck","priority":"P1","created_at":"2026-01-01T00:00:00Z","ref":"o/r#21","workable":false,"labels":["stuck"],"assignees":[]}
{"number":22,"title":"stuck and deferred","priority":"P0","created_at":"2026-01-01T00:00:00Z","ref":"o/r#22","workable":false,"labels":["stuck","deferred"],"assignees":[]}
{"number":23,"title":"stuck and assigned","priority":"P0","created_at":"2026-01-01T00:00:00Z","ref":"o/r#23","workable":false,"labels":["stuck"],"assignees":["me"]}
{"number":24,"title":"stuck outsider","priority":"P0","created_at":"2026-01-01T00:00:00Z","ref":"o/r#24","workable":false,"labels":["Stuck"],"assignees":[],"outside":true}
{"number":25,"title":"stuck, assigned to me only","priority":"P2","created_at":"2026-01-01T00:00:00Z","ref":"o/r#25","workable":false,"labels":["stuck"],"assignees":["me"],"own_free":true}
J
run; rc_is 0 "stuck candidates"; want "a stuck ticket is a refine candidate, unless another label, an assignee or an outside author holds it" "o/r#21${tab}P1${tab}stuck
o/r#25${tab}P2${tab}stuck, assigned to me only"

# A run log without the run label (optivem/claude-skills#577): never a candidate, also with --with-skipped; a title that
# only mentions a run is still one.
cat > "$STUB_DIR/board.jsonl" <<'J'
{"number":31,"title":"Implement run 2026-12-05","priority":"P2","created_at":"2026-01-01T00:00:00Z","ref":"o/r#31","workable":true,"labels":[]}
{"number":32,"title":"refine run 2026-12-06","priority":"P0","created_at":"2026-01-01T00:00:00Z","ref":"o/r#32","workable":true}
{"number":33,"title":"Fix the Implement run summary","priority":"P1","created_at":"2026-01-01T00:00:00Z","ref":"o/r#33","workable":true}
J
run; rc_is 0 "run logs"; want "run logs are skipped" "o/r#33${tab}P1${tab}Fix the Implement run summary"
run --with-skipped; want "run logs are not listed as skipped either" "o/r#33${tab}P1${tab}Fix the Implement run summary"

# Open questions waiting for /optivem:unblock (optivem/claude-skills#565): unticked `## Open questions` items that no
# `## Decisions` line answers drop the ticket; an answered, ticked or absent question does not.
cat > "$STUB_DIR/board.jsonl" <<'J'
{"number":41,"title":"asks","priority":"P0","created_at":"2026-01-01T00:00:00Z","ref":"o/r#41","workable":true}
{"number":42,"title":"answered","priority":"P1","created_at":"2026-01-01T00:00:00Z","ref":"o/r#42","workable":true}
{"number":43,"title":"ticked","priority":"P1","created_at":"2026-01-02T00:00:00Z","ref":"o/r#43","workable":true}
{"number":44,"title":"no body","priority":"P2","created_at":"2026-01-01T00:00:00Z","ref":"o/r#44","workable":true}
{"number":45,"title":"draft answer","priority":"P2","created_at":"2026-01-02T00:00:00Z","ref":"o/r#45","workable":true}
J
cp "$STUB_DIR/open-list.jsonl" "$STUB_DIR/open-list.keep"
cat > "$STUB_DIR/open-list.jsonl" <<'J'
{"number":41,"body":"## Why\nx\n\n## Open questions\n- [ ] Which scope? Recommended: all\n"}
{"number":42,"body":"## Open questions\n- [ ] Which scope?\n\n## Decisions\n- Which scope? all\n"}
{"number":43,"body":"## Open questions\n- [x] Which scope?\n"}
{"number":45,"body":"## Open questions\n- [ ] Which scope?\n\n## Decisions\n- (draft) Which scope? all\n"}
J
run; rc_is 0 "open questions"
want "tickets with unanswered open questions are dropped" "o/r#42${tab}P1${tab}answered\no/r#43${tab}P1${tab}ticked\no/r#44${tab}P2${tab}no body"
mv "$STUB_DIR/open-list.keep" "$STUB_DIR/open-list.jsonl"

# A postponed question (optivem/claude-skills#1073): a ticket whose unanswered questions are all marked `(later <date>)`
# is listed as waiting (--with-skipped) with its questions, never a candidate unless --postponed asks for them.
cp "$STUB_DIR/open-list.jsonl" "$STUB_DIR/open-list.keep"
cat > "$STUB_DIR/open-list.jsonl" <<'J'
{"number":41,"body":"## Open questions\n- [ ] Which scope? - Recommended: all (later 2027-01-01)\n\n## Done when\n- x"}
{"number":42,"body":"## Open questions\n- [ ] Name it (later 2027-01-01)\n- [ ] Which colour?\n"}
{"number":43,"body":"## Open questions\n- [x] Which scope? (later 2027-01-01)\n"}
{"number":45,"body":"## Open questions\n- [ ] Name it (later 2027-01-01)\n\n## Decisions\n- Name it: Z\n"}
J
w41="o/r#41${tab}P0${tab}asks${tab}waiting${tab}[{\"s\":\"later\",\"t\":\"Which scope?\"}]"
rest="o/r#43${tab}P1${tab}ticked\no/r#44${tab}P2${tab}no body\no/r#45${tab}P2${tab}draft answer"
run; rc_is 0 "postponed"; want "a postponed ticket is no candidate" "$rest"
run --with-skipped; want "listed as waiting with its question; one with a question not put off waits for the topics" "$rest\n$w41"
echo '{"number":41,"questions":[{"s":"later","t":"Which scope?"}]}' > "$STUB_DIR/unchanged.jsonl"
run --with-skipped --skip-unchanged; want "waiting, not unchanged" "$rest\n$w41"
run --postponed --with-skipped --skip-unchanged; rc_is 0 "--postponed"
want "--postponed: a candidate again, never unchanged" "o/r#41${tab}P0${tab}asks\n$rest"
# Not for implement (optivem/claude-skills#1077): the line and a fingerprint nobody changed since: waiting.
cat > "$STUB_DIR/open-list.jsonl" <<'J'
{"number":41,"body":"Not for implement: run by /optivem:learn-design\n\n## Done when\n- x"}
{"number":42,"body":"**Not for implement:** coded in o/r#9; reply after the release\n\n## Open questions\n- [ ] Which colour?\n"}
{"number":43,"body":"```\nNot for implement: an example\n```\n\n## Done when\n- x"}
J
printf '{"number":41,"questions":[]}\n{"number":42,"questions":[]}\n{"number":43,"questions":[]}\n' > "$STUB_DIR/unchanged.jsonl"
n41="o/r#41${tab}P0${tab}asks${tab}waiting${tab}[{\"s\":\"not-for-implement\",\"t\":\"run by /optivem:learn-design\"}]"
n42="o/r#42${tab}P1${tab}answered${tab}waiting${tab}[{\"s\":\"not-for-implement\",\"t\":\"coded in o/r#9; reply after the release\"}]"
run; rc_is 0 "not for implement"; want "unchanged and not for implement: no candidate" "$rest"
run --with-skipped --skip-unchanged; want "listed as waiting with what it waits for; a fenced line is none" "$rest\n$n41\n$n42"
run --postponed --with-skipped; want "--postponed does not take it back" "$rest\n$n41\n$n42"
echo '{"number":43,"questions":[]}' > "$STUB_DIR/unchanged.jsonl"
run --with-skipped; want "changed since refine stored it: a candidate again; an open question still waits" "o/r#41${tab}P0${tab}asks\n$rest"
touch "$STUB_DIR/fp-fail"; run; rc_is 0 "not for implement, fingerprints unreadable"
want "unreadable fingerprints: a candidate" "o/r#41${tab}P0${tab}asks\n$rest"
grep -q "could not read the stored fingerprints" "$tmp/err" && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: unreadable fingerprints say so on stderr (not for implement)"; }
rm -f "$STUB_DIR/fp-fail" "$STUB_DIR/unchanged.jsonl"
mv "$STUB_DIR/open-list.keep" "$STUB_DIR/open-list.jsonl"

# --started (optivem/claude-skills#808): only the candidates started.sh lists as `refine`; a failing started.sh is an error.
cat > "$tmp/bin/started.sh" <<'SH'
#!/usr/bin/env bash
[ ! -f "$STUB_DIR/started-fail" ] || exit 1
echo "$*" > "$STUB_DIR/started.args"
cat "$STUB_DIR/started.refs"
SH
chmod +x "$tmp/bin/started.sh"; export OPTIVEM_STARTED_SH="$tmp/bin/started.sh"
cat > "$STUB_DIR/board.jsonl" <<'J'
{"number":51,"title":"in the epic","priority":"P2","created_at":"2026-01-02T00:00:00Z","ref":"o/r#51","workable":true}
{"number":52,"title":"new standalone","priority":"P0","created_at":"2026-01-01T00:00:00Z","ref":"o/r#52","workable":true}
J
printf 'o/r#51\n' > "$STUB_DIR/started.refs"
run --started; rc_is 0 "--started"
want "--started keeps only the started tickets, however the priority" "o/r#51${tab}P2${tab}in the epic"
if grep -q -- "--refs --kind refine" "$STUB_DIR/started.args"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: --started asks started.sh for the refine kind"; fi
touch "$STUB_DIR/started-fail"; run --started; rc_is 1 "started.sh failing is an error"; rm -f "$STUB_DIR/started-fail"
unset OPTIVEM_STARTED_SH

# The per-candidate reads run side by side, at most 4 at once (optivem/claude-skills#906): a gh stub that takes a while,
# notes how many of its calls run at that moment and the order they end in; $STUB_DIR/fail-<N> makes ticket N's read fail.
mkdir -p "$tmp/slow" "$STUB_DIR/active"
cat > "$tmp/slow/gh" <<'SH'
#!/usr/bin/env bash
for a in "$@"; do case "$a" in repos/*/issues/*) n="${a#repos/*/*/issues/}"; n="${n%%/*}" ;; esac; done
: > "$STUB_DIR/active/$$"
set -- "$STUB_DIR"/active/*; echo "$#" >> "$STUB_DIR/at-once"
if [ "$n" = 61 ]; then sleep 1.5; else sleep 0.5; fi
echo "$n" >> "$STUB_DIR/ended"
rm -f "$STUB_DIR/active/$$"
[ ! -f "$STUB_DIR/fail-$n" ] || { echo "stub: failed" >&2; exit 1; }
echo "0 0"
SH
chmod +x "$tmp/slow/gh"
rm -f "$STUB_DIR"/issue-* "$STUB_DIR"/blockers-*
: > "$STUB_DIR/board.jsonl"; exp=""
for n in 61 62 63 64 65 66; do
  echo "{\"number\":$n,\"title\":\"t$n\",\"priority\":\"P2\",\"created_at\":\"2026-01-0${n#6}T00:00:00Z\",\"ref\":\"o/r#$n\",\"workable\":true}" >> "$STUB_DIR/board.jsonl"
  exp+="o/r#$n${tab}P2${tab}t$n\n"
done
fast_path="$PATH"; export PATH="$tmp/slow:$PATH"
run; rc_is 0 "reads side by side"; want "the output keeps the candidates' order" "${exp%??}"
most="$(sort -n "$STUB_DIR/at-once" | tail -1)"
if [ "$most" -ge 2 ] && [ "$most" -le 4 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: reads overlap, at most 4 at once: got $most"; fi
if [ "$(head -1 "$STUB_DIR/ended")" != 61 ] && [ "$(sort -u "$STUB_DIR/ended" | grep -c .)" -eq 6 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: a later read ends before the first one, and all 6 are read, got: $(tr '\n' ' ' < "$STUB_DIR/ended")"; fi
for n in 62 66; do  # in the first batch, and in the last
  touch "$STUB_DIR/fail-$n"; run; rc_is 1 "a failed read of #$n is an error"; want "a failed read of #$n prints no ticket" ""
  if grep -q "could not read o/r#$n (its sub-issue and blocker counts)" "$tmp/err"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: the message names #$n, got: $(cat "$tmp/err")"; fi
  rm -f "$STUB_DIR/fail-$n"
done
export PATH="$fast_path"

: > "$STUB_DIR/board.jsonl"; run; rc_is 0 "empty backlog"; want "empty backlog prints nothing" ""

printf '%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
