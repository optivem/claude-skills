#!/usr/bin/env bash
# The open pipeline Bugs of a repo: the issues the pipeline-bug caller (optivem/actions file-pipeline-bug) files
# for a red pipeline, for /optivem:implement step 1 and /optivem:fix-pipelines (optivem/claude-skills#525, #784).
# The open issues whose title starts with the caller's prefix "Pipeline red: " (any label). Oldest first. The runs are read
# by `gh optivem actions status` through pipelines.sh (optivem/claude-skills#901).
#
# Usage: pipeline-bugs.sh [-C <clone dir>]... [--repo <owner/repo>]... [--scope-default] [--empty-note] [--red] [--save-runs <dir>]
#   -C <dir>          a clone (its origin's owner/repo; its workflow files tell the tag-push pipelines); repeatable
#   --repo <o/r>      a repo by name, no clone: every pipeline read on main; repeatable
#   --scope-default   also every scope.json repo (scope.sh --scope --missing, from the first -C, else the current
#                     directory), with no scope flag from the caller: a red pipeline check that covers one repo gives a
#                     false green (optivem/claude-skills#826). The given repos (or the current one) stay in, so a repo
#                     not listed in scope.json is still checked. A scope.json repo with no clone is read by name (on main)
#                     and prints `missing <owner/repo> no clone at <path>`, and the exit is 1: never counted as green.
#   --empty-note      when no repo has an open pipeline Bug (and every repo was read), print one line
#                     `nothing to fix: no open pipeline Bug in <repos>` (`/optivem:implement --pipelines`, #695); and
#                     when the repos checked are fewer than scope.json lists (e.g. a --repo run), one last line
#                     `coverage checked <K> of <M> scope.json repos; not checked: <repos>`, so an empty list never reads
#                     as green for the repos left out (optivem/claude-skills#826)
#   --red             also find the red pipelines no open pipeline Bug names (the watcher missed them, the red trunk
#                     gate, optivem/claude-skills#784): each active pipeline's latest completed run (pipelines.sh:
#                     on the default branch, a tag-push pipeline on any ref); a failure, timed_out, startup_failure or
#                     action_required run whose workflow name or file name no open Bug title contains prints
#                     `red <owner/repo> untracked <workflow name>\t<run url>`. With --empty-note, an untracked red
#                     pipeline means there is something to fix.
#   --save-runs <dir> also save each repo's pipelines.sh output as <dir>/<owner>@<repo>.json (empty when nothing
#                     could be read), for setup-gate.sh --runs-dir: one start-up reads the runs once (optivem/claude-skills#903)
#   (none)            the current directory's repo
# A repo with GitHub Actions turned off (optivem/claude-skills#890) gets `info <owner/repo> actions-disabled: pipelines
# not checked`: no run is read, no `red` or `monitor` line. An unreadable actions/permissions is a `monitor ... unreadable`
# line and exit 1, never read as off. `info <owner/repo> waiting-runs-unread: <why>`: only the runs that wait for an approval
# could not be read; what is red is known, so the exit stays 0.
# Prints one line per Bug: `<owner/repo>#<N> <title>`; a repo without any prints nothing.
# The watchers (optivem/claude-skills#618, #696): a watcher (pipeline-bug, sonar-findings) that is
# disabled, whose last run failed, or whose last run is over 7 days old may have filed nothing, so an empty list would
# read as green: one line `monitor <owner/repo> failed <conclusion|disabled|stale> <run url>`, or
# `monitor <owner/repo> unreadable <why>` (the runs can't be read, e.g. gh-optivem is missing or too old, no pipeline-bug.yml workflow, or no completed run yet).
# Every `monitor` line goes under Needs your attention, never counted as green.
# Calls per repo: the open issues (1 per 100) and those of `gh optivem actions status`. No logs.
#
# Exit codes: 0 ok (a failed watcher is its line, not an exit), 1 a repo's issues or runs could not be read (its
# stderr or `monitor ... unreadable` line names it and the cause), 2 bad arguments.
set -uo pipefail

usage() { sed -n '7,33p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

slug_of() { # <dir>: owner/repo of its github origin
  git -C "$1" remote get-url origin 2>/dev/null | sed -E 's#^(git@github\.com:|https://github\.com/)##; s#\.git$##'
}
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$here/lib.sh"
gh_time_limit

scope_sh="${OPTIVEM_SCOPE_SH:-$here/scope.sh}"
repos=() paths=() note=false red=false sdef=false save=""
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] || usage; s="$(slug_of "$2")"; [ -n "$s" ] || { echo "optivem: $2 has no github origin" >&2; exit 1; }; repos+=("$s"); paths+=("$2"); shift 2 ;;
    --repo) [ $# -ge 2 ] || usage; repos+=("$2"); paths+=(""); shift 2 ;;
    --empty-note) note=true; shift ;;
    --red) red=true; shift ;;
    --save-runs) [ $# -ge 2 ] || usage; save="$2"; shift 2 ;;
    --scope-default) sdef=true; shift ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
done
if [ ${#repos[@]} -eq 0 ]; then
  s="$(slug_of .)"; [ -n "$s" ] || { echo "optivem: not in a clone with a github origin; pass -C or --repo" >&2; exit 1; }
  repos=("$s"); paths=(".")
fi

# A workflow name or Bug title in one spelling (optivem/claude-skills#872): lowercase, `-`, `_` and spaces folded to one
# space, a `.yml`/`.yaml` suffix dropped, so `Pipeline red: gh Acceptance Stage` tracks `gh-acceptance-stage.yml`.
norm() { tr '[:upper:]' '[:lower:]' | sed -E 's/\.ya?ml\b//g; s/[-_[:space:]]+/ /g; s/^ //; s/ $//'; }

rc=0 found=0 nomiss=() scope=""
# The scope.json repos (optivem/claude-skills#826): read through scope.sh, never from a flag the caller has to remember.
if $sdef || $note; then
  sdir=""; for p in "${paths[@]}"; do [ -n "$p" ] && { sdir="$p"; break; }; done
  if ! scope="$(bash "$scope_sh" -C "${sdir:-.}" --scope --missing 2>/dev/null | tr -d '\r')"; then
    $sdef && { echo "optivem: could not read the scope.json repos (scope.sh); only the given repos are checked" >&2; rc=1; }
    scope=""
  fi
  [ "$(head -n1 <<<"$scope" | awk '{print $2}')" = scope.json ] || scope=""
  if $sdef && [ -n "$scope" ]; then
    while read -r a rest; do
      [ -n "$a" ] || continue
      if [ "$a" = missing ]; then s="${rest%% *}" p="" miss="${rest#* }"; else s="$a" p="$rest" miss=""; fi
      dup=false; for x in "${repos[@]}"; do [ "$x" = "$s" ] && dup=true; done
      $dup && continue
      repos+=("$s"); paths+=("$p")
      [ -z "$miss" ] || nomiss+=("missing $s no clone at $miss")
    done < <(tail -n +2 <<<"$scope")
  fi
fi
for m in "${nomiss[@]+"${nomiss[@]}"}"; do echo "$m"; rc=1; done
# The pipelines' and watchers' last runs (pipelines.sh), tag-push pipelines included. All repos at once.
work="$(mktemp -d)"; trap 'rm -rf "$work" "$errf"' EXIT
for i in "${!repos[@]}"; do
  {
    if on="$(bash "$here/pipelines.sh" "${repos[$i]}" --enabled 2>"$work/en.$i")" && [ "$on" = false ]; then
      : >"$work/off.$i"
    else
      p="${paths[$i]}"; bash "$here/pipelines.sh" "${repos[$i]}" ${p:+"$p"} >"$work/pr.$i" 2>"$work/pe.$i"; echo $? >"$work/rc.$i"
    fi
  } &
done
wait
if [ -n "$save" ]; then  # a failed read is saved as it is (its errors, or empty), never left out as if not tried
  mkdir -p "$save"
  for i in "${!repos[@]}"; do
    [ -f "$work/rc.$i" ] || continue
    out="$save/${repos[$i]/\//@}.json"
    case "$(cat "$work/rc.$i")" in 0|3) cp "$work/pr.$i" "$out" ;; *) : >"$out" ;; esac
  done
fi
for i in "${!repos[@]}"; do
  r="${repos[$i]}"
  if [ -s "$work/en.$i" ]; then
    echo "monitor $r unreadable could not read actions/permissions: $(head -n1 "$work/en.$i")"; rc=1
  fi
  if [ -f "$work/off.$i" ]; then echo "info $r actions-disabled: pipelines not checked"; runs=""
  else
  pr="$(cat "$work/pr.$i")"; prc="$(cat "$work/rc.$i")"
  if [ "$prc" -ne 0 ] && [ "$prc" -ne 3 ] || ! runs="$(jq -c '.runs' <<<"$pr" 2>/dev/null)" || [ -z "$runs" ] || [ "$runs" = null ]; then
    echo "monitor $r unreadable could not read the pipeline runs: $(head -n1 "$work/pe.$i" | sed "s#^optivem: $r: ##" | grep . || echo "pipelines.sh exit $prc")"; rc=1; runs=""
  else
    while IFS= read -r e; do [ -n "$e" ] && { echo "optivem: $r: $e" >&2; rc=1; }; done < <(jq -r '.errors[]' <<<"$pr" | tr -d '\r')
    jq -r '.waitingErrors[]? | gsub("\n"; " ")' <<<"$pr" | tr -d '\r' | sed "s#^#info $r waiting-runs-unread: #"
    # The watchers (optivem/claude-skills#618, #696): disabled, last run failed, or stale (no completed run for 7 days):
    # no Bug may have been filed, so an empty list would read as green.
    jq -r '(.runs | map(select(.role == "watcher"))) as $w
      | (if any($w[]; .file == "pipeline-bug") then empty
         else "unreadable " + ([.errors[] | select(startswith("could not read the last run of pipeline-bug"))][0]
           // (if .runs == [] then .errors[0] else null end) // "no pipeline-bug.yml workflow") end),
        ($w[] | if .state == "none" then "unreadable no completed \(.file).yml run yet"
                elif (.enabled | not) then "failed disabled \(.url)"
                elif .state == "fail" then "failed \(.conclusion) \(.url)"
                elif (.at != null and ((now - (.at | fromdateiso8601)) > 168 * 3600)) then "failed stale \(.url)"
                else empty end)' <<<"$pr" | tr -d '\r' | sed "s#^#monitor $r #"
  fi
  fi

  lrc=0
  out="$(gh_t api --paginate "repos/$r/issues?state=open&sort=created&direction=asc&per_page=100" \
      --jq '.[] | select(.pull_request | not) | select(.title | startswith("Pipeline red: ")) | "\(.number)\t\(.title)"' 2>&1)" || lrc=$?
  if [ "$lrc" -ne 0 ]; then
    if [ "$lrc" -eq 124 ] || [ "$lrc" -eq 137 ]; then
      echo "optivem: gh timed out after ${OPTIVEM_GH_TIMEOUT}s ($r): gh api --paginate repos/$r/issues; could not list the open issues; retry, or raise OPTIVEM_GH_TIMEOUT" >&2
    else
      echo "optivem: could not list the open issues of $r: $(tail -n 1 <<<"$out")" >&2
    fi
    rc=1; continue
  fi
  titles=""
  while IFS=$'\t' read -r n t; do
    t="${t%$'\r'}" # jq on Windows ends lines with CRLF
    [ -n "$n" ] && { printf '%s#%s %s\n' "$r" "$n" "$t"; found=$((found + 1)); titles+="$(norm <<<"$t")"$'\n'; }
  done <<<"$out"

  $red && [ -n "$runs" ] || continue
  # The red pipelines (optivem/claude-skills#784): a failed last run whose workflow name or file name no open Bug title contains.
  while IFS=$'\t' read -r nm file url; do
    url="${url%$'\r'}"; [ -n "$nm" ] || continue
    lnm="$(norm <<<"$nm")" lfile="$(norm <<<"$file")"
    if grep -qF -- "$lnm" <<<"$titles" || { [ -n "$lfile" ] && grep -qF -- "$lfile" <<<"$titles"; }; then continue; fi
    printf 'red %s untracked %s\t%s\n' "$r" "$nm" "$url"; found=$((found + 1))
  done < <(jq -r '.[] | select(.role == "pipeline" and .state == "fail") | "\(.name)\t\(.file)\t\(.url)"' <<<"$runs" | tr -d '\r')
done
if $note && [ "$found" -eq 0 ] && [ "$rc" -eq 0 ]; then
  echo "nothing to fix: no open pipeline Bug in $(IFS=,; echo "${repos[*]}" | sed 's/,/, /g')"
fi
if $note && [ -n "$scope" ]; then
  m=0 k=0 left=()
  while read -r a rest; do
    [ -n "$a" ] || continue
    [ "$a" = missing ] && a="${rest%% *}"
    m=$((m + 1)) hit=false
    for x in "${repos[@]}"; do [ "$x" = "$a" ] && hit=true; done
    if $hit; then k=$((k + 1)); else left+=("$a"); fi
  done < <(tail -n +2 <<<"$scope")
  [ "$k" -ge "$m" ] || echo "coverage checked $k of $m scope.json repos; not checked: $(IFS=,; echo "${left[*]}" | sed 's/,/, /g')"
fi
exit "$rc"
