#!/usr/bin/env bash
# GitHub Actions status of the workspace repos (REST): the latest run per workflow on each repo's default branch.
# Usage: actions.sh [--repo <owner/repo|path>]
#   (default)  every git repo `workspace.sh` lists; --repo: only that repo (a clone path, or owner/repo)
# Output, tab-separated, one line per repo and one per failing workflow:
#   <owner/repo> pass | none (no workflow runs) | error <message>
#   <owner/repo> fail <workflow> <sha7> <run-id> <run-url> tracked <#N,#M> <tier> | untracked [search-failed | cross-repo-unchecked] [stale <N>d]
#     (`untracked search-failed` / `untracked cross-repo-unchecked`: a search failed, so the failure may be tracked: not untracked, re-check)
#   <owner/repo> waiting <workflow> <sha7> <run-id> <run-url> <environment> <N>h overdue | ok
# A workflow whose newest run waits for an environment approval is `waiting` (not `fail` from an older run;
# `overdue` past ACTIONS_WAIT_HOURS, default 24; runs pending behind it are not listed). A workflow's run is the
# latest on the default branch, or, when that is older than ACTIONS_STALE_DAYS (default 14), the newest completed
# run on any ref but a pull request's; a failing run older than that is flagged `stale <N>d`
# (optivem/claude-skills#309, #337). Tier `body-weak` is a mere mention in an issue body: check it is really about this failure.
# "tracked" lists the open issues that cover the failure (one search per failure), best match first: tier "run"
# (the run id anywhere in the issue), else "title" (the workflow's file name or display name in the issue
# title), else "body" (a mention in the body), else "error" (a failing test or error line of the run's
# `gh run view --log-failed` in the issue). The run tier also takes the ids of inner runs an orchestrator dispatched
# (log lines `run <id>) completed with conclusion`); issue comments are searched too (the repo's own people only). Only the best non-empty tier is reported, so a ticket about
# another workflow that merely mentions this one does not win over the ticket titled by this workflow. Two runs
# of one workflow get the same ticket. When the repo's own issues do not cite the run id, one more search (no `repo:`) looks for it
# across the workspace's owners (the repo's own people only): a hit is `tracked <owner/repo#N> run` (optivem/claude-skills#364). The caller still judges whether a hit really covers the failure.
#
# A repo that can't be read (no access, not attached to a cloud session) gets an `error` line, with the reason on
# stderr, and the others are still checked.
# Exit codes: 0 ok (failing runs are output, not errors), 2 bad arguments.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '3,7p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
gh_time_limit

one=""
stale_days="${ACTIONS_STALE_DAYS:-14}"  # a failing run older than this is flagged stale
wait_hours="${ACTIONS_WAIT_HOURS:-24}"  # a run waiting for approval longer than this is overdue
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

# Open issues in the other repos of the workspace's owners that cite one of the run ids ($2, space-separated), as
# "owner/repo#N,..." (the repo's own people only; the failing repo itself is searched by check). One search, no `repo:`
# qualifier. A failed search prints the cause on stderr and returns 1 (an indeterminate result, never an empty one: the caller
# marks the failure `untracked cross-repo-unchecked`, not a plain `untracked`).
cross_repo_hits() {
  local self="$1" q="" i own res
  own="$({ echo "${self%%/*}"; awk '$1 ~ /\// { split($1, a, "/"); print a[1] }' <<<"$list"; } | sort -u | sed 's/^/user:/' | paste -sd' ' -)"
  for i in $2; do q="${q:+$q OR }\"$i\""; done
  res="$(ghs api -X GET search/issues -f q="is:issue is:open $own ($q)" -f per_page=30 --jq '.items')" \
    || { echo "optivem: could not search run $2 across the workspace's repos; only $self was searched" >&2; return 1; }
  jqr --arg self "$self" '[.[] | select((.author_association // "") | IN("OWNER", "MEMBER", "COLLABORATOR"))
      | ((.repository_url // "") | sub("^.*/repos/"; "")) as $r | select($r != "" and $r != $self) | "\($r)#\(.number)"] | join(",")' <<<"$res"
}

check() {
  local repo="$1" dir="$2" branch ids r runs waits fails q hits d a now cut hrs envs age stale
  branch=""
  [ "$dir" = - ] || branch="$(git -C "$dir" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##')" || branch=""
  [ -n "$branch" ] || branch="$(ghs api "repos/$repo" --jq .default_branch)" \
    || { printf '%s\terror\tcould not read the default branch\n' "$repo"; return; }
  # Every active workflow's latest run on the default branch: a scheduled or dispatch-only workflow's run is
  # not among the repo's newest runs in a busy repo (optivem/claude-skills#226), so ask per workflow.
  ids="$(ghs api "repos/$repo/actions/workflows?per_page=100" --jq '.workflows[] | select(.state == "active") | .id')" \
    || { printf '%s\terror\tcould not list the workflows\n' "$repo"; return; }
  runs="" waits="" wf=""
  now="$(date +%s)"
  cut="$(date -u -d "@$((now - stale_days * 86400))" +%Y-%m-%dT%H:%M:%SZ)"  # ISO strings compare as text (jq has no strptime on every platform)
  while read -r wf; do
    [ -n "$wf" ] || continue
    # The latest run on the default branch, and the newest runs on any ref (a workflow that runs on tag pushes
    # has its real latest runs off the default branch; optivem/claude-skills#309).
    d="$(ghs api "repos/$repo/actions/workflows/$wf/runs?branch=$branch&per_page=1" \
      --jq '.workflow_runs[0] // empty | {name, path: (.path // "" | split("/") | last), status, conclusion, sha: .head_sha[:7], id, url: .html_url, created_at, event}')" \
      || { printf '%s\terror\tcould not list the runs of workflow %s\n' "$repo" "$wf"; return; }
    a="$(ghs api "repos/$repo/actions/workflows/$wf/runs?per_page=20" \
      --jq '[.workflow_runs[] | {name, path: (.path // "" | split("/") | last), status, conclusion, sha: .head_sha[:7], id, url: .html_url, created_at, event}]')" \
      || { printf '%s\terror\tcould not list the runs of workflow %s\n' "$repo" "$wf"; return; }
    # Judged run: a newest run waiting for approval is reported as waiting (not as an older failure); else the
    # latest run on the default branch, or, when that is older than the stale limit, the newest completed run on any ref.
    r="$(jq -c -n --argjson d "${d:-null}" --argjson a "${a:-[]}" --arg cut "$cut" '
        ($a | map(select(.event != "pull_request" and .event != "pull_request_target"))) as $c
        | ($c | map(select(.status | IN("queued", "pending", "requested") | not)) | .[0]) as $head
        | if $head != null and $head.status == "waiting" then {kind: "waiting", run: $head}
          else ($c | map(select(.status == "completed")) | .[0]) as $any
            | (if $d == null or ($d.created_at < $cut)
               then (if $any != null and ($d == null or $any.created_at > $d.created_at) then $any else $d end)
               else $d end) as $j
            | if $j == null then empty else {kind: "run", run: $j} end
          end')" || { printf '%s\terror\tcould not judge the runs of workflow %s\n' "$repo" "$wf"; return; }
    [ -n "$r" ] || continue
    if [ "$(jq -r .kind <<<"$r")" = waiting ]; then
      waits="${waits:+$waits$'\n'}$(jq -c .run <<<"$r")"
    else
      runs="${runs:+$runs$'\n'}$(jq -c '.run | .conclusion //= ""' <<<"$r")"
    fi
  done <<<"$ids"
  # Runs waiting for an environment approval: with the environment and the hours waited (overdue past the limit).
  # A run pending behind a waiting one is not listed: it is blocked by it.
  if [ -n "$waits" ]; then
    while IFS= read -r w; do
      envs="$(ghs api "repos/$repo/actions/runs/$(jq -r .id <<<"$w")/pending_deployments" --jq '[.[].environment.name] | join(",")')" \
        || { envs=""; echo "optivem: could not read the pending deployments of run $(jq -r .id <<<"$w") in $repo" >&2; }
      hrs=$(( (now - $(date -d "$(jq -r .created_at <<<"$w")" +%s)) / 3600 ))
      jqr --arg repo "$repo" --arg env "${envs:-unknown}" --argjson h "$hrs" --argjson lim "$wait_hours" '
        [$repo, "waiting", .name, .sha, (.id | tostring), .url, $env, "\($h)h", (if $h > $lim then "overdue" else "ok" end)] | @tsv' <<<"$w"
    done <<<"$waits"
  fi
  if [ -z "$runs" ]; then
    if [ -n "$waits" ]; then printf '%s\tpass\n' "$repo"; else printf '%s\tnone\n' "$repo"; fi
    return
  fi
  fails="$(jqr -s 'reduce .[] as $r ({}; if has($r.name) then . else .[$r.name] = $r end) | .[]
      | select(.conclusion == "failure" or .conclusion == "timed_out" or .conclusion == "startup_failure")
      | [.name, .sha, (.id | tostring), .url, .path, .created_at] | @tsv' <<<"$runs")"
  if [ -z "$fails" ]; then printf '%s\tpass\n' "$repo"; return; fi
  while IFS=$'\t' read -r name sha id url wfile created; do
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
    lsearch=ok xsearch=ok
    items="$(ghs api -X GET search/issues -f q="$q" -f per_page=30 --jq '.items')"       || { items="[]"; lsearch=failed; echo "optivem: could not search the open issues of $repo for the failure of run $id; not reporting it as untracked" >&2; }
    # An issue's comments count too (the repo's own people only, as comments.sh does).
    ct="{}"
    ctf="$(mktemp)"; cf="$(mktemp)"
    if command -v cygpath >/dev/null 2>&1; then ctf="$(cygpath -m "$ctf")"; cf="$(cygpath -m "$cf")"; fi
    for n in $(jqr '.[] | select(.comments > 0) | .number' <<<"$items"); do
      c="$(ghs api --paginate "repos/$repo/issues/$n/comments" \
        --jq '.[] | select(.author_association | IN("OWNER","MEMBER","COLLABORATOR")) | .body')" || c=""
      # Each ticket's comments are added through files, never arguments (Windows' ~32k command-line limit, optivem/claude-skills#845).
      printf '%s\n' "$ct" >"$ctf"; printf '%s' "$c" >"$cf"
      ct="$(jq -c -n --slurpfile a "$ctf" --arg k "$n" --rawfile v "$cf" '$a[0] + {($k): $v}')"
    done
    printf '%s\n' "$ct" >"$ctf"
    hits="$(jqr --arg id "$id" --arg name "$name" --arg file "$wfile" --arg inner "$inner" --arg errs "$errs" \
      --slurpfile cta "$ctf" '
        $cta[0] as $ct
        | def has($s; $t): ($s | ascii_downcase) | contains($t | ascii_downcase);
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
            | "\(["run","title","body-weak","error"][$b - 1])\t\($m | map(select(.t == $b) | .n) | join(","))" end' <<<"$items")" || hits=""
    rm -f "$ctf" "$cf"
    # The fix often belongs to another repo (the failing workflow builds code from a template repo): unless the repo's own
    # issues already cite the run id, search the run id across the workspace's owners; a hit there is the run tier
    # (optivem/claude-skills#364), listed as owner/repo#N.
    if [ "${hits%%$'\t'*}" != run ]; then
      xhits="$(cross_repo_hits "$repo" "$id $inner")" || xsearch=failed
      [ -z "$xhits" ] || hits="run	$xhits"
    fi
    if [ -n "$hits" ]; then hits="tracked	${hits#*$'\t'}	${hits%%$'\t'*}"; else hits="untracked"; fi
    # An indeterminate search is never a plain `untracked` (the run would file a duplicate Bug): say which search failed.
    if [ "$hits" = untracked ]; then
      [ "$lsearch" = ok ] || hits="untracked	search-failed"
      [ "$xsearch" = ok ] || hits="untracked	cross-repo-unchecked"
    fi
    # A failing run older than the stale limit gets its age appended: the failure may be long gone.
    age=$(( (now - $(date -d "$created" +%s)) / 86400 ))
    stale=""; [ "$age" -le "$stale_days" ] || stale=$'\tstale\t'"${age}d"
    printf '%s\tfail\t%s\t%s\t%s\t%s\t%s%s\n' "$repo" "$name" "$sha" "$id" "$url" "$hits" "$stale"
  done <<<"$fails"
}

list="$(targets)"
while read -r repo dir; do
  [ -n "${repo:-}" ] || continue
  check "$repo" "$dir"
done <<<"$list"
