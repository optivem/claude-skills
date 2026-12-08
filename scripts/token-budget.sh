#!/usr/bin/env bash
# Compare a stage's measured tokens with its budget (optivem/claude-skills#403), for the hand-back.
# Usage: token-budget.sh <triage|refine|implement> <tokens> <units> [--subagent]
#   <tokens>: the measured tokens (an `Agent` result's count, a cycle log; `45k` and `45000` both work);
#   <units>: tickets handled; `--subagent`: the work ran in a helper subagent, whose start-up cost is budgeted too.
# Budget = units x per-ticket tokens (+ 30k start-up with --subagent):
#   triage ~1k per ticket in the triage set, refine ~2k per ticket, implement ~100k per ticket (an initial
#   estimate, to calibrate once cycle spend is recorded, optivem/claude-skills#412).
# Prints one plain-terms line ending in `within budget`, `over budget` (up to 2x) or `OVER 2x: file a plugin gap`.
# Exit codes: 0 within 2x, 1 over 2x (the caller proposes or files a plugin-gap ticket), 2 bad arguments.
set -euo pipefail
usage() { sed -n '3,5p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
[ $# -ge 3 ] || usage
stage="$1"; tok="$2"; units="$3"; shift 3
sub=0
case "${1:-}" in --subagent) sub=1; shift ;; esac
[ $# -eq 0 ] || usage
case "$stage" in triage) per=1000 ;; refine) per=2000 ;; implement) per=100000 ;; *) usage ;; esac
case "$tok" in *[kK]) tok="${tok%[kK]}"; [[ "$tok" =~ ^[0-9]+$ ]] || usage; tok=$((tok * 1000)) ;; esac
[[ "$tok" =~ ^[0-9]+$ ]] && [[ "$units" =~ ^[0-9]+$ ]] && [ "$units" -ge 1 ] || usage
budget=$((units * per + sub * 30000))
r=$((tok * 10 / budget))
x="$((r / 10)).$((r % 10))x"
if [ "$tok" -gt $((budget * 2)) ]; then v='OVER 2x: file a plugin gap'; rc=1
elif [ "$tok" -gt "$budget" ]; then v='over budget'; rc=0
else v='within budget'; rc=0; fi
printf '%s: ~%dk tokens for %d ticket(s) (~%dk per ticket) against a budget of ~%dk, %s: %s\n' \
  "$stage" $((tok / 1000)) "$units" $((tok / units / 1000)) $((budget / 1000)) "$x" "$v"
exit "$rc"
