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
#   100k per ticket (an initial estimate, to calibrate once cycle spend is recorded, optivem/claude-skills#412),
#   subagent 30k), read in the current directory's repo.
# --run-tokens sums the tokens column of implement's run log (run-log.sh: every `end` line's token count, the `Agent`
#   results' actual totals; an agent logged more than once, because it was resumed, counts once by its last total, by its
#   id in the line's 7th field, optivem/claude-skills#874) and prints that one number (0 when none is logged yet; exit 1 when the log is missing), so
#   the loop's budget stop (await-ready.sh --tokens) reads a measured per-run count, not an estimate.
# --split (optivem/claude-skills#924) reads the run log's agent steps, each agent once by its last total, and prints:
#   Tokens by kind: workers <n> (<share>, <agents>), reviews ..., pre-work ...; <total> in all[, ~<n> per ticket] for <N>
#     ticket(s) against a budget of <N x tokenBudgets.implement>
#   No figure for <K> step(s): <names>; ...   only when a finished agent step (worker, inline, review, subagent ...) has
#     no token count, or an agent was continued (`run-log.sh start --agent`) and its new total is not logged (#963): the total is then a lower bound and no average per ticket is given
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
if [ "${1:-}" = --run-tokens ]; then
  [ $# -eq 2 ] || usage
  [ -f "$2" ] || { echo "optivem: no run log at $2" >&2; exit 1; }
  log="$(rows "$2")" || exit 2
  awk -F'\t' '$2 == "end" && $6 ~ /^[0-9]+$/ { tot[$7 != "" ? $7 : "line " NR] = $6 } END { for (id in tot) t += tot[id]; print t + 0 }' <<<"$log"; exit 0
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
  awk -F'\t' -v per="$per" -v limit="$limit" -v tickets="${4:-0}" '
    function k(t) { return t >= 1000 ? int(t / 1000 + 0.5) "k" : t + 0 }
    function pct(t) { return sprintf("%.0f%%", t * 100 / sum) }
    function part(c, label) { return label " " k(t[c]) " (" pct(t[c]) ", " n[c] + 0 " agent" (n[c] == 1 ? "" : "s") ")" }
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
      if ($2 == "end" && $6 ~ /^[0-9]+$/) { tot[id] = $6; delete stale[id] }
      else if ($2 == "start" || (id in tot)) stale[id] = 1
    }
    END {
      for (i = 1; i <= m; i++) {
        id = ids[i]
        if (id in stale) { delete tot[id]; name[id] = name[id] " (continued, its new total not logged)" }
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
      print line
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
budget_of() { setting "tokenBudgets.$1"; }  # the tokenBudgets setting (defaults 1000, 2000, 100000, 30000)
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
