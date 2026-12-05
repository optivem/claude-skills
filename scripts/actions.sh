#!/usr/bin/env bash
# GitHub Actions status of the workspace repos (REST): the latest run per workflow on each repo's default branch.
# Usage: actions.sh [--repo <owner/repo|path>]
#   (default)  every git repo `workspace.sh` lists; --repo: only that repo (a clone path, or owner/repo)
# Output, tab-separated, one line per repo and one per failing workflow:
#   <owner/repo> pass | none (no workflow runs) | error <message>
#   <owner/repo> fail <workflow> <sha7> <run-id> <run-url> tracked <#N,#M> <tier> | untracked
# "tracked" lists the open issues that cover the failure (one search per failure), best match first: tier "run"
# (the run id anywhere in the issue), else "title" (the workflow's file name or display name in the issue
# title), else "body" (a mention in the body). Only the best non-empty tier is reported, so a ticket about
# another workflow that merely mentions this one does not win over the ticket titled by this workflow. Two runs
# of one workflow get the same ticket. The caller still judges whether a hit really covers the failure.
#
# A repo that can't be read (no access, not attached to a cloud session) gets an `error` line, with the reason on
# stderr, and the others are still checked.
# Exit codes: 0 ok (failing runs are output, not errors), 2 bad arguments.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '3,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"

one=""
while [ $# -gt 0 ]; do
  case "$1" in
    --repo) [ $# -ge 2 ] || usage; one="$2"; shift 2 ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
done

# "<owner/repo> <path or ->" per repo to check.
targets() {
  if [ -z "$one" ]; then bash "$here/workspace.sh"; return; fi
  if [ -d "$one" ]; then echo "$(repo_of "$one" || echo -) $one"
  elif [[ "$one" =~ ^[^/]+/[^/]+$ ]]; then
    local d
    d="$(bash "$here/workspace.sh" 2>/dev/null | awk -v r="$one" '$1 == r { $1 = ""; sub(/^ /, ""); print; exit }')" || d=""
    echo "$one ${d:--}"
  else echo "optivem: '$one' is neither a folder nor owner/repo" >&2; exit 2
  fi
}

check() {
  local repo="$1" dir="$2" branch ids r runs fails q hits
  branch=""
  [ "$dir" = - ] || branch="$(git -C "$dir" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##')" || branch=""
  [ -n "$branch" ] || branch="$(ghs api "repos/$repo" --jq .default_branch)" \
    || { printf '%s\terror\tcould not read the default branch\n' "$repo"; return; }
  # Every active workflow's latest run on the default branch: a scheduled or dispatch-only workflow's run is
  # not among the repo's newest runs in a busy repo (optivem/claude-skills#226), so ask per workflow.
  ids="$(ghs api "repos/$repo/actions/workflows?per_page=100" --jq '.workflows[] | select(.state == "active") | .id')" \
    || { printf '%s\terror\tcould not list the workflows\n' "$repo"; return; }
  runs="" wf=""
  while read -r wf; do
    [ -n "$wf" ] || continue
    r="$(ghs api "repos/$repo/actions/workflows/$wf/runs?branch=$branch&per_page=1" \
      --jq '.workflow_runs[] | {name, path: (.path // "" | split("/") | last), conclusion, sha: .head_sha[:7], id, url: .html_url}')" \
      || { printf '%s\terror\tcould not list the runs of workflow %s\n' "$repo" "$wf"; return; }
    [ -z "$r" ] || runs="${runs:+$runs$'\n'}$r"
  done <<<"$ids"
  if [ -z "$runs" ]; then printf '%s\tnone\n' "$repo"; return; fi
  fails="$(jqr -s 'reduce .[] as $r ({}; if has($r.name) then . else .[$r.name] = $r end) | .[]
      | select(.conclusion == "failure" or .conclusion == "timed_out" or .conclusion == "startup_failure")
      | [.name, .sha, (.id | tostring), .url, .path] | @tsv' <<<"$runs")"
  if [ -z "$fails" ]; then printf '%s\tpass\n' "$repo"; return; fi
  while IFS=$'\t' read -r name sha id url wfile; do
    q="repo:$repo is:issue is:open in:title,body \"${name//\"/}\" OR \"$id\""
    [ -z "$wfile" ] || q="$q OR \"${wfile//\"/}\""
    hits="$(ghs api -X GET search/issues -f q="$q" -f per_page=30 \
      --jq '.items' | jqr --arg id "$id" --arg name "$name" --arg file "$wfile" '
        def has($s; $t): ($s | ascii_downcase) | contains($t | ascii_downcase);
        [.[] | . as $i | (($i.title // "") + "\n" + ($i.body // "")) as $all
          | {n: "#\($i.number)",
             t: (if has($all; $id) then 1
                 elif has($i.title // ""; $name) or ($file != "" and has($i.title // ""; $file)) then 2
                 elif has($all; $name) or ($file != "" and has($all; $file)) then 3
                 else 4 end)}
          | select(.t < 4)] as $m
        | if ($m | length) == 0 then empty
          else ($m | map(.t) | min) as $b
            | "\(["run","title","body"][$b - 1])\t\($m | map(select(.t == $b) | .n) | join(","))" end')" || hits=""
    if [ -n "$hits" ]; then hits="tracked	${hits#*$'\t'}	${hits%%$'\t'*}"; else hits="untracked"; fi
    printf '%s\tfail\t%s\t%s\t%s\t%s\t%s\n' "$repo" "$name" "$sha" "$id" "$url" "$hits"
  done <<<"$fails"
}

list="$(targets)"
while read -r repo dir; do
  [ -n "${repo:-}" ] && [ "$repo" != - ] || continue
  check "$repo" "$dir"
done <<<"$list"
