#!/usr/bin/env bash
# Tests for token-budget.sh (optivem/claude-skills#403): within budget, over budget (up to 2x), over 2x (exit 1),
# the subagent start-up allowance, `k` suffix, bad arguments. No network.
# Run: bash scripts/tests/token-budget.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
# the settings are read from the current directory's repo; a scratch repo and HOME keep the real ones out
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; mkdir -p "$HOME" "$tmp/repo/.claude"; git -C "$tmp/repo" init -q; cd "$tmp/repo"
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; fi; }
run() { out="$(bash "$scripts/token-budget.sh" "$@" 2>/dev/null)"; rc=$?; }

run triage 4k 5;           ok "5 tickets, 4k, direct: within ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"within budget" ]]; echo $?)"
run triage 8k 5;           ok "8k for 5: over budget, exit 0 ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"over budget" ]]; echo $?)"
run triage 68k 5;          ok "the 68k baseline for 5, direct: over 2x, exit 1 ($out)" "$([ $rc -eq 1 ] && [[ "$out" == *"OVER 2x"* ]]; echo $?)"
run triage 68k 5 --subagent; ok "68k for 5 in a subagent (budget 35k): 1.9x, no gap ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"over budget" ]]; echo $?)"
run triage 71k 5 --subagent; ok "71k for 5 in a subagent: over 2x ($out)" "$([ $rc -eq 1 ]; echo $?)"
run refine 75k 19 --subagent; ok "the refine baseline 75k for 19 (budget 68k): over budget only ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"over budget" ]]; echo $?)"
run implement 250000 2;    ok "implement 250000 for 2 (budget 200k): over budget ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"1.2x"* ]]; echo $?)"
run implement 450000 2;    ok "implement 450000 for 2: over 2x" "$([ $rc -eq 1 ]; echo $?)"
run bogus 1k 1;            ok "unknown stage: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run triage abc 1;          ok "bad tokens: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run triage 1k 0;           ok "zero units: exit 2" "$([ $rc -eq 2 ]; echo $?)"

# --run-tokens (optivem/claude-skills#566): the run log's measured tokens, summed, feed the loop's budget stop.
log="$tmp/run-log.tsv"
bash "$scripts/run-log.sh" --file "$log" start worker --ticket o/r#1
bash "$scripts/run-log.sh" --file "$log" end worker "done" 84000 --ticket o/r#1
bash "$scripts/run-log.sh" --file "$log" end review "ok" 12000 --ticket o/r#1
bash "$scripts/run-log.sh" --file "$log" end gate "pass" --ticket o/r#1
run --run-tokens "$log";   ok "--run-tokens sums the logged tokens ($out)" "$([ $rc -eq 0 ] && [ "$out" = 96000 ]; echo $?)"
run implement "$out" 1;    ok "the measured count drives the budget check ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"~96k tokens for 1 ticket"* ]]; echo $?)"
# A resumed agent (optivem/claude-skills#874) counts once, by its last total, not by the sum of both.
printf '1\tend\to/r#1\tworker\tdone\t100000\tw1\n2\tend\to/r#1\tworker\tfixed\t140000\tw1\n3\tend\to/r#1\treview\tok\t12000\n' > "$tmp/resumed.tsv"
run --run-tokens "$tmp/resumed.tsv"; ok "--run-tokens counts a resumed agent once, by its last total ($out)" "$([ $rc -eq 0 ] && [ "$out" = 152000 ]; echo $?)"
: > "$tmp/empty.tsv"
run --run-tokens "$tmp/empty.tsv"; ok "--run-tokens with nothing logged: 0" "$([ $rc -eq 0 ] && [ "$out" = 0 ]; echo $?)"
run --run-tokens "$tmp/none.tsv";  ok "--run-tokens with no log: exit 1" "$([ $rc -eq 1 ]; echo $?)"
run --run-tokens;          ok "--run-tokens without a file: exit 2" "$([ $rc -eq 2 ]; echo $?)"
# --subagents <N> (optivem/claude-skills#610): each subagent's start-up is budgeted.
run refine 230k 29 --subagents 4; ok "refine 230k for 29 in 4 subagents (budget 178k): over budget only ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"budget of ~178k"*"over budget" ]]; echo $?)"
run refine 230k 29 --subagent; ok "the same with one subagent (budget 88k): over 2x ($out)" "$([ $rc -eq 1 ] && [[ "$out" == *"budget of ~88k"* ]]; echo $?)"
run refine 10k 5 --subagents; ok "--subagents without a count: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run refine 10k 5 --subagents x; ok "--subagents with a bad count: exit 2" "$([ $rc -eq 2 ]; echo $?)"

# --bare <N> (optivem/claude-skills#891): N of the units are bare reports, at their own 4k allowance.
run refine 80k 21 --bare 6 --subagent; ok "21 tickets, 6 bare: budget 15x2k + 6x4k + 30k = 84k, 80k within ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"budget of ~84k"*"within budget" ]]; echo $?)"
run refine 170k 21 --subagents 1 --bare 6; ok "170k is over 2x of 84k ($out)" "$([ $rc -eq 1 ]; echo $?)"
run refine 10k 5 --bare 6; ok "more bare than tickets: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run triage 10k 5 --bare 1; ok "--bare is refine only: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run refine 10k 5 --bare; ok "--bare without a count: exit 2" "$([ $rc -eq 2 ]; echo $?)"

# tokenBudgets setting (optivem/claude-skills#548): a changed budget changes the verdict
echo '{"tokenBudgets":{"triage":4000,"subagent":10000}}' > "$tmp/repo/.claude/optivem.json"
run triage 8k 5;           ok "triage budget 4000: 8k for 5 is within ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"within budget" ]]; echo $?)"
run triage 68k 5 --subagent; ok "subagent start-up 10000: budget 30k, 68k is over 2x ($out)" "$([ $rc -eq 1 ]; echo $?)"
run refine 10k 5;          ok "refine keeps its default 2000 ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"within budget" ]]; echo $?)"
echo '{"tokenBudgets":{"triage":"lots"}}' > "$tmp/repo/.claude/optivem.json"
run triage 1k 1;           ok "a bad budget: exit 2" "$([ $rc -eq 2 ]; echo $?)"
rm "$tmp/repo/.claude/optivem.json"

printf 'token-budget.test.sh: %d passed, %d failed\n' "$pass" "$fail"; [ "$fail" -eq 0 ]
