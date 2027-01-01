#!/usr/bin/env bash
# Watch running pipelines, read-only, for /optivem:monitor and the green-run wait of /optivem:fix-pipelines
# (optivem/claude-skills#971). Markers and words are pipeline-status.sh's, what is red is pipeline-bugs.sh --red's.
# It runs on the user's PC: it refuses in CI and in a script-started run (OPTIVEM_RUN=script).
#
# Usage: monitor.sh list  <scope> [--state <file>]
#        monitor.sh watch <scope> --state <file> [--interval <seconds>] [--max <seconds>]
#   <scope>   [-C <clone>]... [--repo <owner/repo>]... [--scope-default] [--run <id|url>]; none: the current repo.
#             --scope-default adds every scope.json repo (scope.sh). --run follows only that run (its repo from the URL,
#             else the one repo of the scope).
#   list      one Markdown table of the runs that are not completed plus the red pipelines, then what could not be read,
#             and `Next: /optivem:fix-pipelines` with anything red. With --state, the listed runs are remembered, so the
#             watch that follows reports one that finishes before its first check. Exit: 0 printed, 1 something could
#             not be read (never green), 2 bad arguments.
#   watch     checks every --interval seconds (default and minimum 120; OPTIVEM_MONITOR_INTERVAL overrides it, for
#             tests only) until there is something to report, prints only that and exits. Events: a job of a running run
#             failed (once per run attempt); a run finished. --state remembers the runs, what was reported and the last
#             check, so a restart repeats nothing, misses nothing and never checks sooner than the interval.
#             A repo that could not be read 3 checks in a row is reported once, kept in --state and dropped from the
#             watch; the others go on.
#             Exit: 0 reported, still watching (start it again); 3 nothing is running any more (stop); 4 --max seconds
#             reached (start again); 5 nothing is left to watch and a repo was dropped as unreadable, so never all
#             green (stop); 1 could not start or keep state; 2 bad arguments.
# Calls per check: one runs list per repo (100 newest runs; pull request runs left out), one jobs list per started run
# that is not completed (running, waiting, or queued again; first 100 jobs), one call per remembered run that left the
# list. All repos side by side.
set -uo pipefail

usage() { sed -n '6,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$here/lib.sh"
gh_time_limit
scope_sh="${OPTIVEM_SCOPE_SH:-$here/scope.sh}"
bugs_sh="${OPTIVEM_PIPELINE_BUGS_SH:-$here/pipeline-bugs.sh}"
ghv=(-H "X-GitHub-Api-Version: 2026-03-10")

mode="${1:-}"; [ "$mode" = list ] || [ "$mode" = watch ] || usage
shift
clones=() named=() sdef=false run="" state="" interval=120 max=0
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] || usage; clones+=("$2"); shift 2 ;;
    --repo) [ $# -ge 2 ] && [[ "$2" == */* ]] || usage; named+=("$2"); shift 2 ;;
    --scope-default) sdef=true; shift ;;
    --run) [ $# -ge 2 ] && [ -n "$2" ] || usage; run="$2"; shift 2 ;;
    --state) [ $# -ge 2 ] && [ -n "$2" ] || usage; state="$2"; shift 2 ;;
    --interval) [ "$mode" = watch ] && [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]{1,6}$ ]] || usage; interval=$((10#$2)); shift 2 ;;
    --max) [ "$mode" = watch ] && [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]{1,6}$ ]] || usage; max=$((10#$2)); shift 2 ;;
    *) usage ;;
  esac
done
if [ -n "${OPTIVEM_MONITOR_INTERVAL:-}" ]; then
  [[ "$OPTIVEM_MONITOR_INTERVAL" =~ ^[0-9]+$ ]] || { echo "optivem: OPTIVEM_MONITOR_INTERVAL '$OPTIVEM_MONITOR_INTERVAL' is not a whole number of seconds" >&2; exit 2; }
  interval="$OPTIVEM_MONITOR_INTERVAL"
elif [ "$interval" -lt 120 ]; then
  echo "optivem: --interval $interval is below the minimum of 120 seconds" >&2; exit 2
fi
[ "$mode" != watch ] || [ -n "$state" ] || { echo "optivem: watch needs --state <file>" >&2; exit 2; }
if [ "${GITHUB_ACTIONS:-}" = true ] || [ "${CI:-}" = true ] || [ "${OPTIVEM_RUN:-}" = script ]; then
  echo "optivem: monitor.sh runs only on your PC, never in CI or a script-started run" >&2; exit 1
fi

work="$(mktemp -d)"; trap 'rm -rf "$work" "$errf"' EXIT

# The repos of the scope, each once, into `repos`.
repos=()
add_repo() { local x; for x in "${repos[@]+"${repos[@]}"}"; do [ "$x" = "$1" ] && return; done; repos+=("$1"); }
run_id=""
if [ -n "$run" ]; then
  if [[ "$run" =~ ^https://github\.com/([^/]+/[^/]+)/actions/runs/([0-9]+)([/?#].*)?$ ]]; then
    add_repo "${BASH_REMATCH[1]}"; run_id="${BASH_REMATCH[2]}"
  elif [[ "$run" =~ ^[0-9]+$ ]]; then run_id="$run"
  else echo "optivem: --run '$run' is neither a run id nor a run URL" >&2; exit 2
  fi
fi
if [ -z "$run_id" ] || [ ${#repos[@]} -eq 0 ]; then
  for c in "${clones[@]+"${clones[@]}"}"; do
    s="$(repo_of "$c")"; [ -n "$s" ] || { echo "optivem: $c has no GitHub repo" >&2; exit 1; }
    add_repo "$s"
  done
  for s in "${named[@]+"${named[@]}"}"; do add_repo "$s"; done
  if [ ${#repos[@]} -eq 0 ]; then
    s="$(repo_of . 2>/dev/null)"; [ -n "$s" ] || { echo "optivem: not in a clone with a GitHub repo; pass -C or --repo" >&2; exit 1; }
    add_repo "$s"; clones=(.)
  fi
  if $sdef && [ -z "$run_id" ]; then
    scope="$(bash "$scope_sh" -C "${clones[0]:-.}" --scope --missing 2>"$work/scope.err" | tr -d '\r')" \
      || { echo "optivem: could not read the scope.json repos: $(tail -n1 "$work/scope.err")" >&2; exit 1; }
    if [ "$(head -n1 <<<"$scope" | awk '{print $2}')" = scope.json ]; then
      while read -r a rest; do
        [ -n "$a" ] || continue
        [ "$a" = missing ] && a="${rest%% *}"
        add_repo "$a"
      done < <(tail -n +2 <<<"$scope")
    fi
  fi
fi
[ -z "$run_id" ] || [ ${#repos[@]} -eq 1 ] || { echo "optivem: --run <id> needs one repo; pass the run URL or one --repo" >&2; exit 2; }
only=false; [ -z "$run_id" ] || only=true

# The state: {started, last, seen: {repo: true}, fails: {repo: n}, gaveup: {repo: why},
#             runs: {"repo#id": {repo,id,attempt,done,jobfail,ran}}}
st="$work/state.json"
if [ -n "$state" ] && [ -s "$state" ]; then
  jq -e '(.runs | type) == "object"' "$state" >/dev/null 2>&1 || { echo "optivem: $state is not a monitor state file; delete it and start again" >&2; exit 1; }
  cp "$state" "$st"
else
  jq -cn '{started: (now | floor), last: 0, seen: {}, fails: {}, runs: {}}' >"$st"
fi
save() {
  [ -n "$state" ] || return 0
  cp "$st" "$state.tmp" && mv "$state.tmp" "$state" || { echo "optivem: could not write the state file $state" >&2; exit 1; }
}
edit_state() { jq -c "$@" "$st" >"$work/next" && mv "$work/next" "$st" || { echo "optivem: could not update the watch state" >&2; exit 1; }; }

norm='def n: {id: (.id | tostring), attempt: (.run_attempt // 1), status, conclusion, event,
  name: (.name // .display_title // "?"), url: .html_url,
  started: ((.run_started_at // .created_at) | if . then fromdateiso8601 else 0 end),
  updated: (.updated_at | if . then fromdateiso8601 else 0 end)};'

# api <i> <path> <out>: one GET; a failure leaves its cause in $work/why.<i> and returns 1.
api() {
  local rc=0
  gh_t api "${ghv[@]}" "$2" >"$3" 2>"$work/ge.$1" || rc=$?
  if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ]; then echo "gh timed out after ${OPTIVEM_GH_TIMEOUT}s: gh api $2" >"$work/why.$1"; return 1; fi
  [ "$rc" -eq 0 ] || { echo "$(tr -d '\r' <"$work/ge.$1" | grep -m1 . || echo "gh api failed (exit $rc)")" >"$work/why.$1"; return 1; }
}
# fetch <i> <repo> <jobs: true|false>: the repo's runs into $work/runs.<i>, the failed jobs of its running runs into
# $work/jobs.<i> ("<id><TAB><job>"). Any failed read leaves $work/why.<i> and the repo is not evaluated this check.
fetch() {
  local i="$1" r="$2" id
  if $only; then
    api "$i" "repos/$r/actions/runs/$run_id" "$work/raw.$i" || return
    jq -c "$norm"'[n]' "$work/raw.$i" >"$work/runs.$i" 2>/dev/null || { echo "could not parse run $run_id" >"$work/why.$i"; return; }
  else
    api "$i" "repos/$r/actions/runs?per_page=100&exclude_pull_requests=true" "$work/raw.$i" || return
    jq -c "$norm"'if (.workflow_runs | type) != "array" then error("no runs") else . end
      | [.workflow_runs[] | select(.event | IN("pull_request", "pull_request_target") | not) | n]' \
      "$work/raw.$i" >"$work/runs.$i" 2>/dev/null || { echo "could not parse the runs" >"$work/why.$i"; return; }
    # A remembered run that left the list: read by id, so it is never lost and never taken for finished.
    for id in $(jq -r --arg r "$r" --slurpfile l "$work/runs.$i" \
        '[$l[0][].id] as $have | .runs[] | select(.repo == $r and (.done | not) and (.id | IN($have[]) | not)) | .id' "$st" | tr -d '\r'); do
      api "$i" "repos/$r/actions/runs/$id" "$work/raw.$i" || return
      jq -c --slurpfile one "$work/raw.$i" "$norm"'. + [$one[0] | n]' "$work/runs.$i" >"$work/more.$i" 2>/dev/null \
        && mv "$work/more.$i" "$work/runs.$i" || { echo "could not parse run $id" >"$work/why.$i"; return; }
    done
  fi
  : >"$work/jobs.$i"
  [ "$3" = true ] || return
  # A run that has started can have a failed job: running, waiting for an approval, or queued or pending again (seen
  # running before, or updated over a minute after its start). A run that never started gets no jobs call.
  for id in $(jq -r --arg r "$r" --slurpfile s "$st" '.[] | select(.status != "completed")
      | ($s[0].runs["\($r)#\(.id)"]) as $e | (if $e != null and $e.attempt == .attempt then $e else {} end) as $e
      | select(.status == "in_progress" or .status == "waiting" or $e.ran or .updated - .started > 60)
      | select($e.jobfail | not) | .id' "$work/runs.$i" | tr -d '\r'); do
    api "$i" "repos/$r/actions/runs/$id/jobs?filter=latest&per_page=100" "$work/raw.$i" || return
    jq -r --arg id "$id" 'if (.jobs | type) != "array" then error("no jobs") else . end
      | .jobs[] | select(.conclusion | IN("failure", "timed_out", "startup_failure", "action_required")) | "\($id)\t\(.name)"' \
      "$work/raw.$i" >>"$work/jobs.$i" 2>/dev/null || { echo "could not parse the jobs of run $id" >"$work/why.$i"; return; }
  done
}
dropped=()  # by repo index: given up by the watch, not read any more
fetch_all() {
  local i
  rm -f "$work"/why.* "$work"/runs.* "$work"/jobs.*
  [ "${#repos[@]}" -le 1 ] || gh_pace   # each poll is a batch: slowed down when the allowance is low (#1106)
  for i in "${!repos[@]}"; do [ -n "${dropped[$i]:-}" ] || fetch "$i" "${repos[$i]}" "$1" & done
  wait
}

pstatus="$(bash "$here/pipeline-status.sh" --jq)" || { echo "optivem: could not read the status words (pipeline-status.sh)" >&2; exit 1; }
# apply <i> <repo> <seed: true|false>: merge one repo's runs into the state; prints {state, events, active}.
# seed (list): only remembers, never reports, and leaves a finished run of an already seen repo for watch to report.
apply() {
  jq -c --arg r "$2" --argjson seed "$3" --argjson only "$only" --slurpfile runs "$work/runs.$1" --rawfile jobs "$work/jobs.$1" \
    "$pstatus"'
    ($jobs | gsub("\r"; "") | split("\n") | map(select(. != "") | split("\t"))) as $failed
    | (.seen[$r] // false) as $seen
    | reduce $runs[0][] as $x ({state: ., events: [], active: 0};
        "\($r)#\($x.id)" as $k | .state.runs[$k] as $e
        | {repo: $r, id: $x.id, attempt: $x.attempt, done: false, jobfail: false, ran: false} as $new
        | (if $x.status == "completed" then
             "finished: \($r) \($x.name): \(pstatus($x.status; $x.conclusion)) \($x.url)" as $msg
             | (if $e != null and (($e.done | not) or $x.attempt > $e.attempt) then true
                elif $e == null then $only or ($seen and $x.started >= .state.started - 300)
                else false end) as $report
             | if $seed and ($e != null or $seen or $only) then .
               else (if $report and ($seed | not) then .events += [$msg] else . end)
                 | .state.runs[$k] = ($new + {done: true}) end
           else
             (if $e == null or $x.attempt > $e.attempt then $new else $e + {done: false} end) as $base
             | ($base + {ran: ($base.ran == true or $x.status == "in_progress")}) as $cur
             | [$failed[] | select(.[0] == $x.id) | .[1]] as $f
             | (if ($f | length) > 0 and ($cur.jobfail | not) then
                  .events += ["job failed: \($r) \($x.name): \($f | join(", ")) (the run goes on) \($x.url)"]
                  | .state.runs[$k] = $cur + {jobfail: true}
                else .state.runs[$k] = $cur end)
             | .active += 1
           end))
    | .state.seen[$r] = true' "$st"
}

# ---------------------------------------------------------------------------------------------------------------- list
if [ "$mode" = list ]; then
  rc=0
  : >"$work/rows"; : >"$work/notes"
  fetch_all false
  for i in "${!repos[@]}"; do
    r="${repos[$i]}"
    if [ -f "$work/why.$i" ]; then echo "unreadable $r: $(head -n1 "$work/why.$i")" >>"$work/notes"; rc=1; continue; fi
    # --run shows that run whatever its state; else only the runs that are not completed.
    jq -r --arg r "$r" --argjson only "$only" "$pstatus"'
      def cell: gsub("\\|"; "\\|") | gsub("[\r\n\t]"; " ");
      .[] | select($only or .status != "completed")
      | ((now - .started) | floor) as $s
      | "| \($r) | \(.name | cell) | \(.url) | \(pstatus(.status; .conclusion)) | "
        + (if .status == "in_progress" and .started > 0 then "\($s / 60 | floor)m \($s % 60)s" else "-" end) + " |"' \
      "$work/runs.$i" | tr -d '\r' >>"$work/rows"
    if [ -n "$state" ]; then
      out="$(apply "$i" "$r" true)" && jq -c '.state' <<<"$out" >"$st" || { echo "optivem: could not update the watch state" >&2; exit 1; }
    fi
  done
  if [ -n "$state" ]; then edit_state '.last = (now | floor)'; save; fi

  red=false
  if $only; then
    grep -q '🔴' "$work/rows" && red=true
  else
    args=()
    for c in "${clones[@]+"${clones[@]}"}"; do args+=(-C "$c"); done
    for s in "${named[@]+"${named[@]}"}"; do args+=(--repo "$s"); done
    $sdef && args+=(--scope-default)
    brc=0; bash "$bugs_sh" "${args[@]+"${args[@]}"}" --red --empty-note 2>"$work/bugs.err" | tr -d '\r' >"$work/bugs" || brc=$?
    [ "$brc" -eq 0 ] || rc=1
    declare -A branch=()
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      if [[ "$line" =~ ^red\ ([^ ]+)\ untracked\ (.*)$'\t'(.*)$ ]]; then
        r="${BASH_REMATCH[1]}" wf="${BASH_REMATCH[2]}" url="${BASH_REMATCH[3]}"; red=true
        grep -qF -- "| $url |" "$work/rows" || echo "| $r | ${wf//|/\\|} | $url | $(bash "$here/pipeline-status.sh" completed failure) (no Bug) | - |" >>"$work/rows"
      elif [[ "$line" =~ ^([^ \#]+)(\#[0-9]+)\ Pipeline\ red:\ (.*)$ ]]; then
        r="${BASH_REMATCH[1]}" ref="${BASH_REMATCH[1]}${BASH_REMATCH[2]}" wf="${BASH_REMATCH[3]}"; red=true
        if [ -z "${branch[$r]+x}" ]; then
          if b="$(gh_t api "repos/$r" --jq .default_branch 2>"$work/br.err" | tr -d '\r')" && [ -n "$b" ] && [ "$b" != null ]; then
            branch[$r]="$b"
          else
            branch[$r]="" rc=1
            echo "unreadable $r: could not read the default branch: $(tr -d '\r' <"$work/br.err" | grep -m1 . || echo "no answer")" >>"$work/notes"
          fi
        fi
        # Never without the default branch: another branch's run would be shown as this pipeline's.
        if [ -z "${branch[$r]}" ]; then cur="❓ unknown (could not read the default branch)"$'\t'"-"
        else
          cur="$(bash "$here/pipeline-status.sh" --current "$r" "$wf" --branch "${branch[$r]}")"
          # A tag-push pipeline has no run on the default branch; the run found on any ref is labelled as such, since a
          # branch pipeline with no run there would show a feature branch's.
          if [[ "$cur" == *"(no run found)"* ]]; then
            cur="$(bash "$here/pipeline-status.sh" --current "$r" "$wf")"
            [[ "$cur" == *"unknown ("* ]] \
              || cur="❓ unknown (no run on ${branch[$r]}; latest on any ref: ${cur%$'\t'*})"$'\t'"${cur##*$'\t'}"
          fi
        fi
        word="${cur%$'\t'*}" url="${cur##*$'\t'}"
        if [[ "$word" == *"unknown (could not"* ]] && [ -n "${branch[$r]}" ]; then
          why="${word#*unknown (}"; echo "unreadable $r: $wf: ${why%)}" >>"$work/notes"; rc=1
        fi
        echo "| $r | ${wf//|/\\|} | $url | $word (Bug $ref) | - |" >>"$work/rows"
      elif [[ "$line" != "nothing to fix:"* ]]; then
        echo "$line" >>"$work/notes"
      fi
    done <"$work/bugs"
    tr -d '\r' <"$work/bugs.err" | grep . >>"$work/notes" || true  # no stderr lines is fine
  fi

  list="$(IFS=,; echo "${repos[*]}" | sed 's/,/, /g')"
  if [ -s "$work/rows" ]; then
    printf '| Repo | Workflow | Run | Status | Elapsed |\n|---|---|---|---|---|\n'
    cat "$work/rows"
  elif [ "$rc" -eq 0 ]; then
    echo "Nothing is running and no pipeline is red in $list."
  fi
  cat "$work/notes"
  [ "$rc" -eq 0 ] || echo "Not everything could be read, so this is not a green result."
  ! $red || echo "Next: /optivem:fix-pipelines"
  exit "$rc"
fi

# --------------------------------------------------------------------------------------------------------------- watch
begin="$(date +%s)" checked=false
joined() { local IFS=,; echo "$*" | sed 's/,/, /g'; }
while :; do
  # The repos given up (kept in the state, so a restart neither reads nor reports them again).
  gone="$(jq -r '.gaveup // {} | keys[]' "$st" | tr -d '\r')"
  dropped=() live=() lost=()
  for i in "${!repos[@]}"; do
    if grep -qxF -- "${repos[$i]}" <<<"$gone"; then dropped[$i]=1; lost+=("${repos[$i]}"); else live+=("${repos[$i]}"); fi
  done
  if [ ${#live[@]} -eq 0 ]; then
    echo "Nothing left to watch, and this is not a green result: could not read $(joined "${lost[@]}")."; exit 5
  fi
  wait_for=$(($(jq -r '.last' "$st" | tr -d '\r') + interval - $(date +%s)))
  [ "$wait_for" -le "$interval" ] || wait_for="$interval"
  [ "$wait_for" -gt 0 ] || wait_for=0
  left=$((max - ($(date +%s) - begin)))
  # A check that is due runs at least once, however long the start took.
  if [ "$max" -gt 0 ] && [ "$wait_for" -ge "$left" ] && { $checked || [ "$wait_for" -gt 0 ]; }; then
    # The rest of --max is slept too, so a restart does not spin while it waits for the next check.
    [ "$left" -le 0 ] || sleep "$left"
    echo "Still watching after ${max}s, nothing to report yet."; exit 4
  fi
  [ "$wait_for" -le 0 ] || sleep "$wait_for"

  fetch_all true
  checked=true
  events=() active=0 unread=0 gaveup=()
  for i in "${!repos[@]}"; do
    r="${repos[$i]}"
    [ -z "${dropped[$i]:-}" ] || continue
    if [ -f "$work/why.$i" ]; then
      edit_state --arg r "$r" '.fails[$r] = ((.fails[$r] // 0) + 1)'
      if [ "$(jq -r --arg r "$r" '.fails[$r]' "$st" | tr -d '\r')" -ge 3 ]; then
        why="$(head -n1 "$work/why.$i")"
        gaveup+=("Could not read $r 3 checks in a row: $why. No longer watched; this is not a green result.")
        lost+=("$r")
        edit_state --arg r "$r" --arg w "$why" '.gaveup[$r] = $w | del(.fails[$r])'
      else unread=$((unread + 1))
      fi
      continue
    fi
    out="$(apply "$i" "$r" false)" || { echo "optivem: could not evaluate the runs of $r" >&2; exit 1; }
    jq -c --arg r "$r" '.state | del(.fails[$r])' <<<"$out" >"$st" || { echo "optivem: could not update the watch state" >&2; exit 1; }
    active=$((active + $(jq -r '.active' <<<"$out" | tr -d '\r')))
    while IFS= read -r e; do [ -z "$e" ] || events+=("$e"); done < <(jq -r '.events[]' <<<"$out" | tr -d '\r')
  done
  edit_state '.last = (now | floor)'

  # Printed before the state is saved: a kill between the two repeats an event, never loses one.
  [ ${#events[@]} -eq 0 ] || printf '%s\n' "${events[@]}"
  if printf '%s\n' "${events[@]+"${events[@]}"}" | grep -qE '^job failed: |🔴'; then echo "Next: /optivem:fix-pipelines"; fi
  [ ${#gaveup[@]} -eq 0 ] || printf '%s\n' "${gaveup[@]}"
  save
  if [ "$active" -eq 0 ] && [ "$unread" -eq 0 ]; then
    if [ ${#lost[@]} -gt 0 ]; then
      echo "Nothing left to watch, and this is not a green result: could not read $(joined "${lost[@]}")."; exit 5
    fi
    echo "Nothing is running any more in $(joined "${repos[@]}")."; exit 3
  fi
  [ $((${#events[@]} + ${#gaveup[@]})) -eq 0 ] || { echo "Still running: $active"; exit 0; }
done
