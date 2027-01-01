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
#                        `optivem-cycle: done`, `no-progress` or `budget` (or is missing), or the maxCycles setting (default 5)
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

usage() { sed -n '5,48p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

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
watch=false until= after_release=false job="" jobs="" given=()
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
    *) args+=("$1"); shift ;;
  esac
done

if $watch && $once; then echo "optivem: --watch and --once don't go together" >&2; exit 2; fi
if [ -n "$until" ] && ! $watch; then echo "optivem: --until needs --watch" >&2; exit 2; fi
if [ -n "$job$jobs" ] && ! $watch; then echo "optivem: --job and --jobs need --watch" >&2; exit 2; fi
if [ -n "$job" ] && [ -n "$jobs" ]; then echo "optivem: --job and --jobs don't go together" >&2; exit 2; fi
command -v claude >/dev/null 2>&1 || { echo "optivem: claude is not on PATH (a scheduled task may have a shorter PATH; use its full path)" >&2; exit 1; }
cd "$dir" || { echo "optivem: cannot cd to $dir" >&2; exit 1; }

daydir="$HOME/.claude/optivem-day"
started="${OPTIVEM_STARTED:-$(date +%s)}"   # a `day.sh stop` after this moment ends the watch loop
# The window hands these to its job loops only: taken here and unset, so no claude (or test it runs) sees them.
spend_file="${OPTIVEM_SPEND_FILE:-}"
unset OPTIVEM_SPEND_FILE OPTIVEM_STARTED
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
  if $dry; then
    for j in "${list[@]}"; do
      extra=(); [ "$j" != implement ] || extra=(${impl[@]+"${impl[@]}"})
      bash "$here/morning.sh" -C . --watch --job "$j" --dry-run ${pass[@]+"${pass[@]}"} ${extra[@]+"${extra[@]}"}
    done
    exit 0
  fi
  mkdir -p "$daydir" || { echo "optivem: cannot create $daydir" >&2; exit 1; }
  lrc=0; pid="$(take_lock "$daydir/window.pid")" || lrc=$?
  if [ "$lrc" -ne 0 ]; then
    [ "$lrc" -ne 1 ] || echo "optivem: an autonomous window is already running on this computer (pid $pid): only one per computer; stop it with: optivem-day stop" >&2
    exit 1
  fi
  spend="$(mktemp "${TMPDIR:-/tmp}/optivem-spend-XXXXXX")" || exit 1
  trap 'rm -f "$spend" "$daydir/window.pid"' EXIT
  trap 'trap - INT TERM HUP; kill 0' INT TERM HUP
  show_version
  echo "optivem: autonomous window for $(pwd): ${list[*]} side by side; stop with: optivem-day stop"
  pids=()
  for j in "${list[@]}"; do
    extra=(); [ "$j" != implement ] || extra=(${impl[@]+"${impl[@]}"})
    (
      set +e
      OPTIVEM_SPEND_FILE="$spend" OPTIVEM_STARTED="$started" bash "$here/morning.sh" -C . --watch --job "$j" ${pass[@]+"${pass[@]}"} ${extra[@]+"${extra[@]}"} 2>&1 </dev/null \
        | while IFS= read -r line; do printf '[%s] %s\n' "$j" "$line"; done
      jrc=${PIPESTATUS[0]}
      echo "[$j] the $j job ended (exit $jrc)"
      exit "$jrc"
    ) &
    pids+=($!)
  done
  failed=0
  for p in "${pids[@]}"; do wait "$p" || failed=$((failed + 1)); done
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
cmd=(claude -p "$prompt" --permission-mode auto --max-turns "$turns" --max-budget-usd "$budget" --output-format json)
if claude --help 2>/dev/null | grep -q -- '--permission-prompts'; then cmd+=(--permission-prompts none); fi
# Remote control (optivem/claude-skills#691): the run shows in the Claude app and a stuck question can be answered from a
# phone; the remoteControl setting (default true) switches it off per computer.
rc_on="$(bash "$here/config.sh" --get remoteControl . 2>/dev/null || true)"
if [ "$rc_on" != false ] && claude --help 2>/dev/null | grep -q -- '--remote-control'; then
  cmd+=(--remote-control "optivem-$rc_name-$(basename "$(pwd)")")
fi

[ -n "$spend_file" ] || show_version   # a window said it once for all its jobs

cycles="$(bash "$here/config.sh" --get maxCycles . 2>/dev/null || true)"
[[ "$cycles" =~ ^[1-9][0-9]*$ ]] || cycles=5
if $once; then cycles=1; fi
# Watch mode (optivem/claude-skills#417): the end time and the daily cap stop it, not maxCycles.
wait_min="$(bash "$here/config.sh" --get watchWaitMinutes . 2>/dev/null || true)"
[[ "$wait_min" =~ ^[0-9]+$ ]] || wait_min=10
cap="$(bash "$here/config.sh" --get dailyBudgetUsd . 2>/dev/null || true)"
[[ "$cap" =~ ^[0-9]+(\.[0-9]+)?$ ]] || cap=100
deadline=""
if [ -n "$until" ]; then
  # OPTIVEM_MORNING_NOW (HH:MM:SS) stands in for the time of day in the tests.
  IFS=: read -r nh nm ns <<<"${OPTIVEM_MORNING_NOW:-$(date +%H:%M:%S)}"
  delta=$(( ( (10#${until%:*} * 60 + 10#${until#*:}) - (10#$nh * 60 + 10#$nm) + 1440 ) % 1440 * 60 - 10#$ns ))
  deadline=$(( $(date +%s) + delta ))
fi
spent=0
# Adds a cycle's cost to the day's spend; $1: dollars.
add_spent() {
  spent="$(awk -v a="$spent" -v b="$1" 'BEGIN { printf "%.2f", a + b }')"
  [ -z "$spend_file" ] || echo "$1" >>"$spend_file"   # the jobs of one window share the cap
}
stopped_by_user="optivem-day stop was run"
# Prints why watch mode must stop now, or nothing.
watch_stop() {
  local asked spent="$spent"
  asked="$(cat "$daydir/stop" 2>/dev/null || true)"
  if [[ "$asked" =~ ^[0-9]+$ ]] && [ "$asked" -ge "$started" ]; then echo "$stopped_by_user"; return; fi
  [ -z "$spend_file" ] || spent="$(awk '{ s += $1 } END { printf "%.2f", s }' "$spend_file")"
  if [ -n "$deadline" ] && [ "$(date +%s)" -ge "$deadline" ]; then echo "it reached the end time ($until)"; return; fi
  if awk -v a="$spent" -v b="$cap" 'BEGIN { exit !(a >= b) }'; then
    echo "it reached the daily cap (spent $spent of $cap USD, dailyBudgetUsd)"
  fi
}

if $dry && $watch; then
  if [ "$gate_loop" = implement ]; then
    echo "# watch: cycles until ${until:+$until or }the daily cap ($cap USD) or no-progress; an empty queue is re-checked every $wait_min min (gate.sh implement --round):"
  else
    echo "# watch: $job rounds until ${until:+$until or }the daily cap ($cap USD) or a failure; checked every $wait_min min (gate.sh $gate_loop):"
  fi
  printf '%q ' "${cmd[@]}"; echo
  exit 0
fi
if $dry; then
  ! $after_release || echo "# first: wait until the Not before: release of each ticket ref is out (not-before.sh --wait)"
  echo "# up to $cycles cycle(s), each a fresh session, until optivem-cycle: done, no-progress or budget:"
  printf '%q ' "${cmd[@]}"; echo
  echo "# stopped at maxCycles or no-progress with work left: comment on ${tracking:-the optivem-tracking issue of the cycle, else the newest open Implement run issue} and send a push"
  exit 0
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

# The clone's lock for this loop, shared with loop.sh: never two runs of one loop on one clone.
res="" lockf="" ended=false
on_exit() {
  local rc=$?
  [ -z "$res" ] || rm -f "$res"
  [ -z "$lockf" ] || rm -f "$lockf"
  # A job that dies unexpectedly must not just go quiet.
  if [ -n "$job" ] && ! $ended; then
    echo "optivem: the $job loop ended unexpectedly (exit $rc)"
    push "optivem $job loop ended unexpectedly (exit $rc)."
  fi
}
if $watch; then
  gd="$(cd "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd)" || { echo "optivem: $(pwd) is not a git clone" >&2; exit 1; }
  lrc=0; pid="$(take_lock "$gd/optivem-loop-$gate_loop.pid")" || lrc=$?
  if [ "$lrc" -ne 0 ]; then
    [ "$lrc" -ne 1 ] || echo "optivem: the $gate_loop loop of this repo already runs on this computer (pid $pid): not started" >&2
    exit 1
  fi
  lockf="$gd/optivem-loop-$gate_loop.pid"
  trap on_exit EXIT
fi

# --after-release (optivem/claude-skills#829): wait for each ticket's `Not before:` release, only reading; exits with
# not-before.sh's code when the release failed (3) or the wait timed out (1).
if $after_release; then
  not_before_sh="${OPTIVEM_NOT_BEFORE_SH:-$here/not-before.sh}"   # a stub in scripts/tests/morning.test.sh
  refs=()
  for a in ${args[@]+"${args[@]}"}; do
    if [[ "$a" =~ ^[^/[:space:]]+/[^#[:space:]]+#[0-9]+$ ]]; then refs+=("$a")
    elif [[ "$a" =~ ^#?[0-9]+$ ]]; then refs+=("$(. "$here/lib.sh"; repo_of . 2>/dev/null || true)#${a#\#}"); fi
  done
  [ ${#refs[@]} -gt 0 ] || { echo "optivem: --after-release needs ticket refs (the tickets carry the Not before: line)" >&2; exit 2; }
  for r in "${refs[@]}"; do
    body="$(gh_t issue view "${r##*#}" -R "${r%#*}" --json body -q .body 2>/dev/null)" \
      || { echo "optivem: --after-release: could not read $r" >&2; exit 1; }
    wrc=0; wout="$(printf '%s\n' "$body" | bash "$not_before_sh" -C . --wait)" || wrc=$?
    [ "$wrc" -eq 0 ] || { echo "optivem: --after-release: $r: ${wout:-stopped (not-before.sh exit $wrc)}" >&2; exit "$wrc"; }
    echo "optivem: --after-release: $r: ${wout:-no Not before: line, nothing to wait for}"
  done
fi

# The plugin's own repo: its manifest names the repository this plugin comes from.
own_repo=false own="$(jq -r '.repository // empty' "$here/../.claude-plugin/plugin.json" 2>/dev/null | tr -d '\r')"
if [ -n "$own" ] && [ -f .claude-plugin/plugin.json ] && [ "$(jq -r '.repository // empty' .claude-plugin/plugin.json 2>/dev/null | tr -d '\r')" = "$own" ]; then
  own_repo=true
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
[ "$gate_loop" != implement ] || resume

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
    [ "$(watch_stop)" != "$stopped_by_user" ] || return 0
  done
}
# Waits, checking with gate.sh (no model tokens), until the queue has work. $1: `now` checks before the first wait.
# Returns 1 when the watch must stop ($stop says why). A job's triage or prepare round starts at once when a ticket
# waits that the last round did not see (gate.sh --refs); tickets that round left are not repeated for six waits (one it
# cannot settle would otherwise start a round at every check).
last_refs="" last_at=0 gate_errs=0
wait_for_work() {
  local first="$1" g gout refs r new extra=(--refs)
  [ "$gate_loop" != implement ] || extra=(--round)
  while :; do
    stop="$(watch_stop)"; [ -z "$stop" ] || return 1
    if [ "$first" = now ]; then first=later
    else
      [ "$gate_loop" != implement ] || echo "optivem: the ready queue is empty; checking it again in $wait_min min"
      pause $((wait_min * 60))
      stop="$(watch_stop)"; [ -z "$stop" ] || return 1
    fi
    g=0; gout="$(bash "$gate_sh" "$gate_loop" -C . "${extra[@]}" 2>&1)" || g=$?
    case "$g" in
      0) gate_errs=0
         [ "$gate_loop" != implement ] || return 0
         refs="$(sed -n 's/^refs: //p' <<<"$gout" | tr -d '\r')" gout="$(grep -v '^refs:' <<<"$gout")" new=false
         for r in $refs; do [[ " $last_refs " == *" $r "* ]] || new=true; done
         if ! $new && [ $(($(date +%s) - last_at)) -lt $((wait_min * 360)) ]; then
           echo "optivem: waiting: the last round left the same work ($gout); checking again in $wait_min min"; continue
         fi
         last_refs="$refs"; return 0 ;;
      1) gate_errs=0 last_refs="" last_at=0; [ "$gate_loop" = implement ] || echo "optivem: waiting: $gout; checking again in $wait_min min" ;;
      *) echo "optivem: could not read the ready queue (exit $g: $(tail -n1 <<<"$gout")); checking again later"
         gate_errs=$((gate_errs + 1))
         [ "$gate_errs" -ne 3 ] || push "optivem $rc_name loop: the queue check failed 3 times (exit $g)." ;;
    esac
  done
}

# After a prepare round: announce the questions that wait for the user, once, when there are new ones.
announce_questions() {
  local topics_sh="${OPTIVEM_TOPICS_SH:-$here/topics.sh}" out trc=0 now seen fresh total msg
  out="$(bash "$topics_sh" -C . 2>>"$log")" || trc=$?
  [ "$trc" -eq 0 ] || { echo "optivem: could not count the waiting questions (topics.sh exit $trc, see $log)"; return 0; }
  now="$(awk -F'\t' '$2 ~ /questions/ && $4 > 0 { print $1 "\t" $4 }' <<<"$(tr -d '\r' <<<"$out")")"
  seen="$gd/optivem-announced-questions"
  fresh="$(awk -F'\t' 'FILENAME == ARGV[1] { old[$1] = $2; next } $1 != "" && $2 > old[$1] + 0' <(cat "$seen" 2>/dev/null) <(printf '%s\n' "$now"))"
  printf '%s\n' "$now" >"$seen"
  [ -n "$fresh" ] || return 0
  total="$(awk -F'\t' '{ s += $2 } END { print s + 0 }' <<<"$now")"
  msg="optivem: $total question(s) wait for you in $(basename "$(pwd)"): answer them in the human window (answers) or run /optivem:refine."
  echo "$msg"
  push "$msg" "$log"
}

mkdir -p "$logdir"
res="$(mktemp "${TMPDIR:-/tmp}/optivem-cycle-XXXXXX")" || exit 1
$watch || trap 'rm -f "$res"' EXIT

# The triage and prepare jobs: one fresh session per round, only when gate.sh says there is work.
if [ "$gate_loop" != implement ]; then
  n=0 first=now fail="" log="$logdir/$job-$(date +%Y-%m-%d-%H%M%S)-c0.log"
  while wait_for_work "$first"; do
    first=later n=$((n + 1))
    log="$logdir/$job-$(date +%Y-%m-%d-%H%M%S)-c$n.log"
    { echo "# $(date -Iseconds) in $(pwd), $job round $n"; printf '# %q ' "${cmd[@]}"; echo; } >"$log"
    echo "optivem: round $n started; log: $log"
    rc=0; "${cmd[@]}" </dev/null >"$res" 2>>"$log" || rc=$?
    read_result "$res" "$log"
    add_spent "${cost:-$budget}"
    last_at="$(date +%s)"
    echo "# $(date -Iseconds) exit $rc${cost:+, cost \$$cost}" >>"$log"
    echo "optivem: round $n finished (exit $rc${cost:+, cost \$$cost}); log: $log"
    if [ "$rc" -ne 0 ] || jq -e '.is_error == true' "$res" >/dev/null 2>&1; then
      fail="round $n failed (exit $rc; a reached --max-budget-usd or --max-turns ends this way too)"; break
    fi
    [ "$job" != prepare ] || announce_questions
  done
  ended=true
  why="${fail:-$stop}"
  echo "optivem: stopped: $why"
  [ "$why" = "$stopped_by_user" ] || push "optivem $job loop stopped: $why. Log: $log" "$log"
  [ -z "$fail" ] || exit 1
  exit 0
fi

rc=0 n=0 outcome="" stop="" log="$logdir/implement-$(date +%Y-%m-%d-%H%M%S)-c0.log"
[ "$job" != implement ] || wait_for_work now || true
while $watch || [ "$n" -lt "$cycles" ]; do
  if $watch; then stop="$(watch_stop)"; [ -z "$stop" ] || break; fi
  n=$((n + 1)) of="of up to $cycles"
  $watch && of="(watch)"
  log="$logdir/implement-$(date +%Y-%m-%d-%H%M%S)-c$n.log"
  { echo "# $(date -Iseconds) in $(pwd), cycle $n $of"; printf '# %q ' "${cmd[@]}"; echo; } >"$log"
  [ -z "$job" ] || echo "optivem: cycle $n started; log: $log"
  rc=0
  "${cmd[@]}" </dev/null >"$res" 2>>"$log" || rc=$?
  read_result "$res" "$log"
  outcome="$(grep -oE 'optivem-cycle: *(continue|done|no-progress|budget)' "$log" | tail -n1 | sed -E 's/.*: *//' || true)"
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
if [ -n "$stop" ]; then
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
  if [ -n "$tracking" ] && [ "$costed" -gt 0 ]; then
    done_n="$(gh_t api "repos/${tracking%#*}/issues/${tracking##*#}" --jq '.body // ""' 2>/dev/null | tr -d '\r' \
      | grep -cE '^[[:space:]]*- \[[xX]\]' || true)"
    [[ "$done_n" =~ ^[1-9][0-9]*$ ]] && per=", ~\$$(awk -v a="$run_cost" -v b="$done_n" 'BEGIN { printf "%.2f", a / b }') per ticket ($done_n done on $tracking)"
  fi
  unk=$((n - costed))
  echo "optivem: run cost: \$$run_cost over $n cycle(s)${per}$([ "$unk" -eq 0 ] || echo "; $unk cycle(s) gave no cost")"
fi
exit "$rc"
