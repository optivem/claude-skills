#!/usr/bin/env bash
# Between two rounds of a looping /optivem:implement (optivem/claude-skills#407): stop, or wait until the ready queue
# has a workable ticket again (moved there by /optivem:refine in another session). Read-only: gate.sh and gh only.
#
# Usage: await-ready.sh [-C <clone>] [--closed N --left M] [--tokens T --tickets K] [--idle-seconds S] [--interval S]
#                       [--skipped <refs>]
#   -C <clone>            the clone whose ready queue is read (default: the current directory)
#   --closed N --left M   the round just finished closed N tickets and left M of its tickets unfinished (failed,
#                         blocked): N 0 with M above 0 is no progress, so the loop stops rather than retry them
#   --tokens T --tickets K  this run's measured tokens so far (the Agent results' sum; 45k works) over K tickets:
#                         over the run's token budget (token-budget.sh implement exits 1, over 2x) stops the loop
#   --skipped <refs>      the refs the round's pre-work skipped (blocked, waiting on a release, outside input, ...), space or
#                         comma separated: they never count as work, so a queue holding only them waits (stop idle)
#                         instead of starting another round (optivem/claude-skills#601); ending the loop is this script's call
#   --idle-seconds S      stop after S seconds with no workable ready ticket (default 1800: 30 minutes)
#   --interval S          seconds between two reads of the ready queue (default 60, at least 1)
# The checks run in that order: no progress, budget, then the ready queue (read at once, then every interval).
# Prints one line: `work: <why>` (exit 0: start the next round), or `stop no-progress: <why>`, `stop budget: <why>`,
# `stop idle: <why>` (exit 1: hand back, naming that stop). Exit 2: bad arguments; 3: the ready queue could not be
# read (gate.sh failed: never read as "no work").
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '5,18p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
gate_sh="${OPTIVEM_GATE_SH:-$here/gate.sh}"   # stubs in scripts/tests/await-ready.test.sh
sleep_cmd="${OPTIVEM_SLEEP:-sleep}"

dir=. skipped="" closed="" left="" tokens="" tickets="" idle=1800 interval=60
num() { [[ "${1:-}" =~ ^[0-9]+$ ]] || usage; }
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --closed) num "${2:-}"; closed="$2"; shift 2 ;;
    --left) num "${2:-}"; left="$2"; shift 2 ;;
    --tokens) [[ "${2:-}" =~ ^[0-9]+[kK]?$ ]] || usage; tokens="$2"; shift 2 ;;
    --tickets) num "${2:-}"; tickets="$2"; shift 2 ;;
    --skipped) skipped="${skipped} ${2:-}"; shift 2 ;;
    --idle-seconds) num "${2:-}"; idle="$2"; shift 2 ;;
    --interval) num "${2:-}"; interval="$2"; shift 2 ;;
    *) usage ;;
  esac
done
{ [ -n "$closed" ] && [ -z "$left" ]; } || { [ -z "$closed" ] && [ -n "$left" ]; } && usage
{ [ -n "$tokens" ] && [ -z "$tickets" ]; } || { [ -z "$tokens" ] && [ -n "$tickets" ]; } && usage

if [ -n "$closed" ] && [ "$closed" -eq 0 ] && [ "$left" -gt 0 ]; then
  echo "stop no-progress: the last round closed nothing and left $left tickets unfinished; they are not retried"; exit 1
fi
if [ -n "$tokens" ] && [ "$tickets" -gt 0 ]; then
  line="$(bash "$here/token-budget.sh" implement "$tokens" "$tickets")"; brc=$?
  case "$brc" in
    0) ;;
    1) echo "stop budget: the run's token budget is used up ($line)"; exit 1 ;;
    *) echo "optivem: token-budget.sh failed (exit $brc)" >&2; exit 3 ;;
  esac
fi

[ "$interval" -ge 1 ] || usage
waited=0   # the seconds slept so far (each read of the queue takes a moment more)
while :; do
  gargs=(implement -C "$dir")
  # shellcheck disable=SC2086
  [ -z "${skipped// /}" ] || gargs+=(--skip $(tr ',' ' ' <<<"$skipped"))
  msg="$(bash "$gate_sh" "${gargs[@]}")"; rc=$?
  case "$rc" in
    0) echo "$msg"; exit 0 ;;
    1) ;;
    *) echo "optivem: could not read the ready queue (gate.sh exit $rc)" >&2; exit 3 ;;
  esac
  if [ $((waited + interval)) -gt "$idle" ]; then
    echo "stop idle: no new ready ticket for $((idle / 60)) min ($idle s): ${msg#no work: }"; exit 1
  fi
  "$sleep_cmd" "$interval"; waited=$((waited + interval))
done
