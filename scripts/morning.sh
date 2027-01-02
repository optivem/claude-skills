#!/usr/bin/env bash
# Run unattended /optivem:implement cycles (e.g. from a morning cron job or Windows Task Scheduler), each in a
# fresh `claude -p` session with stop conditions, and save each cycle's output to a log file.
#
# Usage: morning.sh [-C <clone-dir>] [--once | --watch [--until HH:MM]] [--max-turns N] [--max-budget-usd X] [--log-dir D]
#                   [--tracking <owner/repo#N>] [--after-release] [--dry-run] [implement args...]
#        morning.sh --watch --jobs <triage,prepare,implement> [options above]   the autonomous window (day.sh opens it)
#        morning.sh --install [bin-dir]   copy this script to <bin-dir>/optivem-morning (default ~/.local/bin): a
#                                         launcher with a stable path for cron or Task Scheduler
#   -C <clone-dir>       the repo to run in (default: the current directory)
#   --once               run one cycle; without it, cycles repeat until a cycle's last line is
#                        `optivem-cycle: done`, `no-progress` or `budget` (or is missing), or the maxCycles setting (default 5).
#                        A cycle after `continue` counts the earlier ones' tokens toward implement.tokenBudget
#                        ($OPTIVEM_BUDGET_CARRY, see token-budget.sh; one set by the caller is kept; not with --watch)
#   --watch              all day (optivem/claude-skills#417): no maxCycles; when the ready queue is empty (`done`) it
#                        waits (watchWaitMinutes setting, default 10), checks the queue with gate.sh implement (a
#                        script, no model tokens) and starts a cycle once a ticket is ready. Stops at --until, at the
#                        dailyBudgetUsd setting (default 100; each cycle counts its cost, else its --max-budget-usd), or
#                        on `no-progress` (or a missing outcome), each with a stop notice. Its cycles are all-day rounds
#                        (OPTIVEM_ROUND=all-day, optivem/claude-skills#1085): each takes a few tickets (pick.sh), so
#                        several computers can watch one repo
#   --until HH:MM        with --watch: stop at this local time (default none; earlier than now means tomorrow)
#   --jobs <list>        with --watch (optivem/claude-skills#1083): run the named jobs (triage, prepare, implement)
#                        side by side, each its own loop (--job) whose lines start with [<job>]. One such window per
#                        computer (~/.claude/optivem-day/window.pid). They share the daily cap. The window says the plugin
#                        version once, gives --after-release and --tracking to the implement job (refused without one)
#                        and exits 1 when a job ended with an error
#                        Its repos (optivem/claude-skills#1121) follow scope.sh: those named with --repo, else the clone's
#                        scope.json, else the clone's repo; it says which and from where at its start. Each job takes
#                        them in turn, each round in one repo (`--repo <owner/repo>` added to its command); a failed
#                        repo is named and skipped until its next turn, and the daily cap counts all repos together
#                        A newer installed plugin version (optivem/claude-skills#1162): no new round starts, the running
#                        rounds finish, and the window goes on with the new version (same jobs, repos, --until, spend,
#                        locks). One that cannot start (checked by its dry run) is said once and by push; the old one
#                        goes on. The pluginAutoUpdate setting false: never
#   --repo <x>           with --jobs or --job (repeatable): a repo of the window (--job: a clone path); without them it is passed to implement
#   --job <job>          with --watch: one job's loop. It asks gate.sh before every round, the first too, so an empty
#                        queue costs no tokens, and re-checks every watchWaitMinutes. triage and prepare run
#                        `/optivem:triage --unattended` and `/optivem:refine --unattended`; a ticket the last round did
#                        not see starts the next one (gate.sh --refs), tickets it left are not repeated for six waits. A failed round stops that job with a push. After a prepare
#                        round, newly waiting questions are announced once, with their number and how to answer
#   Every --watch holds the loop's lock of the clone (loop-lock.sh, shared with loop.sh), so a second one for the same
#   job and repo is refused, and `day.sh stop` ends it after the round it is in.
#   --max-turns N        per cycle: stop after N agentic turns (default 300)
#   --max-budget-usd X   per cycle: stop once the estimated spend passes X dollars (default 25; a client-side
#                        estimate that can overshoot; subagent spend counts)
#   --log-dir D          where the logs go (default ~/.claude/optivem-runs); one file per cycle,
#                        implement-<time>-c<cycle>.log
#   --tracking <ref>     the run's tracking issue, for the stop notice below (default: the last cycle's
#                        `optivem-tracking: owner/repo#N` line, else the newest open `Implement run` issue
#                        in the homeRepo setting's repo, else the clone's repo)
#   --after-release      (optivem/claude-skills#829) before the first cycle, wait until each ticket ref in the implement
#                        args has its `Not before: <owner/repo> <version>` release out as a final release (not-before.sh
#                        --wait), then start; already released: at once. Never starts a workflow (the pipeline starts its
#                        own release stage); stops with the error when that release failed or will not come. A session
#                        hand-off that waits on a release uses this flag, never a watcher script of its own
#   --dry-run            print the looped claude command and the cycle cap instead of running it
#   implement args  passed on, e.g. --workspace or --repo api; OPTIVEM_RUN=script is always set
#
# Runs: claude -p "/optivem:implement <args>" --permission-mode auto [--permission-prompts none]
#       --max-turns N --max-budget-usd X --output-format json
# Cost (optivem/claude-skills#412): each cycle's actual cost (total_cost_usd) and tokens (usage: input, output and
# cache tokens) from the JSON result go into its log, onto its `cycle ... finished` line and, once the cycle named
# its tracking issue, into a comment there; the last line sums the run (`run cost: $X over N cycles, ~$Y per ticket`,
# per ticket over the tracking issue's ticked lines). The log keeps the result text, so the outcome lines read as before.
# Between cycles, in the plugin's own repo (optivem/claude-skills), the installed plugin is updated to main's version
# (version.sh update) only when `claude plugin validate .` passes there, so the next cycle runs the new skills.
# --remote-control optivem-morning-<folder> is added unless the remoteControl setting is false (optivem/claude-skills#691).
# --permission-prompts none (Claude Code v2.1.259+) denies any call that would prompt; it is added when this
# claude lists it. Exit code: the last cycle's claude exit code.
# Stop notice (optivem/claude-skills#134): when the loop stops at maxCycles with work left (last outcome
# `continue`; not with --once) or on `no-progress`, it comments on the tracking issue why it stopped and what is
# left (its unticked checklist lines), and sends a phone push through a short `claude -p` with the
# PushNotification tool where that tool is available. No tracking issue (or homeRepo "none"): a log line
# instead of the comment.
# A cycle that ends with no outcome (no optivem-cycle line: cut off or crashed, optivem/claude-skills#419) stops the
# loop and says what it left behind (unpushed commits, uncommitted files, tickets in progress), on screen and in the
# stop notice.
# Resume (optivem/claude-skills#675): when the newest log in --log-dir has no outcome line (the last cycle was cut off or
# crashed), the next start first pushes the clone's unpushed commits (gh-optivem.sh sync; never while the clone's push hold is set:
# those commits are not reviewed yet), re-reads its in-progress tickets (in-progress.sh --apply: a ticket no run holds is
# returned to ready or backlog and the current account unassigned) and says what it did.
# At start it prints `optivem plugin: installed <v>, latest <v> on main` (version.sh --check --status) and a warning
# line when the installed plugin is older (optivem/claude-skills#168).
# Run from outside a plugin folder (the optivem-morning launcher), it finds the installed plugin with
# `claude plugin list --json` and runs that copy's morning.sh, so the launcher always runs the current version.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '5,57p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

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
# Only here: the installed launcher is a lone copy of this file, with no lib.sh beside it.
OPTIVEM_GH_LIB_ONLY=1 . "$here/lib.sh"

dir=. turns=300 budget=25 logdir="$HOME/.claude/optivem-runs" dry=false once=false tracking="" tracking_given=false args=()
watch=false until= after_release=false job="" jobs="" given=() repos=() windowed=false
orig=("$@")   # what a restart on a new plugin version gets again
# With --jobs or --job, --repo names the window's repos; else it is an implement arg.
for a in "$@"; do case "$a" in --job|--jobs) windowed=true ;; esac; done
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --max-turns) [[ "${2:-}" =~ ^[0-9]+$ ]] || usage; turns="$2"; given+=("$1" "$2"); shift 2 ;;
    --max-budget-usd) [[ "${2:-}" =~ ^[0-9]+(\.[0-9]+)?$ ]] || usage; budget="$2"; given+=("$1" "$2"); shift 2 ;;
    --log-dir) [ -n "${2:-}" ] || usage; logdir="$2"; given+=("$1" "$2"); shift 2 ;;
    --job) case "${2:-}" in triage|prepare|implement) ;; *) usage ;; esac; job="$2"; shift 2 ;;
    --jobs) [[ "${2:-}" =~ ^(triage|prepare|implement)(,(triage|prepare|implement))*$ ]] || usage; jobs="$2"; shift 2 ;;
    --tracking) [[ "${2:-}" =~ ^[^/[:space:]]+/[^#[:space:]]+#[0-9]+$ ]] || usage; tracking="$2"; tracking_given=true; shift 2 ;;
    --dry-run) dry=true; shift ;;
    --after-release) after_release=true; shift ;;
    --once) once=true; shift ;;
    --watch) watch=true; shift ;;
    --until) [[ "${2:-}" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || usage; until="$2"; shift 2 ;;
    -h|--help) usage ;;
    --repo) if $windowed; then [ -n "${2:-}" ] || usage; repos+=("$2"); shift 2; else args+=("$1"); shift; fi ;;
    *) args+=("$1"); shift ;;
  esac
done

if $watch && $once; then echo "optivem: --watch and --once don't go together" >&2; exit 2; fi
if [ -n "$until" ] && ! $watch; then echo "optivem: --until needs --watch" >&2; exit 2; fi
if [ -n "$job$jobs" ] && ! $watch; then echo "optivem: --job and --jobs need --watch" >&2; exit 2; fi
if [ -n "$job" ] && [ -n "$jobs" ]; then echo "optivem: --job and --jobs don't go together" >&2; exit 2; fi
command -v claude >/dev/null 2>&1 || { echo "optivem: claude is not on PATH (a scheduled task may have a shorter PATH; use its full path)" >&2; exit 1; }
cd "$dir" || { echo "optivem: cannot cd to $dir" >&2; exit 1; }
window_dir="$(pwd)"   # its settings (cap, waits) hold for all its repos
case "$logdir" in /*|[A-Za-z]:*) ;; *) logdir="$window_dir/$logdir" ;; esac   # a round runs in its repo's folder

daydir="$HOME/.claude/optivem-day"
started="${OPTIVEM_STARTED:-$(date +%s)}"   # a `day.sh stop` after this moment ends the watch loop
# The window hands these to its job loops only: taken here and unset, so no claude (or test it runs) sees them.
spend_file="${OPTIVEM_SPEND_FILE:-}"
repos_from="${OPTIVEM_REPOS_FROM:-}"
# The same for a restart on a new version (optivem/claude-skills#1162): the window's pid, its end time, and for the new
# window the jobs still to run and how many had failed.
handover="${OPTIVEM_HANDOVER:-}" deadline_kept="${OPTIVEM_DEADLINE:-}"
restart_jobs="${OPTIVEM_RESTART_JOBS:-}" failed_before="${OPTIVEM_FAILED:-0}"
unset OPTIVEM_SPEND_FILE OPTIVEM_STARTED OPTIVEM_REPOS_FROM OPTIVEM_HANDOVER OPTIVEM_DEADLINE OPTIVEM_RESTART_JOBS OPTIVEM_FAILED
. "$here/loop-lock.sh"

# Which plugin version the cycles run (optivem/claude-skills#168); never stops the run.
show_version() {
  local v inst latest
  v="$(bash "$here/version.sh" --check --status 2>/dev/null || true)"
  inst="$(sed -n 's/^installed=//p' <<<"$v")" latest="$(sed -n 's/^latest=//p' <<<"$v")"
  echo "optivem plugin: installed ${inst:-unknown}, latest ${latest:-unknown (offline)} on main"
  if grep -qx 'status=update-available' <<<"$v"; then
    echo "optivem: warning: installed $inst is older than $latest on main, so the run may follow outdated skills; its session-start check updates it unless pluginAutoUpdate is false (by hand: claude plugin update optivem@claude-skills)"
  fi
}

# --after-release and --tracking belong to the implement cycles.
if { $after_release || $tracking_given; } && { { [ -n "$job" ] && [ "$job" != implement ]; } || { [ -n "$jobs" ] && [[ ",$jobs," != *,implement,* ]]; }; }; then
  echo "optivem: --after-release and --tracking apply to the implement job only, which is not among the jobs: add implement to --jobs or drop the option" >&2
  exit 2
fi

# One phone push through a short claude run, where the PushNotification tool is available. $1: the text; $2: the log.
push() (
  set +e
  local_cmd=(claude -p "Send exactly one push notification with the PushNotification tool, text: \"$1\" If that tool is not available, do nothing. Do nothing else." --permission-mode auto --max-turns 3 --max-budget-usd 0.5)
  if claude --help 2>/dev/null | grep -q -- '--permission-prompts'; then local_cmd+=(--permission-prompts none); fi
  plog="${2:-$logdir/notify.log}"; mkdir -p "$logdir"
  { echo "# $(date -Iseconds) push notification"; "${local_cmd[@]}" </dev/null; } >>"$plog" 2>&1 \
    || echo "optivem: push notification failed (see $plog)"
)

# The end time of --until as an epoch.
deadline_of() {
  local nh nm ns delta
  # OPTIVEM_MORNING_NOW (HH:MM:SS) stands in for the time of day in the tests.
  IFS=: read -r nh nm ns <<<"${OPTIVEM_MORNING_NOW:-$(date +%H:%M:%S)}"
  delta=$(( ( (10#${until%:*} * 60 + 10#${until#*:}) - (10#$nh * 60 + 10#$nm) + 1440 ) % 1440 * 60 - 10#$ns ))
  echo $(( $(date +%s) + delta ))
}

# Restart on a new plugin version (optivem/claude-skills#1162).
my_version="$(jq -r '.version // empty' "$here/../.claude-plugin/plugin.json" 2>/dev/null | tr -d '\r')" || my_version=""
# Prints "<version> <its morning.sh>" when the installed plugin is newer than this copy.
newer_installed() {
  local v p
  # An unreadable registry (being written) is asked again at the next check.
  read -r v p <<<"$(jq -r '.plugins["optivem@claude-skills"][0] | "\(.version // "") \(.installPath // "")"' \
    "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/installed_plugins.json" 2>/dev/null | tr -d '\r' | tr '\\' '/')" || return 1
  [ -n "$my_version" ] && [ -n "$v" ] && [ -n "$p" ] && [ "$v" != "$my_version" ] \
    && [ "$(printf '%s\n%s\n' "$my_version" "$v" | sort -V | tail -n1)" = "$v" ] || return 1
  echo "$v $p/scripts/morning.sh"
}
# Can the copy $1 start? The syntax of what it loads, then its dry run with this process's arguments ($2...).
can_start() {
  local new="$1" f limit=(); shift
  ! command -v timeout >/dev/null 2>&1 || limit=(timeout 300)
  mkdir -p "$logdir"
  { echo "# $(date -Iseconds) can $new start?"
    for f in "$new" "${new%/*}/loop-lock.sh" "${new%/*}/lib.sh"; do bash -n "$f" || return 1; done
    (cd "$window_dir" && ${limit[@]+"${limit[@]}"} bash "$new" "$@" -C . --dry-run </dev/null)
  } >>"$logdir/restart.log" 2>&1
}
# Says once, in the window and by push, that version $1 cannot start; it is not tried again.
refuse_version() {
  (set -C; : >"$spend_file.bad-$1") 2>/dev/null || return 0
  echo "optivem: the new plugin version $1 cannot start: the window goes on with $my_version (see $logdir/restart.log)"
  push "optivem: the new plugin version $1 cannot start; the window goes on with $my_version." "$logdir/restart.log"
}
# In a job of the window: 0 when the job is to end now, so the window can restart.
restart_wanted() {
  local got v new auto
  [ -n "$job" ] && [ -n "$spend_file" ] || return 1
  [ ! -s "$spend_file.to" ] || return 0   # another job found it
  [ ! -e "$spend_file.hold" ] || return 1   # the implement job waits for a release: no round to wait for, so stay
  got="$(newer_installed)" || return 1
  read -r v new <<<"$got"
  [ ! -e "$spend_file.bad-$v" ] || return 1
  if ! auto="$(bash "$here/config.sh" --get pluginAutoUpdate "$window_dir" 2>/dev/null)"; then
    ! (set -C; : >"$spend_file.bad-$v") 2>/dev/null \
      || echo "optivem: cannot read the pluginAutoUpdate setting: not restarting on $v"
    return 1
  fi
  [ "$(tr -d '\r' <<<"$auto")" != false ] || return 1
  can_start "$new" ${orig[@]+"${orig[@]}"} || { refuse_version "$v"; return 1; }
  echo "$got" >"$spend_file.to.$BASHPID" && mv -f "$spend_file.to.$BASHPID" "$spend_file.to"
}

# The autonomous window (optivem/claude-skills#1083): one child loop per job, side by side, each line with its job.
if [ -n "$jobs" ]; then
  IFS=, read -r -a list <<<"$jobs"
  pass=(${given[@]+"${given[@]}"})
  [ -z "$until" ] || pass+=(--until "$until")
  # What only the implement job gets.
  impl=()
  ! $after_release || impl+=(--after-release)
  ! $tracking_given || impl+=(--tracking "$tracking")
  impl+=(${args[@]+"${args[@]}"})
  # The window's repos, by the rule of every command (scope.sh, optivem/claude-skills#1121).
  flags=()
  for r in ${repos[@]+"${repos[@]}"}; do flags+=(--repo "$r"); done
  scoped="$(bash "$here/scope.sh" -C . ${flags[@]+"${flags[@]}"})" \
    || { echo "optivem: could not resolve the repos of the autonomous window" >&2; exit 1; }
  scoped="$(tr -d '\r' <<<"$scoped")"
  read -r _ kind count file <<<"$(head -n1 <<<"$scoped")"
  [ "$count" -gt 0 ] || { echo "optivem: the autonomous window has no repo to work ($kind $file)" >&2; exit 1; }
  names=""
  while read -r name path; do
    names+="${names:+, }$name"
    [ "$kind" = current ] || pass+=(--repo "$path")
  done <<<"$(tail -n +2 <<<"$scoped")"
  if [ "$count" -gt 1 ]; then
    for a in ${args[@]+"${args[@]}"}; do
      [[ ! "$a" =~ ^#?[0-9]+$ ]] || { echo "optivem: $a names no repo and the window works several: write it as owner/repo#N" >&2; exit 2; }
    done
  fi
  if [ -z "$repos_from" ]; then
    case "$kind" in repo) repos_from=--repo ;; current) repos_from="the current repo" ;; *) repos_from="$file" ;; esac
  fi
  if $dry; then
    for j in "${list[@]}"; do
      extra=(); [ "$j" != implement ] || extra=(${impl[@]+"${impl[@]}"})
      bash "$here/morning.sh" -C . --watch --job "$j" --dry-run ${pass[@]+"${pass[@]}"} ${extra[@]+"${extra[@]}"}
    done
    exit 0
  fi
  mkdir -p "$daydir" || { echo "optivem: cannot create $daydir" >&2; exit 1; }
  lrc=0; pid="$(take_lock "$daydir/window.pid" "$handover")" || lrc=$?
  if [ "$lrc" -ne 0 ]; then
    covered="$(cat "$daydir/window.repos" 2>/dev/null || true)"
    [ "$lrc" -ne 1 ] || echo "optivem: an autonomous window is already running on this computer (pid $pid)${covered:+ and covers $covered}: only one per computer; stop it with: optivem-day stop" >&2
    exit 1
  fi
  if [ -n "$handover" ] && [ -f "$spend_file" ]; then spend="$spend_file"   # what is spent today stays spent
  else spend="$(mktemp "${TMPDIR:-/tmp}/optivem-spend-XXXXXX")" || exit 1; spend_file="$spend"; fi
  trap 'rm -f "$spend" "$spend".* "$daydir/window.pid" "$daydir/window.repos"' EXIT
  echo "$names" >"$daydir/window.repos" || exit 1
  trap 'trap - INT TERM HUP; kill 0' INT TERM HUP
  show_version
  echo "optivem: autonomous window for $names (from $repos_from): ${list[*]} side by side; stop with: optivem-day stop"
  deadline="$deadline_kept"
  [ -n "$deadline" ] || [ -z "$until" ] || deadline="$(deadline_of)"
  run=("${list[@]}")
  [ -z "$restart_jobs" ] || IFS=, read -r -a run <<<"$restart_jobs"
  failed="$failed_before"
  # Once; again only when the jobs ended for a new version that then could not start.
  while :; do
    : >"$spend.restart"; rm -f "$spend.to" "$spend.hold"
    ! $after_release || [[ " ${run[*]} " != *" implement "* ]] || : >"$spend.hold"
    pids=()
    for j in "${run[@]}"; do
      extra=(); [ "$j" != implement ] || extra=(${impl[@]+"${impl[@]}"})
      (
        set +e
        OPTIVEM_SPEND_FILE="$spend" OPTIVEM_STARTED="$started" OPTIVEM_HANDOVER="$$" OPTIVEM_DEADLINE="$deadline" \
          bash "$here/morning.sh" -C . --watch --job "$j" ${pass[@]+"${pass[@]}"} ${extra[@]+"${extra[@]}"} 2>&1 </dev/null \
          | while IFS= read -r line; do printf '[%s] %s\n' "$j" "$line"; done
        jrc=${PIPESTATUS[0]}
        grep -qx "$j" "$spend.restart" || echo "[$j] the $j job ended (exit $jrc)"
        exit "$jrc"
      ) &
      pids+=($!)
    done
    for p in "${pids[@]}"; do wait "$p" || failed=$((failed + 1)); done
    [ -s "$spend.restart" ] || break
    # A job ended so the window can go on with the new version; the window lock stays this process's.
    read -r v new <"$spend.to"
    run=(); while read -r j; do run+=("$j"); done <"$spend.restart"
    next=(${orig[@]+"${orig[@]}"})
    # The same repos, even when scope.json changed since.
    if [ ${#repos[@]} -eq 0 ] && [ "$kind" != current ]; then
      while read -r name path; do next+=(--repo "$path"); done <<<"$(tail -n +2 <<<"$scoped")"
    fi
    if can_start "$new" ${next[@]+"${next[@]}"}; then
      echo "optivem: restarting the window on the new plugin version: $my_version -> $v"
      export OPTIVEM_HANDOVER="$$" OPTIVEM_SPEND_FILE="$spend" OPTIVEM_STARTED="$started" OPTIVEM_DEADLINE="$deadline" \
        OPTIVEM_REPOS_FROM="$repos_from" OPTIVEM_RESTART_JOBS="$(IFS=,; echo "${run[*]}")" OPTIVEM_FAILED="$failed"
      exec bash "$new" ${next[@]+"${next[@]}"} -C .   # the same pid, so the locks stay held
    fi
    refuse_version "$v"
  done
  if [ "$failed" -gt 0 ]; then
    echo "optivem: every job of the autonomous window has ended; $failed with an error (see above)"
    exit 1
  fi
  echo "optivem: every job of the autonomous window has ended"
  exit 0
fi

export OPTIVEM_RUN=script   # tells implement a script started the run (optivem/claude-skills#328)
if $watch && { [ -z "$job" ] || [ "$job" = implement ]; }; then export OPTIVEM_ROUND=all-day; else unset OPTIVEM_ROUND; fi
# claude -p stops background lane subagents 10 minutes after the last turn, cutting a long lane off mid-ticket;
# wait for them however long they take: --max-budget-usd and --max-turns bound the cycle (optivem/claude-skills#419)
export CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=0
case "$job" in
  triage) prompt="/optivem:triage --unattended" gate_loop=triage rc_name=triage ;;
  prepare) prompt="/optivem:refine --unattended" gate_loop=refine rc_name=prepare ;;
  *) prompt="/optivem:implement${args[*]:+ ${args[*]}}" gate_loop=implement rc_name=morning ;;
esac
# The loop's repos (optivem/claude-skills#1121): a window's job gets them as --repo <clone>, else it works this one.
rdirs=() rnames=()
for r in ${repos[@]+"${repos[@]}"}; do
  rdirs+=("$r")
  name="$(git -C "$r" remote get-url origin 2>/dev/null | tr -d '\r' | sed -E 's#^.*github\.com[:/]+##; s#\.git$##')" || name=""
  [ -n "$name" ] || { echo "optivem: $r is not a clone with a GitHub origin" >&2; exit 1; }
  rnames+=("$name")
done
if [ ${#rdirs[@]} -eq 0 ]; then rdirs=("$(pwd)") rnames=("$(basename "$(pwd)")"); fi
multi=false; [ ${#rdirs[@]} -eq 1 ] || multi=true
claude_help="$(claude --help 2>/dev/null || true)"
# Remote control (optivem/claude-skills#691): the run shows in the Claude app and a stuck question can be answered from a
# phone; the remoteControl setting (default true) switches it off per computer.
rc_on="$(bash "$here/config.sh" --get remoteControl . 2>/dev/null || true)"
# The plugin's own repo: its manifest names the repository this plugin comes from.
own="$(jq -r '.repository // empty' "$here/../.claude-plugin/plugin.json" 2>/dev/null | tr -d '\r')"
# Makes repo $1 the current one: its folder, claude command and tracking issue.
cur=0 tag="" gd="" own_repo=false trk=()
use_repo() {
  ! $multi || $tracking_given || { trk[cur]="$tracking"; tracking="${trk[$1]:-}"; }
  cur="$1"
  ! $multi || tag="${rnames[cur]}: "
  cd "${rdirs[cur]}" || { echo "optivem: cannot cd to ${rdirs[cur]}" >&2; exit 1; }
  local p="$prompt"
  [ ${#repos[@]} -eq 0 ] || p+=" --repo ${rnames[cur]}"
  cmd=(claude -p "$p" --permission-mode auto --max-turns "$turns" --max-budget-usd "$budget" --output-format json)
  if grep -q -- '--permission-prompts' <<<"$claude_help"; then cmd+=(--permission-prompts none); fi
  if [ "$rc_on" != false ] && grep -q -- '--remote-control' <<<"$claude_help"; then
    cmd+=(--remote-control "optivem-$rc_name-$(basename "$(pwd)")")
  fi
  own_repo=false
  if [ -n "$own" ] && [ -f .claude-plugin/plugin.json ] && [ "$(jq -r '.repository // empty' .claude-plugin/plugin.json 2>/dev/null | tr -d '\r')" = "$own" ]; then
    own_repo=true
  fi
}
use_repo 0

[ -n "$spend_file" ] || show_version   # a window said it once for all its jobs

cycles="$(bash "$here/config.sh" --get maxCycles "$window_dir" 2>/dev/null || true)"
[[ "$cycles" =~ ^[1-9][0-9]*$ ]] || cycles=5
if $once; then cycles=1; fi
# Watch mode (optivem/claude-skills#417): the end time and the daily cap stop it, not maxCycles.
wait_min="$(bash "$here/config.sh" --get watchWaitMinutes "$window_dir" 2>/dev/null || true)"
[[ "$wait_min" =~ ^[0-9]+$ ]] || wait_min=10
cap="$(bash "$here/config.sh" --get dailyBudgetUsd "$window_dir" 2>/dev/null || true)"
[[ "$cap" =~ ^[0-9]+(\.[0-9]+)?$ ]] || cap=100
deadline="$deadline_kept"
[ -n "$deadline" ] || [ -z "$until" ] || deadline="$(deadline_of)"
spent=0
# Adds a cycle's cost to the day's spend; $1: dollars.
add_spent() {
  spent="$(awk -v a="$spent" -v b="$1" 'BEGIN { printf "%.2f", a + b }')"
  [ -z "$spend_file" ] || echo "$1" >>"$spend_file"   # the jobs of one window share the cap
}
stopped_by_user="optivem-day stop was run"
restarting="the window restarts on a new plugin version"
# Prints why watch mode must stop now, or nothing.
watch_stop() {
  local asked spent="$spent"
  asked="$(cat "$daydir/stop" 2>/dev/null || true)"
  if [[ "$asked" =~ ^[0-9]+$ ]] && [ "$asked" -ge "$started" ]; then echo "$stopped_by_user"; return; fi
  [ -z "$spend_file" ] || spent="$(awk '{ s += $1 } END { printf "%.2f", s }' "$spend_file")"
  if [ -n "$deadline" ] && [ "$(date +%s)" -ge "$deadline" ]; then echo "it reached the end time ($until)"; return; fi
  if awk -v a="$spent" -v b="$cap" 'BEGIN { exit !(a >= b) }'; then
    echo "it reached the daily cap (spent $spent of $cap USD, dailyBudgetUsd)"
  elif restart_wanted >&2; then
    echo "$restarting"
  fi
}

if $dry && $watch; then
  if [ "$gate_loop" = implement ]; then
    echo "# watch: cycles until ${until:+$until or }the daily cap ($cap USD) or no-progress; an empty queue is re-checked every $wait_min min (gate.sh implement --round):"
  else
    echo "# watch: $job rounds until ${until:+$until or }the daily cap ($cap USD) or a failure; checked every $wait_min min (gate.sh $gate_loop):"
  fi
  for i in "${!rdirs[@]}"; do use_repo "$i"; printf '%q ' "${cmd[@]}"; echo; done
  exit 0
fi
if $dry; then
  ! $after_release || echo "# first: wait until the Not before: release of each ticket ref is out (not-before.sh --wait)"
  echo "# up to $cycles cycle(s), each a fresh session, until optivem-cycle: done, no-progress or budget:"
  printf '%q ' "${cmd[@]}"; echo
  echo "# stopped at maxCycles or no-progress with work left: comment on ${tracking:-the optivem-tracking issue of the cycle, else the newest open Implement run issue} and send a push"
  exit 0
fi

# The clone's lock for this loop, shared with loop.sh: never two runs of one loop on one clone.
res="" lockfs=() ended=false
on_exit() {
  local rc=$?
  [ -z "$res" ] || rm -f "$res"
  [ "$job" != implement ] || [ -z "$spend_file" ] || rm -f "$spend_file.hold"   # a failed wait holds nobody
  [ ${#lockfs[@]} -eq 0 ] || rm -f "${lockfs[@]}"
  # A job that dies unexpectedly must not just go quiet.
  if [ -n "$job" ] && ! $ended; then
    echo "optivem: the $job loop ended unexpectedly (exit $rc)"
    push "optivem $job loop ended unexpectedly (exit $rc)."
  fi
}
if $watch; then
  trap on_exit EXIT
  for i in "${!rdirs[@]}"; do
    use_repo "$i"
    gd="$(cd "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd)" || { echo "optivem: $(pwd) is not a git clone" >&2; ended=true; exit 1; }
    lrc=0; pid="$(take_lock "$gd/optivem-loop-$gate_loop.pid" "$handover")" || lrc=$?
    if [ "$lrc" -ne 0 ]; then
      held="this repo"; ! $multi || held="${rnames[cur]}"
      [ "$lrc" -ne 1 ] || echo "optivem: the $gate_loop loop of $held already runs on this computer (pid $pid): not started" >&2
      ended=true
      exit 1
    fi
    lockfs+=("$gd/optivem-loop-$gate_loop.pid")
  done
  use_repo 0
fi

# --after-release (optivem/claude-skills#829): wait for each ticket's `Not before:` release, only reading; exits with
# not-before.sh's code when the release failed (3) or the wait timed out (1).
if $after_release; then
  not_before_sh="${OPTIVEM_NOT_BEFORE_SH:-$here/not-before.sh}"   # a stub in scripts/tests/morning.test.sh
  refs=()
  for a in ${args[@]+"${args[@]}"}; do
    if [[ "$a" =~ ^[^/[:space:]]+/[^#[:space:]]+#[0-9]+$ ]]; then refs+=("$a")
    elif [[ "$a" =~ ^#?[0-9]+$ ]]; then refs+=("$(. "$here/lib.sh"; repo_of "$window_dir" 2>/dev/null || true)#${a#\#}"); fi
  done
  [ ${#refs[@]} -gt 0 ] || { echo "optivem: --after-release needs ticket refs (the tickets carry the Not before: line)" >&2; exit 2; }
  [ ${#refs[@]} -le 1 ] || gh_pace
  for r in "${refs[@]}"; do
    body="$(gh_t issue view "${r##*#}" -R "${r%#*}" --json body -q .body 2>/dev/null)" \
      || { echo "optivem: --after-release: could not read $r" >&2; exit 1; }
    wrc=0; wout="$(printf '%s\n' "$body" | bash "$not_before_sh" -C "$window_dir" --wait)" || wrc=$?
    [ "$wrc" -eq 0 ] || { echo "optivem: --after-release: $r: ${wout:-stopped (not-before.sh exit $wrc)}" >&2; exit "$wrc"; }
    echo "optivem: --after-release: $r: ${wout:-no Not before: line, nothing to wait for}"
  done
  [ -z "$spend_file" ] || rm -f "$spend_file.hold"
fi

# The stop notice (see the header). $1: why it stopped; $2: the last cycle's log; $3 (optional): what the cycle left
# behind. Never fails the run.
notify() (
  set +e
  why="$1" log="$2" extra="${3:-}" repo="" num="" body="" left="" msg=""
  [ -z "$extra" ] || extra="$extra"$'\n\n'
  . "$here/lib.sh"
  . "$here/public-text.sh"
  if [ -n "$tracking" ]; then
    repo="${tracking%#*}" num="${tracking##*#}"
  else
    repo="$(bash "$here/config.sh" --get homeRepo . 2>/dev/null | tr -d '\r')"
    [ -n "$repo" ] || repo="$(repo_of . 2>/dev/null)"
    if [ "$repo" != none ] && [ -n "$repo" ]; then
      num="$(gh_t api "repos/$repo/issues?state=open&per_page=30" \
        --jq '[.[] | select(.pull_request | not) | select(.title | test("^Implement run"))][0].number // empty' 2>/dev/null | tr -d '\r')"
    fi
  fi
  msg="optivem morning run stopped: $why."
  if [ -n "$num" ]; then
    body="$(gh_t api "repos/$repo/issues/$num" --jq '.body // ""' 2>/dev/null | tr -d '\r')"
    left="$(grep -E '^[[:space:]]*- \[ \]' <<<"$body" | sed -E 's/^[[:space:]]*- \[ \] */- /' | head -n 30)"
    local note
    note="$(printf '%s\n\n%s%s\n\n%s\n' "Morning run stopped: $why." "$extra" \
      "Left in this run ($(grep -c . <<<"$left") unticked):${left:+$'\n'$left}" \
      "Run morning.sh again (or /optivem:implement) to go on. Log: $log")"
    # In a subshell: a refused or unreadable check must not stop the push notification below (optivem/claude-skills#973).
    if (check_public_text "$repo" . comment "$note") 2>>"$log" \
      && gh_t api -X POST "repos/$repo/issues/$num/comments" -f body="$note" >/dev/null 2>>"$log"; then
      echo "optivem: stop notice posted on $repo#$num"; msg+=" See $repo#$num."
    else
      echo "optivem: could not comment on $repo#$num (see $log)"
    fi
  else
    echo "optivem: no tracking issue found (homeRepo: ${repo:-unknown}); stop notice not posted"
  fi
  push "$msg" "$log"
  true
)

# Between cycles, in the plugin's own repo: update the installed plugin when the clone validates (see the header).
update_plugin() {
  $own_repo || return 0
  if claude plugin validate . >>"$log" 2>&1; then
    # A no-op when the installed plugin is current; `claude plugin update` decides, not this copy's manifest.
    bash "$here/version.sh" update >>"$log" 2>&1 \
      || echo "optivem: plugin update failed (see $log); the next cycle runs the installed version"
  else
    echo "optivem: claude plugin validate . failed; not updating the plugin (see $log)"
  fi
}
gate_sh="${OPTIVEM_GATE_SH:-$here/gate.sh}"   # a stub in scripts/tests/morning.test.sh
in_progress_sh="${OPTIVEM_IN_PROGRESS_SH:-$here/in-progress.sh}"
# The clone's sync (the syncCommand setting, or gh optivem sync); a stub in scripts/tests/morning.test.sh.
sync_clone() { if [ -n "${OPTIVEM_SYNC_SH:-}" ]; then bash "$OPTIVEM_SYNC_SH" .; else bash "$here/gh-optivem.sh" sync .; fi; }

# After a cut-off cycle (the newest log has no outcome line), recover what it left (optivem/claude-skills#675): push the
# reviewed commits, return the stale in-progress tickets, and say what was done. Never fails the run.
resume() (
  set +e
  prev="$(ls -1 "$logdir"/implement-*.log 2>/dev/null | sort | tail -n1)"
  # Several repos share the log folder: the newest log of this one (its first line names the folder).
  ! $multi || prev="$(grep -lF " in $(pwd), " "$logdir"/implement-*.log 2>/dev/null | sort | tail -n1)"
  [ -n "$prev" ] || exit 0
  ! grep -qE 'optivem-cycle: *(continue|done|no-progress|budget)' "$prev" || exit 0
  echo "optivem: the last cycle ($prev) ended with no outcome (cut off or crashed): resuming what it left behind"
  up="$(git log --oneline '@{u}..HEAD' 2>/dev/null)"
  if [ -z "$up" ]; then
    echo "optivem: resume: no unpushed commit"
  else
    hold="$(git rev-parse --git-common-dir 2>/dev/null)"; [ -z "$hold" ] || hold="$hold/optivem-push-hold"  # the hold lives in the common git dir, also for a linked worktree (optivem/claude-skills#823)
    if [ -n "$hold" ] && [ -f "$hold" ]; then
      echo "optivem: resume: $(grep -c . <<<"$up") unpushed commit(s) not pushed: the clone's push hold is set ($(head -n1 "$hold" | tr -d '\r')), so they are not reviewed yet"
    elif sout="$(sync_clone 2>&1)"; then
      echo "optivem: resume: pushed $(grep -c . <<<"$up") reviewed commit(s) (sync: $(tail -n1 <<<"$sout" | tr -d '\r'))"
    else
      echo "optivem: resume: could not push $(grep -c . <<<"$up") unpushed commit(s) (sync: $(tail -n1 <<<"$sout" | tr -d '\r')); push them yourself"
    fi
  fi
  tout="$(bash "$in_progress_sh" -C . --apply 2>&1)"; trc=$?
  moved="$(grep -c '^moved ' <<<"$tout")" bad="$(grep -c '^failed ' <<<"$tout")"
  if [ "$trc" -ne 0 ] && [ "$bad" -eq 0 ]; then
    echo "optivem: resume: could not read the in-progress tickets (in-progress.sh exit $trc: $(tail -n1 <<<"$tout" | tr -d '\r'))"
  elif [ -z "$(grep -E '^(live|stale|shipped|other|flagged) ' <<<"$tout")" ]; then
    echo "optivem: resume: no ticket in progress"
  else
    echo "optivem: resume: in-progress tickets re-read: $moved returned (assignee cleared), $bad failed, $(grep -c '^live ' <<<"$tout") still live, $(grep -c '^shipped ' <<<"$tout") shipped"
    grep -E '^(moved|failed|shipped) ' <<<"$tout" | head -n 20 | sed 's/^/  /'
  fi
)
if [ "$gate_loop" = implement ]; then
  for i in "${!rdirs[@]}"; do use_repo "$i"; resume; done
  use_repo 0
fi

# What a cycle that ended with no outcome (cut off or crashed) left in the clone (optivem/claude-skills#419):
# unpushed commits, uncommitted files and tickets still marked in progress (in-progress.sh, read-only). Read-only.
leftovers() (
  set +e
  up="$(git log --oneline '@{u}..HEAD' 2>/dev/null)" dirty="$(git status --porcelain 2>/dev/null)"
  inprog="$(bash "$in_progress_sh" -C . 2>/dev/null | grep -E '^(live|stale|shipped|other) ')"
  if [ -z "$up$dirty$inprog" ]; then
    echo "left behind: nothing (no unpushed commit, no uncommitted file, no ticket in progress)"; exit 0
  fi
  echo "left behind: $(grep -c . <<<"$up") unpushed commit(s), $(grep -c . <<<"$dirty") uncommitted file(s), $(grep -c . <<<"$inprog") ticket(s) in progress; check them, then push (/optivem:sync), commit or stash, and run morning.sh again (in-progress tickets: in-progress.sh --apply returns them to ready)"
  [ -z "$up" ] || { echo "unpushed commits:"; head -n 20 <<<"$up" | sed 's/^/  /'; }
  [ -z "$dirty" ] || { echo "uncommitted files:"; head -n 30 <<<"$dirty" | sed 's/^/  /'; }
  [ -z "$inprog" ] || { echo "tickets in progress:"; head -n 30 <<<"$inprog" | sed 's/^/  /'; }
)

# A cycle's JSON result (optivem/claude-skills#412): $1 the JSON file, $2 the log. Appends the result text to the log
# (anything that is not a JSON object: as it is) and sets cost (dollars, 2 decimals) and tokens; empty when not given.
read_result() {
  cost="" tokens=""
  if jq -e 'type == "object"' "$1" >/dev/null 2>&1; then
    jq -r '.result // empty' "$1" | tr -d '\r' >>"$2"
    cost="$(jq -r '.total_cost_usd // empty | tostring' "$1" 2>/dev/null | tr -d '\r')"
    if [[ "$cost" =~ ^[0-9]+(\.[0-9]+)?([eE]-?[0-9]+)?$ ]]; then cost="$(awk -v c="$cost" 'BEGIN { printf "%.2f", c }')"; else cost=""; fi
    tokens="$(jq -r '.usage // empty | [.input_tokens, .output_tokens, .cache_creation_input_tokens, .cache_read_input_tokens]
      | map(. // 0) | add | tostring' "$1" 2>/dev/null | tr -d '\r')"
    [[ "$tokens" =~ ^[0-9]+$ ]] || tokens=""
  else
    cat "$1" >>"$2"
  fi
}
run_cost=0 costed=0

# Sleeps $1 seconds; a job's loop wakes early for `day.sh stop`.
pause() {
  local left="$1" step
  if [ -z "$job" ]; then sleep "$left"; return; fi
  while [ "$left" -gt 0 ]; do
    step=$((left < 15 ? left : 15)); sleep "$step"; left=$((left - step))
    case "$(watch_stop)" in "$stopped_by_user"|"$restarting") return 0 ;; esac
  done
}
# Asks gate.sh (no model tokens) whether the current repo has work for this loop. A job's triage or prepare round starts
# at once when a ticket waits that the last round did not see (gate.sh --refs); tickets that round left are not repeated
# for six waits (one it cannot settle would otherwise start a round at every check). A repo over implement.waitingLimit
# is said once, with the gate's count and what frees it, until it is below it again (optivem/claude-skills#1112).
lrefs=() lat=() errs=() limited=()
has_work() {
  local g=0 gout refs r new=false extra=(--refs)
  [ "$gate_loop" != implement ] || extra=(--round)
  gout="$(bash "$gate_sh" "$gate_loop" -C . "${extra[@]}" 2>&1)" || g=$?
  case "$g" in
    0) errs[cur]=0 limited[cur]=""
       [ "$gate_loop" != implement ] || return 0
       refs="$(sed -n 's/^refs: //p' <<<"$gout" | tr -d '\r')" gout="$(grep -v '^refs:' <<<"$gout")"
       for r in $refs; do [[ " ${lrefs[cur]:-} " == *" $r "* ]] || new=true; done
       if ! $new && [ $(($(date +%s) - ${lat[cur]:-0})) -lt $((wait_min * 360)) ]; then
         echo "optivem: ${tag}waiting: the last round left the same work ($gout); checking again in $wait_min min"; return 1
       fi
       lrefs[cur]="$refs"; return 0 ;;
    1) errs[cur]=0 lrefs[cur]="" lat[cur]=0
       if [ "$gate_loop" != implement ]; then echo "optivem: ${tag}waiting: $gout; checking again in $wait_min min"
       elif [[ "$gout" != *"implement.waitingLimit"* ]]; then limited[cur]=""
       elif [ -z "${limited[cur]:-}" ]; then limited[cur]=1; echo "optivem: ${tag}waiting: $gout; it goes on by itself when fewer wait"; fi ;;
    *) echo "optivem: ${tag}could not read the ready queue (exit $g: $(tail -n1 <<<"$gout")); checking again later"
       errs[cur]=$((${errs[cur]:-0} + 1))
       [ "${errs[cur]}" -ne 3 ] || push "optivem $rc_name loop: ${tag}the queue check failed 3 times (exit $g)." ;;
  esac
  return 1
}
# One repo: waits until its queue has work. $1: `now` checks before the first wait. Returns 1 when the watch must stop
# ($stop says why).
wait_for_work() {
  local first="$1"
  while :; do
    stop="$(watch_stop)"; [ -z "$stop" ] || return 1
    if [ "$first" = now ]; then first=later
    else
      [ "$gate_loop" != implement ] || echo "optivem: no ticket to start now; checking the ready queue again in $wait_min min"
      pause $((wait_min * 60))
      stop="$(watch_stop)"; [ -z "$stop" ] || return 1
    fi
    ! has_work || return 0
  done
}
# Several repos (optivem/claude-skills#1121): makes the next repo in turn that has work the current one. A pass through
# them in which no round moved on (pass_ok) is followed by a wait. Returns 1 when the watch must stop.
turn=0 pass_ok=false
next_turn() {
  while :; do
    stop="$(watch_stop)"; [ -z "$stop" ] || return 1
    if [ "$turn" -ge "${#rdirs[@]}" ]; then
      turn=0
      if ! $pass_ok; then
        echo "optivem: no repo's turn has work; checking them again in $wait_min min"
        pause $((wait_min * 60))
        stop="$(watch_stop)"; [ -z "$stop" ] || return 1
      fi
      pass_ok=false
    fi
    use_repo "$turn"; turn=$((turn + 1))
    ! has_work || return 0
  done
}
# Names a failed repo of several; it gets its next turn. Told (push, and for implement the stop notice) once until a
# round of it works again. $1: what failed; $2 (optional): what it left behind.
warned=()
repo_failed() {
  lrefs[cur]="" lat[cur]=0
  echo "optivem: ${tag}$1: skipped until its next turn; the other repos go on"
  if [ -z "${warned[cur]:-}" ]; then
    if [ "$gate_loop" = implement ]; then notify "${tag}$1; the other repos go on" "$log" "${2:-}"
    else push "optivem $rc_name loop: ${tag}$1; the other repos go on. Log: $log" "$log"; fi
  fi
  warned[cur]=1
}
# The repos whose last round failed, comma separated.
still_failing() {
  local i out=""
  for i in "${!rdirs[@]}"; do [ -z "${warned[i]:-}" ] || out+="${out:+, }${rnames[i]}"; done
  echo "$out"
}

# After a prepare round: announce the questions that wait for the user, once, when there are new ones.
announce_questions() {
  local topics_sh="${OPTIVEM_TOPICS_SH:-$here/topics.sh}" out trc=0 now seen fresh total msg own_gd
  out="$(bash "$topics_sh" -C . 2>>"$log")" || trc=$?
  [ "$trc" -eq 0 ] || { echo "optivem: could not count the waiting questions (topics.sh exit $trc, see $log)"; return 0; }
  now="$(awk -F'\t' '$2 ~ /questions/ && $4 > 0 { print $1 "\t" $4 }' <<<"$(tr -d '\r' <<<"$out")")"
  # The round's own repo, not $gd (the last one locked): each repo remembers its own announced questions.
  own_gd="$(git rev-parse --git-common-dir 2>/dev/null)" || { echo "optivem: $(pwd) is not a git clone: waiting questions not announced"; return 0; }
  seen="$own_gd/optivem-announced-questions"
  fresh="$(awk -F'\t' 'FILENAME == ARGV[1] { old[$1] = $2; next } $1 != "" && $2 > old[$1] + 0' <(cat "$seen" 2>/dev/null) <(printf '%s\n' "$now"))"
  printf '%s\n' "$now" >"$seen"
  [ -n "$fresh" ] || return 0
  total="$(awk -F'\t' '{ s += $2 } END { print s + 0 }' <<<"$now")"
  msg="optivem: $total question(s) wait for you in $(basename "$(pwd)"): answer them in the human window (answers) or run /optivem:refine."
  echo "$msg"
  push "$msg" "$log"
}

# Ends a job for the restart: its loop locks go to the window, which hands them to the new jobs.
end_for_restart() {
  local f
  ended=true
  for f in ${lockfs[@]+"${lockfs[@]}"}; do
    hand_lock "$f" "$handover" || echo "optivem: could not hand over the lock $f"
  done
  lockfs=()
  echo "optivem: no new round: $restarting"
  echo "$job" >>"$spend_file.restart"
}

mkdir -p "$logdir"
res="$(mktemp "${TMPDIR:-/tmp}/optivem-cycle-XXXXXX")" || exit 1
$watch || trap 'rm -f "$res"' EXIT

# The triage and prepare jobs: one fresh session per round, only when gate.sh says there is work.
if [ "$gate_loop" != implement ]; then
  n=0 first=now fail="" log="$logdir/$job-$(date +%Y-%m-%d-%H%M%S)-c0.log"
  while if $multi; then next_turn; else wait_for_work "$first"; fi; do
    first=later n=$((n + 1))
    log="$logdir/$job-$(date +%Y-%m-%d-%H%M%S)-c$n.log"
    { echo "# $(date -Iseconds) in $(pwd), $job round $n"; printf '# %q ' "${cmd[@]}"; echo; } >"$log"
    echo "optivem: round $n started; log: $log"
    rc=0; "${cmd[@]}" </dev/null >"$res" 2>>"$log" || rc=$?
    read_result "$res" "$log"
    add_spent "${cost:-$budget}"
    lat[cur]="$(date +%s)"
    echo "# $(date -Iseconds) exit $rc${cost:+, cost \$$cost}" >>"$log"
    echo "optivem: round $n finished (exit $rc${cost:+, cost \$$cost}); log: $log"
    if [ "$rc" -ne 0 ] || jq -e '.is_error == true' "$res" >/dev/null 2>&1; then
      fail="round $n failed (exit $rc; a reached --max-budget-usd or --max-turns ends this way too)"
      $multi || break
      repo_failed "$fail"; fail=""
      continue
    fi
    ! $multi || { pass_ok=true; warned[cur]=""; }
    [ "$job" != prepare ] || announce_questions
  done
  ended=true
  why="${fail:-$stop}"
  if [ "$why" = "$restarting" ]; then end_for_restart; exit 0; fi
  echo "optivem: stopped: $why"
  [ "$why" = "$stopped_by_user" ] || push "optivem $job loop stopped: $why. Log: $log" "$log"
  bad="$(still_failing)"
  [ -z "$bad" ] || { echo "optivem: still failing at the end: $bad"; exit 1; }
  [ -z "$fail" ] || exit 1
  exit 0
fi

rc=0 n=0 outcome="" stop="" log="$logdir/implement-$(date +%Y-%m-%d-%H%M%S)-c0.log"
[ "$job" != implement ] || if $multi; then next_turn || true; else wait_for_work now || true; fi
# A `continue` hands the same run to the next cycle, which counts the earlier cycles' tokens (optivem/claude-skills#1126):
# one carry file per repo until another outcome. One the caller set (a session's hand-off) is this run's: kept.
carried="${OPTIVEM_BUDGET_CARRY:-}" carries=()
while $watch || [ "$n" -lt "$cycles" ]; do
  if $watch; then stop="$(watch_stop)"; [ -z "$stop" ] || break; fi
  n=$((n + 1)) of="of up to $cycles"
  $watch && of="(watch)"
  log="$logdir/implement-$(date +%Y-%m-%d-%H%M%S)-c$n.log"
  { echo "# $(date -Iseconds) in $(pwd), cycle $n $of"; printf '# %q ' "${cmd[@]}"; echo; } >"$log"
  [ -z "$job" ] || echo "optivem: cycle $n started; log: $log"
  if [ -z "$carried" ] && ! $watch; then
    if [ -z "${carries[cur]:-}" ]; then
      carries[cur]="$logdir/budget-$(date +%Y-%m-%d-%H%M%S)-c$n.tsv"
      : >"${carries[cur]}" || { echo "optivem: cannot write ${carries[cur]}" >&2; exit 1; }
    fi
    export OPTIVEM_BUDGET_CARRY="${carries[cur]}"
  fi
  rc=0
  "${cmd[@]}" </dev/null >"$res" 2>>"$log" || rc=$?
  read_result "$res" "$log"
  outcome="$(grep -oE 'optivem-cycle: *(continue|done|no-progress|budget)' "$log" | tail -n1 | sed -E 's/.*: *//' || true)"
  [ "$outcome" = continue ] || carries[cur]=""
  # The run names its tracking issue (optivem/claude-skills#156); an explicit --tracking wins.
  seen="$(grep -oE 'optivem-tracking: *[^/[:space:]]+/[^#[:space:]]+#[0-9]+' "$log" | tail -n1 | sed -E 's/.*: *//' || true)"
  if [ -n "$seen" ] && ! $tracking_given; then tracking="$seen"; fi
  # The day's spend (watch mode) counts the actual cost; unknown: the cycle's whole budget.
  add_spent "${cost:-$budget}"
  if [ -n "$cost" ]; then spend="cost \$$cost${tokens:+, $tokens tokens}"; else spend="cost unknown${tokens:+, $tokens tokens}"; fi
  if [ -n "$cost" ]; then
    run_cost="$(awk -v a="$run_cost" -v b="$cost" 'BEGIN { printf "%.2f", a + b }')" costed=$((costed + 1))
  fi
  echo "# $(date -Iseconds) exit $rc, outcome ${outcome:-none}, $spend" >>"$log"
  echo "optivem: cycle $n $of finished (exit $rc, outcome ${outcome:-none}, $spend); log: $log"
  if [ -n "$tracking" ]; then
    note="Cycle $n: outcome ${outcome:-none}, exit $rc, $spend (run so far: \$$run_cost over $costed costed cycle(s)). Log: $log"
    { ( . "$here/lib.sh"; . "$here/public-text.sh"; check_public_text "${tracking%#*}" . comment "$note" ) 2>>"$log" \
      && gh_t api -X POST "repos/${tracking%#*}/issues/${tracking##*#}/comments" -f body="$note" >/dev/null 2>>"$log"; } \
      || echo "optivem: could not post cycle $n's cost on $tracking (see $log)"
  fi
  if $multi; then   # several repos: on to the next one in turn; a failed one never stops the others
    if [ "$rc" -eq 0 ] && [ -n "$outcome" ] && [ "$outcome" != no-progress ]; then
      warned[cur]=""; [ "$outcome" != continue ] || pass_ok=true
      update_plugin
    else
      repo_failed "cycle $n failed (exit $rc, outcome ${outcome:-none})" "$([ -n "$outcome" ] || leftovers)"
    fi
    next_turn || break
    continue
  fi
  # a watch goes on after a run that stopped at its token budget: the next round is a new run (optivem/claude-skills#1101)
  if $watch && [ "$rc" -eq 0 ] && { [ "$outcome" = done ] || [ "$outcome" = budget ]; }; then
    # The ready queue is empty: re-check it with a script (no model tokens) until a ticket is ready.
    update_plugin
    wait_for_work later || break
    continue
  fi
  [ "$rc" -eq 0 ] && [ "$outcome" = continue ] || break
  $watch || [ "$n" -lt "$cycles" ] || break
  update_plugin
done
ended=true
if [ "$stop" = "$restarting" ]; then
  end_for_restart
elif [ -n "$stop" ]; then
  echo "optivem: stopped: $stop"
  [ "$stop" = "$stopped_by_user" ] || notify "$stop" "$log"
elif ! $watch && [ "$outcome" = continue ] && [ "$n" -ge "$cycles" ]; then
  echo "optivem: stopped at maxCycles ($cycles); work is left for the next run"
  $once || notify "it reached maxCycles ($cycles) while cycle $n still had work (optivem-cycle: continue)" "$log"
elif [ -z "$outcome" ] && [ "$n" -gt 0 ]; then
  left="$(leftovers)"
  echo "optivem: cycle $n ended with no outcome (no optivem-cycle line: cut off or crashed, exit $rc); $left" | tee -a "$log"
  notify "cycle $n $of ended with no outcome (no optivem-cycle line: cut off or crashed, exit $rc)" "$log" "$left"
elif [ "$outcome" = budget ]; then
  echo "optivem: stopped at the run's token budget (implement.tokenBudget); work is left for the next run"
  notify "cycle $n $of stopped at the run's token budget (optivem-cycle: budget)" "$log"
elif [ "$outcome" = no-progress ]; then
  echo "optivem: stopped on no-progress; work is left for the next run"
  notify "cycle $n $of closed nothing (optivem-cycle: no-progress)" "$log"
elif $watch && [ "$rc" -ne 0 ]; then
  echo "optivem: stopped: cycle $n failed (exit $rc)"
  notify "cycle $n $of failed (exit $rc)" "$log"
fi
# The run's total (optivem/claude-skills#412), per ticket over the tracking issue's ticked lines when it has any.
if [ "$n" -gt 0 ]; then
  per="" done_n=""
  if [ -n "$tracking" ] && [ "$costed" -gt 0 ] && ! $multi; then
    done_n="$(gh_t api "repos/${tracking%#*}/issues/${tracking##*#}" --jq '.body // ""' 2>/dev/null | tr -d '\r' \
      | grep -cE '^[[:space:]]*- \[[xX]\]' || true)"
    [[ "$done_n" =~ ^[1-9][0-9]*$ ]] && per=", ~\$$(awk -v a="$run_cost" -v b="$done_n" 'BEGIN { printf "%.2f", a / b }') per ticket ($done_n done on $tracking)"
  fi
  unk=$((n - costed))
  echo "optivem: run cost: \$$run_cost over $n cycle(s)${per}$([ "$unk" -eq 0 ] || echo "; $unk cycle(s) gave no cost")"
fi
[ "$stop" != "$restarting" ] || exit 0
if $multi; then
  bad="$(still_failing)"
  [ -z "$bad" ] || { echo "optivem: still failing at the end: $bad"; exit 1; }
  exit 0
fi
exit "$rc"
