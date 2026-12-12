#!/usr/bin/env bash
# The open pipeline Bugs of a repo: the issues the pipeline-bug caller (optivem/actions file-pipeline-bug) files
# for a red pipeline, for /optivem:implement step 1, which scans no pipeline itself (optivem/claude-skills#525)
# beyond the one --red runs call per repo (the red trunk gate, optivem/claude-skills#784).
# One REST call per repo: the open issues labelled P0 (the caller's label), kept when the title starts with the
# caller's title prefix "Pipeline red: ". Oldest first.
#
# Usage: pipeline-bugs.sh [-C <clone dir>]... [--repo <owner/repo>]... [--empty-note] [--red]
#   -C <dir>          a clone (its origin's owner/repo); repeatable
#   --repo <o/r>      a repo by name; repeatable
#   --empty-note      when no repo has an open pipeline Bug (and every repo was read), print one line
#                     `nothing to fix: no open pipeline Bug in <repos>` (`/optivem:implement --pipelines`, #695)
#   --red             also find the red pipelines no open pipeline Bug names (the watcher missed them, the red trunk
#                     gate, optivem/claude-skills#784): one more REST call per repo, the latest 100 completed
#                     default-branch runs (no log download); per workflow its latest run, the watchers
#                     (pipeline-bug.yml, sonar-findings.yml) left out; a failure, timed_out, startup_failure or
#                     action_required run whose workflow name or file name no open Bug title contains prints
#                     `red <owner/repo> untracked <workflow name>\t<run url>`. With --empty-note, an untracked red
#                     pipeline means there is something to fix.
#   (none)            the current directory's repo
# Prints one line per Bug: `<owner/repo>#<N> <title>`; a repo without any prints nothing.
# The monitor itself (optivem/claude-skills#618): a second REST call per repo reads the latest completed default-branch run
# of its pipeline-bug caller (`.github/workflows/pipeline-bug.yml`; no log download). When it did not pass, no Bug may have
# been filed, so an empty list would read as green: one line `monitor <owner/repo> failed <conclusion> <run url>`, or
# `monitor <owner/repo> unreadable <why>` (the runs can't be read, no such workflow, or no completed run yet). A passing
# monitor prints nothing. Every `monitor` line goes under Needs your attention, never counted as green.
#
# Exit codes: 0 ok (a failed monitor is its line, not an exit), 1 a repo's issues or monitor runs could not be read (its
# stderr or `monitor ... unreadable` line names it and the cause), 2 bad arguments.
set -uo pipefail

usage() { sed -n '8,20p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

slug_of() { # <dir>: owner/repo of its github origin
  git -C "$1" remote get-url origin 2>/dev/null | sed -E 's#^(git@github\.com:|https://github\.com/)##; s#\.git$##'
}
branch_of() { # <dir>: the clone's default branch (origin/HEAD), else main
  local b; b="$(git -C "$1" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null)" && [ -n "$b" ] && { echo "${b#origin/}"; return; }
  echo main
}

repos=() branches=() note=false red=false
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] || usage; s="$(slug_of "$2")"; [ -n "$s" ] || { echo "optivem: $2 has no github origin" >&2; exit 1; }; repos+=("$s"); branches+=("$(branch_of "$2")"); shift 2 ;;
    --repo) [ $# -ge 2 ] || usage; repos+=("$2"); branches+=(main); shift 2 ;;
    --empty-note) note=true; shift ;;
    --red) red=true; shift ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
done
if [ ${#repos[@]} -eq 0 ]; then
  s="$(slug_of .)"; [ -n "$s" ] || { echo "optivem: not in a clone with a github origin; pass -C or --repo" >&2; exit 1; }
  repos=("$s"); branches=("$(branch_of .)")
fi

rc=0 found=0
for i in "${!repos[@]}"; do
  r="${repos[$i]}" b="${branches[$i]}"
  # The pipeline-bug monitor's latest completed run on the default branch (optivem/claude-skills#618).
  if ! m="$(gh api "repos/$r/actions/workflows/pipeline-bug.yml/runs?branch=$b&status=completed&exclude_pull_requests=true&per_page=1" \
      --jq '.workflow_runs[0] // empty | "\(.conclusion)\t\(.html_url)"' 2>&1)"; then
    echo "monitor $r unreadable could not read the pipeline-bug.yml runs: $(tail -n 1 <<<"$m" | tr -d '\r')"; rc=1
  else
    IFS=$'\t' read -r con url <<<"${m//$'\r'/}"
    if [ -z "$con" ]; then echo "monitor $r unreadable no completed pipeline-bug.yml run on $b yet"
    elif [ "$con" != success ] && [ "$con" != skipped ]; then echo "monitor $r failed $con $url"; fi
  fi

  if ! out="$(gh api --paginate "repos/$r/issues?state=open&labels=P0&sort=created&direction=asc&per_page=100" \
      --jq '.[] | select(.pull_request | not) | select(.title | startswith("Pipeline red: ")) | "\(.number)\t\(.title)"' 2>&1)"; then
    echo "optivem: could not list the open issues of $r: $(tail -n 1 <<<"$out")" >&2
    rc=1; continue
  fi
  titles=""
  while IFS=$'\t' read -r n t; do
    t="${t%$'\r'}" # jq on Windows ends lines with CRLF
    [ -n "$n" ] && { printf '%s#%s %s\n' "$r" "$n" "$t"; found=$((found + 1)); titles+="$(tr '[:upper:]' '[:lower:]' <<<"$t")"$'\n'; }
  done <<<"$out"

  $red || continue
  # The red pipelines on the default branch (optivem/claude-skills#784): the latest completed run per workflow.
  if ! reds="$(gh api "repos/$r/actions/runs?branch=$b&status=completed&exclude_pull_requests=true&per_page=100" \
      --jq '[.workflow_runs[] | select(.path | test("(^|/)(pipeline-bug|sonar-findings)\\.ya?ml") | not)]
            | group_by(.workflow_id) | map(max_by(.created_at)) | .[]
            | select(.conclusion | IN("failure", "timed_out", "startup_failure", "action_required"))
            | "\(.name)\t\(.path | sub("@.*$"; "") | split("/") | last | sub("\\.ya?ml$"; ""))\t\(.html_url)"' 2>&1)"; then
    echo "optivem: could not read the default-branch runs of $r: $(tail -n 1 <<<"$reds" | tr -d '\r')" >&2
    rc=1; continue
  fi
  while IFS=$'\t' read -r nm file url; do
    url="${url%$'\r'}"; [ -n "$nm" ] || continue
    lnm="$(tr '[:upper:]' '[:lower:]' <<<"$nm")" lfile="$(tr '[:upper:]' '[:lower:]' <<<"$file")"
    if grep -qF -- "$lnm" <<<"$titles" || { [ -n "$lfile" ] && grep -qF -- "$lfile" <<<"$titles"; }; then continue; fi
    printf 'red %s untracked %s\t%s\n' "$r" "$nm" "$url"; found=$((found + 1))
  done <<<"$reds"
done
if $note && [ "$found" -eq 0 ] && [ "$rc" -eq 0 ]; then
  echo "nothing to fix: no open pipeline Bug in $(IFS=,; echo "${repos[*]}" | sed 's/,/, /g')"
fi
exit "$rc"
