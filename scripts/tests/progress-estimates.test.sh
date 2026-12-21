#!/usr/bin/env bash
# Tests for progress-estimates.sh (optivem/claude-skills#843): `record` keeps each finished ticket's measured minutes
# (lane-aware start, a ref replaced, unfinished rows left out); `get` prints the progressEstimates setting, else the
# per-size medians of the kept history, a size with too few samples scaled by the measured/estimated ratio, else 10,30,90.
# Run: bash scripts/tests/progress-estimates.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export HOME="$tmp/home"; mkdir -p "$HOME" "$tmp/clone"
git -C "$tmp/clone" init -q
h="$tmp/hist.tsv"
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; fi; }
get() { out="$(bash "$scripts/progress-estimates.sh" get -C "$tmp/clone" --file "$h" "$@" 2>"$tmp/err")"; rc=$?; }

get; ok "no history: 10,30,90 from the default ($out)" "$([ "$rc" -eq 0 ] && [ "$out" = 10,30,90 ] && grep -q 'source: default' "$tmp/err"; echo $?)"

# Lane a: two small tickets, the second's start stamped at the lane start (its elapsed counts from the first's end).
t=1000000
printf 'a\to/r#1\tone\tsonnet\tsmall\tdone\t%d\t%d\t-\tabc\n' $t $((t + 240)) > "$tmp/state"
printf '\to/r#2\ttwo\tsonnet\tsmall\tcommitted\t%d\t%d\t-\tdef\n' $t $((t + 600)) >> "$tmp/state"
printf 'b\to/r#3\tthree\tsonnet\tbig\treviewing\t%d\t%d\t-\tghi\n' $t $((t + 1800)) >> "$tmp/state"
printf '\to/r#4\tfour\tsonnet\tmedium\trunning\t%d\t-\t-\t\n' $((t + 1800)) >> "$tmp/state"
printf '\to/r#5\tfive\tsonnet\tmedium\tblocked\t%d\t%d\t-\t\n' $t $((t + 60)) >> "$tmp/state"
out="$(bash "$scripts/progress-estimates.sh" record "$tmp/state" --file "$h" 2>&1)"
ok "record: 3 finished tickets kept ($out)" "$([ "$out" = recorded=3 ] && [ "$(wc -l <"$h")" -eq 3 ]; echo $?)"
ok "record: lane-aware elapsed (#2 is 360 s, not 600)" "$(grep -qP '^o/r#2\tsmall\t360\t' "$h"; echo $?)"
bash "$scripts/progress-estimates.sh" record "$tmp/state" --file "$h" >/dev/null 2>&1
ok "record twice: a ref is replaced, not added again" "$([ "$(wc -l <"$h")" -eq 3 ]; echo $?)"

# 2 smalls (4 m, 6 m) and 1 big (30 m): too few per size, so every size is 10/30/90 times the median ratio
# (0.4, 0.6, 0.333 -> 0.4): 4,12,36.
get; ok "few samples: the defaults scaled by the median ratio ($out)" "$([ "$out" = 4,12,36 ] && grep -q 'source: history (3 tickets)' "$tmp/err"; echo $?)"

# 3 smalls kept: small is their median (4, 6, 8 -> 6).
printf 'o/r#9\tsmall\t480\t1\n' >> "$h"
get; ok "3 samples of a size: its median ($out)" "$([ "${out%%,*}" = 6 ]; echo $?)"

# The setting wins over the history; a malformed one fails.
mkdir -p "$tmp/clone/.claude"; echo '{"progressEstimates": "5,15,45"}' > "$tmp/clone/.claude/optivem.json"
get; ok "the progressEstimates setting wins ($out)" "$([ "$out" = 5,15,45 ] && grep -q 'source: setting' "$tmp/err"; echo $?)"
echo '{"progressEstimates": "fast"}' > "$tmp/clone/.claude/optivem.json"
get; ok "a malformed setting fails ($rc)" "$([ "$rc" -eq 1 ]; echo $?)"
echo '{"progressEstimates": ' > "$tmp/clone/.claude/optivem.json"
get; ok "an unreadable settings file fails loudly, not the history ($rc $out)" "$([ "$rc" -ne 0 ] && [ -z "$out" ] && [ -s "$tmp/err" ]; echo $?)"
ok "the setting is in the schema" "$(echo '{"progressEstimates": "5,15,45"}' > "$tmp/v.json"; bash "$scripts/config.sh" --validate "$tmp/v.json" >/dev/null 2>&1; echo $?)"

out="$(bash "$scripts/progress-estimates.sh" bogus 2>&1)"; rc=$?
ok "unknown command: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"

printf 'progress-estimates.test.sh: %d passed, %d failed\n' "$pass" "$fail"; [ "$fail" -eq 0 ]
