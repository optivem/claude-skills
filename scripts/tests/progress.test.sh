#!/usr/bin/env bash
# Tests for scripts/progress.sh (optivem/claude-skills#452, #428): the Verdict line (done count, time left, pace or
# stalled), the Source line, Needs your attention, the Now block, the table (lane first, blank on follow-on rows,
# finished lanes collapsed above 15 tickets), the FYI line and no run in progress. No network.
# Run: bash scripts/tests/progress.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }
T=$'\t'
row() { local IFS="$T"; echo "$*"; }

{ row "docs" o/r#1 "First" sonnet small done 1000 1600 5000 abc1234
  row "" o/r#2 "Second" sonnet medium running 1600 "" - ""
  row "" o/r#3 "Third" sonnet big queued "" "" - ""
  row "scripts" o/r#4 "Fourth" opus small queued "" "" - ""; } >"$tmp/s1"
# left = running(#2) + 2 queued = 3; pace = 600s * 3 = 30m
out="$(bash "$scripts/progress.sh" "$tmp/s1" --now 1700 --source "this session (live)" --tracking o/h#9 --budget 40000)"
check "verdict: 1 of 4 (25%), pace-based time left, on pace" 'head -1 <<<"$out" | grep -qx "Progress · Verdict: running, 1 of 4 done (25%), ~30m left, on pace"'
check "source line with the age of the newest update" 'grep -qx "Source: this session (live) · updated 1m ago" <<<"$out"'
check "nothing blocked: Needs your attention: nothing" 'grep -qx "Needs your attention: nothing" <<<"$out"'
check "Now block: the running ticket with lane, model, elapsed and estimate" 'grep -qx -- "- o/r#2 Second (lane: docs, sonnet), running 1m of ~30m" <<<"$out"'
check "table header: Model and Estimate dropped" 'grep -qx "| Lane | Ticket | Title | Status | Elapsed | Tokens | Commit |" <<<"$out"'
check "lane written on first row only" 'grep -q "^| docs | o/r#1 " <<<"$out" && grep -q "^|  | o/r#2 " <<<"$out" && grep -q "^| scripts | o/r#4 " <<<"$out"'
check "finished row: elapsed 10m, tokens in k, sha" 'grep -qx "| docs | o/r#1 | First | done | 10m | 5k | abc1234 |" <<<"$out"'
check "running row: elapsed to now, no tokens yet" 'grep -qx "|  | o/r#2 | Second | running | 1m |  |  |" <<<"$out"'
check "FYI: tokens, per ticket, budget and tracking ref" 'grep -qx "FYI: 5k tokens so far, ~5k per ticket (budget ~40k). Tracking: o/h#9" <<<"$out"'
out="$(bash "$scripts/progress.sh" "$tmp/s1" --now 1700 --summary)"
check "--summary: only the Verdict line (optivem/claude-skills#544)" '[ "$out" = "Progress · Verdict: running, 1 of 4 done (25%), ~30m left, on pace" ]'

out="$(bash "$scripts/progress.sh" "$tmp/s1" --now 9000)"
check "stale: no update for over 2x the running estimate gives stalled" 'head -1 <<<"$out" | grep -q ", stalled$"'
check "stale: Needs your attention recommends /optivem:implement" 'grep -q "^- no update for 2h 3m.*/optivem:implement" <<<"$out"'
out="$(bash "$scripts/progress.sh" "$tmp/s1" --now 3500)"
check "running past its estimate: slower than estimated" 'head -1 <<<"$out" | grep -q ", slower than estimated$"'

{ row "a" o/r#1 "One" sonnet small queued "" "" - ""
  row "a" o/r#2 "Two" sonnet big queued "" "" - ""
  row "a" o/r#3 "Three" sonnet medium stuck "" "" - ""; } >"$tmp/s2"
out="$(bash "$scripts/progress.sh" "$tmp/s2" --now 5)"
check "nothing finished: estimates (10m + 90m = 1h 40m)" 'head -1 <<<"$out" | grep -qx "Progress · Verdict: running, 0 of 3 done (0%), ~1h 40m left, on pace"'
check "stuck ticket listed under Needs your attention" 'grep -qx -- "- o/r#3 Three: stuck" <<<"$out"'
check "nothing running: Now says so" 'grep -qx "Now: nothing running" <<<"$out"'
check "no start or end yet: no updated age" 'grep -qx "Source: state file" <<<"$out"'

{ for i in $(seq 1 12); do row "docs" o/r#$i "T$i" sonnet small done 100 200 1000 s$i; done
  for i in $(seq 13 16); do row "code" o/r#$i "T$i" sonnet small queued "" "" - ""; done; } >"$tmp/s3"
out="$(bash "$scripts/progress.sh" "$tmp/s3" --now 300)"
check "above 15 tickets: a finished lane collapses to one row" 'grep -qx "| docs: 12 done |  |  |  |  |  |  |" <<<"$out" && ! grep -q "o/r#1 |" <<<"$out"'
check "above 15 tickets: an unfinished lane keeps its rows" 'grep -q "^| code | o/r#13 " <<<"$out"'

{ row "a" o/r#1 "One" sonnet small done 100 200 - x; } >"$tmp/s4"
out="$(bash "$scripts/progress.sh" "$tmp/s4" --summary --now 300)"
check "all done: finished verdict" '[ "$out" = "Progress · Verdict: finished, 1 of 1 done (100%)" ]'
printf '# lane\tref\n' >"$tmp/empty"
out="$(bash "$scripts/progress.sh" "$tmp/empty")"
check "no tickets: no run in progress" '[ "$out" = "Progress · Verdict: no run in progress" ]'

printf 'a\tb\n' >"$tmp/bad"
bash "$scripts/progress.sh" "$tmp/bad" >/dev/null 2>"$tmp/err"
check "malformed row: exit 1" '[ $? -eq 1 ] && grep -q "expected 10" "$tmp/err"'
bash "$scripts/progress.sh" >/dev/null 2>&1
check "no file: exit 2" '[ $? -eq 2 ]'
bash "$scripts/progress.sh" "$tmp/s1" --budget lots >/dev/null 2>&1
check "bad --budget: exit 2" '[ $? -eq 2 ]'

# The table is shown in the message text, not left in a collapsed Bash result (optivem/claude-skills#502).
skills="$scripts/../skills/issues"
grep -q "Script output for the user goes in the message text" "$skills/shared-rules.md"
check "shared-rules.md Report format: script output for the user goes in the message text" '[ $? -eq 0 ]'

grep -q "verbatim as markdown into your own message" "$skills/implement/SKILL.md"
check "implement/SKILL.md Progress table: the output is copied into the message" '[ $? -eq 0 ]'

echo "progress.test.sh: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
