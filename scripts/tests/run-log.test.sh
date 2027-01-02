#!/usr/bin/env bash
# Tests for scripts/run-log.sh (optivem/claude-skills#631): lines appended, durations computed, an open step shown as
# running, the per-ticket part, and posting (the run ticket's section via a stand-in issue-body.sh, the ticket comment
# via a stubbed gh). No network. Run: bash scripts/tests/run-log.test.sh
set -uo pipefail
unset CLAUDE_CODE_SESSION_ID   # run-log.sh records it as a line of its own (optivem/claude-skills#984)
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
ok() { if [ "$2" = 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }
has() { if grep -qF -- "$2" <<<"$3"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (lacks: $2)"; printf '%s\n' "$3" | sed 's/^/  | /'; fi; }
hasnt() { if grep -qF -- "$2" <<<"$3"; then fail=$((fail + 1)); echo "FAIL: $1 (has: $2)"; else pass=$((pass + 1)); fi; }
log="$tmp/run/run-log.tsv"
rl() { bash "$scripts/run-log.sh" --file "$log" "$@"; }

# 09:00:00 UTC on some day
t0=$(( 20000 * 86400 + 9 * 3600 ))
RUN_LOG_NOW=$t0 rl start pull; ok "start appends" $?
RUN_LOG_NOW=$((t0 + 5)) rl end pull "3 clones up to date"
RUN_LOG_NOW=$((t0 + 5)) rl start sonar
RUN_LOG_NOW=$((t0 + 245)) rl end sonar "21 projects, nothing filed, 140 already tracked"
RUN_LOG_NOW=$((t0 + 300)) rl start worker --ticket o/r#5
RUN_LOG_NOW=$((t0 + 300)) rl start worker --ticket o/r#6
RUN_LOG_NOW=$((t0 + 300 + 3725)) rl end worker "done abc1234" 84000 --ticket o/r#5 --agent unknown
RUN_LOG_NOW=$((t0 + 4100)) rl start gate --ticket o/r#5
RUN_LOG_NOW=$((t0 + 4130)) rl end gate "pass" --ticket o/r#5

ok "one line per start and end" "$([ "$(wc -l < "$log")" -eq 9 ] && echo 0 || echo 1)"
has "a line is tab-separated" "$(printf '%s\tend\to/r#5\tworker\tdone abc1234\t84000' $((t0 + 4025)))" "$(cat "$log")"

out="$(RUN_LOG_NOW=$((t0 + 4200)) rl render)"; ok "render exits 0" $?
has "heading" "## Run log" "$out"
has "summary: steps, span, running" "5 steps, 1h 08m from the first to the last line, 1 still running" "$out"
has "details table" "<details><summary>Steps</summary>" "$out"
has "header" "| Time (UTC) | Ticket | Step | Took | Result | Tokens |" "$out"
has "seconds" "| 09:00 |  | pull | 5s | 3 clones up to date |  |" "$out"
has "minutes" "| 09:00 |  | sonar | 4m 00s | 21 projects, nothing filed, 140 already tracked |  |" "$out"
has "hours, ticket, tokens" "| 09:05 | o/r#5 | worker | 1h 02m | done abc1234 | 84000 |" "$out"
has "an open step is running" "| 09:05 | o/r#6 | worker | running |  |  |" "$out"

one="$(rl render --ticket o/r#5)"
has "ticket part: heading" "Run log for o/r#5" "$one"
has "ticket part: no ticket column" "| Time (UTC) | Step | Took | Result | Tokens |" "$one"
has "ticket part: its gate" "| 10:08 | gate | 30s | pass |  |" "$one"
hasnt "ticket part: no other ticket" "running" "$one"
hasnt "ticket part: no run-wide step" "sonar" "$one"

# an end of a step started twice closes the newest start; tabs in a result are flattened
RUN_LOG_NOW=$((t0 + 5000)) rl start review --ticket o/r#5
RUN_LOG_NOW=$((t0 + 5060)) rl end review "$(printf 'ok\twith tab')" --ticket o/r#5 --agent unknown
has "a tab in a result is flattened" "| review | 1m 00s | ok with tab |" "$(rl render --ticket o/r#5)"

rl end gate pass notanumber >/dev/null 2>&1; ok "tokens must be a number (exit 2)" "$([ $? -eq 2 ] && echo 0 || echo 1)"
bash "$scripts/run-log.sh" render >/dev/null 2>&1; ok "no log file named: exit 2" "$([ $? -eq 2 ] && echo 0 || echo 1)"
bash "$scripts/run-log.sh" --file "$tmp/none.tsv" render >/dev/null 2>&1; ok "a missing log: exit 1" "$([ $? -eq 1 ] && echo 0 || echo 1)"
OPTIVEM_RUN_LOG="$log" bash "$scripts/run-log.sh" render >/dev/null; ok "OPTIVEM_RUN_LOG names the file" $?

# post: the full log goes to the run ticket as its `## Run log` section
cat > "$tmp/issue-body.sh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$STUB/args"; cp "$3" "$STUB/section"; echo "recorded: $1"
SH
export STUB="$tmp"
got="$(RUN_LOG_ISSUE_BODY="$tmp/issue-body.sh" rl post o/home#9)"; ok "post exits 0" $?
has "post says where" "posted: o/home#9" "$got"
has "post replaces the section through issue-body.sh" "o/home#9 --append-section" "$(cat "$tmp/args")"
has "the section starts with its heading" "## Run log" "$(head -n1 "$tmp/section")"
has "the section holds the table" "| o/r#5 | worker | 1h 02m | done abc1234 | 84000 |" "$(cat "$tmp/section")"
printf '#!/usr/bin/env bash\nexit 1\n' > "$tmp/fail.sh"
RUN_LOG_ISSUE_BODY="$tmp/fail.sh" rl post o/home#9 >/dev/null 2>&1; ok "a failed write: exit 1" "$([ $? -eq 1 ] && echo 0 || echo 1)"

# post-ticket: the ticket's own part as a comment on it
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in *" --jq .visibility") echo private; exit 0 ;; esac   # the public-text check: a private target (#973)
printf '%s\n' "$2" > "$STUB/ghpath"; for a in "$@"; do case "$a" in body=*) printf '%s' "${a#body=}" > "$STUB/ghbody" ;; esac; done
SH
chmod +x "$tmp/bin/gh"
got="$(PATH="$tmp/bin:$PATH" rl post-ticket o/r#5)"; ok "post-ticket exits 0" $?
has "post-ticket comments on the ticket" "repos/o/r/issues/5/comments" "$(cat "$tmp/ghpath")"
has "the comment is the ticket's part" "Run log for o/r#5" "$(cat "$tmp/ghbody")"
hasnt "the comment has no other ticket" "o/r#6" "$(cat "$tmp/ghbody")"
rl post-ticket 5 >/dev/null 2>&1; ok "post-ticket needs owner/repo#N (exit 2)" "$([ $? -eq 2 ] && echo 0 || echo 1)"

# summary: the one FYI timing line every skill reports (optivem/claude-skills#644)
slog="$tmp/skill.tsv"
sl() { bash "$scripts/run-log.sh" --file "$slog" "$@"; }
RUN_LOG_NOW=$t0 sl start labels; RUN_LOG_NOW=$((t0 + 12)) sl end labels "3 created"
RUN_LOG_NOW=$((t0 + 12)) sl start "pipeline-bug check"; RUN_LOG_NOW=$((t0 + 50)) sl end "pipeline-bug check" "7 repos ok"
RUN_LOG_NOW=$((t0 + 50)) sl start "board read"; RUN_LOG_NOW=$((t0 + 75)) sl end "board read" "40 items"
RUN_LOG_NOW=$((t0 + 75)) sl start sonar; RUN_LOG_NOW=$((t0 + 80)) sl end sonar ok
RUN_LOG_NOW=$((t0 + 80)) sl start worker --ticket o/r#5; RUN_LOG_NOW=$((t0 + 130)) sl end worker done --ticket o/r#5 --agent unknown
got="$(sl summary)"; ok "summary exits 0" $?
ok "summary is one line" "$([ "$(printf '%s\n' "$got" | wc -l)" -eq 1 ] && echo 0 || echo 1)"
has "summary: total and the 3 slowest, slowest first" "Time: 2m 10s; slowest: worker (o/r#5) 50s, pipeline-bug check 38s, board read 25s" "$got"
hasnt "summary: only the top 3" "labels" "$got"
has "summary --top" "Time: 2m 10s; slowest: worker (o/r#5) 50s" "$(sl summary --top 1)"
hasnt "summary --top 1 lists one" "pipeline-bug" "$(sl summary --top 1)"
RUN_LOG_NOW=$((t0 + 200)) sl start "still going"
has "summary: an open step is not slowest but counts in the total" "Time: 3m 20s; slowest: worker" "$(sl summary)"
# refine's sitting and apply step are named even when not among the slowest (optivem/claude-skills#1138)
printf '100\tstart\t-\tsitting\t\t\n105\tend\t-\tsitting\tx\t\n105\tstart\t-\tpre-flight\t\t\n165\tend\t-\tpre-flight\tx\t\n165\tstart\t-\tapply\t\t\n168\tend\t-\tapply\tx\t\n' > "$tmp/refine.tsv"
has "summary names sitting and apply" "Time: 1m 08s; slowest: pre-flight 1m 00s; sitting 5s; apply 3s" "$(bash "$scripts/run-log.sh" --file "$tmp/refine.tsv" summary --top 1)"
bash "$scripts/run-log.sh" --file "$tmp/none.tsv" summary >/dev/null 2>&1; ok "summary of a missing log: exit 1" "$([ $? -eq 1 ] && echo 0 || echo 1)"
sl summary --top x >/dev/null 2>&1; ok "summary --top must be a number (exit 2)" "$([ $? -eq 2 ] && echo 0 || echo 1)"

# tokens per kind (optivem/claude-skills#674): workers, review agents, read-only subagents, orchestrator
klog="$tmp/kinds.tsv"
kl() { bash "$scripts/run-log.sh" --file "$klog" "$@"; }
kl end worker "done" 84000 --ticket o/r#1 --agent unknown; kl end worker "done" 40000 --ticket o/r#2 --agent unknown; kl end inline "done" 6000 --ticket o/r#3
kl end review "ok" 12000 --ticket o/r#1 --agent unknown; kl end "subagent research" "3 findings" 9000; kl end gate pass --ticket o/r#1
got="$(kl tokens)"; ok "tokens exits 0" $?
has "tokens: per kind, orchestrator not measured" "Tokens by kind: workers 130k (3), review agents 12k (1), read-only subagents 9k (1), orchestrator not measured" "$got"
has "tokens --total: the orchestrator is the rest" "read-only subagents 9k (1), orchestrator 49k (the session total 200k minus the agents)" "$(kl tokens --total 200000)"
has "tokens --cost: the session cost" "; cost \$4.20 for the session" "$(kl tokens --total 200000 --cost 4.20)"
has "render shows the kinds line" "Tokens by kind: workers 130k (3)" "$(kl render)"
hasnt "a ticket's part has no kinds line" "Tokens by kind" "$(kl render --ticket o/r#1)"
kl tokens --total x >/dev/null 2>&1; ok "tokens --total must be a number (exit 2)" "$([ $? -eq 2 ] && echo 0 || echo 1)"

# A resumed agent (optivem/claude-skills#874): its result's total already includes its earlier work, so an agent logged
# twice counts once, by its last total. The raw line shows the file format: the agent id is the 7th field.
alog="$tmp/agents.tsv"
al() { bash "$scripts/run-log.sh" --file "$alog" "$@"; }
printf '%s\tend\to/r#1\tworker\tdone\t100000\tw1\n%s\tend\to/r#1\tworker\tfixed\t140000\tw1\n' "$t0" $((t0 + 60)) > "$alog"
has "a resumed agent counts once, by its last total" "workers 140k (1)," "$(al tokens)"
al end worker "done" 30000 --ticket o/r#2 --agent w2; ok "end --agent exits 0" $?
al end review "ok" 9000 --ticket o/r#1 --agent r1; al end review "ok after the fix" 15000 --ticket o/r#1 --agent r1
al end worker "restarted fresh" 20000 --ticket o/r#1 --agent w3
has "each agent once: a fresh restart is its own agent" "workers 190k (3), review agents 15k (1)" "$(al tokens)"
has "--total takes the agents once too" "orchestrator 95k (the session total 300k" "$(al tokens --total 300000)"
has "the table keeps both of the agent's rows" "| fixed | 140000 |" "$(al render)"
al end gate pass --agent >/dev/null 2>&1; ok "--agent without an id: exit 2" "$([ $? -eq 2 ] && echo 0 || echo 1)"

# A `work` step is a worker (optivem/claude-skills#963), and a continued agent (`start ... --agent <id>`) whose new total
# is not logged is named, never counted at its old total.
clog="$tmp/continued.tsv"
cl() { bash "$scripts/run-log.sh" --file "$clog" "$@"; }
cl end work "done" 5000 --ticket o/r#1 --agent w1
cl end review "ok" 9000 --ticket o/r#1 --agent r1
has "a work step is under workers" "workers 5k (1), review agents 9k (1), read-only subagents 0 (0)" "$(cl tokens)"
cl start review --ticket o/r#1 --agent r1; ok "start --agent exits 0" $?
got="$(cl tokens --total 100000)"
has "continued, no new total: left out" "review agents 0 (0)" "$got"
has "continued, no new total: named" "no new total for a continued agent: review o/r#1 (r1)" "$got"
has "continued, no new total: the orchestrator is not measured" "orchestrator not measured" "$got"
cl end review "ok" --ticket o/r#1 --agent r1
has "ended with no figure: still named" "no new total for a continued agent: review o/r#1 (r1)" "$(cl tokens)"
cl end review "ok" 11000 --ticket o/r#1 --agent r1
got="$(cl tokens)"
has "the new total counts" "review agents 11k (1)" "$got"
hasnt "the new total logged: nothing to name" "no new total" "$got"

# A lower total than the agent's earlier one is warned about (optivem/claude-skills#968), and still logged.
wlog="$tmp/warn.tsv"
wl() { bash "$scripts/run-log.sh" --file "$wlog" "$@" 2>&1; }
ok "a first total: no warning" "$([ -z "$(wl end worker done 50000 --ticket o/r#1 --agent w1)" ]; echo $?)"
ok "a higher total: no warning" "$([ -z "$(wl end worker fixed 60000 --ticket o/r#1 --agent w1)" ]; echo $?)"
got="$(wl end worker "fixed again" 4000 --ticket o/r#1 --agent w1)"; ok "a lower total: exit 0" $?
has "a lower total is warned about, with both figures" "agent w1 was logged with 60000 before, now 4000" "$got"
has "a lower total is still logged" "$(printf '\t4000\tw1')" "$(cat "$wlog")"
has "the highest earlier total is the one compared" "logged with 60000 before, now 55000" "$(wl end worker x 55000 --agent w1)"
ok "another agent's lower total: no warning" "$([ -z "$(wl end review ok 1000 --agent r1)" ]; echo $?)"

# The leading session (optivem/claude-skills#984): recorded before a row, once per change, skipped by the reports.
ses="$tmp/session.tsv"
se() { CLAUDE_CODE_SESSION_ID="$1" RUN_LOG_NOW="$2" bash "$scripts/run-log.sh" --file "$ses" "${@:3}"; }
se s-1 $t0 start pull; se s-1 $((t0 + 5)) end pull ok; se s-2 $((t0 + 60)) end gate pass
ok "a session line once per session, each change" "$([ "$(awk -F'\t' '$2 == "session" { print $5 }' "$ses" | paste -sd, -)" = s-1,s-2 ]; echo $?)"
ok "it comes before its row, with the row's time" "$([ "$(sed -n 1p "$ses")" = "$(printf '%s\tsession\t-\t-\ts-1\t' $t0)" ]; echo $?)"
got="$(bash "$scripts/run-log.sh" --file "$ses" render)"
has "render skips it: the step count, an end with no start counts from the row before" "| gate | 55s | pass |" "$got"
has "render counts no session line" "2 steps, 1m 00s" "$got"

# A worker or review step ends with its agent id (optivem/claude-skills#1168): without one --split has no figure for it.
ilog="$tmp/ids.tsv"
il() { bash "$scripts/run-log.sh" --file "$ilog" "$@" 2>&1; }
for step in worker review; do
  got="$(il end $step done 100 --ticket o/r#1)"; rc=$?
  ok "end $step without --agent: exit 2" "$([ $rc -eq 2 ]; echo $?)"
  has "end $step without --agent: the id is asked for" "nothing logged: end $step needs --agent <the agent's id>, or --agent unknown when it can't be known" "$got"
done
ok "a refused step is not logged" "$([ ! -s "$ilog" ]; echo $?)"
il end worker done 100 --ticket o/r#1 --agent unknown; ok "--agent unknown is taken" $?
ok "--agent unknown stores no id" "$([ "$(awk -F'\t' '$4 == "worker" { print NF }' "$ilog")" = 6 ]; echo $?)"
il end inline done 100 --ticket o/r#1; ok "inline has no agent: no id needed" $?
il end gate pass - --ticket o/r#1; ok "- is no token count: exit 0" $?
ok "- stores an empty count" "$([ -z "$(awk -F'\t' '$4 == "gate" { print $6 }' "$ilog")" ]; echo $?)"

echo "run-log: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
