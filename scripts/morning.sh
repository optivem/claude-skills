#!/usr/bin/env bash
# Start an unattended /optivem:implement-issues run (e.g. from a morning cron job or Windows Task Scheduler) with
# stop conditions, and save its output to a log file.
#
# Usage: morning.sh [-C <clone-dir>] [--max-turns N] [--max-budget-usd X] [--log-dir D] [--dry-run] [implement-issues args...]
#        morning.sh --install [bin-dir]   copy this script to <bin-dir>/optivem-morning (default ~/.local/bin): a
#                                         launcher with a stable path for cron or Task Scheduler
#   -C <clone-dir>       the repo to run in (default: the current directory)
#   --max-turns N        stop after N agentic turns (default 300)
#   --max-budget-usd X   stop once the estimated spend passes X dollars (default 25; a client-side estimate that
#                        can overshoot; subagent spend counts)
#   --log-dir D          where the log goes (default ~/.claude/optivem-runs); one file per run,
#                        implement-issues-<time>.log
#   --dry-run            print the claude command instead of running it
#   implement-issues args  passed on, e.g. --workspace or --repo api; --unattended is always added
#
# Runs: claude -p "/optivem:implement-issues --unattended <args>" --permission-mode auto [--permission-prompts none]
#       --max-turns N --max-budget-usd X
# --permission-prompts none (Claude Code v2.1.259+) denies any call that would prompt; it is added when this
# claude lists it. Exit code: claude's.
# Run from outside a plugin folder (the optivem-morning launcher), it finds the installed plugin with
# `claude plugin list --json` and runs that copy's morning.sh, so the launcher always runs the current version.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '5,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

if [ "${1:-}" = --install ]; then
  bin="${2:-$HOME/.local/bin}"
  mkdir -p "$bin" && cp "${BASH_SOURCE[0]}" "$bin/optivem-morning" && chmod +x "$bin/optivem-morning" \
    || { echo "optivem: could not write $bin/optivem-morning" >&2; exit 1; }
  echo "optivem: installed $bin/optivem-morning; it runs the installed plugin's morning.sh (e.g. optivem-morning -C ~/code/api)"
  exit 0
fi
if [ ! -f "$here/../.claude-plugin/plugin.json" ] && [ -z "${OPTIVEM_MORNING_RESOLVED:-}" ]; then
  command -v claude >/dev/null 2>&1 || { echo "optivem: claude is not on PATH (a scheduled task may have a shorter PATH; use its full path)" >&2; exit 1; }
  plugin="$(claude plugin list --json 2>/dev/null | tr -d '\r' \
    | jq -r '[.[] | select(.id == "optivem@claude-skills" and .enabled != false) | .installPath][0] // empty' | tr '\\' '/')"
  [ -n "$plugin" ] || { echo "optivem: the optivem plugin is not installed for this user (claude plugin list); install it: claude plugin install optivem@claude-skills" >&2; exit 1; }
  [ -f "$plugin/scripts/morning.sh" ] || { echo "optivem: the installed plugin ($plugin) is too old to have morning.sh; update it: claude plugin update optivem@claude-skills" >&2; exit 1; }
  OPTIVEM_MORNING_RESOLVED=1 exec bash "$plugin/scripts/morning.sh" "$@"
fi

dir=. turns=300 budget=25 logdir="$HOME/.claude/optivem-runs" dry=false args=()
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --max-turns) [[ "${2:-}" =~ ^[0-9]+$ ]] || usage; turns="$2"; shift 2 ;;
    --max-budget-usd) [[ "${2:-}" =~ ^[0-9]+(\.[0-9]+)?$ ]] || usage; budget="$2"; shift 2 ;;
    --log-dir) [ -n "${2:-}" ] || usage; logdir="$2"; shift 2 ;;
    --dry-run) dry=true; shift ;;
    -h|--help) usage ;;
    *) args+=("$1"); shift ;;
  esac
done

command -v claude >/dev/null 2>&1 || { echo "optivem: claude is not on PATH (a scheduled task may have a shorter PATH; use its full path)" >&2; exit 1; }
cd "$dir" || { echo "optivem: cannot cd to $dir" >&2; exit 1; }

prompt="/optivem:implement-issues --unattended${args[*]:+ ${args[*]}}"
cmd=(claude -p "$prompt" --permission-mode auto --max-turns "$turns" --max-budget-usd "$budget")
if claude --help 2>/dev/null | grep -q -- '--permission-prompts'; then cmd+=(--permission-prompts none); fi

if $dry; then printf '%q ' "${cmd[@]}"; echo; exit 0; fi

mkdir -p "$logdir"
log="$logdir/implement-issues-$(date +%Y-%m-%d-%H%M%S).log"
{ echo "# $(date -Iseconds) in $(pwd)"; printf '# %q ' "${cmd[@]}"; echo; } >"$log"
rc=0
"${cmd[@]}" </dev/null >>"$log" 2>&1 || rc=$?
echo "# $(date -Iseconds) exit $rc" >>"$log"
echo "optivem: implement-issues run finished (exit $rc); log: $log"
exit "$rc"
