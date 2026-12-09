#!/usr/bin/env bash
# Tests for scripts/progress.sh (optivem/claude-skills#452): the table (lane first, blank on follow-on rows), the
# `N of M (x%) done` line, token sum and the time-left math. No network.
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
# 2 queued/running after... left = running(#2) + 2 queued = 3; pace = 600s * 3 = 30m
out="$(bash "$scripts/progress.sh" "$tmp/s1" --now 1700)"
check "overall line: 1 of 4 (25%), tokens, pace-based time left" 'head -1 <<<"$out" | grep -qx "1 of 4 (25%) done, 5000 tokens, ~30m left"'
check "lane written on first row only" 'grep -q "^| docs | o/r#1 " <<<"$out" && grep -q "^|  | o/r#2 " <<<"$out" && grep -q "^| scripts | o/r#4 " <<<"$out"'
check "finished row: elapsed 10m and sha" 'grep -q "o/r#1 | First | sonnet | 10m | done | 10m | 5000 | abc1234 |" <<<"$out"'
check "running row: elapsed to now (1m)" 'grep -q "o/r#2 | Second | sonnet | 30m | running | 1m |" <<<"$out"'
out="$(bash "$scripts/progress.sh" "$tmp/s1" --now 1700 --summary)"
check "--summary: only the overall line (optivem/claude-skills#544)" '[ "$out" = "1 of 4 (25%) done, 5000 tokens, ~30m left" ]'

{ row "a" o/r#1 "One" sonnet small queued "" "" - ""
  row "a" o/r#2 "Two" sonnet big queued "" "" - ""
  row "a" o/r#3 "Three" sonnet medium deferred "" "" - ""; } >"$tmp/s2"
out="$(bash "$scripts/progress.sh" "$tmp/s2" --now 5)"
check "nothing finished: estimates (10m + 90m = 1h 40m)" 'head -1 <<<"$out" | grep -qx "0 of 3 (0%) done, 0 tokens, ~1h 40m left"'

printf 'a\tb\n' >"$tmp/bad"
bash "$scripts/progress.sh" "$tmp/bad" >/dev/null 2>"$tmp/err"
check "malformed row: exit 1" '[ $? -eq 1 ] && grep -q "expected 10" "$tmp/err"'
bash "$scripts/progress.sh" >/dev/null 2>&1
check "no file: exit 2" '[ $? -eq 2 ]'

# The table is shown in the message text, not left in a collapsed Bash result (optivem/claude-skills#502).
skills="$scripts/../skills/issues"
grep -q "Script output for the user goes in the message text" "$skills/shared-rules.md"
check "shared-rules.md Report format: script output for the user goes in the message text" '[ $? -eq 0 ]'

grep -q "verbatim as markdown into your own message" "$skills/implement/SKILL.md"
check "implement/SKILL.md Progress table: the output is copied into the message" '[ $? -eq 0 ]'

echo "progress.test.sh: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
