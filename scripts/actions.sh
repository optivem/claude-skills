#!/usr/bin/env bash
# GitHub Actions status of the workspace repos (REST): the latest run per workflow on each repo's default branch.
# Usage: actions.sh [--repo <owner/repo|path>]
#   (default)  every git repo `workspace.sh` lists; --repo: only that repo (a clone path, or owner/repo)
# Output, tab-separated, one line per repo and one per failing workflow:
#   <owner/repo> pass | none (no workflow runs) | error <message>
#   <owner/repo> fail <workflow> <sha7> <run-id> <run-url> tracked <#N,#M> <tier> | untracked
# "tracked" lists the open issues that cover the failure (one search per failure), best match first: tier "run"
# (the run id anywhere in the issue), else "title" (the workflow's file name or display name in the issue
# title), else "body" (a mention in the body), else "error" (a failing test or error line of the run's
# `gh run view --log-failed` in the issue). The run tier also takes the ids of inner runs an orchestrator dispatched
# (log lines `run <id>) completed with conclusion`); issue comments are searched too (the repo's own people only). Only the best non-empty tier is reported, so a ticket about
# another workflow that merely mentions this one does not win over the ticket titled by this workflow. Two runs
# of one workflow get the same ticket. The caller still judges whether a hit really covers the failure.
#
# A repo that can't be read (no access, not attached to a cloud session) gets an `error` line, with the reason on
# stderr, and the others are still checked.
# Exit codes: 0 ok (failing runs are output, not errors), 2 bad arguments.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '3,7p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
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
    # The failing run's log: the inner runs an orchestrator dispatched ("run <id>) completed with conclusion")
    # and the failing test / error lines (optivem/claude-skills#264). A log we can't read just narrows the match.
    log="$(gh run view "$id" -R "$repo" --log-failed 2>/dev/null | tr -d '\r' | sed -E 's/\x1b\[[0-9;]*m//g')" \
      || { log=""; echo "optivem: could not read the failed log of run $id in $repo; matching by run id and name only" >&2; }
    inner="$(grep -oE 'run [0-9]+\) completed with conclusion' <<<"$log" | grep -oE '[0-9]+' | sort -u | paste -sd' ' - || true)"
    errs="$(sed -E 's/^.*[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z //' <<<"$log" \
      | grep -E 'FAILED|FAIL[: ]|Error:|AssertionError|Exception|✗|✘' | grep -viE 'Process completed with exit code' \
      | sed 's/["\\]//g' | cut -c1-100 | awk 'length($0) >= 15 && !seen[$0]++' | head -3 || true)"
    q="repo:$repo is:issue is:open in:title,body,comments \"${name//\"/}\" OR \"$id\""
    [ -z "$wfile" ] || q="$q OR \"${wfile//\"/}\""
    for i in $inner; do q="$q OR \"$i\""; done
    while IFS= read -r e; do [ -z "$e" ] || [ "${#q}" -gt 190 ] || q="$q OR \"$e\""; done <<<"$errs"
    items="$(ghs api -X GET search/issues -f q="$q" -f per_page=30 --jq '.items')" || items="[]"
    # An issue's comments count too (the repo's own people only, as comments.sh does).
    ct="{}"
    for n in $(jqr '.[] | select(.comments > 0) | .number' <<<"$items"); do
      c="$(ghs api --paginate "repos/$repo/issues/$n/comments" \
        --jq '.[] | select(.author_association | IN("OWNER","MEMBER","COLLABORATOR")) | .body')" || c=""
      ct="$(jq -n --argjson a "$ct" --arg k "$n" --arg v "$c" '$a + {($k): $v}')"
    done
    hits="$(jqr --arg id "$id" --arg name "$name" --arg file "$wfile" --arg inner "$inner" --arg errs "$errs" \
      --argjson ct "$ct" '
        def has($s; $t): ($s | ascii_downcase) | contains($t | ascii_downcase);
        ([$id] + ($inner | split(" ") | map(select(. != "")))) as $ids
        | ($errs | split("\n") | map(select(. != ""))) as $es
        | [.[] | . as $i | (($i.title // "") + "\n" + ($i.body // "") + "\n" + ($ct[($i.number | tostring)] // "")) as $all
          | {n: "#\($i.number)",
             t: (if any($ids[]; . as $x | has($all; $x)) then 1
                 elif has($i.title // ""; $name) or ($file != "" and has($i.title // ""; $file)) then 2
                 elif has($all; $name) or ($file != "" and has($all; $file)) then 3
                 elif any($es[]; . as $x | has($all; $x)) then 4
                 else 5 end)}
          | select(.t < 5)] as $m
        | if ($m | length) == 0 then empty
          else ($m | map(.t) | min) as $b
            | "\(["run","title","body","error"][$b - 1])\t\($m | map(select(.t == $b) | .n) | join(","))" end' <<<"$items")" || hits=""
    if [ -n "$hits" ]; then hits="tracked	${hits#*$'\t'}	${hits%%$'\t'*}"; else hits="untracked"; fi
    printf '%s\tfail\t%s\t%s\t%s\t%s\t%s\n' "$repo" "$name" "$sha" "$id" "$url" "$hits"
  done <<<"$fails"
}

list="$(targets)"
while read -r repo dir; do
  [ -n "${repo:-}" ] && [ "$repo" != - ] || continue
  check "$repo" "$dir"
done <<<"$list"
