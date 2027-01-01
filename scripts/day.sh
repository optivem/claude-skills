#!/usr/bin/env bash
# The all-day windows of one computer (optivem/claude-skills#1083): one command opens them, one stops their loops.
#
# Usage: day.sh start [-C <clone>] [--repo <x>]... [--jobs <triage,prepare,implement>] [--until HH:MM] [--dry-run]
#        day.sh stop             stop the loops; a round already going finishes first
#        day.sh status           read-only: does a window run here, for which clone, jobs and repos, or is this the first
#                                start (/optivem:start, optivem/claude-skills#1161)
#        day.sh run [--repo <x>]... [--until HH:MM] [--hold]   the autonomous window's program (start opens it)
#        day.sh human            the human window's program (start opens it)
#        day.sh --install [bin-dir]   copy this script to <bin-dir>/optivem-day (default ~/.local/bin)
# start opens two Windows Terminal windows:
#   autonomous  morning.sh --watch --jobs: the chosen jobs side by side, each round a fresh Claude, saying what each job
#               does or that it waits. One per computer
#   human       a menu: ideas (/optivem:create --ideas) or answers (/optivem:refine, which asks the prepared questions
#               and mockups one after another). No AI runs until you choose
#   -C <clone>  the repo the windows work in; --jobs what this computer runs (e.g. implement only on a second computer).
#               Both are remembered in ~/.claude/optivem-day/config.json, so a later `day.sh start` needs neither;
#               the first start defaults to the current repo and all three jobs
#   --repo <x>  (repeatable) the repos the autonomous window works (optivem/claude-skills#1121), as in every command
#               (scope.sh): these, else the clone's scope.json, else the clone's repo. Not remembered
# Without Windows Terminal (wt.exe) it says so and prints the two commands to start by hand.
# Exit codes: 0 ok, 1 error (a second autonomous window is refused), 2 bad arguments.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '4,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
fail() { echo "optivem day: $*" >&2; exit 1; }

if [ "${1:-}" = --install ]; then
  bin="${2:-$HOME/.local/bin}"
  mkdir -p "$bin" && cp "${BASH_SOURCE[0]}" "$bin/optivem-day" && chmod +x "$bin/optivem-day" || fail "could not write $bin/optivem-day"
  echo "optivem: installed $bin/optivem-day; it runs the installed plugin's day.sh (e.g. optivem-day start -C ~/code/api)"
  exit 0
fi
# Run from outside a plugin folder (the optivem-day launcher): run the installed plugin's copy.
if [ ! -f "$here/../.claude-plugin/plugin.json" ] && [ -z "${OPTIVEM_DAY_RESOLVED:-}" ]; then
  command -v claude >/dev/null 2>&1 || fail "claude is not on PATH"
  plugin="$(claude plugin list --json 2>/dev/null | tr -d '\r' \
    | jq -r '[.[] | select(.id == "optivem@claude-skills" and .enabled != false) | .installPath][0] // empty' | tr '\\' '/')"
  [ -n "$plugin" ] || fail "the optivem plugin is not installed for this user; install it: claude plugin install optivem@claude-skills"
  [ -f "$plugin/scripts/day.sh" ] || fail "the installed plugin ($plugin) is too old to have day.sh; update it: claude plugin update optivem@claude-skills"
  OPTIVEM_DAY_RESOLVED=1 exec bash "$plugin/scripts/day.sh" "$@"
fi

daydir="$HOME/.claude/optivem-day"
config="$daydir/config.json"
mixed() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi; }
saved() { [ ! -e "$config" ] || jq -r --arg k "$1" '.[$k]' "$config" | tr -d '\r'; }
# A remembered choice that is there but broken stops the command: never a silent default, never overwritten.
check_config() {
  [ -e "$config" ] || return 0
  local got
  got="$(jq -r 'type == "object" and (.clone | type == "string" and length > 0)
    and (.jobs | type == "string" and test("^(triage|prepare|implement)(,(triage|prepare|implement))*$"))' "$config" 2>/dev/null | tr -d '\r')"
  [ "$got" = true ] || fail "cannot read the remembered choice in $config (not readable JSON with a clone and jobs): fix that file, or delete it and run day.sh start -C <clone> [--jobs <list>]"
}
# The autonomous window's pid when one is running (morning.sh holds window.pid).
window_pid() {
  local pid
  pid="$(cat "$daydir/window.pid" 2>/dev/null)" || return 1
  [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && echo "$pid"
}
remembered() {
  check_config
  clone="$(saved clone)" jobs="$(saved jobs)"
  [ -n "$clone" ] && [ -n "$jobs" ] || fail "nothing is remembered on this computer yet: run day.sh start -C <clone> [--jobs <list>] first"
  cd "$clone" 2>/dev/null || fail "cannot cd to the remembered clone $clone: run day.sh start -C <clone> again"
}

cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in start|stop|status|run|human) ;; *) usage ;; esac
dir="" jobs="" until="" dry=false hold=false repoflags=()
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ "$cmd" = start ] && [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --repo) [[ "$cmd" = start || "$cmd" = run ]] && [ -n "${2:-}" ] || usage
      r="$2"; [[ "$r" != */* ]] || [ ! -d "$r" ] || r="$(mixed "$(cd "$r" && pwd)")"   # the window runs elsewhere
      repoflags+=(--repo "$r"); shift 2 ;;
    --jobs) [ "$cmd" = start ] && [[ "${2:-}" =~ ^(triage|prepare|implement)(,(triage|prepare|implement))*$ ]] || usage; jobs="$2"; shift 2 ;;
    --until) [[ "${2:-}" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || usage; until="$2"; shift 2 ;;
    --dry-run) dry=true; shift ;;
    --hold) hold=true; shift ;;
    *) usage ;;
  esac
done

# Started from inside a Claude session (/optivem:start): the windows are their own sessions, not part of that one.
case "$cmd" in run|human) unset CLAUDECODE CLAUDE_CODE_SESSION_ID CLAUDE_SESSION_ID CLAUDE_CODE_ENTRYPOINT ;; esac

case "$cmd" in
  status)
    check_config
    if [ ! -e "$config" ]; then echo "optivem: first start on this computer: nothing is remembered yet"
    else echo "optivem: remembered: $(saved jobs), in $(saved clone)"; fi
    if pid="$(window_pid)"; then
      covered="$(cat "$daydir/window.repos" 2>/dev/null || true)"
      echo "optivem: running: the autonomous window (pid $pid)${covered:+, covering $covered}"
      [ ! -e "$daydir/stop" ] || echo "optivem: it was told to stop and ends after the round it is in"
    else echo "optivem: not running: no autonomous window on this computer"; fi
    ;;
  stop)
    mkdir -p "$daydir" && date +%s >"$daydir/stop" || fail "cannot write $daydir/stop"
    if pid="$(window_pid)"; then
      echo "optivem: stopping the loops of this computer (autonomous window pid $pid): a round already going finishes first"
    else
      echo "optivem: no autonomous window is running; any morning.sh --watch loop stops after its round"
    fi
    echo "optivem: scheduled loop jobs are separate: /optivem:setup --loops list and --loops remove"
    ;;
  run)
    remembered
    rc=0
    bash "$here/morning.sh" -C . --watch --jobs "$jobs" ${repoflags[@]+"${repoflags[@]}"} ${until:+--until "$until"} || rc=$?
    if $hold; then echo "optivem: the autonomous window has ended (exit $rc); press Enter to close it"; read -r _ || true; fi
    exit "$rc"
    ;;
  human)
    remembered
    command -v claude >/dev/null 2>&1 || fail "claude is not on PATH"
    while :; do
      printf '\noptivem human window (%s)\n  1) ideas    just talk, the ideas become tickets\n  2) answers  the prepared questions and mockups, one after another\n  q) close\n> ' "$(basename "$clone")"
      read -r choice || break
      case "$choice" in
        1|ideas) claude "/optivem:create --ideas" || echo "optivem: claude ended with exit $?" ;;
        2|answers) claude "/optivem:refine" || echo "optivem: claude ended with exit $?" ;;
        q|quit) break ;;
        *) echo "optivem: type 1, 2 or q" ;;
      esac
    done
    ;;
  start)
    check_config
    [ -n "$dir" ] || dir="$(saved clone)"
    [ -n "$jobs" ] || jobs="$(saved jobs)"
    [ -n "$jobs" ] || jobs=triage,prepare,implement
    clone="$(cd "${dir:-.}" 2>/dev/null && git rev-parse --show-toplevel 2>/dev/null | tr -d '\r')" || clone=""
    [ -n "$clone" ] || fail "${dir:-$(pwd)} is not a git clone: name one with -C"
    clone="$(mixed "$clone")"
    self="$(mixed "$here/day.sh")"
    byhand="  bash \"$self\" run${repoflags[*]:+ ${repoflags[*]}}${until:+ --until $until}
  bash \"$self\" human"
    if pid="$(window_pid)"; then
      covered="$(cat "$daydir/window.repos" 2>/dev/null || true)"
      fail "an autonomous window is already running on this computer (pid $pid)${covered:+ and covers $covered}: only one per computer. Stop it first with: day.sh stop (the human window alone: bash \"$self\" human)"
    fi
    # Which repos the window will work, said here too; an unknown --repo stops before anything opens.
    scoped="$(bash "$here/scope.sh" -C "$clone" ${repoflags[@]+"${repoflags[@]}"})" || fail "could not resolve the repos of the autonomous window"
    scoped="$(tr -d '\r' <<<"$scoped")"
    read -r _ kind count file <<<"$(head -n1 <<<"$scoped")"
    [ "$count" -gt 0 ] || fail "the autonomous window has no repo to work ($kind $file)"
    case "$kind" in repo) from=--repo ;; current) from="the current repo" ;; *) from="$file" ;; esac
    echo "optivem: the autonomous window works $(tail -n +2 <<<"$scoped" | cut -d' ' -f1 | paste -sd ' ' - | sed 's/ /, /g') (from $from)"
    if $dry; then
      printf 'optivem: would remember clone %s, jobs %s, and open:\n%s\n' "$clone" "$jobs" "$byhand"
      exit 0
    fi
    mkdir -p "$daydir" || fail "cannot create $daydir"
    jq -n --arg clone "$clone" --arg jobs "$jobs" '{clone: $clone, jobs: $jobs}' >"$config" || fail "cannot write $config"
    rm -f "$daydir/stop"
    echo "optivem: this computer runs: $jobs, in $clone (remembered in $config)"
    wt="${OPTIVEM_WT:-wt.exe}"
    if ! command -v "$wt" >/dev/null 2>&1; then
      printf 'optivem: Windows Terminal (wt.exe) is not here: start the two windows by hand:\n%s\n' "$byhand"
      exit 0
    fi
    bash_exe="${OPTIVEM_BASH_EXE:-}"
    if [ -z "$bash_exe" ]; then
      bash_exe="$(command -v bash)"
      if command -v cygpath >/dev/null 2>&1; then bash_exe="$(cygpath -w "$bash_exe")"; fi
    fi
    # A new window each (-w -1); no MSYS path conversion of wt's arguments.
    open_window() {  # $1 title, then day.sh's arguments
      local title="$1"; shift
      MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$wt" -w -1 new-tab --title "$title" -d "$clone" "$bash_exe" -l "$self" "$@"
    }
    if ! { open_window "optivem autonomous" run ${repoflags[@]+"${repoflags[@]}"} ${until:+--until "$until"} --hold && open_window "optivem human" human; }; then
      printf 'optivem day: wt.exe failed; start what did not open by hand:\n%s\n' "$byhand" >&2
      exit 1
    fi
    echo "optivem: opened the autonomous window and the human window; stop the loops with: day.sh stop"
    ;;
esac
exit 0
