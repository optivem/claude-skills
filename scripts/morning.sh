#!/usr/bin/env bash
# Run unattended /optivem:implement-issues cycles (e.g. from a morning cron job or Windows Task Scheduler), each in a
# fresh `claude -p` session with stop conditions, and save each cycle's output to a log file.
#
# Usage: morning.sh [-C <clone-dir>] [--once] [--max-turns N] [--max-budget-usd X] [--log-dir D] [--dry-run] [implement-issues args...]
#        morning.sh --install [bin-dir]   copy this script to <bin-dir>/optivem-morning (default ~/.local/bin): a
#                                         launcher with a stable path for cron or Task Scheduler
#   -C <clone-dir>       the repo to run in (default: the current directory)
#   --once               run one cycle; without it, cycles repeat until a cycle's last line is
#                        `optivem-cycle: done` or `no-progress` (or is missing), or the maxCycles setting (default 5)
#   --max-turns N        per cycle: stop after N agentic turns (default 300)
#   --max-budget-usd X   per cycle: stop once the estimated spend passes X dollars (default 25; a client-side
#                        estimate that can overshoot; subagent spend counts)
#   --log-dir D          where the logs go (default ~/.claude/optivem-runs); one file per cycle,
#                        implement-issues-<time>-c<cycle>.log
#   --dry-run            print the looped claude command and the cycle cap instead of running it
#   implement-issues args  passed on, e.g. --workspace or --repo api; --unattended is always added
#
# Runs: claude -p "/optivem:implement-issues --unattended <args>" --permission-mode auto [--permission-prompts none]
#       --max-turns N --max-budget-usd X
# Between cycles, in the plugin's own repo (optivem/claude-skills), the installed plugin is updated to main's version
# (version.sh update) only when `claude plugin validate .` passes there, so the next cycle runs the new skills.
# --permission-prompts none (Claude Code v2.1.259+) denies any call that would prompt; it is added when this
# claude lists it. Exit code: the last cycle's claude exit code.
# Run from outside a plugin folder (the optivem-morning launcher), it finds the installed plugin with
# `claude plugin list --json` and runs that copy's morning.sh, so the launcher always runs the current version.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '5,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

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

dir=. turns=300 budget=25 logdir="$HOME/.claude/optivem-runs" dry=false once=false args=()
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --max-turns) [[ "${2:-}" =~ ^[0-9]+$ ]] || usage; turns="$2"; shift 2 ;;
    --max-budget-usd) [[ "${2:-}" =~ ^[0-9]+(\.[0-9]+)?$ ]] || usage; budget="$2"; shift 2 ;;
    --log-dir) [ -n "${2:-}" ] || usage; logdir="$2"; shift 2 ;;
    --dry-run) dry=true; shift ;;
    --once) once=true; shift ;;
    -h|--help) usage ;;
    *) args+=("$1"); shift ;;
  esac
done

command -v claude >/dev/null 2>&1 || { echo "optivem: claude is not on PATH (a scheduled task may have a shorter PATH; use its full path)" >&2; exit 1; }
cd "$dir" || { echo "optivem: cannot cd to $dir" >&2; exit 1; }

prompt="/optivem:implement-issues --unattended${args[*]:+ ${args[*]}}"
cmd=(claude -p "$prompt" --permission-mode auto --max-turns "$turns" --max-budget-usd "$budget")
if claude --help 2>/dev/null | grep -q -- '--permission-prompts'; then cmd+=(--permission-prompts none); fi

cycles="$(bash "$here/config.sh" --get maxCycles . 2>/dev/null || true)"
[[ "$cycles" =~ ^[1-9][0-9]*$ ]] || cycles=5
if $once; then cycles=1; fi

if $dry; then
  echo "# up to $cycles cycle(s), each a fresh session, until optivem-cycle: done or no-progress:"
  printf '%q ' "${cmd[@]}"; echo; exit 0
fi

# The plugin's own repo: its manifest names the repository this plugin comes from.
own_repo=false own="$(jq -r '.repository // empty' "$here/../.claude-plugin/plugin.json" 2>/dev/null | tr -d '\r')"
if [ -n "$own" ] && [ -f .claude-plugin/plugin.json ] && [ "$(jq -r '.repository // empty' .claude-plugin/plugin.json 2>/dev/null | tr -d '\r')" = "$own" ]; then
  own_repo=true
fi

mkdir -p "$logdir"
rc=0 n=0 outcome=""
while [ "$n" -lt "$cycles" ]; do
  n=$((n + 1))
  log="$logdir/implement-issues-$(date +%Y-%m-%d-%H%M%S)-c$n.log"
  { echo "# $(date -Iseconds) in $(pwd), cycle $n of up to $cycles"; printf '# %q ' "${cmd[@]}"; echo; } >"$log"
  rc=0
  "${cmd[@]}" </dev/null >>"$log" 2>&1 || rc=$?
  outcome="$(grep -oE 'optivem-cycle: *(continue|done|no-progress)' "$log" | tail -n1 | sed -E 's/.*: *//' || true)"
  echo "# $(date -Iseconds) exit $rc, outcome ${outcome:-none}" >>"$log"
  echo "optivem: cycle $n of up to $cycles finished (exit $rc, outcome ${outcome:-none}); log: $log"
  [ "$rc" -eq 0 ] && [ "$outcome" = continue ] || break
  [ "$n" -lt "$cycles" ] || break
  if $own_repo; then
    if claude plugin validate . >>"$log" 2>&1; then
      # A no-op when the installed plugin is current; `claude plugin update` decides, not this copy's manifest.
      bash "$here/version.sh" update >>"$log" 2>&1 \
        || echo "optivem: plugin update failed (see $log); the next cycle runs the installed version"
    else
      echo "optivem: claude plugin validate . failed; not updating the plugin (see $log)"
    fi
  fi
done
[ "$outcome" = continue ] && [ "$n" -ge "$cycles" ] && echo "optivem: stopped at maxCycles ($cycles); work is left for the next run"
exit "$rc"
