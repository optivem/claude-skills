#!/usr/bin/env bash
# Tests for token-budget.sh (optivem/claude-skills#403): within budget, over budget (up to 2x), over 2x (exit 1),
# the subagent start-up allowance, `k` suffix, bad arguments. No network.
# Run: bash scripts/tests/token-budget.test.sh
set -uo pipefail
unset CLAUDE_CODE_SESSION_ID   # run-log.sh records it as a line of its own (optivem/claude-skills#984)
scripts="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
# the settings are read from the current directory's repo; a scratch repo and HOME keep the real ones out
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; mkdir -p "$HOME" "$tmp/repo/.claude"; git -C "$tmp/repo" init -q; cd "$tmp/repo"
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; fi; }
run() { out="$(bash "$scripts/token-budget.sh" "$@" 2>/dev/null)"; rc=$?; }

run triage 4k 5;           ok "5 tickets, 4k, direct: within ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"within budget" ]]; echo $?)"
run triage 20k 5;          ok "20k for 5: over budget, exit 0 ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"over budget" ]]; echo $?)"
run triage 68k 5;          ok "the 68k baseline for 5, direct: over 2x, exit 1 ($out)" "$([ $rc -eq 1 ] && [[ "$out" == *"OVER 2x"* ]]; echo $?)"
run triage 68k 5 --subagent; ok "68k for 5 in a subagent (budget 45k): 1.5x, no gap ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"over budget" ]]; echo $?)"
run triage 91k 5 --subagent; ok "91k for 5 in a subagent: over 2x ($out)" "$([ $rc -eq 1 ]; echo $?)"
run refine 75k 19 --subagent; ok "the refine baseline 75k for 19 (budget 68k): over budget only ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"over budget" ]]; echo $?)"
run implement 1600000 2;   ok "implement 1600000 for 2 (no size: medium, budget 1300k): over budget ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"1.2x"* ]]; echo $?)"
run implement 2800000 2;   ok "implement 2800000 for 2: over 2x" "$([ $rc -eq 1 ]; echo $?)"
run bogus 1k 1;            ok "unknown stage: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run triage abc 1;          ok "bad tokens: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run triage 1k 0;           ok "zero units: exit 2" "$([ $rc -eq 2 ]; echo $?)"

# An agent's figure is read from its transcript (optivem/claude-skills#964): one request of <n> input tokens here.
export OPTIVEM_TRANSCRIPTS="$tmp/transcripts"; tr_dir="$OPTIVEM_TRANSCRIPTS/p/s/subagents"; mkdir -p "$tr_dir"
transcript() { printf '{"type":"assistant","message":{"id":"m1","usage":{"input_tokens":%s}}}\n' "$2" > "$tr_dir/agent-$1.jsonl"; }

# --run-tokens (optivem/claude-skills#566): the run log's processed tokens, summed, feed the loop's budget stop.
log="$tmp/run-log.tsv"
bash "$scripts/run-log.sh" --file "$log" start worker --ticket o/r#1
bash "$scripts/run-log.sh" --file "$log" end worker "done" 84000 --ticket o/r#1 --agent a1
bash "$scripts/run-log.sh" --file "$log" end review "ok" 12000 --ticket o/r#1 --agent a2
bash "$scripts/run-log.sh" --file "$log" end gate "pass" --ticket o/r#1
transcript a1 840000; transcript a2 120000
run --run-tokens "$log";   ok "--run-tokens sums the processed tokens, not the logged context sizes ($out)" "$([ $rc -eq 0 ] && [ "$out" = 960000 ]; echo $?)"
run implement "$out" 1;    ok "the measured count drives the budget check ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"~960k tokens for 1 ticket"* ]]; echo $?)"
# One request logged on two lines counts once, by its larger figure; each kind of token at its price (1000 input, 800
# 5-minute and 200 one-hour cache write, 10000 cache read, 100 output = 3900); a later request adds to it.
u='"usage":{"input_tokens":1000,"cache_creation_input_tokens":1000,"cache_creation":{"ephemeral_1h_input_tokens":200},"cache_read_input_tokens":10000,"output_tokens":100}'
{ echo '{"type":"assistant","message":{"id":"m1","usage":{"input_tokens":1000,"output_tokens":1}}}'
  echo "{\"type\":\"assistant\",\"message\":{\"id\":\"m1\",$u}}"; echo '{"type":"user","message":{}}'
  echo '{"type":"assistant","message":{"id":"m2","usage":{"input_tokens":100}}}'; echo '{"type":"assi'; } > "$tr_dir/agent-a3.jsonl"
printf '1\tend\to/r#1\tworker\tdone\t50\ta3\n2\tend\to/r#1\tworker\tfixed\t60\ta3\n' > "$tmp/priced.tsv"
run --run-tokens "$tmp/priced.tsv"; ok "--run-tokens weighs by price, a request and a resumed agent once ($out)" "$([ $rc -eq 0 ] && [ "$out" = 4000 ]; echo $?)"
# No transcript: never the context size in its place.
printf '1\tend\to/r#1\tworker\tdone\t50000\tgone\n' > "$tmp/gone.tsv"
out="$(bash "$scripts/token-budget.sh" --run-tokens "$tmp/gone.tsv" 2>"$tmp/err")"; rc=$?
ok "no transcript: 0, said on stderr ($out)" "$([ $rc -eq 0 ] && [ "$out" = 0 ] && grep -q 'no processed-token figure for 1 agent step' "$tmp/err"; echo $?)"
run --split "$tmp/gone.tsv"; ok "no transcript: --split names the step" "$(grep -qxF 'No figure for 1 step: worker o/r#1 (no transcript)' <<<"$out"; echo $?)"
ok "the weights are those of skill-timings.sh" "$(diff <(sed -n '/def weighted:/,/output_tokens \/\/ 0);/p' "$scripts/skill-timings.sh") <(sed -n '/def weighted:/,/output_tokens \/\/ 0);/p' "$scripts/token-budget.sh" | sed "s/);'$/);/; s/^weighted_jq='//") >/dev/null; echo $?)"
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
run triage 70k 13 --in-session-repos 8; ok "70k for 13 in session over 8 repos (budget 57k): within 2x ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"budget of ~57k"*"over budget" ]]; echo $?)"
run triage 55k 9 --in-session-repos 8; ok "55k for 9 in session over 8 repos (budget 45k): within 2x ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"budget of ~45k"*"over budget" ]]; echo $?)"
run triage 115k 13 --in-session-repos 8; ok "a real overrun is still over 2x ($out)" "$([ $rc -eq 1 ]; echo $?)"
run triage 80k 13 --in-session-repos 1; ok "one repo: no fixed part ($out)" "$([ $rc -eq 1 ] && [[ "$out" == *"budget of ~39k"* ]]; echo $?)"
run triage 68k 5 --subagent; ok "a subagent pass gets no fixed part: budget 45k ($out)" "$([[ "$out" == *"budget of ~45k"* ]]; echo $?)"
run triage 9k 9 --in-session-repos 8 --subagent; ok "--in-session-repos with --subagent: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run refine 9k 9 --in-session-repos 8; ok "--in-session-repos is triage only: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run triage 9k 9 --in-session-repos; ok "--in-session-repos without a count: exit 2" "$([ $rc -eq 2 ]; echo $?)"
echo '{"tokenBudgets":{"triagePass":0}}' > "$tmp/repo/.claude/optivem.json"
run triage 80k 13 --in-session-repos 8; ok "triagePass 0: 80k for 13 is over 2x ($out)" "$([ $rc -eq 1 ]; echo $?)"
rm "$tmp/repo/.claude/optivem.json"

# --mockups <N> (optivem/claude-skills#980): each page adds 75k to the refine budget; the run that drew the ticket stands out.
run refine 939000 8 --subagents 4 --mockups 3; ok "8 tickets, 4 subagents, 3 pages: 16k + 120k + 225k = 361k, 939k is over 2x ($out)" "$([ $rc -eq 1 ] && [[ "$out" == *"8 ticket(s), 3 mockup page(s) ("*"budget of ~361k"*"OVER 2x"* ]]; echo $?)"
run refine 167k 1 --subagent --mockups 1; ok "the measured page helper (167k against 107k): over budget only ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"budget of ~107k"*"over budget" ]]; echo $?)"
run triage 10k 5 --mockups 1; ok "--mockups is refine only: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run refine 10k 5 --mockups; ok "--mockups without a count: exit 2" "$([ $rc -eq 2 ]; echo $?)"
echo '{"tokenBudgets":{"mockup":100000}}' > "$tmp/repo/.claude/optivem.json"
run refine 167k 1 --subagent --mockups 1; ok "the mockup setting changes the budget ($out)" "$([[ "$out" == *"budget of ~132k"* ]]; echo $?)"
rm "$tmp/repo/.claude/optivem.json"

# --errors <N> (optivem/claude-skills#1003): N of the units are error reports with no Done when, at their own 5k allowance.
run refine 100k 16 --subagent --errors 14; ok "16 tickets, 14 error reports: 2x2k + 14x5k + 30k = 104k, 100k within ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"16 ticket(s), 14 of them error report(s) ("*"budget of ~104k"*"within budget" ]]; echo $?)"
run refine 182k 16 --subagent --errors 14; ok "the measured run that traced every cause: 182k is over budget ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"1.7x: over budget" ]]; echo $?)"
run refine 10k 5 --bare 3 --errors 3; ok "bare and error reports together more than tickets: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run triage 10k 5 --errors 1; ok "--errors is refine only: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run refine 10k 5 --errors; ok "--errors without a count: exit 2" "$([ $rc -eq 2 ]; echo $?)"
echo '{"tokenBudgets":{"errorReport":10000}}' > "$tmp/repo/.claude/optivem.json"
run refine 100k 16 --subagent --errors 14; ok "the errorReport setting changes the budget ($out)" "$([[ "$out" == *"budget of ~174k"* ]]; echo $?)"
rm "$tmp/repo/.claude/optivem.json"

# --human <N> (optivem/claude-skills#987): N of the units are human tickets, at their own 2k allowance, named in the line.
run triage 95k 45 --subagent --human 26; ok "45 tickets, 26 human: 19x3k + 26x2k + 30k = 139k, 95k within ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"for 45 ticket(s), 26 of them human ("*"budget of ~139k"*"within budget" ]]; echo $?)"
run triage 350k 45 --subagents 2 --human 26; ok "a wasteful pass is still over 2x ($out)" "$([ $rc -eq 1 ]; echo $?)"
run triage 10k 5 --human 6; ok "more human than tickets: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run refine 10k 5 --human 1; ok "--human is triage only: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run triage 10k 5 --human; ok "--human without a count: exit 2" "$([ $rc -eq 2 ]; echo $?)"

# the measured pass of optivem/claude-skills#1040: 55 tickets, 17 human, 223k, is under 2x at 3k per ticket
run triage 223k 55 --subagent --human 17; ok "the 55-ticket pass: budget 178k, 1.3x ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"budget of ~178k"*"over budget" ]]; echo $?)"

# tokenBudgets setting (optivem/claude-skills#548): a changed budget changes the verdict
echo '{"tokenBudgets":{"triage":4000,"subagent":10000}}' > "$tmp/repo/.claude/optivem.json"
run triage 19k 5;          ok "triage budget 4000: 19k for 5 is within ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"within budget" ]]; echo $?)"
run triage 68k 5 --subagent; ok "subagent start-up 10000: budget 30k, 68k is over 2x ($out)" "$([ $rc -eq 1 ]; echo $?)"
run refine 10k 5;          ok "refine keeps its default 2000 ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"within budget" ]]; echo $?)"
echo '{"tokenBudgets":{"triage":"lots"}}' > "$tmp/repo/.claude/optivem.json"
run triage 1k 1;           ok "a bad budget: exit 2" "$([ $rc -eq 2 ]; echo $?)"
rm "$tmp/repo/.claude/optivem.json"

# --split (optivem/claude-skills#924): the tokens per kind of a run log, the missing figures, and the offer.
line() {  # <ticket> <step> <tokens> <agent id>: the log row, and the agent's transcript with that figure
  printf '1\tend\t%s\t%s\tok\t%s\t%s\n' "$@"
  if [ -n "$4" ]; then if [ -n "$3" ]; then transcript "$4" "$3"; else rm -f "$tr_dir/agent-$4.jsonl"; fi; fi
}
# the --split cases keep their small figures: a budget of 100k per ticket
split_cfg() { echo "{\"tokenBudgets\":{\"implement\":100000,\"implementSmall\":100000,\"implementBig\":100000}${1:+,$1}}" > "$tmp/repo/.claude/optivem.json"; }
split_cfg
has() { ok "$1 ($out)" "$(grep -qxF -- "$2" <<<"$out"; echo $?)"; }
hasnt() { ok "$1 ($out)" "$(! grep -qF -- "$2" <<<"$out"; echo $?)"; }
s="$tmp/split.tsv"
{ line o/r#1 worker 60000 w1; line o/r#2 worker 70000 w2; line o/r#1 review 10000 r1; line o/r#1 review 20000 r1
  line - "subagent pre-work" 10000 p1; line o/r#1 gate "" ""; line - pull "" ""; } > "$s"
run --split "$s"; ok "within budget: exit 0" "$rc"
has "within: each kind with its share, a resumed agent once, the average" "Tokens by kind: workers 130k (81%, 2 agents), reviews 20k (12%, 1 agent), pre-work 10k (6%, 1 agent); 160k in all, ~80k per ticket for 2 ticket(s) against a budget of ~200k (2 with no size, at the medium figure); processed tokens, weighted by price, from the agents' transcripts"
has "within: the verdict" "Token verdict: within budget"
hasnt "within: nothing offered" "Offer:"
hasnt "within: no missing figures" "No figure"
run --split "$s" --tickets 1; ok "over budget: exit 1" "$([ $rc -eq 1 ]; echo $?)"
has "over: the verdict" "Token verdict: over budget (1.6x)"
has "over: the main causes" "Main causes: workers 81%, reviews 12%, pre-work 6%; 1 review agent for 1 ticket(s); the most tokens: worker o/r#2 70k, worker o/r#1 60k, review o/r#1 20k"
has "over: the offer, with the figure" 'Offer: a ticket to investigate the token usage, "Token usage: implement run at 1.6x its budget", with these figures (created only on your yes)'
# a run of fewer than 3 tickets within its budget is not judged on the review share (optivem/claude-skills#1125)
{ line o/r#1 worker 59000 w1; line o/r#1 review 41000 r1; line o/r#2 worker 0 w2; } > "$s"
run --split "$s"; ok "2 tickets within budget, high reviews: exit 0" "$rc"
has "2 tickets within budget: the share, and why not counted" "Token verdict: within budget; reviews 41%, above the 30% limit, not counted: fewer than 3 tickets and not over budget, and the fixed cost of a review does not average out over so few"
hasnt "2 tickets within budget: nothing offered" "Offer:"
{ line o/r#1 worker 177000 w1; line o/r#1 review 123000 r1; line o/r#2 worker 0 w2; } > "$s"
run --split "$s"; ok "2 tickets over budget, high reviews: exit 1" "$([ $rc -eq 1 ]; echo $?)"
has "2 tickets over budget: judged" "Token verdict: over budget (1.5x); reviews 41%, above the 30% limit"
{ line o/r#1 worker 59000 w1; line o/r#1 review 41000 r1; line o/r#2 worker 0 w2; line o/r#3 worker 0 w3; } > "$s"
run --split "$s"; ok "a high review share within budget: exit 1" "$([ $rc -eq 1 ]; echo $?)"
has "high reviews: the verdict" "Token verdict: within budget; reviews 41%, above the 30% limit"
has "high reviews: the offer" 'Offer: a ticket to investigate the token usage, "Token usage: implement run within budget, reviews 41% of it", with these figures (created only on your yes)'
split_cfg '"reviewSharePercent":41'
run --split "$s"; ok "reviewSharePercent 41: 41% is not above it ($out)" "$rc"
split_cfg '"reviewSharePercent":101'
run --split "$s"; ok "reviewSharePercent over 100: exit 2" "$([ $rc -eq 2 ]; echo $?)"
split_cfg
{ line o/r#1 worker 60000 w1; line o/r#2 worker "" w2; line o/r#3 worker "" w2; line o/r#1 review 10000 r9; line o/r#4 inline "" ""; } > "$s"
run --split "$s"; ok "missing figures, within: exit 0" "$rc"
has "missing: named, one agent of two tickets once, no average" "No figure for 2 steps: worker o/r#2 o/r#3 (no transcript), inline o/r#4 (no agent id); the total is at least this, so no average per ticket"
hasnt "missing: no average" "~70k per ticket"
has "missing: the verdict says so" "Token verdict: within budget on the recorded figures only"
{ line o/r#1 worker "" ""; line o/r#1 gate "" ""; } > "$s"
run --split "$s"; ok "no figure at all: exit 0" "$rc"
has "no figure at all: not measured, never within budget" "Token verdict: not measured"
has "no figure at all: the step is named" "No figure for 1 step: worker o/r#1 (no agent id)"
run --split "$tmp/none.tsv"; ok "--split with no log: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run --split "$s" --tickets 0; ok "--split --tickets 0: exit 2" "$([ $rc -eq 2 ]; echo $?)"

# Steps named `work` are workers, not pre-work (optivem/claude-skills#949): counted, budgeted and named when unmeasured.
{ line o/r#1 work 60000 w1; line o/r#2 work 70000 w2; line o/r#1 review 20000 r1; line o/r#3 work "" w3; } > "$s"
run --split "$s"; ok "steps named work: exit 0" "$rc"
has "work counts as workers, its tickets counted" "Tokens by kind: workers 130k (87%, 2 agents), reviews 20k (13%, 1 agent), pre-work 0 (0%, 0 agents); 150k in all for 3 ticket(s) against a budget of ~300k (3 with no size, at the medium figure); processed tokens, weighted by price, from the agents' transcripts"
has "an unmeasured work step is named" "No figure for 1 step: work o/r#3 (no transcript); the total is at least this, so no average per ticket"

# A malformed row stops both readers with the file and line (review of optivem/claude-skills#924); start rows, rows
# without the agent id, blank lines and CRLF endings stay accepted.
err() { bash "$scripts/token-budget.sh" "$@" 2>&1 >/dev/null; }
good="$(printf '1\tstart\to/r#1\tworker\t\t\n2\tend\to/r#1\tworker\tdone\t100\tg1')"; transcript g1 100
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
{ line o/r#1 worker 59000 w1; line o/r#1 review 41000 r1; line o/r#2 worker "" w2; line o/r#3 worker 0 w3; } > "$s"
run --split "$s"; ok "missing figures and high reviews: exit 1" "$([ $rc -eq 1 ]; echo $?)"
has "the offer's title claims only the recorded figures" 'Offer: a ticket to investigate the token usage, "Token usage: implement run within budget on the recorded figures only, reviews 41% of the recorded tokens", with these figures (created only on your yes)'

# The printed line says what the figure is (optivem/claude-skills#964); a continued agent's transcript holds all its work,
# so its figure is complete whether or not its new total was logged.
{ line o/r#1 work 59000 w1; line o/r#1 review 41000 r1; printf '1\tstart\to/r#1\treview\t\t\tr1\n'; } > "$s"
run --split "$s"; ok "the line names the figure" "$(grep -q '; processed tokens, weighted by price, from the agents. transcripts$' <<<"$out"; echo $?)"
hasnt "continued: nothing missing" "No figure"

# The leading session (optivem/claude-skills#984): its own transcript over the log's lines, inline steps by their window.
split_cfg
sess() {  # <epoch> <request id> <input tokens>: one request of session L
  printf '{"type":"assistant","timestamp":"%s.500Z","message":{"id":"%s","usage":{"input_tokens":%s}}}\n' "$(jq -nr "$1 | todate[0:19]" | tr -d '\r')" "$2" "$3"
}
t0=1800000000
{ sess $((t0 - 10)) before 999000; sess $((t0 + 10)) q1 100000; sess $((t0 + 10)) q1 100000; sess $((t0 + 110)) q2 626000
  echo '{"type":"user","message":{}}'; sess $((t0 + 300)) q3 4000; sess $((t0 + 999)) after 999000; } > "$OPTIVEM_TRANSCRIPTS/p/L.jsonl"
transcript w1 60000
{ printf '%s\tsession\t-\t-\tL\t\n' $t0
  printf '%s\tend\to/r#1\tworker\tok\t50\tw1\n' $t0
  printf '%s\tstart\to/r#4\tinline\t\t\n' $((t0 + 100))
  printf '%s\tend\to/r#4\tinline\tdone\t\n' $((t0 + 200))
  printf '%s\tend\t-\tpush\tok\t\n' $((t0 + 400)); } > "$s"
run --split "$s"; ok "with a leading session: exit 0" "$rc"
has "the orchestrator is a kind of its own, between the first and last line" "Leading session: orchestrator 730k (its transcript between the log's first and last line, weighted like the agents'; its inline steps are in it; not counted in the verdict: tokenBudgets.implement was set from agents only)"
has "an inline step: at most its window" "Inline, at most (the leading session's tokens in the step's time window, where other work can fall too; part of the orchestrator figure, not added to it or to the total): inline o/r#4 626k"
has "the total is the agents' only, no average" "Tokens by kind: workers 60k (100%, 1 agent), reviews 0 (0%, 0 agents), pre-work 0 (0%, 0 agents); 60k in all for 2 ticket(s) against a budget of ~200k (2 with no size, at the medium figure); processed tokens, weighted by price, from the agents' transcripts"
has "the verdict is on the agents only" "Token verdict: within budget on the recorded figures only"
hasnt "the inline step has a figure" "No figure"
run --run-tokens "$s"; ok "--run-tokens stays the agents' ($out)" "$([ "$out" = 60000 ]; echo $?)"
sed 's/\tL\t$/\tgone\t/' "$s" > "$tmp/nosess.tsv"
run --split "$tmp/nosess.tsv"
has "no transcript: said, never 0" "Leading session: orchestrator not measured: no transcript for session gone on this computer"
has "the inline step then has no figure" "No figure for 1 step: inline o/r#4 (no agent id); the total is at least this, so no average per ticket"
grep -v "$(printf '\tsession\t')" "$s" > "$tmp/nosess.tsv"
run --split "$tmp/nosess.tsv"; has "no session id: said" "Leading session: orchestrator not measured: no session id in the run log"
# a second session that writes the same log is measured over its own lines, never ignored
sess $((t0 + 400)) m1 10000 > "$OPTIVEM_TRANSCRIPTS/p/M.jsonl"
{ cat "$s"; printf '%s\tsession\t-\t-\tM\t\n' $((t0 + 400)); printf '%s\tend\t-\tpush\tok\t\n' $((t0 + 400)); } > "$tmp/two.tsv"
run --split "$tmp/two.tsv"; ok "two sessions: both counted ($out)" "$(grep -q '^Leading session: orchestrator 740k (2 sessions wrote this log' <<<"$out"; echo $?)"

# --state (optivem/claude-skills#1020): every ticket the run worked is counted, also the later ones of a lane.
st="$tmp/state.tsv"
row() { printf 'a\to/r#%s\tT\tsonnet\tsmall\t%s\t-\t-\t-\t-\n' "$1" "$2"; }   # <number> <status>
{ echo '# lane ref title model size status start end tokens sha'; row 1 done; row 2 committed; row 3 reviewing; } > "$st"
line o/r#1 worker 240000 w1 > "$s"
run --split "$s" --state "$st"
ok "a lane of three tickets, one worker: 3 counted, within budget ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"~80k per ticket for 3 ticket(s) against a budget of ~300k"* ]]; echo $?)"
{ row 1 done; row 2 blocked; row 3 stuck; row 4 rerun; row 5 done; row 6 done; row 7 blocked; row 8 queued; row 9 running; } > "$st"
run --split "$s" --state "$st" --skipped "o/r#7" --already-done "o/r#5, o/r#6"
ok "skipped, already done, queued and running are not counted ($out)" "$([[ "$out" == *"for 4 ticket(s) against"* ]]; echo $?)"
{ row 1 queued; row 2 done; } > "$st"
run --split "$s" --state "$st" --already-done "o/r#2"
ok "nothing worked: no ticket to budget against, never the log's count ($out)" "$(grep -qxF 'Token verdict: no ticket to budget against' <<<"$out"; echo $?)"
run --split "$s"; has "no --state: said" "Tickets: counted from the run log's rows only (no --state), where a lane's later tickets are missing"
echo 'o/r#1 done' > "$st"
run --split "$s" --state "$st"; ok "a malformed state file: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run --split "$s" --state "$tmp/no-state"; ok "no state file: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run --split "$s" --skipped o/r#1; ok "--skipped without --state: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run --split "$s" --tickets 1 --state "$st"; ok "--tickets with --state: exit 2" "$([ $rc -eq 2 ]; echo $?)"

# Budget by ticket size (optivem/claude-skills#1021): small + medium + big figures; no size uses the medium one, said.
echo '{"tokenBudgets":{"implementSmall":50000,"implement":100000,"implementBig":500000}}' > "$tmp/repo/.claude/optivem.json"
sized() { printf 'a\to/r#%s\tT\tsonnet\t%s\t%s\t-\t-\t-\t-\n' "$1" "$2" "$3"; }   # <number> <size> <status>
{ sized 1 small done; sized 2 medium done; sized 3 big done; sized 4 - done; sized 5 big queued; } > "$st"
line o/r#1 worker 240000 w1 > "$s"
run --split "$s" --state "$st"
ok "mixed sizes: 50k + 100k + 500k + one unsized 100k = 750k ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"for 4 ticket(s) against a budget of ~750k (1 with no size, at the medium figure);"* ]]; echo $?)"
run implement 900k --state "$st"
ok "the stage line by size: 900k against 750k ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"for 4 ticket(s), 1 with no size, at the medium figure ("*"budget of ~750k, 1.2x: over budget" ]]; echo $?)"
run implement 900k --state "$st" --skipped o/r#3
ok "a skipped ticket leaves the budget: 250k, over 2x ($out)" "$([ $rc -eq 1 ] && [[ "$out" == *"for 3 ticket(s)"*"budget of ~250k"* ]]; echo $?)"
{ sized 1 small done; sized 2 big done; } > "$st"
run implement 100k --state "$st"
ok "all sized: nothing said about sizes ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"budget of ~550k"* ]] && [[ "$out" != *"no size"* ]]; echo $?)"
run implement 100k 2
ok "a bare count: every ticket medium, said ($out)" "$([[ "$out" == *"for 2 ticket(s), 2 with no size, at the medium figure ("*"budget of ~200k"* ]]; echo $?)"
{ sized 1 small queued; } > "$st"
run implement 100k --state "$st"; ok "nothing worked yet: said, exit 0 ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *"no ticket worked yet"* ]]; echo $?)"
run implement 100k 2 --state "$st"; ok "a count with --state: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run refine 10k --state "$st"; ok "--state is implement only: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run implement 100k 2 --skipped o/r#1; ok "--skipped without --state in the stage form: exit 2" "$([ $rc -eq 2 ]; echo $?)"
rm "$tmp/repo/.claude/optivem.json"

# --run-budget (optivem/claude-skills#1101): the whole run's tokens, the leading session's included, against
# implement.tokenBudget, before each new ticket.
export OPTIVEM_TRANSCRIPTS="$tmp/budget-transcripts"; agents="$OPTIVEM_TRANSCRIPTS/p/B/subagents"; mkdir -p "$agents"
req() { printf '{"type":"assistant","timestamp":"%s.500Z","message":{"id":"%s","usage":{"input_tokens":%s}}}\n' "$(jq -nr "$1 | todate[0:19]" | tr -d '\r')" "$2" "$3"; }
lead() { { req $((t0 - 10)) old 900000000; req $((t0 + 10)) q1 "$1"; req $((t0 + 10)) q1 "$1"; } > "$OPTIVEM_TRANSCRIPTS/p/B.jsonl"; }
cfg() { echo "{\"implement\":{\"tokenBudget\":$1}}" > "$tmp/repo/.claude/optivem.json"; }
printf '%s\tsession\t-\t-\tB\t\n%s\tstart\to/r#1\tworker\t\t\n' $t0 $t0 > "$tmp/budget.tsv"
lead 3000000; rm -f "$tmp/repo/.claude/optivem.json"
run --run-budget "$tmp/budget.tsv"; ok "under the default 20M: exit 0 ($rc, $out)" "$([ $rc -eq 0 ] && [ "$out" = "run budget: 3M of 20M tokens used" ]; echo $?)"
# a worker still running (no end row, no agent id in the log) counts: its transcript is under the session
req $((t0 + 20)) a1 17000000 > "$agents/agent-run1.jsonl"
run --run-budget "$tmp/budget.tsv"; ok "reached while a ticket is in progress: exit 1 ($rc, $out)" "$([ $rc -eq 1 ] && [ "$out" = "run budget reached: 20M of 20M tokens used" ]; echo $?)"
# between tickets: the worker ended; its logged id is not counted a second time
printf '%s\tend\to/r#1\tworker\tdone\t100\trun1\n' $((t0 + 30)) >> "$tmp/budget.tsv"
cfg 25000000
run --run-budget "$tmp/budget.tsv"; ok "between tickets under a setting of 25M: once, 20M ($out)" "$([ $rc -eq 0 ] && [ "$out" = "run budget: 20M of 25M tokens used" ]; echo $?)"
cfg 19000000
run --run-budget "$tmp/budget.tsv" -C "$tmp/repo"; ok "reached between tickets: exit 1 ($out)" "$([ $rc -eq 1 ] && [ "$out" = "run budget reached: 20M of 19M tokens used" ]; echo $?)"
cfg null
run --run-budget "$tmp/budget.tsv"; ok "null: no limit ($out)" "$([ $rc -eq 0 ] && [ "$out" = "run budget: no limit (implement.tokenBudget is null)" ]; echo $?)"
cfg 0
run --run-budget "$tmp/budget.tsv"; ok "a budget of 0: exit 2" "$([ $rc -eq 2 ]; echo $?)"
cfg 25000000
# unreadable usage: said, exit 3, never zero
printf '%s\tsession\t-\t-\tgone\t\n' $t0 > "$tmp/lost.tsv"
run --run-budget "$tmp/lost.tsv"; ok "no transcript: not read, exit 3, never 0 ($rc, $out)" "$([ $rc -eq 3 ] && [ "$out" = "run budget: tokens used could not be read: no transcript for session gone on this computer (budget 25M)" ]; echo $?)"
run --run-budget "$tmp/none.tsv"; ok "no run log: not read, exit 3 ($out)" "$([ $rc -eq 3 ] && [[ "$out" == *"could not be read: no run log"* ]]; echo $?)"
printf '%s\tend\to/r#2\tworker\tdone\t100\tmissing\n' $((t0 + 40)) >> "$tmp/budget.tsv"
run --run-budget "$tmp/budget.tsv"; ok "one agent unread: at least, exit 3 ($rc, $out)" "$([ $rc -eq 3 ] && [ "$out" = "run budget: tokens used could not all be read: at least 20M of 25M (no transcript for 1 agent(s) the log names)" ]; echo $?)"
cfg 15000000
run --run-budget "$tmp/budget.tsv"; ok "the read part alone reaches it: exit 1 ($out)" "$([ $rc -eq 1 ] && [[ "$out" == "run budget reached: at least 20M of 15M"* ]]; echo $?)"
run --run-budget; ok "--run-budget without a log: exit 2" "$([ $rc -eq 2 ]; echo $?)"

# A run that goes on in another session (optivem/claude-skills#1126) counts the earlier ones, from the carry file.
ask() { printf '%s\tsession\t-\t-\t%s\t\n' "$2" "$1" > "$tmp/$1.tsv"; }
ses() { req "$2" "m$2" "$3" >> "$OPTIVEM_TRANSCRIPTS/p/$1.jsonl"; }
cfg 25000000
ask E1 $t0; ask E2 $((t0 + 100)); ask E3 $((t0 + 200))
ses E1 $((t0 + 10)) 4000000; ses E1 $((t0 + 150)) 900000000; ses E2 $((t0 + 110)) 2000000; ses E3 $((t0 + 210)) 1000000
mkdir -p "$OPTIVEM_TRANSCRIPTS/p/E1/subagents"; req $((t0 + 20)) w1 5000000 > "$OPTIVEM_TRANSCRIPTS/p/E1/subagents/agent-w1.jsonl"
carry="$tmp/carry/run.tsv"
run --carry "$tmp/E1.tsv" "$carry"; ok "--carry writes the log's session ($out)" "$([ $rc -eq 0 ] && [ "$(cat "$carry")" = "$(printf 'E1\t%s' $t0)" ]; echo $?)"
export OPTIVEM_BUDGET_CARRY="$carry"
run --run-budget "$tmp/E2.tsv"; ok "the session that goes on counts the earlier one, its agents too, up to its own start ($rc, $out)" "$([ $rc -eq 0 ] && [ "$out" = "run budget: 11M of 25M tokens used" ]; echo $?)"
run --run-budget "$tmp/E2.tsv"; ok "asked again: nothing twice ($out)" "$([ "$out" = "run budget: 11M of 25M tokens used" ] && [ "$(wc -l < "$carry")" -eq 2 ]; echo $?)"
run --run-budget "$tmp/E3.tsv"; ok "the next one counts both ($out)" "$([ "$out" = "run budget: 12M of 25M tokens used" ]; echo $?)"
cfg 12000000
run --run-budget "$tmp/E3.tsv"; ok "the run's budget is reached across sessions: exit 1 ($out)" "$([ $rc -eq 1 ]; echo $?)"
cfg 25000000
OPTIVEM_BUDGET_CARRY= run --run-budget "$tmp/E2.tsv"; ok "a command the user typed (no carry file) starts at zero ($out)" "$([ "$out" = "run budget: 2M of 25M tokens used" ]; echo $?)"
rm "$OPTIVEM_TRANSCRIPTS/p/E1.jsonl"
run --run-budget "$tmp/E2.tsv"; ok "an earlier session unread: at least, exit 3 ($rc, $out)" "$([ $rc -eq 3 ] && [ "$out" = "run budget: tokens used could not all be read: at least 3M of 25M (no transcript for session E1 on this computer)" ]; echo $?)"
OPTIVEM_BUDGET_CARRY="$tmp/nope.tsv" run --run-budget "$tmp/E2.tsv"; ok "no carry file: said, never zero ($rc, $out)" "$([ $rc -eq 3 ] && [[ "$out" == *"the earlier sessions of this run are not counted: no file $tmp/nope.tsv"* ]]; echo $?)"
echo junk > "$carry"; run --run-budget "$tmp/E2.tsv"; ok "a broken carry file: exit 2" "$([ $rc -eq 2 ]; echo $?)"
unset OPTIVEM_BUDGET_CARRY
printf '1\tend\t-\tpull\tok\t\n' > "$tmp/nosession.tsv"
run --carry "$tmp/nosession.tsv" "$tmp/x.tsv"; ok "--carry with no session id: exit 2" "$([ $rc -eq 2 ]; echo $?)"
rm "$tmp/repo/.claude/optivem.json"

printf 'token-budget.test.sh: %d passed, %d failed\n' "$pass" "$fail"; [ "$fail" -eq 0 ]
