#!/usr/bin/env bash
# The cheap first step of the scheduled pipeline watch (optivem/claude-skills#694, part of #668): a script, no agent and
# no model call, decides whether there is anything to fix. Per repo in scope (scope.sh: the scope.json repos by default, via --scope):
#   - its watchers: `.github/workflows/pipeline-bug.yml` and, where `sonar.enabled` is on, `sonar-findings.yml`, must
#     exist, be enabled, and their last completed run must have passed (success or skipped) and be recent;
#   - its open pipeline Bugs (P0, title "Pipeline red: ", as pipeline-bugs.sh) that no run works on (native status
#     not In progress).
# A broken, missing or unreadable watcher is a failure naming the repo and the fix, never "nothing to do": with a dead
# watcher no Bug is filed, so an empty list would read as green.
# Usage: pipeline-watch.sh [-C <dir>] [--workspace] [--repo <x>]... [--max-age-days <N>]
#   scope              as scope.sh; this watch is multi-repo by nature, so with no scope flag it passes --scope (the scope.json repos,
#                      else the current repo); --workspace or --repo replaces that
#   --max-age-days <N> a watcher's last completed run older than this is stale (default 7)
# Output, tab-separated:
#   ok    <owner/repo>  <workflow>                       the watcher is there, enabled, passed and recent
#   fail  <owner/repo>  <workflow>  <problem>; fix: <what to do>
#   bug   <owner/repo>#<N>  <title>                      an open pipeline Bug no run is working on
#   verdict  <failure|work|nothing>  <failures>  <bugs>  the last line
# Exit codes: 0 work (unworked Bugs, no failure), 1 nothing to do, 2 bad arguments, 3 a failure (a watcher broken or
# missing, a repo unreadable, or the scope unresolved); the Bug lines are still printed then.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OPTIVEM_GH_LIB_ONLY=1 . "$here/lib.sh"
usage() { sed -n '10,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

dir=. scope_args=() max_days=7
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --workspace) scope_args+=(--workspace); shift ;;
    --scope) scope_args+=(--scope); shift ;;
    --repo) [ -n "${2:-}" ] || usage; scope_args+=(--repo "$2"); shift 2 ;;
    --max-age-days) [[ "${2:-}" =~ ^[0-9]+$ ]] || usage; max_days="$2"; shift 2 ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
done

[ ${#scope_args[@]} -gt 0 ] || scope_args=(--scope)
fails=0 bugs=0
fail() { printf 'fail\t%s\t%s\t%s\n' "$1" "$2" "$3"; fails=$((fails + 1)); }

if ! sc="$(bash "$here/scope.sh" -C "$dir" "${scope_args[@]}" 2>&1)"; then
  fail "(scope)" - "could not resolve the repos: $(tr -d '\r' <<<"$sc" | tail -n1); fix: check scope.json or pass --repo"
  printf 'verdict\tfailure\t%s\t0\n' "$fails"; exit 3
fi
sc="$(tr -d '\r' <<<"$sc" | grep -v '^optivem: ')"
# A scope.json repo with no clone is not checked: a failure, never a silently shorter watch.
if [ "$(head -n1 <<<"$sc" | cut -d' ' -f2)" = scope.json ]; then
  while IFS= read -r m; do
    [ -n "$m" ] && fail "$m" - "listed in scope.json but not cloned in the workspace, so not checked; fix: clone it next to the others"
  done < <(bash "$here/workspace.sh" --scope --missing "$dir" 2>/dev/null | tr -d '\r')
fi
cutoff="$(date -u -d "$max_days days ago" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-"$max_days"d +%Y-%m-%dT%H:%M:%SZ)"

# watcher <repo> <workflow file> <fix when missing>
watcher() {
  local r="$1" wf="$2" fix="$3" state runs con at url
  if ! state="$(gh_t api "repos/$r/actions/workflows/$wf" --jq '.state' 2>&1)"; then
    if grep -q 'HTTP 404' <<<"$state"; then fail "$r" "$wf" "missing: no .github/workflows/$wf on the default branch; fix: $fix"
    else fail "$r" "$wf" "unreadable: $(tr -d '\r' <<<"$state" | tail -n1); fix: check gh auth status and the repo's Actions access"; fi
    return
  fi
  state="$(tr -d '\r' <<<"$state")"
  if [ "$state" != active ]; then
    fail "$r" "$wf" "not enabled ($state); fix: gh workflow enable $wf -R $r"; return
  fi
  # GitHub has no filter for "not a pull request run" (exclude_pull_requests only empties each run's pull_requests
  # list), and a green pull request run must not hide a red trunk run (optivem/claude-skills#918).
  if ! runs="$(gh_t api "repos/$r/actions/workflows/$wf/runs?status=completed&exclude_pull_requests=true&per_page=100" \
      --jq '.workflow_runs as $all | ([$all[] | select((.event // "") | startswith("pull_request") | not)][0]) as $run
             | if $run then $run | "\(.conclusion)\t\(.created_at)\t\(.html_url)"
               elif ($all | length) > 0 then "only-pr\t\($all | length)" else empty end' 2>&1)"; then
    fail "$r" "$wf" "unreadable runs: $(tr -d '\r' <<<"$runs" | tail -n1); fix: check gh auth status and the repo's Actions access"; return
  fi
  IFS=$'\t' read -r con at url <<<"$(tr -d '\r' <<<"$runs")"
  if [ "$con" = only-pr ]; then fail "$r" "$wf" "state unknown: its last $at completed runs are all pull request runs; fix: gh workflow run $wf -R $r, then check it passes"
  elif [ -z "$con" ]; then fail "$r" "$wf" "no completed run yet; fix: gh workflow run $wf -R $r, then check it passes"
  elif [ "$con" != success ] && [ "$con" != skipped ]; then fail "$r" "$wf" "last run $con ($url); fix: read that run's log and repair the workflow"
  elif [[ "$at" < "$cutoff" ]]; then fail "$r" "$wf" "stale: last run $at, over $max_days days ago ($url); fix: check its triggers, then gh workflow run $wf -R $r"
  else printf 'ok\t%s\t%s\n' "$r" "$wf"; fi
}

[ "$(grep -c . <<<"$sc")" -le 2 ] || gh_pace
while read -r r path; do
  [ -n "${r:-}" ] && [ "$r" != scope ] || continue
  watcher "$r" pipeline-bug.yml "/optivem:setup pipeline-bug adds it"
  if [ "$(bash "$here/config.sh" --get sonar.enabled "$path" 2>/dev/null | tr -d '\r')" = true ]; then
    watcher "$r" sonar-findings.yml "/optivem:setup sonar-caller adds it"
  fi
  if ! out="$(gh_t api -H "X-GitHub-Api-Version: 2026-03-10" --paginate "repos/$r/issues?state=open&labels=P0&sort=created&direction=asc&per_page=100" \
      --jq '.[] | select(.pull_request | not) | select(.title | startswith("Pipeline red: "))
             | select(((.status.name // "") | ascii_downcase) != "in progress") | "\(.number)\t\(.title)"' 2>&1)"; then
    fail "$r" issues "could not list the open pipeline Bugs: $(tr -d '\r' <<<"$out" | tail -n1); fix: check gh auth status"
    continue
  fi
  while IFS=$'\t' read -r n t; do
    [ -n "$n" ] || continue
    printf 'bug\t%s#%s\t%s\n' "$r" "$n" "${t%$'\r'}"; bugs=$((bugs + 1))
  done <<<"$out"
done <<<"$sc"

if [ "$fails" -gt 0 ]; then printf 'verdict\tfailure\t%s\t%s\n' "$fails" "$bugs"; exit 3; fi
if [ "$bugs" -gt 0 ]; then printf 'verdict\twork\t0\t%s\n' "$bugs"; exit 0; fi
printf 'verdict\tnothing\t0\t0\n'; exit 1
