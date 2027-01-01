#!/usr/bin/env bash
# How many workers an implement run may have now, from the computer's free memory and CPU load
# (optivem/claude-skills#944). Read-only, no dependency beyond what the system ships.
# Usage: worker-cap.sh [--running <N>] [--round <tickets> [--sizes <sizes>] [-C <dir>]]
#   --running <N>  workers already at work (default 0): the measured load includes them, so the cap is N plus the room left
# Prints one line, `workers <cap>: <why>`. Room is one worker per 2 GB of free memory above a 2 GB reserve, and per idle
# core, whichever is less; the cap is at least 1 and at most 8 (each worker also costs tokens to start). A load that
# --round <tickets> (an all-day round, optivem/claude-skills#1085): also no more workers than tickets, and the start-up
# tokens of the extra ones (tokenBudgets.subagent each) stay within 10% of the round's expected tokens (tickets times
# tokenBudgets.implement, of the repo at -C); the line then ends with that limit.
#   --sizes <sizes>  each ticket's size, separated by commas: small, medium, big, or - for none. The expected tokens are
#                    then the sum of each size's figure, the settings token-budget.sh uses (tokenBudgets.implementSmall,
#                    implement, implementBig); a ticket with no size, or past the end of the list, is a medium one
# cannot be read: `workers 4: the computer's load cannot be read (<what>), so 4 is used`, still exit 0.
# Windows (Git Bash) and Linux are read from /proc (stat over one second, meminfo), macOS from top, vm_stat and sysctl.
# WORKER_CAP_PROC: another folder than /proc (tests).
# Exit codes: 0 ok, 2 bad arguments.
set -euo pipefail
max=8; fallback=4; reserve_mb=2048; worker_mb=2048; extra_share=10
usage() { sed -n '4p' "${BASH_SOURCE[0]}" | sed 's/^# //' >&2; exit 2; }
running=0 tickets="" sizes="" dir=.
while [ $# -gt 0 ]; do
  case "$1" in
    --running) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; running=$((10#$2)); shift 2 ;;
    --round) [[ "${2:-}" =~ ^[1-9][0-9]*$ ]] || usage; tickets="$2"; shift 2 ;;
    --sizes) [[ "${2:-}" =~ ^(small|medium|big|-)(,(small|medium|big|-))*$ ]] || usage; sizes="$2"; shift 2 ;;
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    *) usage ;;
  esac
done
small=0 big=0
if [ -n "$sizes" ]; then
  IFS=, read -r -a list <<<"$sizes"
  [ -n "$tickets" ] && [ "${#list[@]}" -le "$tickets" ] || usage
  for s in "${list[@]}"; do case "$s" in small) small=$((small + 1)) ;; big) big=$((big + 1)) ;; esac; done
fi
proc="${WORKER_CAP_PROC:-/proc}"
# Prints the line for cap $1 with its why $2, lowered to what an all-day round's token limit allows.
answer() {
  local n="$1" why="$2" here budget start allowed expected psmall pbig
  if [ -n "$tickets" ]; then
    here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    budget="$(bash "$here/config.sh" --get tokenBudgets.implement "$dir" | tr -d '\r')" \
      && start="$(bash "$here/config.sh" --get tokenBudgets.subagent "$dir" | tr -d '\r')" \
      && [[ "$budget" =~ ^[0-9]+$ && "$start" =~ ^[0-9]+$ ]] \
      || { echo "optivem: worker-cap.sh: could not read the tokenBudgets setting (implement, subagent)" >&2; exit 1; }
    expected=$((tickets * budget))
    if [ -n "$sizes" ]; then
      psmall="$(bash "$here/config.sh" --get tokenBudgets.implementSmall "$dir" | tr -d '\r')" \
        && pbig="$(bash "$here/config.sh" --get tokenBudgets.implementBig "$dir" | tr -d '\r')" \
        && [[ "$psmall" =~ ^[0-9]+$ && "$pbig" =~ ^[0-9]+$ ]] \
        || { echo "optivem: worker-cap.sh: could not read the tokenBudgets setting (implementSmall, implementBig)" >&2; exit 1; }
      expected=$((expected + small * (psmall - budget) + big * (pbig - budget)))
    fi
    allowed=$tickets
    if [ "$start" -gt 0 ]; then allowed=$((1 + expected * extra_share / 100 / start)); fi
    [ "$allowed" -le "$tickets" ] || allowed=$tickets
    [ "$n" -le "$allowed" ] || n=$allowed
    why+="; a round of $tickets tickets takes at most $allowed: an extra worker's start-up costs ~$start tokens, all of them within $extra_share% of the round's ~$expected"
  fi
  echo "workers $n: $why"
}
unreadable() { answer "$fallback" "the computer's load cannot be read ($1), so $fallback is used"; exit 0; }

# busy and total CPU ticks since start: every field but idle and iowait is busy
ticks() { awk '$1 == "cpu" { for (i = 2; i <= 9; i++) t += $i; printf "%.0f %.0f\n", t - $5 - $6, t; exit }' "$proc/stat" 2>/dev/null; }

os="$(uname -s)"; cores=""; free_mb=""; busy=""
case "$os" in
  Darwin)
    cores="$(sysctl -n hw.ncpu 2>/dev/null)" || cores=""
    # the second sample: the first one of top covers the time since start
    busy="$(LC_ALL=C top -l 2 -n 0 -s 1 2>/dev/null | awk '/^CPU usage/ { for (i = 2; i <= NF; i++) if ($i ~ /^idle/) { v = $(i - 1); sub(/%/, "", v); b = 100 - v; ok = 1 } } END { if (ok) printf "%.0f", b }')" || busy=""
    free_mb="$(LC_ALL=C vm_stat 2>/dev/null | awk '
      /page size of/ { for (i = 1; i < NF; i++) if ($i == "of") size = $(i + 1) + 0 }
      /^Pages (free|inactive|speculative):/ { v = $NF; sub(/\./, "", v); pages += v; ok = 1 }
      END { if (ok && size) printf "%.0f", pages * size / 1048576 }')" || free_mb="" ;;
  Linux|MINGW*|MSYS*|CYGWIN*)
    cores="$(grep -c '^cpu[0-9]' "$proc/stat" 2>/dev/null)" || cores=""
    # Git Bash has no MemAvailable; its MemFree is the free physical memory of Windows
    free_mb="$(awk '$1 == "MemAvailable:" { a = $2 } $1 == "MemFree:" { f = $2 } END { v = (a != "") ? a : f; if (v != "") printf "%.0f", v / 1024 }' "$proc/meminfo" 2>/dev/null)" || free_mb=""
    a="$(ticks)" || a=""; sleep 1; b="$(ticks)" || b=""
    busy="$(awk -v a="$a" -v b="$b" 'BEGIN { if (split(a, x, " ") == 2 && split(b, y, " ") == 2 && y[2] > x[2] && y[1] >= x[1] && y[2] - x[2] >= y[1] - x[1]) printf "%.0f", 100 * (y[1] - x[1]) / (y[2] - x[2]) }')" ;;
  *) unreadable "unknown system $os" ;;
esac
[[ "$cores" =~ ^[1-9][0-9]*$ ]] || unreadable "no CPU count"
[[ "$busy" =~ ^[0-9]+$ ]] || unreadable "no CPU load"
[[ "$free_mb" =~ ^[0-9]+$ ]] || unreadable "no free memory"

by_mem=$(((free_mb - reserve_mb) / worker_mb)); [ "$free_mb" -gt "$reserve_mb" ] || by_mem=0
by_cpu=$((cores * (100 - busy) / 100))
room=$by_mem; [ "$by_cpu" -ge "$room" ] || room=$by_cpu
cap=$((running + room)); note=""
if [ "$cap" -gt "$max" ]; then cap=$max; note=", at most $max"; fi
if [ "$cap" -lt 1 ]; then cap=1; note=", at least 1"; fi
answer "$cap" "$running running and room for $room more ($((free_mb / 1024)) GB memory free, CPU $busy% busy on $cores cores)$note"
