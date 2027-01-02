#!/usr/bin/env bash
# How many workers an implement run may have now, from the computer's free memory and CPU load
# (optivem/claude-skills#944). Read-only, no dependency beyond what the system ships.
# Usage: worker-cap.sh [--running <N>] [--check | --leave] [--round <tickets> [--sizes <sizes>]] [-C <dir>]
#   --running <N>  workers this run has at work (default 0): the measured load includes them, so the cap is N plus the room
#   --check        print only the overload warning (below), nothing when the computer is fine
#   --leave        this run ended: forget its workers
# Prints one line, `workers <cap>: <why>`. Room is one worker per 2 GB of free memory above a 2 GB reserve, and one per
# two idle processors (the processor load is measured over 3 seconds), whichever is less; the cap is at least 1, and the
# workers of all the sessions on the computer are at most 8 (optivem/claude-skills#1139). An overloaded computer
# (processor 90% or more, or under 1 GB free) halves the cap against what runs now and lowers this run's test jobs; a
# warning then says how overloaded, why, what this run changed and what is suggested (on stderr; with --check on stdout).
# It never stops a program and never suggests an antivirus change. A load that cannot be read: `workers 2: the computer's
# load cannot be read (<what>), so 2 is used`, still exit 0.
# What it knows of other sessions: each run's line in <dir>/runs/<session> (a call outside a Claude session, as in CI, writes
# none: every such call would count as one more run, optivem/claude-skills#1173) and the test jobs running in <dir>/slots
# (scripts/tests/run.sh), <dir> being OPTIVEM_LOAD_DIR, default ~/.claude/optivem-load.
# --round <tickets> (an all-day round, optivem/claude-skills#1085): also no more workers than tickets, and the start-up
# tokens of the extra ones (tokenBudgets.subagent each) stay within 10% of the round's expected tokens (tickets times
# tokenBudgets.implement, of the repo at -C); the line then ends with that limit.
#   --sizes <sizes>  each ticket's size, separated by commas: small, medium, big, or - for none. The expected tokens are
#                    then the sum of each size's figure, the settings token-budget.sh uses (tokenBudgets.implementSmall,
#                    implement, implementBig); a ticket with no size, or past the end of the list, is a medium one
# Windows (Git Bash) and Linux are read from /proc (stat, meminfo), macOS from top, vm_stat and sysctl.
# WORKER_CAP_PROC: another folder than /proc; OPTIVEM_POWERSHELL: another powershell.exe (tests).
# Exit codes: 0 ok, 2 bad arguments.
set -euo pipefail
max=8; fallback=2; reserve_mb=2048; worker_mb=2048; extra_share=10; sample=3; busy_over=90; free_under=1024; stale_s=14400
usage() { grep -m1 '^# Usage:' "${BASH_SOURCE[0]}" | sed 's/^# //' >&2; exit 2; }
running=0 tickets="" sizes="" dir=. mode=cap given=false
while [ $# -gt 0 ]; do
  case "$1" in
    --running) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; running=$((10#$2)); given=true; shift 2 ;;
    --check) mode=check; shift ;;
    --leave) mode=leave; shift ;;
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
load_dir="${OPTIVEM_LOAD_DIR:-${HOME:-/tmp}/.claude/optivem-load}"
session="${CLAUDE_CODE_SESSION_ID:-${CLAUDE_SESSION_ID:-}}"
entry="$load_dir/runs/${session:-none}"
if [ "$mode" = leave ]; then [ -z "$session" ] || rm -f "$entry"; exit 0; fi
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
  if [ "$mode" = cap ]; then
    local now_running=$running
    [ "$n" -le "$running" ] || now_running=$((running + 1))
    record "$now_running"
    echo "workers $n: $why"
  fi
  final=$n
}
# This run's line for the other sessions and for run.sh: repo, workers, test jobs per worker, the session's process, when,
# and `lowered` when run.sh must keep to that job number (`-`: it is only its usual one).
limited=-
record() {
  local workers="$1" repo
  [ -n "$session" ] || return 0
  repo="$(git -C "$dir" remote get-url origin 2>/dev/null | tr -d '\r')" || repo=""
  [ -n "$repo" ] || repo="$(cd "$dir" 2>/dev/null && pwd)" || repo="$dir"
  repo="${repo%/}"; repo="${repo##*/}"; repo="${repo%.git}"
  mkdir -p "$load_dir/runs" && printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$repo" "$workers" "$jobs" "${CLAUDE_PID:--}" "$(date +%s)" "$limited" >"$entry" \
    || echo "optivem: worker-cap.sh: cannot write $entry, so other sessions do not see this run" >&2
}
# The warning, to stdout with --check and to stderr otherwise (callers read the `workers` line from stdout).
warn() { if [ "$mode" = check ]; then printf '%s\n' "$@"; else printf '%s\n' "$@" >&2; fi; }
plural() { if [ "$1" -eq 1 ]; then echo "$1 $2"; else echo "$1 ${2}s"; fi; }
# --check without --running keeps the number of workers this run wrote before.
record_check() {
  local n
  if ! $given && [ -r "$entry" ]; then IFS=$'\t' read -r _ n _ <"$entry" || n=0; [[ "$n" =~ ^[0-9]+$ ]] && running=$n; fi
  record "$running"
}
unreadable() {
  jobs=2; limited=lowered
  warn "⚠ The computer's load cannot be measured ($1)." "  Now:  this run starts with $(plural "$fallback" worker), tests with $jobs jobs"
  if [ "$mode" = check ]; then record_check; else answer "$fallback" "the computer's load cannot be read ($1), so $fallback is used"; fi
  exit 0
}

# busy and total CPU ticks since start: every field but idle and iowait is busy
ticks() { awk '$1 == "cpu" { for (i = 2; i <= 9; i++) t += $i; printf "%.0f %.0f\n", t - $5 - $6, t; exit }' "$proc/stat" 2>/dev/null; }

# The time of five process starts, in microseconds, and the fastest such time ever seen here (the normal one).
slower=""
probe() {
  local t0 t1 us best="" t
  [ -n "${EPOCHREALTIME:-}" ] && t="$(type -P true)" && [ -n "$t" ] || return 0
  t0="${EPOCHREALTIME/[.,]/}"; for _ in 1 2 3 4 5; do "$t"; done; t1="${EPOCHREALTIME/[.,]/}"
  us=$((t1 - t0)); [ "$us" -gt 0 ] || return 0
  [ ! -r "$load_dir/probe" ] || read -r best <"$load_dir/probe" || best=""
  if [[ "$best" =~ ^[1-9][0-9]*$ ]] && [ "$best" -le "$us" ]; then slower=$((us / best))
  elif mkdir -p "$load_dir" 2>/dev/null; then echo "$us" >"$load_dir/probe"; fi
}

os="$(uname -s)"; cores=""; free_mb=""; busy=""
case "$os" in
  Darwin)
    cores="$(sysctl -n hw.ncpu 2>/dev/null)" || cores=""
    # the second sample: the first one of top covers the time since start
    busy="$(LC_ALL=C top -l 2 -n 0 -s "$sample" 2>/dev/null | awk '/^CPU usage/ { for (i = 2; i <= NF; i++) if ($i ~ /^idle/) { v = $(i - 1); sub(/%/, "", v); b = 100 - v; ok = 1 } } END { if (ok) printf "%.0f", b }')" || busy=""
    free_mb="$(LC_ALL=C vm_stat 2>/dev/null | awk '
      /page size of/ { for (i = 1; i < NF; i++) if ($i == "of") size = $(i + 1) + 0 }
      /^Pages (free|inactive|speculative):/ { v = $NF; sub(/\./, "", v); pages += v; ok = 1 }
      END { if (ok && size) printf "%.0f", pages * size / 1048576 }')" || free_mb="" ;;
  Linux|MINGW*|MSYS*|CYGWIN*)
    cores="$(grep -c '^cpu[0-9]' "$proc/stat" 2>/dev/null)" || cores=""
    # Git Bash has no MemAvailable; its MemFree is the free physical memory of Windows
    free_mb="$(awk '$1 == "MemAvailable:" { a = $2 } $1 == "MemFree:" { f = $2 } END { v = (a != "") ? a : f; if (v != "") printf "%.0f", v / 1024 }' "$proc/meminfo" 2>/dev/null)" || free_mb=""
    a="$(ticks)" || a=""; sleep "$sample"; b="$(ticks)" || b=""
    busy="$(awk -v a="$a" -v b="$b" 'BEGIN { if (split(a, x, " ") == 2 && split(b, y, " ") == 2 && y[2] > x[2] && y[1] >= x[1] && y[2] - x[2] >= y[1] - x[1]) printf "%.0f", 100 * (y[1] - x[1]) / (y[2] - x[2]) }')" ;;
  *) unreadable "unknown system $os" ;;
esac
[[ "$cores" =~ ^[1-9][0-9]*$ ]] || unreadable "no CPU count"
[[ "$busy" =~ ^[0-9]+$ ]] || unreadable "no CPU load"
[[ "$free_mb" =~ ^[0-9]+$ ]] || unreadable "no free memory"

probe
jobs=4; [ "$cores" -ge 4 ] || jobs=$cores
overloaded=false
if [ "$busy" -ge "$busy_over" ] || [ "$free_mb" -lt "$free_under" ]; then
  overloaded=true; limited=lowered
  jobs=$((cores / 4)); [ "$jobs" -le 3 ] || jobs=3; [ "$jobs" -ge 1 ] || jobs=1
fi

# Whether process $1 of a run line still runs. Claude's id is a Windows one on Windows, so it is looked up in `ps -W`.
winpids=""
alive() {
  case "$os" in
    MINGW*|MSYS*|CYGWIN*)
      [ -n "$winpids" ] || winpids=" $(ps -W 2>/dev/null | awk 'NR > 1 { print ($1 ~ /^[0-9]+$/) ? $4 : $5 }' | tr '\n\r' '  ') "
      [ "$winpids" = "  " ] || [[ "$winpids" == *" $1 "* ]] ;;
    *) kill -0 "$1" 2>/dev/null ;;
  esac
}
# The other sessions' runs (a run whose session is gone, or silent for 4 hours, is dropped) and the test jobs running now.
others=0 runs=() names=() counts=()
now="$(date +%s)"
for f in "$load_dir"/runs/*; do
  [ -f "$f" ] && [ "$f" != "$entry" ] || continue
  IFS=$'\t' read -r repo n j pid at _ <"$f" || continue
  [[ "$n" =~ ^[0-9]+$ && "$at" =~ ^[0-9]+$ ]] || continue
  if [ $((now - at)) -gt "$stale_s" ] || { [[ "$pid" =~ ^[0-9]+$ ]] && ! alive "$pid"; }; then rm -f "$f"; continue; fi
  [ "$n" -gt 0 ] || continue
  others=$((others + n)); names+=("$repo"); counts+=("$n")
  runs+=("implement run in $repo: $(plural "$n" worker), tests with up to $j jobs each")
done
held=0
for f in "$load_dir"/slots/*; do
  [ -f "$f" ] || continue
  pid=""; read -r pid _ <"$f" || true
  [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null && held=$((held + 1))
done

by_mem=$(((free_mb - reserve_mb) / worker_mb)); [ "$free_mb" -gt "$reserve_mb" ] || by_mem=0
idle=$((cores * (100 - busy) / 100))
[ "$idle" -le $((cores - held)) ] || idle=$((cores - held))
[ "$idle" -ge 0 ] || idle=0
by_cpu=$(((idle + 1) / 2))
room=$by_mem; [ "$by_cpu" -ge "$room" ] || room=$by_cpu
left=$((max - running - others)); [ "$left" -ge 0 ] || left=0
note=""
if [ "$room" -gt "$left" ]; then room=$left; note=", at most $max on this computer"; fi
cap=$((running + room))
if $overloaded; then room=0; cap=$((running / 2)); note=", lowered: the computer is overloaded"; fi
if [ "$cap" -gt "$max" ]; then cap=$max; note=", at most $max on this computer"; fi
if [ "$cap" -lt 1 ]; then cap=1; note+=", at least 1"; fi
[ "$others" -eq 0 ] || note+="; other runs have $(plural "$others" worker)"
answer "$cap" "$running running and room for $room more ($((free_mb / 1024)) GB memory free, CPU $busy% busy on $cores cores)$note"
[ "$mode" != check ] || record_check
$overloaded || exit 0

# Overloaded: only now the dearer questions, which programs use the processor and how many processes wait.
waiting="" programs="" programs_read=true
case "$os" in
  MINGW*|MSYS*|CYGWIN*)
    ps1='Get-CimInstance Win32_PerfFormattedData_PerfOS_System | % { "Q`t$($_.ProcessorQueueLength)" }; Get-CimInstance Win32_PerfFormattedData_PerfProc_Process | % { "P`t$($_.PercentProcessorTime)`t$($_.Name)" }'
    raw="$(timeout 20 "${OPTIVEM_POWERSHELL:-powershell.exe}" -NoProfile -NonInteractive -Command "$ps1" 2>/dev/null | tr -d '\r')" || programs_read=false
    waiting="$(awk -F'\t' '$1 == "Q" { print $2; exit }' <<<"$raw")"
    programs="$(awk -F'\t' '$1 == "P" { print $2 "\t" $3 }' <<<"$raw")" ;;
  *)
    if [ "$os" = Darwin ]; then waiting="$(sysctl -n vm.loadavg 2>/dev/null | awk -v c="$cores" '{ w = int($2 - c); print (w > 0) ? w : 0 }')" || waiting=""
    else waiting="$(awk '$1 == "procs_running" { w = $2 - 1; print (w > 0) ? w : 0 }' "$proc/stat" 2>/dev/null)" || waiting=""; fi
    programs="$(LC_ALL=C ps -A -o pcpu=,comm= 2>/dev/null | awk '{ p = $1; $1 = ""; sub(/^ +/, ""); sub(/.*\//, ""); print p "\t" $0 }')" || programs_read=false ;;
esac
[ -n "$programs" ] || programs_read=false
# The three programs using at least half a processor, without the ones a run itself is made of.
top="$(awk -F'\t' -v cores="$cores" '
  $2 != "" { n = $2; sub(/\.exe$/, "", n); sub(/#[0-9]+$/, "", n)
    if (n ~ /^(_Total|Idle|bash|sh|sleep|git|claude|ps|awk|sed|grep|powershell|pwsh|conhost|WmiPrvSE)$/) next
    if (n == "MsMpEng" || n == "MsSense") n = "Windows Defender"
    use[n] += $1 }
  END { for (n in use) if (use[n] >= 50) printf "%.1f\t%s: %.1f of %d cores\n", use[n] / 100, n, use[n] / 100, cores }' <<<"$programs" \
  | LC_ALL=C sort -rn | head -3 | cut -f2-)"

head_line="⚠ Computer overloaded: processor $busy%"
[ "$free_mb" -ge "$free_under" ] || head_line+=", only $free_mb MB memory free"
[ -z "$waiting" ] || head_line+=", $waiting processes waiting"
head_line+="."
[ -z "$slower" ] || [ "$slower" -lt 2 ] || head_line+=" Commands take about ${slower}x longer than normal."
why=(${runs[@]+"${runs[@]}"})
[ "$running" -eq 0 ] || why+=("this run: $(plural "$running" worker)")
[ "$held" -eq 0 ] || why+=("$(plural "$held" "test job") running now")
while IFS= read -r line; do [ -z "$line" ] || why+=("$line"); done <<<"$top"
$programs_read || why+=("the other programs cannot be read")
[ "${#why[@]}" -gt 0 ] || why=("no run or program stands out")
warn "$head_line"
label="  Why:  "; for line in "${why[@]}"; do warn "$label$line"; label="        "; done
if [ "$running" -gt "$final" ]; then warn "  Now:  this run starts no new worker until fewer than $final run, tests with $(plural "$jobs" job)"
else warn "  Now:  this run starts with $(plural "$final" worker), tests with $(plural "$jobs" job)"; fi
label="  Suggested: "
for i in ${names[@]+"${!names[@]}"}; do
  [ "${counts[$i]}" -ge 2 ] || continue
  warn "${label}bring the ${names[$i]} run down from ${counts[$i]} workers to $(((counts[i] + 1) / 2))"; label="             "
done
if [ "$label" = "  Suggested: " ]; then
  program="$(grep -v '^Windows Defender:' <<<"$top" | head -1)" || program=""
  if [ -n "$program" ]; then warn "${label}close or pause ${program%%:*} if you can"
  else warn "${label}wait for the running work to finish"; fi
fi
