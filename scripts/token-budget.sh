#!/usr/bin/env bash
# Compare a stage's measured tokens with its budget (optivem/claude-skills#403), for the hand-back.
# Usage: token-budget.sh <triage|refine|implement> <tokens> <units> [--subagent | --subagents <N>] [--bare <N>] [--in-session-repos <N>]
#        token-budget.sh --run-tokens <run log>   the run's measured tokens so far (optivem/claude-skills#566)
#        token-budget.sh --split <run log> [--tickets <N>]   an implement run's tokens per kind, checked (#924)
#   <tokens>: the measured tokens (an `Agent` result's count, a cycle log; `45k` and `45000` both work);
#   <units>: tickets handled; `--subagent`: the work ran in a helper subagent, whose start-up cost is budgeted too;
#   `--subagents <N>`: it ran in N subagents, each start-up budgeted (optivem/claude-skills#610; --subagent is N=1).
#   `--bare <N>` (refine only, optivem/claude-skills#891): N of the <units> are bare reports (no text, only an image),
#   budgeted at the `tokenBudgets.bare` allowance (default 4k) instead of the refine one.
#   `--in-session-repos <N>` (triage only, not with --subagent, optivem/claude-skills#948): the pass ran in the calling
#   session over N repos; with N above 1 the budget adds `tokenBudgets.triagePass` (default 18k), the reads of every
#   repo in scope that hardly depend on the number of tickets.
# Budget = units x per-ticket tokens (+ N x the start-up tokens), from the `tokenBudgets` setting
#   (optivem/claude-skills#548; defaults: triage 1k per ticket in the triage set, refine 2k per ticket, implement
#   650k per ticket in processed tokens (below), measured on three runs, optivem/claude-skills#964),
#   subagent 30k), read in the current directory's repo.
# An implement run's figures (--run-tokens, --split and so the `implement` budget) are processed tokens weighted by price
# (optivem/claude-skills#964), not the `Agent` result's count in the run log, which is the agent's context size at its last
# request. Each agent of the log (the line's 7th field) is read from its own transcript, `agent-<id>.jsonl` under
# $OPTIVEM_TRANSCRIPTS, else ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects: every request once, in input-token
# equivalents (input 1, cache write 1.25 or 2 for the 1-hour cache, cache read 0.1, output 5). A step with no agent id or
# no transcript on this computer has no figure: it is named, never replaced by its context size.
# --run-tokens prints the sum of those (0 when no agent is logged yet; a missing figure is said on stderr, the sum then
#   a lower bound; exit 1 when the log is missing), so the loop's budget stop (await-ready.sh --tokens) reads a measured
#   per-run count, not an estimate.
# --split (optivem/claude-skills#924) reads the run log's agent steps, each agent once, and prints:
#   Tokens by kind: workers <n> (<share>, <agents>), reviews ..., pre-work ...; <total> in all[, ~<n> per ticket] for <N>
#     ticket(s) against a budget of <N x tokenBudgets.implement>; processed tokens weighted by price
#   No figure for <K> step(s): <names>; ...   only when a finished agent step (worker, inline, review, subagent ...) has
#     no agent id or no transcript: the total is then a lower bound and no average per ticket is given
#   Token verdict: within budget | over budget (<x>x)[; reviews <share>, above the <limit>% limit]   (nothing recorded:
#     not measured)
#   Main causes: ... and Offer: ...   only over the budget, or with reviews above the `reviewSharePercent` setting
#     (default 30) of the recorded tokens; the caller creates the ticket only on the user's yes
#   workers: steps worker, work and inline (optivem/claude-skills#949); reviews: step review; pre-work: every other step with a count and the subagent
#   steps. Tickets: --tickets, else the tickets the log's worker, work, inline and review steps name.
#   Exit codes: 0 nothing to offer, 1 a ticket to offer, 2 bad arguments, a bad setting, or a log that is
#   missing, unreadable or malformed (its line is named; --run-tokens too, except that it exits 1 on a missing log).
# Without --split or --run-tokens, prints one plain-terms line ending in `within budget`, `over budget` (up to 2x) or `OVER 2x: file a plugin gap`.
# Exit codes: 0 within 2x, 1 over 2x (the caller proposes or files a plugin-gap ticket), 2 bad arguments.
set -euo pipefail
usage() { sed -n '3,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
# The rows of a run log, CR and blank lines dropped, in the format run-log.sh writes: <epoch> TAB start|end TAB <ticket>
# TAB <step> TAB <result> TAB <tokens or empty>[ TAB <agent id>]. An unreadable log or any other row: exit 2, never skipped.
rows() {
  local raw
  raw="$(tr -d '\r' < "$1")" || { echo "optivem: could not read the run log $1" >&2; exit 2; }
  RUN_LOG_FILE="$1" awk -F'\t' '
    /^[ \t]*$/ { next }
    (NF != 6 && NF != 7) || $1 !~ /^[0-9]+$/ || ($2 != "start" && $2 != "end") || $6 !~ /^[0-9]*$/ {
      print "optivem: " ENVIRON["RUN_LOG_FILE"] " line " NR " is not a run-log row (run-log.sh format: <epoch> TAB start|end TAB <ticket> TAB <step> TAB <result> TAB <tokens>[ TAB <agent id>]); fix or remove it: " substr($0, 1, 120) > "/dev/stderr"
      exit 2
    }
    { print }' <<<"$raw" || exit 2
}
# The price-weighted tokens of one request (the weights of skill-timings.sh, kept equal by the test).
weighted_jq='def weighted:
  (.cache_creation_input_tokens // 0) as $write | ([.cache_creation.ephemeral_1h_input_tokens // 0, $write] | min) as $hour
  | (.input_tokens // 0) + 1.25 * ($write - $hour) + 2 * $hour + 0.1 * (.cache_read_input_tokens // 0)
    + 5 * (.output_tokens // 0);'
# `<agent id> TAB <processed tokens>` for each agent of the rows on stdin that has a transcript with a request in it.
processed() {
  local logs="${OPTIVEM_TRANSCRIPTS:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects}" ids id n files
  ids="$(awk -F'\t' 'NF == 7 && $7 != "" && !seen[$7]++ { print $7 }')"
  command -v jq >/dev/null 2>&1 || { echo "optivem: jq is needed to read the agents' transcripts" >&2; exit 2; }
  shopt -s nullglob
  for id in $ids; do
    [[ "$id" =~ ^[A-Za-z0-9_-]+$ ]] || continue
    files=("$logs"/*/*/subagents/agent-"$id".jsonl)
    [ ${#files[@]} -gt 0 ] || continue
    n="$(cat "${files[@]}" | jq -nR "$weighted_jq"'
      reduce (inputs | fromjson? | objects) as $o ({};
        if $o.type == "assistant" and ($o.message.usage? != null) and $o.message.model != "<synthetic>"
        then ($o.message.id // $o.requestId // $o.uuid) as $r | .[$r] = ([.[$r] // 0, ($o.message.usage | weighted)] | max)
        else . end)
      | if length == 0 then empty else add | round end' | tr -d '\r')" \
      || { echo "optivem: could not read the transcript of agent $id" >&2; exit 2; }
    [ -z "$n" ] || printf '%s\t%s\n' "$id" "$n"
  done
  shopt -u nullglob
}
if [ "${1:-}" = --run-tokens ]; then
  [ $# -eq 2 ] || usage
  [ -f "$2" ] || { echo "optivem: no run log at $2" >&2; exit 1; }
  log="$(rows "$2")" || exit 2
  proc="$(processed <<<"$log")" || exit 2
  PROC="$proc" awk -F'\t' '
    BEGIN { m = split(ENVIRON["PROC"], l, "\n"); for (i = 1; i <= m; i++) if (split(l[i], f, "\t") == 2) tot[f[1]] = f[2] }
    $7 != "" { if ($7 in tot) used[$7] = 1; else gone[$7] = 1; next }
    $2 == "end" && ($6 != "" || $4 == "worker" || $4 == "work" || $4 == "inline" || $4 == "review") { gone["line " NR] = 1 }
    END {
      for (id in used) t += tot[id]
      for (id in gone) miss++
      if (miss) print "optivem: no processed-token figure for " miss " agent step(s) (no agent id, or no transcript on this computer): the total is at least this" > "/dev/stderr"
      printf "%d\n", t
    }' <<<"$log"; exit 0
fi
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
setting() {  # a whole-number setting, read in the current repo
  local v; v="$(bash "$here/config.sh" --get "$1" | tr -d '\r')" || { echo "optivem: could not read the $1 setting" >&2; exit 2; }
  [[ "$v" =~ ^[0-9]+$ ]] || { echo "optivem: the $1 setting '$v' is not a whole number" >&2; exit 2; }
  echo "$v"
}
if [ "${1:-}" = --split ]; then
  [ $# -eq 2 ] || { [ $# -eq 4 ] && [ "$3" = --tickets ] && [[ "$4" =~ ^[1-9][0-9]*$ ]]; } || usage
  [ -f "$2" ] || { echo "optivem: no run log at $2" >&2; exit 2; }
  log="$(rows "$2")" || exit 2
  per="$(setting tokenBudgets.implement)"; limit="$(setting reviewSharePercent)"
  [ "$per" -ge 1 ] || { echo "optivem: the tokenBudgets.implement setting must be 1 or more" >&2; exit 2; }
  [ "$limit" -le 100 ] || { echo "optivem: the reviewSharePercent setting '$limit' is over 100" >&2; exit 2; }
  proc="$(processed <<<"$log")" || exit 2
  PROC="$proc" awk -F'\t' -v per="$per" -v limit="$limit" -v tickets="${4:-0}" '
    function k(t) { return t >= 1000 ? int(t / 1000 + 0.5) "k" : t + 0 }
    function pct(t) { return sprintf("%.0f%%", t * 100 / sum) }
    function part(c, label) { return label " " k(t[c]) " (" pct(t[c]) ", " n[c] + 0 " agent" (n[c] == 1 ? "" : "s") ")" }
    BEGIN { m = split(ENVIRON["PROC"], l, "\n"); for (i = 1; i <= m; i++) if (split(l[i], f, "\t") == 2) proc[f[1]] = f[2]; m = 0 }
    $2 != "end" && $7 == "" { next }
    $2 == "start" || $6 ~ /^[0-9]+$/ || $4 == "worker" || $4 == "work" || $4 == "inline" || $4 == "review" || $4 ~ /^subagent / {
      c = ($4 == "worker" || $4 == "work" || $4 == "inline") ? "w" : ($4 == "review") ? "r" : "p"
      id = $7 != "" ? $7 : "line " NR   # an agent id: only its last total counts (optivem/claude-skills#874)
      if (!(id in kind)) { ids[++m] = id; name[id] = $4 }
      kind[id] = c
      if ($3 != "" && $3 != "-") {
        if (!((id, $3) in named)) { named[id, $3] = 1; name[id] = name[id] " " $3 }
        if (c != "p" && !($3 in seen)) { seen[$3] = 1; worked++ }
      }
      if (id in proc) tot[id] = proc[id]
    }
    END {
      for (i = 1; i <= m; i++) {
        id = ids[i]
        if (!(id in tot)) name[id] = name[id] (id ~ /^line / ? " (no agent id)" : " (no transcript)")
        if (id in tot) { t[kind[id]] += tot[id]; n[kind[id]]++; sum += tot[id] }
        else { miss++; missing = missing (missing == "" ? "" : ", ") name[id] }
      }
      if (!tickets) tickets = worked + 0
      nofig = miss ? "No figure for " miss " step" (miss == 1 ? "" : "s") ": " missing : ""
      if (!sum) {
        print "Tokens by kind: none recorded"
        if (miss) print nofig
        print "Token verdict: not measured"
        exit 0
      }
      line = "Tokens by kind: " part("w", "workers") ", " part("r", "reviews") ", " part("p", "pre-work") "; " k(sum) " in all"
      if (tickets) line = line (miss ? "" : ", ~" k(int(sum / tickets)) " per ticket") " for " tickets " ticket(s) against a budget of ~" k(tickets * per)
      print line "; processed tokens, weighted by price, from the agents\047 transcripts"
      if (miss) print nofig "; the total is at least this, so no average per ticket"
      over = tickets && sum > tickets * per
      high = t["r"] * 100 > limit * sum
      ratio = tickets ? sprintf("%.1fx", int(sum * 10 / (tickets * per)) / 10) : ""
      v = !tickets ? "no ticket to budget against" : over ? "over budget (" ratio ")" : miss ? "within budget on the recorded figures only" : "within budget"
      if (high) v = v "; reviews " pct(t["r"]) (miss ? " of the recorded tokens" : "") ", above the " limit "% limit"
      print "Token verdict: " v
      if (!over && !high) exit 0
      cause = "workers " pct(t["w"]) ", reviews " pct(t["r"]) ", pre-work " pct(t["p"])
      if (n["r"] && tickets) cause = cause "; " n["r"] " review agent" (n["r"] == 1 ? "" : "s") " for " tickets " ticket(s)"
      for (j = 1; j <= 3; j++) {
        b = ""
        for (i = 1; i <= m; i++) if ((ids[i] in tot) && !(ids[i] in used) && (b == "" || tot[ids[i]] > tot[b])) b = ids[i]
        if (b == "") break
        used[b] = 1; cause = cause (j == 1 ? "; the most tokens: " : ", ") name[b] " " k(tot[b])
      }
      print "Main causes: " cause
      fit = !tickets ? "with no ticket to budget against" : over ? "at " ratio " its budget" : miss ? "within budget on the recorded figures only" : "within budget"
      print "Offer: a ticket to investigate the token usage, \"Token usage: implement run " fit (high ? ", reviews " pct(t["r"]) " of " (miss ? "the recorded tokens" : "it") : "") "\", with these figures (created only on your yes)"
      exit 1
    }' <<<"$log"
  exit $?
fi
[ $# -ge 3 ] || usage
stage="$1"; tok="$2"; units="$3"; shift 3
sub=0 bare=0 repos=0
while [ $# -gt 0 ]; do
  case "$1" in
    --subagent) sub=1; shift ;;
    --subagents) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; sub="$2"; shift 2 ;;
    --bare) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; bare="$2"; shift 2 ;;
    --in-session-repos) [ $# -ge 2 ] && [[ "$2" =~ ^[1-9][0-9]*$ ]] || usage; repos="$2"; shift 2 ;;
    *) usage ;;
  esac
done
case "$stage" in triage|refine|implement) ;; *) usage ;; esac
[ "$bare" -eq 0 ] || [ "$stage" = refine ] || usage
[ "$repos" -eq 0 ] || { [ "$stage" = triage ] && [ "$sub" -eq 0 ]; } || usage
budget_of() { setting "tokenBudgets.$1"; }  # the tokenBudgets setting (defaults 1000, 2000, 650000, 30000)
per="$(budget_of "$stage")"; startup="$(budget_of subagent)"
[ "$per" -ge 1 ] || { echo "optivem: the tokenBudgets.$stage setting must be 1 or more" >&2; exit 2; }
case "$tok" in *[kK]) tok="${tok%[kK]}"; [[ "$tok" =~ ^[0-9]+$ ]] || usage; tok=$((tok * 1000)) ;; esac
[[ "$tok" =~ ^[0-9]+$ ]] && [[ "$units" =~ ^[0-9]+$ ]] && [ "$units" -ge 1 ] || usage
[ "$bare" -le "$units" ] || usage
bper=0; [ "$bare" -eq 0 ] || bper="$(budget_of bare)"
fixed=0; [ "$repos" -le 1 ] || fixed="$(budget_of triagePass)"
budget=$(((units - bare) * per + bare * bper + sub * startup + fixed))
r=$((tok * 10 / budget))
x="$((r / 10)).$((r % 10))x"
if [ "$tok" -gt $((budget * 2)) ]; then v='OVER 2x: file a plugin gap'; rc=1
elif [ "$tok" -gt "$budget" ]; then v='over budget'; rc=0
else v='within budget'; rc=0; fi
printf '%s: ~%dk tokens for %d ticket(s) (~%dk per ticket) against a budget of ~%dk, %s: %s\n' \
  "$stage" $((tok / 1000)) "$units" $((tok / units / 1000)) $((budget / 1000)) "$x" "$v"
exit "$rc"
