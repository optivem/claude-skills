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

# --in-session-repos <N> (optivem/claude-skills#948): an in-session triage over several repos adds the fixed 18k.
run triage 34k 13 --in-session-repos 8; ok "34k for 13 in session over 8 repos (budget 31k): within 2x ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"budget of ~31k"*"over budget" ]]; echo $?)"
run triage 29k 9 --in-session-repos 8; ok "29k for 9 in session over 8 repos (budget 27k): within 2x ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"budget of ~27k"*"over budget" ]]; echo $?)"
run triage 63k 13 --in-session-repos 8; ok "a real overrun is still over 2x ($out)" "$([ $rc -eq 1 ]; echo $?)"
run triage 34k 13 --in-session-repos 1; ok "one repo: no fixed part ($out)" "$([ $rc -eq 1 ] && [[ "$out" == *"budget of ~13k"* ]]; echo $?)"
run triage 68k 5 --subagent; ok "a subagent pass is judged as before: budget 35k ($out)" "$([[ "$out" == *"budget of ~35k"* ]]; echo $?)"
run triage 9k 9 --in-session-repos 8 --subagent; ok "--in-session-repos with --subagent: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run refine 9k 9 --in-session-repos 8; ok "--in-session-repos is triage only: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run triage 9k 9 --in-session-repos; ok "--in-session-repos without a count: exit 2" "$([ $rc -eq 2 ]; echo $?)"
echo '{"tokenBudgets":{"triagePass":0}}' > "$tmp/repo/.claude/optivem.json"
run triage 34k 13 --in-session-repos 8; ok "triagePass 0: 34k for 13 is over 2x ($out)" "$([ $rc -eq 1 ]; echo $?)"
rm "$tmp/repo/.claude/optivem.json"

# tokenBudgets setting (optivem/claude-skills#548): a changed budget changes the verdict
echo '{"tokenBudgets":{"triage":4000,"subagent":10000}}' > "$tmp/repo/.claude/optivem.json"
run triage 8k 5;           ok "triage budget 4000: 8k for 5 is within ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"within budget" ]]; echo $?)"
run triage 68k 5 --subagent; ok "subagent start-up 10000: budget 30k, 68k is over 2x ($out)" "$([ $rc -eq 1 ]; echo $?)"
run refine 10k 5;          ok "refine keeps its default 2000 ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"within budget" ]]; echo $?)"
echo '{"tokenBudgets":{"triage":"lots"}}' > "$tmp/repo/.claude/optivem.json"
run triage 1k 1;           ok "a bad budget: exit 2" "$([ $rc -eq 2 ]; echo $?)"
rm "$tmp/repo/.claude/optivem.json"

# --split (optivem/claude-skills#924): the tokens per kind of a run log, the missing figures, and the offer.
line() { printf '1\tend\t%s\t%s\tok\t%s\t%s\n' "$@"; }   # <ticket> <step> <tokens> <agent id>
has() { ok "$1 ($out)" "$(grep -qxF -- "$2" <<<"$out"; echo $?)"; }
hasnt() { ok "$1 ($out)" "$(! grep -qF -- "$2" <<<"$out"; echo $?)"; }
s="$tmp/split.tsv"
{ line o/r#1 worker 60000 w1; line o/r#2 worker 70000 w2; line o/r#1 review 10000 r1; line o/r#1 review 20000 r1
  line - "subagent pre-work" 10000 p1; line o/r#1 gate "" ""; line - pull "" ""; } > "$s"
run --split "$s"; ok "within budget: exit 0" "$rc"
has "within: each kind with its share, a resumed agent once, the average" "Tokens by kind: workers 130k (81%, 2 agents), reviews 20k (12%, 1 agent), pre-work 10k (6%, 1 agent); 160k in all, ~80k per ticket for 2 ticket(s) against a budget of ~200k"
has "within: the verdict" "Token verdict: within budget"
hasnt "within: nothing offered" "Offer:"
hasnt "within: no missing figures" "No figure"
run --split "$s" --tickets 1; ok "over budget: exit 1" "$([ $rc -eq 1 ]; echo $?)"
has "over: the verdict" "Token verdict: over budget (1.6x)"
has "over: the main causes" "Main causes: workers 81%, reviews 12%, pre-work 6%; 1 review agent for 1 ticket(s); the most tokens: worker o/r#2 70k, worker o/r#1 60k, review o/r#1 20k"
has "over: the offer, with the figure" 'Offer: a ticket to investigate the token usage, "Token usage: implement run at 1.6x its budget", with these figures (created only on your yes)'
{ line o/r#1 worker 59000 w1; line o/r#1 review 41000 r1; line o/r#2 worker 0 w2; } > "$s"
run --split "$s"; ok "a high review share within budget: exit 1" "$([ $rc -eq 1 ]; echo $?)"
has "high reviews: the verdict" "Token verdict: within budget; reviews 41%, above the 30% limit"
has "high reviews: the offer" 'Offer: a ticket to investigate the token usage, "Token usage: implement run within budget, reviews 41% of it", with these figures (created only on your yes)'
echo '{"reviewSharePercent":41}' > "$tmp/repo/.claude/optivem.json"
run --split "$s"; ok "reviewSharePercent 41: 41% is not above it ($out)" "$rc"
echo '{"reviewSharePercent":101}' > "$tmp/repo/.claude/optivem.json"
run --split "$s"; ok "reviewSharePercent over 100: exit 2" "$([ $rc -eq 2 ]; echo $?)"
rm "$tmp/repo/.claude/optivem.json"
{ line o/r#1 worker 60000 w1; line o/r#2 worker "" w2; line o/r#3 worker "" w2; line o/r#1 review 10000 ""; line o/r#4 inline "" ""; } > "$s"
run --split "$s"; ok "missing figures, within: exit 0" "$rc"
has "missing: named, one agent of two tickets once, no average" "No figure for 2 steps: worker o/r#2 o/r#3, inline o/r#4; the total is at least this, so no average per ticket"
hasnt "missing: no average" "~70k per ticket"
has "missing: the verdict says so" "Token verdict: within budget on the recorded figures only"
{ line o/r#1 worker "" ""; line o/r#1 gate "" ""; } > "$s"
run --split "$s"; ok "no figure at all: exit 0" "$rc"
has "no figure at all: not measured, never within budget" "Token verdict: not measured"
has "no figure at all: the step is named" "No figure for 1 step: worker o/r#1"
run --split "$tmp/none.tsv"; ok "--split with no log: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run --split "$s" --tickets 0; ok "--split --tickets 0: exit 2" "$([ $rc -eq 2 ]; echo $?)"

# Steps named `work` are workers, not pre-work (optivem/claude-skills#949): counted, budgeted and named when unmeasured.
{ line o/r#1 work 60000 w1; line o/r#2 work 70000 w2; line o/r#1 review 20000 r1; line o/r#3 work "" w3; } > "$s"
run --split "$s"; ok "steps named work: exit 0" "$rc"
has "work counts as workers, its tickets counted" "Tokens by kind: workers 130k (87%, 2 agents), reviews 20k (13%, 1 agent), pre-work 0 (0%, 0 agents); 150k in all for 3 ticket(s) against a budget of ~300k"
has "an unmeasured work step is named" "No figure for 1 step: work o/r#3; the total is at least this, so no average per ticket"

# A malformed row stops both readers with the file and line (review of optivem/claude-skills#924); start rows, rows
# without the agent id, blank lines and CRLF endings stay accepted.
err() { bash "$scripts/token-budget.sh" "$@" 2>&1 >/dev/null; }
good="$(printf '1\tstart\to/r#1\tworker\t\t\n2\tend\to/r#1\tworker\tdone\t100')"
printf '%s\n\n%s\r\n' "$good" "$(printf '3\tend\to/r#1\tgate\tpass\t')" > "$s"
run --split "$s"; ok "start, id-less, blank and CRLF rows: exit 0" "$rc"
has "they are read as before" "Token verdict: within budget"
run --run-tokens "$s"; ok "--run-tokens reads them too ($out)" "$([ $rc -eq 0 ] && [ "$out" = 100 ]; echo $?)"
bad() {  # <name> <row>: the row as line 3 of a good log
  printf '%s\n%s\n' "$good" "$2" > "$s"
  for m in --split --run-tokens; do
    run "$m" "$s"; ok "$m, $1: exit 2, nothing on stdout ($rc, $out)" "$([ $rc -eq 2 ] && [ -z "$out" ]; echo $?)"
    ok "$m, $1: names the file and line" "$(grep -qF "$s line 3" <<<"$(err "$m" "$s")"; echo $?)"
  done
}
bad "a space-separated row" "3 end o/r#1 worker done 999999999"
bad "a token count that is no number" "$(printf '3\tend\to/r#1\tworker\tdone\t12k')"
bad "an unknown event" "$(printf '3\tstop\to/r#1\tworker\tdone\t12')"
bad "a time that is no number" "$(printf 'x\tend\to/r#1\tworker\tdone\t12')"
printf '%s\n' "$good" > "$s"; chmod 000 "$s"
if [ -r "$s" ]; then echo "SKIP: an unreadable log (this platform or user can read a chmod 000 file)"
else
  run --split "$s"; ok "an unreadable log: --split exits 2, never 1" "$([ $rc -eq 2 ]; echo $?)"
  run --run-tokens "$s"; ok "an unreadable log: --run-tokens exits 2" "$([ $rc -eq 2 ]; echo $?)"
fi
chmod 600 "$s"
{ line o/r#1 worker 59000 w1; line o/r#1 review 41000 r1; line o/r#2 worker "" w2; } > "$s"
run --split "$s"; ok "missing figures and high reviews: exit 1" "$([ $rc -eq 1 ]; echo $?)"
has "the offer's title claims only the recorded figures" 'Offer: a ticket to investigate the token usage, "Token usage: implement run within budget on the recorded figures only, reviews 41% of the recorded tokens", with these figures (created only on your yes)'

# A continued agent whose new total is not logged (optivem/claude-skills#963) is named, never counted at its old total.
{ line o/r#1 work 59000 w1; line o/r#1 review 41000 r1; printf '1\tstart\to/r#1\treview\t\t\tr1\n'; } > "$s"
run --split "$s"; ok "continued with no new total: exit 0" "$rc"
has "continued: left out of its kind" "Tokens by kind: workers 59k (100%, 1 agent), reviews 0 (0%, 0 agents), pre-work 0 (0%, 0 agents); 59k in all for 1 ticket(s) against a budget of ~100k"
has "continued: named" "No figure for 1 step: review o/r#1 (continued, its new total not logged); the total is at least this, so no average per ticket"
line o/r#1 review 45000 r1 >> "$s"
run --split "$s"; hasnt "continued, then its new total logged: nothing missing" "No figure"

printf 'token-budget.test.sh: %d passed, %d failed\n' "$pass" "$fail"; [ "$fail" -eq 0 ]
