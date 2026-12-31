#!/usr/bin/env bash
# One scheduled wake-up of a loop (optivem/claude-skills#491): run by the OS scheduler, it asks gate.sh (no AI) whether
# the loop has work and starts Claude only then, so an empty wake-up costs no AI turn. A loop never starts while its
# previous run is still going.
#
# Usage: loop.sh <triage|refine|implement> [-C <clone-dir>] [--max-turns N] [--max-budget-usd X] [--log-dir D] [--dry-run]
#        loop.sh --install [bin-dir]   copy this script to <bin-dir>/optivem-loop (default ~/.local/bin): a launcher
#                                      with a stable path for cron or Task Scheduler
#   -C <clone-dir>       the repo to run in (default: the current directory)
#   --max-turns N        stop the Claude run after N agentic turns (default 300)
#   --max-budget-usd X   stop once the estimated spend passes X dollars (default 25)
#   --log-dir D          where the logs go (default ~/.claude/optivem-runs): <loop>-<time>.log per started run, one line per wake-up in loops.log
#   --dry-run            ask the gate, then print the claude command instead of running it
# Runs: claude -p "/optivem:triage --unattended" | "/optivem:refine --unattended" (prepare) | "/optivem:implement" (implement
#       never asks anything) --permission-mode auto [--permission-prompts none] --max-turns N --max-budget-usd X,
#       with OPTIVEM_RUN=script.
# Lock: the file optivem-loop-<loop>.pid in the clone's git dir, created exclusively (noclobber); a lock whose process
# is gone is taken over. A held lock prints "still running" and exits 0, so the scheduler's next wake-up tries again.
# Suggested intervals: triage hourly, refine every 30 minutes, implement every few minutes. Examples:
#   cron:              */5 * * * * optivem-loop implement -C ~/code/api >>~/.claude/optivem-runs/cron.log 2>&1
#   Task Scheduler:    schtasks /Create /SC MINUTE /MO 30 /TN optivem-refine-api
#                        /TR "\"C:\Program Files\Git\bin\bash.exe\" -lc 'optivem-loop refine -C ~/code/api'"
# Cycle log: every wake-up appends one tab-separated line to <log-dir>/loops.log: time, clone, loop, outcome (run,
# skipped, still-running or gate-error), exit code, duration in seconds, and the gate's reason (optivem/claude-skills#559).
# Exit codes: 0 no work, still running, or the Claude run's own exit code; 2 bad arguments; gate.sh's error code
# (3) when the gate could not tell; 1 another failure (claude missing, no clone).
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '6,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

if [ "${1:-}" = --install ]; then
  bin="${2:-$HOME/.local/bin}"
  mkdir -p "$bin" && cp "${BASH_SOURCE[0]}" "$bin/optivem-loop" && chmod +x "$bin/optivem-loop" \
    || { echo "optivem: could not write $bin/optivem-loop" >&2; exit 1; }
  echo "optivem: installed $bin/optivem-loop; it runs the installed plugin's loop.sh (e.g. optivem-loop refine -C ~/code/api)"
  exit 0
fi
# Run from outside a plugin folder (the optivem-loop launcher): run the installed plugin's copy.
if [ ! -f "$here/../.claude-plugin/plugin.json" ] && [ -z "${OPTIVEM_LOOP_RESOLVED:-}" ]; then
  command -v claude >/dev/null 2>&1 || { echo "optivem: claude is not on PATH (a scheduled task may have a shorter PATH; use its full path)" >&2; exit 1; }
  plugin="$(claude plugin list --json 2>/dev/null | tr -d '\r' \
    | jq -r '[.[] | select(.id == "optivem@claude-skills" and .enabled != false) | .installPath][0] // empty' | tr '\\' '/')"
  [ -n "$plugin" ] || { echo "optivem: the optivem plugin is not installed for this user (claude plugin list); install it: claude plugin install optivem@claude-skills" >&2; exit 1; }
  [ -f "$plugin/scripts/loop.sh" ] || { echo "optivem: the installed plugin ($plugin) is too old to have loop.sh; update it: claude plugin update optivem@claude-skills" >&2; exit 1; }
  OPTIVEM_LOOP_RESOLVED=1 exec bash "$plugin/scripts/loop.sh" "$@"
fi
gate_sh="${OPTIVEM_GATE_SH:-$here/gate.sh}"   # a stub in scripts/tests/loop.test.sh

loop="${1:-}"; [ $# -gt 0 ] && shift
case "$loop" in triage|refine|implement) ;; *) usage ;; esac
dir=. turns=300 budget=25 logdir="$HOME/.claude/optivem-runs" dry=false
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --max-turns) [[ "${2:-}" =~ ^[0-9]+$ ]] || usage; turns="$2"; shift 2 ;;
    --max-budget-usd) [[ "${2:-}" =~ ^[0-9]+(\.[0-9]+)?$ ]] || usage; budget="$2"; shift 2 ;;
    --log-dir) [ -n "${2:-}" ] || usage; logdir="$2"; shift 2 ;;
    --dry-run) dry=true; shift ;;
    *) usage ;;
  esac
done
cd "$dir" 2>/dev/null || { echo "optivem: cannot cd to $dir" >&2; exit 1; }
gd="$(cd "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd)" || { echo "optivem: $dir is not a git clone" >&2; exit 1; }
mkdir -p "$logdir" || { echo "optivem: cannot create $logdir" >&2; exit 1; }
start=$SECONDS
# One line per wake-up, skipped or run, so an idle loop's history is visible without a Claude log (#559).
cycle() {
  printf '%s	%s	%s	%s	%s	%ss	%s
' "$(date +%Y-%m-%dT%H:%M:%S%z)" "$(pwd)" "$loop" "$1" "$2" "$((SECONDS - start))"     "$(tr -d '
	' <<<"${3:-}")" >>"$logdir/loops.log" 2>/dev/null || echo "optivem: could not write $logdir/loops.log" >&2
}

# The lock: one run per loop and clone at a time.
lockf="$gd/optivem-loop-$loop.pid"
until (set -C; echo "$$" >"$lockf") 2>/dev/null; do
  pid="$(cat "$lockf" 2>/dev/null)" || pid=""
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    echo "optivem: $loop is still running (pid $pid, $lockf): not started"; cycle still-running 0 "pid $pid"; exit 0
  fi
  echo "optivem: taking over the stale $loop lock (pid ${pid:-none} is gone)" >&2
  rm -f "$lockf"
done
trap 'rm -f "$lockf"' EXIT

# An implement loop's run is an all-day round: a few tickets, the rest for other computers (optivem/claude-skills#1085).
round=()
if [ "$loop" = implement ]; then round=(--round); export OPTIVEM_ROUND=all-day; fi
msg="$(bash "$gate_sh" "$loop" -C . ${round[@]+"${round[@]}"})"; rc=$?
case "$rc" in
  0) echo "optivem: $loop: $msg" ;;
  1) echo "optivem: $loop: $msg: Claude not started"; cycle skipped 0 "$msg"; exit 0 ;;
  *) echo "optivem: $loop: the gate failed (exit $rc): Claude not started" >&2; cycle gate-error "$rc" "$msg"; exit "$rc" ;;
esac

case "$loop" in implement) prompt="/optivem:implement" ;; *) prompt="/optivem:$loop --unattended" ;; esac
command -v claude >/dev/null 2>&1 || { echo "optivem: claude is not on PATH (a scheduled task may have a shorter PATH; use its full path)" >&2; cycle error 1 "claude is not on PATH"; exit 1; }
cmd=(claude -p "$prompt" --permission-mode auto --max-turns "$turns" --max-budget-usd "$budget")
if claude --help 2>/dev/null | grep -q -- '--permission-prompts'; then cmd+=(--permission-prompts none); fi
# Remote control (optivem/claude-skills#691): the remoteControl setting (default true) switches it off per computer.
rc_on="$(bash "$here/config.sh" --get remoteControl . 2>/dev/null || true)"
if [ "$rc_on" != false ] && claude --help 2>/dev/null | grep -q -- '--remote-control'; then
  cmd+=(--remote-control "optivem-$loop-$(basename "$(pwd)")")
fi
if $dry; then printf '%q ' "${cmd[@]}"; echo; exit 0; fi

export OPTIVEM_RUN=script   # tells the skill a script started the run (optivem/claude-skills#328)
export CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=0   # wait for background lane subagents; turns and budget bound the run
log="$logdir/$loop-$(date +%Y%m%d-%H%M%S).log"
echo "optivem: $loop: started, log $log"
"${cmd[@]}" >"$log" 2>&1; rc=$?
echo "optivem: $loop: ended (exit $rc), log $log"
cycle run "$rc" "$msg; log $log"
exit "$rc"
