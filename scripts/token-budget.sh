#!/usr/bin/env bash
# Compare a stage's measured tokens with its budget (optivem/claude-skills#403), for the hand-back.
# Usage: token-budget.sh <triage|refine|implement> <tokens> <units> [--subagent | --subagents <N>] [--bare <N>]
#        token-budget.sh --run-tokens <run log>   the run's measured tokens so far (optivem/claude-skills#566)
#   <tokens>: the measured tokens (an `Agent` result's count, a cycle log; `45k` and `45000` both work);
#   <units>: tickets handled; `--subagent`: the work ran in a helper subagent, whose start-up cost is budgeted too;
#   `--subagents <N>`: it ran in N subagents, each start-up budgeted (optivem/claude-skills#610; --subagent is N=1).
#   `--bare <N>` (refine only, optivem/claude-skills#891): N of the <units> are bare reports (no text, only an image),
#   budgeted at the `tokenBudgets.bare` allowance (default 4k) instead of the refine one.
# Budget = units x per-ticket tokens (+ N x the start-up tokens), from the `tokenBudgets` setting
#   (optivem/claude-skills#548; defaults: triage 1k per ticket in the triage set, refine 2k per ticket, implement
#   100k per ticket (an initial estimate, to calibrate once cycle spend is recorded, optivem/claude-skills#412),
#   subagent 30k), read in the current directory's repo.
# --run-tokens sums the tokens column of implement's run log (run-log.sh: every `end` line's token count, the `Agent`
#   results' actual totals; an agent logged more than once, because it was resumed, counts once by its last total, by its
#   id in the line's 7th field, optivem/claude-skills#874) and prints that one number (0 when none is logged yet; exit 1 when the log is missing), so
#   the loop's budget stop (await-ready.sh --tokens) reads a measured per-run count, not an estimate.
# Prints one plain-terms line ending in `within budget`, `over budget` (up to 2x) or `OVER 2x: file a plugin gap`.
# Exit codes: 0 within 2x, 1 over 2x (the caller proposes or files a plugin-gap ticket), 2 bad arguments.
set -euo pipefail
usage() { sed -n '3,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
if [ "${1:-}" = --run-tokens ]; then
  [ $# -eq 2 ] || usage
  [ -f "$2" ] || { echo "optivem: no run log at $2" >&2; exit 1; }
  awk -F'\t' '$2 == "end" && $6 ~ /^[0-9]+$/ { tot[$7 != "" ? $7 : "line " NR] = $6 } END { for (id in tot) t += tot[id]; print t + 0 }' "$2"; exit 0
fi
[ $# -ge 3 ] || usage
stage="$1"; tok="$2"; units="$3"; shift 3
sub=0 bare=0
while [ $# -gt 0 ]; do
  case "$1" in
    --subagent) sub=1; shift ;;
    --subagents) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; sub="$2"; shift 2 ;;
    --bare) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; bare="$2"; shift 2 ;;
    *) usage ;;
  esac
done
case "$stage" in triage|refine|implement) ;; *) usage ;; esac
[ "$bare" -eq 0 ] || [ "$stage" = refine ] || usage
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
budget_of() {  # the tokenBudgets setting (defaults 1000, 2000, 100000, 30000), read in the current repo
  local v; v="$(bash "$here/config.sh" --get "tokenBudgets.$1" | tr -d '\r')" || { echo "optivem: could not read the tokenBudgets.$1 setting" >&2; exit 2; }
  [[ "$v" =~ ^[0-9]+$ ]] || { echo "optivem: the tokenBudgets.$1 setting '$v' is not a number of tokens" >&2; exit 2; }
  echo "$v"
}
per="$(budget_of "$stage")"; startup="$(budget_of subagent)"
[ "$per" -ge 1 ] || { echo "optivem: the tokenBudgets.$stage setting must be 1 or more" >&2; exit 2; }
case "$tok" in *[kK]) tok="${tok%[kK]}"; [[ "$tok" =~ ^[0-9]+$ ]] || usage; tok=$((tok * 1000)) ;; esac
[[ "$tok" =~ ^[0-9]+$ ]] && [[ "$units" =~ ^[0-9]+$ ]] && [ "$units" -ge 1 ] || usage
[ "$bare" -le "$units" ] || usage
bper=0; [ "$bare" -eq 0 ] || bper="$(budget_of bare)"
budget=$(((units - bare) * per + bare * bper + sub * startup))
r=$((tok * 10 / budget))
x="$((r / 10)).$((r % 10))x"
if [ "$tok" -gt $((budget * 2)) ]; then v='OVER 2x: file a plugin gap'; rc=1
elif [ "$tok" -gt "$budget" ]; then v='over budget'; rc=0
else v='within budget'; rc=0; fi
printf '%s: ~%dk tokens for %d ticket(s) (~%dk per ticket) against a budget of ~%dk, %s: %s\n' \
  "$stage" $((tok / 1000)) "$units" $((tok / units / 1000)) $((budget / 1000)) "$x" "$v"
exit "$rc"
