#!/usr/bin/env bash
# The counting behind the dashboard (read-only, REST): per repo the open tickets
# per status, the pipelines and what waits on the user. The skill only formats and explains the output.
# Usage: status.sh [-C <dir>] [--workspace | --scope | --repo <x>...] [--blocked | --stages [--since <date>]]
#   (default)    the repo of the clone (-C, default: the current directory)
#   --repo <x>   (repeatable) only the named repos (<owner/repo>, a folder name or a path, as workspace.sh --repo), same order as --workspace
#   --workspace  every repo `workspace.sh --code-workspace` lists, in `repoPriority` order (then alphabetically)
#   --scope      every repo `workspace.sh --scope` lists (the default scope: the repos file), in the file order; fails when there is none
#   --blocked    only the `blocked` lines (and `error` lines) of those repos (optivem/claude-skills#893): the open-issue list and
#                the blocker reads; no pipeline, pull request, stability, comments or run-ticket call
#   --stages     only a markdown table of the open tickets of those repos per stage (each counted once, with who moves it)
#                and the tickets created and closed since --since (YYYY-MM-DD or ISO UTC; default 7 days ago), ready to paste
#                (optivem/claude-skills#1035); a repo that couldn't be read is an `error` line and named under the table
# Output, tab-separated, one fact per line, each starting with <owner/repo>:
#   source  native                                   statuses are native issue statuses (optivem/claude-skills#259)
#   status  <status name>  <role>  <count>           per native status (Backlog, Todo, In progress, In review), in flow order
#   story  <story status>  <count>                   (optivem/claude-skills#815) per story status, from the `status:` label (Backlog: no label; Done counts open issues, so 0), in flow order
#   story-waiting  #<N>  <title>  <status>  <days>d  a story in Tests In Review or Tests Approved for more than the storyWaitDays setting (default 7), by its last update
#   status  (intake)  -  <count>                     open issues with no status yet
#   ready   #<N>  <title>                            the top 3 of Todo (priority label, then oldest)
#   pipeline  pass | none (no completed run) | error <what could not be read> | fail <workflow> <url> tracked <refs> | fail <workflow> <url> untracked | fail <workflow> <url> tracking-unknown <why> | waiting <workflow> <url> <environment> <N>h
#             read by `gh optivem actions status` (pipelines.sh); pass only when every pipeline was read and none is red or waiting
#   pipeline  custom  <command>                      actionsStatusCommand is set: it overrides the read above; run it instead
#   in-review  #<N>  <title>                         coded and pushed, waiting for something outside the run, not for the user
#                (optivem/claude-skills#1103): every In review ticket of a trunk-based repo
#   waiting  <decision|human|review>  #<N>  <title>   what needs the user, one line per ticket at most (optivem/claude-skills#669):
#                review (In review, PR strategies only) before decision (the decision label, or a title starting with "Decide:") before human
#   inbox  <rank>  <kind>  <ref|url>  <title>  <needs>  <next step>   (optivem/claude-skills#788) what waits on a person, one line each, by rank:
#                1 back (a PR you reviewed with new commits since), 2 human (a `human` ticket), 3 tests (a story in Tests In Review,
#                label `status:tests-in-review`, oldest first; ref o/r#N; optivem/claude-skills#815), 5 refine (fewer Todo tickets than the `inbox.readyBuffer`
#                setting, default 3; the ref is the repo). A PR you reviewed at its current commit is the author's move: no line.
#                `inbox error <message>`: the PRs, your login or a PR's reviews couldn't be read (never a silent gap)
#   deferred  #<N>  <title>                          a deferred (or parked) ticket: counted apart, never as waiting on the user
#   stuck  #<N>  <title>  <hours>h  <over|ok>  /optivem:refine <owner/repo>#<N>   (optivem/claude-skills#717) a `stuck` ticket
#                (not deferred): hours since its last `Stuck:` / `Not refined:` comment (none: its last update); `over` past
#                the stuckFlagHours setting (default 4): at the top of the board's Needs your attention; the command moves it
#   blocked  #<N>  <title>  <refs>  <blocked|chain>  <ready|unrefined>
#                an open issue with open blocked-by links (what blocks what, optivem/claude-skills#281):
#                the blockers as owner/repo#N, comma-separated; `error` when they can't be read. Derived from the native
#                links in one batched query per repo on every read, never stored: no line once the last blocker closes (#697)
#                Field 5 (optivem/claude-skills#743, #812): the shared blocker-kind rule (blocker-kind.sh): `blocked` (the
#                derived sub-status under Backlog, next to deferred and human) when a blocker needs you or needs refining
#                (a `decision`, `human` or stuck one; in Backlog, no status, a `spike`, or a repo outside the ones read);
#                `chain` when every blocker is a queue wait (Ready or In progress, in a repo read: implement takes it after
#                them) or a live check (never blocks). Field 6: `ready` when every blocker is
#                Ready or In progress (waiting on a Ready ticket), `unrefined` when one is in Backlog, has no status or
#                can't be told (outside the repos read; waiting on an unrefined ticket)
#   stuck-chain  #<N>  <title>  <root blocker ref>  <why>   (optivem/claude-skills#745) a ticket whose chain of blockers is
#                stuck: a blocker on it (the direct one, then its own blockers) is in Backlog or has no status, is `deferred`
#                or `human`, or has had no update for longer than the triage.stuckChainDays setting (default 14); the root
#                blocker is the end of the chain (a blocker with no open blocker of its own). For Needs your attention.
#   cycle  <ref -> ref -> ... -> ref>              blocked-by links that form a cycle (an error: nothing in it can start)
#   stability  <closed>  <reopened>  <bugs>  <refs>  post-close stability (optivem/claude-skills#504): of the tickets closed
#                in the last 7 days, how many were reopened after closing and how many pipeline Bugs ("Pipeline red: "
#                titles) filed in those days name one of them (#N); <refs> the reopened tickets and the Bugs, comma-
#                separated (empty when none). `stability error <message>` when the events can't be read
#   last-run  #<N>  <open|closed>  <ticked>/<boxes>  <title>   in the tracking repo (homeRepo; none: no line)
#   run  <ref>  <ticked>/<total>  <stale|ok>  <kind>  <age>h  <title>   an open run ticket of the tracking repo (label `run`, run-ticket.sh runs, optivem/claude-skills#600); stale: no update for longer than the runStaleHours setting
#   run-item  <run ref>  <done|open>  <ref>  <title and outcome>   a ticket on that run's checklist
#   run  error  <message>                            the open runs couldn't be read
#   error  <message>                                 the repo couldn't be read; the others are still checked
# The repos are read in parallel; the output is in the list order.
# Exit codes: 0 ok (errors per repo are output lines), 1 no repo, 2 bad arguments.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bk_defs="$(bash "$here/blocker-kind.sh" jq)"  # the shared blocker-kind rule (optivem/claude-skills#812)

usage() { sed -n '4,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
gh_time_limit

dir=. ws=false sc=false blocked_only=false repos=()
stages_only=false since=""
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --workspace) ws=true; shift ;;
    --scope) sc=true; shift ;;
    --blocked) blocked_only=true; shift ;;
    --stages) stages_only=true; shift ;;
    --since) [[ "${2:-}" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}(T[0-9:]{8}Z)?$ ]] || usage; since="$2"; shift 2 ;;
    --repo) [ -n "${2:-}" ] || usage; repos+=(--repo "$2"); shift 2 ;;
    *) usage ;;
  esac
done
cfg_get() { bash "$here/config.sh" --get "$1" "$2" 2>/dev/null | tr -d '\r'; }
[ -z "$since" ] || $stages_only || usage

# "<owner/repo> <path>" per repo, in repoPriority order (--scope: in the repos file order).
targets() {
  local prio list
  if [ "${#repos[@]}" -gt 0 ]; then ws=true; fi
  if $sc && [ "${#repos[@]}" -eq 0 ]; then bash "$here/workspace.sh" --scope "$dir" || exit 1; return; fi
  if ! $ws; then echo "$(repo_of "$dir" || exit 1) $dir"; return; fi
  prio="$(cfg_get repoPriority "$dir")"; [ -n "$prio" ] || prio='[]'
  if [ "${#repos[@]}" -gt 0 ]; then list="$(bash "$here/workspace.sh" "${repos[@]}" "$dir")" || exit 1
  else list="$(bash "$here/workspace.sh" --code-workspace "$dir")" || exit 1; fi
  awk '{ r = $1; p = $0; sub(/^[^ ]+ /, "", p); n = r; sub(/^.*\//, "", n); print n "\t" r "\t" p }' <<<"$list" \
    | jqr -R -s --argjson p "$prio" 'split("\n") | map(select(length > 0) | split("\t"))
        | sort_by([(($p | index([.[0]])) // 1e9), .[0]]) | .[] | "\(.[1]) \(.[2])"'
}

roles=(backlog ready inProgress inReview)

one() {
  local repo="$1" path="$2" issues role name il
  il="$(ignore_labels "$path")" || { printf '%s\terror\tcould not read the ignoreLabels setting\n' "$repo"; return; }
  issues="$(ghs api "${status_api[@]}" --paginate "repos/$repo/issues?state=open&per_page=100" \
    --jq '.[] | select(.pull_request | not) | '"$(ignore_select "$il")"' | select([.labels[].name | ascii_downcase] | index(["run"]) | not) | {number, title, body: (.body // ""), labels: [.labels[].name],
           assigned: (.assignees | length > 0), status: (.status.name // null), created_at, updated_at, blocked_by: (.issue_dependencies_summary.blocked_by // 0),
           open_subs: ((.sub_issues_summary.total // 0) - (.sub_issues_summary.completed // 0)),
           p: ([.labels[].name | ascii_upcase | select(test("^P[0-3]$"))] | sort | .[0] // "P2")}' 2>/dev/null)" \
    || { printf '%s\terror\tcould not list the open issues\n' "$repo"; return; }
  say() { printf '%s\t%s\n' "$repo" "$(IFS=$'\t'; echo "$*")"; }
  # Data that grows with the repo goes to jq as files, never as arguments: a busy repo's events passed Windows' ~32k
  # command-line limit ("Argument list too long") and silently dropped a block (optivem/claude-skills#830).
  local td; td="$(mktemp -d "$out_dir/one.XXXXXX")"; if command -v cygpath >/dev/null 2>&1; then td="$(cygpath -m "$td")"; fi
  step_failed() { # <step> <stderr file>: a jq failure stops this repo's report, named, never a silently partial one
    local why; why="$(tr -d '\r' <"$2" 2>/dev/null | head -n1)"
    say "$1" error "jq failed in the $1 step: ${why:-no message}"
    echo "optivem: status: the $1 step failed for $repo (jq): ${why:-no message}" >&2
    exit 1
  }

  # --stages (optivem/claude-skills#1035): one `stage <name>` line per open ticket, the first that fits, and one
  # `flow <created> <closed>` line; totalled over the repos below.
  if $stages_only; then
    jqr -s -r --arg r "$repo" --arg ready "$(native_status ready)" --arg ip "$(native_status inProgress)" \
      --arg rv "$(native_status inReview)" --arg bl "$(native_status backlog)" --arg today "$(date +%Y-%m-%d)" "$nld_jq$nb_jq"'.[]
      | ([.labels[] | ascii_downcase]) as $l | ((.status // "") | ascii_downcase) as $s
      | ((.body // "") | not_before // "") as $nb
      | (if any($l[]; IN("deferred", "parked")) then "deferred"
         elif .open_subs > 0 then "parent"
         elif $s == ($rv | ascii_downcase) then "in review"
         elif $s == ($ip | ascii_downcase) and (any($l[]; . == "stuck") | not) then "in progress"
         elif any($l[]; . == "human") then "human"
         elif any($l[]; . == "pending-verification") or (.title | test("^Decide:"; "i"))
              or (any($l[]; IN("decision", "discussion")) and (.body | no_longer_decision | not)) then "waiting on a decision or information"
         elif .blocked_by > 0 or (($nb | test("^[0-9]{4}-")) and $nb[0:10] > $today) then "blocked"
         elif any($l[]; . == "stuck") then "can be refined"
         elif $s == ($ready | ascii_downcase) then "ready to code"
         elif $s == "" or $s == ($bl | ascii_downcase) then "can be refined"
         else "other status" end) as $st
      | "\($r)\tstage\t\($st)"' <<<"$issues" 2>"$td/stages.err" || step_failed stages "$td/stages.err"
    local from="$since" flow
    [ -n "$from" ] || from="$(date -u -d '7 days ago' +%Y-%m-%d 2>/dev/null || date -u -v-7d +%Y-%m-%d)"
    [[ "$from" == *T* ]] || from+=T00:00:00Z
    if flow="$(ghs api --paginate "repos/$repo/issues?state=all&since=$from&per_page=100" --jq '.[] | select(.pull_request | not) | '"$(ignore_select "$il")"' | select([.labels[].name | ascii_downcase] | index(["run"]) | not) | {c: .created_at, x: .closed_at}' 2>/dev/null)"; then
      jqr -s -r --arg r "$repo" --arg f "$from" '"\($r)\tflow\t\([.[] | select((.c // "") >= $f)] | length)\t\([.[] | select((.x // "") >= $f)] | length)"' <<<"$flow" \
        2>"$td/flow.err" || step_failed flow "$td/flow.err"
    else say flow error "could not list the tickets created and closed"; fi
    return 0
  fi

  if ! $blocked_only; then  # the dashboard sections, up to the blocked-by links below

  # Statuses: the native issue status of each open issue, from the same list (optivem/claude-skills#259).
  say source native
  local reviews="in-review" bs
  bs="$(cfg_get branchingStrategy "$path")"
  case "$bs" in scaled-trunk-based|feature-branching) reviews="waiting\treview" ;; esac
  for role in "${roles[@]}"; do
    name="$(native_status "$role")"
    jqr -s --arg n "$name" --arg r "$repo" --arg role "$role" --arg rv "$reviews" '
      [.[] | select(((.status // "") | ascii_downcase) == ($n | ascii_downcase))] as $in
      | "\($r)\tstatus\t\($n)\t\($role)\t\($in | length)",
        (if $role == "ready" then $in | sort_by([.p, .created_at]) | .[:3][] | "\($r)\tready\t#\(.number)\t\(.title)" else empty end),
        (if $role == "inReview" then $in[] | "\($r)\t\($rv)\t#\(.number)\t\(.title)" else empty end)' <<<"$issues"
  done
  # The ten story statuses (optivem/claude-skills#815), read from the `status:` label; no label is Backlog. Open issues only,
  # so Done (closed) counts 0.
  jqr -s -r --arg r "$repo" '
    [["Backlog", ""], ["In Refinement", "status:in-refinement"], ["Ready", "status:ready"], ["Tests In Progress", "status:tests-in-progress"],
     ["Tests In Review", "status:tests-in-review"], ["Tests Approved", "status:tests-approved"], ["Code In Progress", "status:code-in-progress"],
     ["Development Done", "status:development-done"], ["In Acceptance", "status:in-acceptance"], ["Done", "-"]] as $all
    | [$all[] | .[1] | select(length > 1)] as $known
    | . as $i | $all[] | . as [$n, $lb]
    | "\($r)\tstory\t\($n)\t\([$i[] | ([.labels[] | ascii_downcase]) as $l
        | select(if $lb == "" then (any($l[]; IN($known[])) | not) elif $lb == "-" then false else ($l | index([$lb])) end)] | length)"' <<<"$issues"
  say status "(intake)" - "$(jqr -s '[.[] | select(.status == null)] | length' <<<"$issues")"

  # Pipelines.
  cmd="$(cfg_get actionsStatusCommand "$path")"
  if [ -n "$cmd" ]; then say pipeline custom "$cmd"
  else
    local pr prc=0 pe; pe="$(mktemp)"
    pr="$(bash "$here/pipelines.sh" "$repo" "$path" 2>"$pe")" || prc=$?
    case "$prc" in
      0|3) jqr --arg r "$repo" '
        [ ((.errors + .waitingErrors)[] | ["error", .]),
          (.runs[] | select(.enabled) | . as $w
            | (select(.state == "fail") | ["fail", .name, .url] + (if .trackingError then ["tracking-unknown", .trackingError]
                elif (.tracking // []) == [] then ["untracked"] else ["tracked", (.tracking | join(","))] end)),
              (select(.waiting) | ["waiting", $w.name, .waiting.url, (.waiting.environment // "" | if . == "" then "unknown" else . end), "\(.waiting.hours)h"])) ] as $l
        | (if $l != [] then $l elif any(.runs[]; .enabled and .state == "pass") then [["pass"]] else [["none"]] end)[]
        | [$r, "pipeline"] + . | @tsv' <<<"$pr" ;;
      *) say pipeline error "$(head -n1 "$pe" | sed "s#^optivem: $repo: ##" | grep . || echo "pipelines.sh exit $prc")" ;;
    esac
    rm -f "$pe"
  fi

  # Post-close stability: issue events (closed / reopened) and the issues touched in the last 7 days.
  local cutoff ev bugs
  cutoff="$(date -u -d '7 days ago' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-7d +%Y-%m-%dT%H:%M:%SZ)"
  if ev="$(ghs api --paginate "repos/$repo/issues/events?per_page=100" --jq '.[] | select(.event == "closed" or .event == "reopened")
        | select(.issue.pull_request | not) | {e: .event, n: .issue.number, t: .created_at}' 2>/dev/null)"      && bugs="$(ghs api --paginate "repos/$repo/issues?state=all&since=$cutoff&per_page=100" --jq '.[] | select(.pull_request | not)
        | select(.title | startswith("Pipeline red: ")) | {n: .number, t: .created_at, text: (.title + "
" + (.body // ""))}' 2>/dev/null)"; then
    printf '%s\n' "$ev" >"$td/ev.json"; printf '%s\n' "$bugs" >"$td/bugs.json"
    jqr -n --arg r "$repo" --arg c "$cutoff" --slurpfile ev "$td/ev.json" --slurpfile b "$td/bugs.json" '
      ($ev | map(select(.e == "closed" and .t >= $c))) as $cl
      | ($cl | map(.n) | unique) as $closed
      | [$closed[] as $n | ([$cl[] | select(.n == $n) | .t] | min) as $at
         | select(any($ev[]; .e == "reopened" and .n == $n and .t > $at)) | $n] as $reopened
      | ($r | ascii_downcase | gsub("\\."; "\\.")) as $re
      | [$b[] | select(.t >= $c) | . as $x | ($x.text | ascii_downcase) as $t
         | select(any($closed[]; . as $n | $x.n != $n
             and ($t | test("(^|[^0-9a-z_/])#\($n)([^0-9]|$)") or test("(^|[^0-9a-z_.-])\($re)#\($n)([^0-9]|$)"))))] as $bug
      | "\($r)	stability	\($closed | length)	\($reopened | length)	\($bug | length)	\(($reopened | map("#\(.)")) + ($bug | map("#\(.n)")) | join(","))"' \
      2>"$td/stability.err" || step_failed stability "$td/stability.err"
  else say stability error "could not read the issue events"; fi

  # Waiting on the user, from the same list: one line per ticket at most (optivem/claude-skills#669). A decision is the
  # decision label (unless the body says it is no longer one) or a title starting with "Decide:"; a `deferred` (or old
  # `parked`) ticket is counted apart, never as waiting; a ticket in review has its review line already.
  local wl
  wl="$(jqr -s --arg r "$repo" --arg rv "$(native_status inReview)" "$nld_jq"'.[]
    | ([.labels[] | ascii_downcase]) as $l
    | if any($l[]; IN("deferred", "parked")) then "\($r)\tdeferred\t#\(.number)\t\(.title)"
      elif ((.status // "") | ascii_downcase) == ($rv | ascii_downcase) then empty
      elif (.title | test("^Decide:"; "i")) or (any($l[]; IN("decision", "discussion")) and (.body | no_longer_decision | not))
        then "\($r)\twaiting\tdecision\t#\(.number)\t\(.title)"
      elif any($l[]; . == "human") then "\($r)\twaiting\thuman\t#\(.number)\t\(.title)"
      else empty end' <<<"$issues")"
  [ -z "$wl" ] || printf '%s\n' "$wl"

  # The inbox (optivem/claude-skills#788): everything whose next step is a person's, most AI work unblocked per human minute
  # first, one REST pass (the PR list, then one reviews read per open PR). Ranks: 1 a PR you reviewed, back with new commits;
  # 2 a `human` ticket; 3 a story in Tests In Review; 5 a refinement item when fewer
  # Todo tickets than the inbox.readyBuffer setting (default 3) are ready. Decisions stay under waiting.
  local me prs buf nready ib=""
  me="$(ghs api user --jq .login 2>/dev/null | tr -d '\r')" || me=""
  [ -n "$me" ] || say inbox error "could not read your GitHub login: PRs back after your review are not shown, reviewed PRs may show as waiting"
  if prs="$(ghs api --paginate "repos/$repo/pulls?state=open&per_page=100" --jq '.[] | select(.draft | not)
        | [.number, .head.sha, .html_url, .title] | @tsv' 2>/dev/null)"; then
    local pn psha purl ptitle rsha back="" k rank needs next body
    while IFS=$'\t' read -r pn psha purl ptitle; do
      [ -n "$pn" ] || continue
      rsha=""
      if [ -n "$me" ]; then
        if ! rsha="$(ghs api --paginate "repos/$repo/pulls/$pn/reviews?per_page=100" \
          --jq ".[] | select(.user.login == \"$me\" and .state != \"PENDING\") | .commit_id" 2>/dev/null)"; then
          say inbox error "could not read the reviews of $purl"; continue
        fi
        rsha="$(printf '%s\n' "$rsha" | tail -n1)"
      fi
      if [ -n "$rsha" ] && [ "$rsha" != "$psha" ]; then back+="$purl"$'\t'"$ptitle"$'\n'
      elif [ -n "$rsha" ]; then :   # reviewed at this commit: the author's move
      fi
    done <<<"$prs"
    for k in back; do
      next="review it, then approve or request changes"
      case "$k" in
        back) rank=1 needs="fixes pushed after your review" body="$back"; next="re-review it, then approve or request changes" ;;
      esac
      while IFS=$'\t' read -r purl ptitle; do
        [ -n "$purl" ] || continue
        ib+="$(say inbox "$rank" "$k" "$purl" "$ptitle" "$needs" "$next")"$'\n'
      done <<<"$body"
    done
  else say inbox error "could not list the open pull requests"; fi
  # Stories in Tests In Review (optivem/claude-skills#815): their tests are reviewed on trunk, not in a PR; oldest first
  # (by last update), rank 3. Code has no human review, so there is no `code` rank.
  ib+="$(jqr -s -r --arg r "$repo" '[.[] | select([.labels[] | ascii_downcase] | index(["status:tests-in-review"]))] | sort_by(.updated_at // "")[]
    | "\($r)\tinbox\t3\ttests\t\($r)#\(.number)\t\(.title)\tstory tests waiting for your review on trunk\treview its tests, then approve them (Tests Approved)"' <<<"$issues")"$'\n'
  ib+="$(awk -F'\t' -v r="$repo" '$2 == "waiting" && $3 == "human" { print r "\tinbox\t2\thuman\t" $4 "\t" $5 "\tneeds a person\t/optivem:unblock " r $4 }' <<<"$wl")"$'\n'
  buf="$(cfg_get inbox.readyBuffer "$path")"; [[ "$buf" =~ ^[0-9]+$ ]] || buf=3
  nready="$(jqr -s --arg n "$(native_status ready)" '[.[] | select(((.status // "") | ascii_downcase) == ($n | ascii_downcase))] | length' <<<"$issues")"
  if [ "$nready" -lt "$buf" ]; then
    ib+="$(say inbox 5 refine "$repo" "refine more tickets" "only $nready of $buf refined (Todo) tickets ready" "/optivem:refine $repo")"$'\n'
  fi
  # By rank (a stable sort keeps the order within a rank).
  printf '%s' "$ib" | grep -v '^$' | sort -s -t$'\t' -k3,3n

  # A story left waiting (optivem/claude-skills#815): in Tests In Review or Tests Approved for more than the storyWaitDays
  # setting (default 7), counted from its last update (the label change): `story-waiting #N title status days`.
  local wd
  wd="$(cfg_get storyWaitDays "$path")"; [[ "$wd" =~ ^[0-9]+$ ]] || wd=7
  jqr -s -r --arg r "$repo" --argjson d "$wd" --argjson now "${STATUS_NOW:-0}" '
    ($now | if . == 0 then (now | floor) else . end) as $t0
    | .[] | ([.labels[] | ascii_downcase]) as $l
    | (if ($l | index(["status:tests-in-review"])) then "Tests In Review" elif ($l | index(["status:tests-approved"])) then "Tests Approved" else empty end) as $st
    | (($t0 - ((.updated_at // "1970-01-01T00:00:00Z") | sub("\\.[0-9]+"; "") | fromdateiso8601)) / 86400 | floor) as $days
    | select($days > $d)
    | "\($r)\tstory-waiting\t#\(.number)\t\(.title)\t\($st)\t\($days)d"' <<<"$issues"

  # Stuck tickets (optivem/claude-skills#717): how long each (not deferred) has been stuck, since its last `Stuck:` or
  # `Not refined:` comment (one comments read per stuck ticket; none found or unreadable: its last update), `over` past the
  # stuckFlagHours setting (default 4), and the command that moves it.
  local sh sn su stt ss
  sh="$(cfg_get stuckFlagHours "$path")"; [[ "$sh" =~ ^[0-9]+$ ]] || sh=4
  while IFS=$'\t' read -r sn su stt; do
    [ -n "$sn" ] || continue
    ss="$(ghs api --paginate "repos/$repo/issues/$sn/comments?per_page=100" \
      --jq '.[] | select((.body // "") | test("^\\s*(Stuck|Not refined):")) | .created_at' 2>/dev/null | tr -d '\r' | tail -n1)" || ss=""
    jqr -n -r --arg r "$repo" --argjson n "$sn" --arg t "$stt" --arg at "${ss:-$su}" --argjson h "$sh" --argjson now "${STATUS_NOW:-0}" '
      ($now | if . == 0 then (now | floor) else . end) as $t0
      | (if $at == "-" or $at == "" then 0 else ($t0 - ($at | sub("\\.[0-9]+"; "") | fromdateiso8601)) / 3600 end) as $age
      | "\($r)\tstuck\t#\($n)\t\($t)\t\($age | floor)h\t\(if $age > $h then "over" else "ok" end)\t/optivem:refine \($r)#\($n)"'
  done < <(jqr -s -r '.[] | ([.labels[] | ascii_downcase]) as $l | select(any($l[]; . == "stuck") and (any($l[]; IN("deferred", "parked")) | not))
    | "\(.number)\t\(.updated_at // "-")\t\(.title)"' <<<"$issues")
  fi

  # What blocks what (optivem/claude-skills#697): the open blocked-by links of every open issue the list says is blocked,
  # in one batched GraphQL query per repo (an alias per issue), derived on every read and never stored, so a ticket's
  # `blocked` line goes away by itself once its last blocker closes. GraphQL refused: one REST call per issue instead.
  # Per open blocker one line `<N> TAB <blocker ref> TAB <labels>,- TAB <status, or ? when not read yet>` (never an empty
  # field: read splits on tabs as whitespace).
  local n t b q gq links="" st br bn k w
  q="$(jqr -s -r '[.[] | select(.blocked_by > 0) | "i\(.number): issue(number: \(.number)) { blockedBy(first: 50) { nodes { number state repository { nameWithOwner } labels(first: 30) { nodes { name } } updatedAt } } }"] | join(" ")' <<<"$issues")"
  [ -n "$q" ] || return 0
  if gq="$(ghs api graphql -f query="query { repository(owner: \"${repo%%/*}\", name: \"${repo#*/}\") { $q } }" \
        --jq '.data.repository | to_entries[] | (.key | ltrimstr("i")) as $n | .value.blockedBy.nodes[]? | select(.state == "OPEN")
              | "\($n)\t\(.repository.nameWithOwner)#\(.number)\t\([.labels.nodes[]?.name, "-"] | join(","))\t?\t\(.updatedAt // "-")"' 2>/dev/null)"; then
    links="$(tr -d '\r' <<<"$gq")"
  else
    while IFS=$'\t' read -r n t; do
      [ -n "$n" ] || continue
      if b="$(ghs api --paginate "${status_api[@]}" "repos/$repo/issues/$n/dependencies/blocked_by" \
        --jq '.[] | select(.state == "open") | "\(.repository_url | sub(".*/repos/"; ""))#\(.number)\t\([.labels[]?.name, "-"] | join(","))\t\(.status.name // "?")\t\(.updated_at // "-")"' 2>/dev/null)"; then
        while IFS= read -r b; do [ -z "$b" ] || links+="$n"$'\t'"$b"$'\n'; done <<<"$(tr -d '\r' <<<"$b")"
      else links+="$n"$'\t'"error"$'\t'"-"$'\t'"?"$'\t'"-"$'\n'; fi
    done < <(jqr -s -r '.[] | select(.blocked_by > 0) | "\(.number)\t\(.title)"' <<<"$issues")
  fi
  # A blocker's status (optivem/claude-skills#743): this repo's from the open list; another repo read by this call, one REST
  # read; a repo outside them stays unknown (it is outside the scope: never a chain).
  local resolved="" u
  while IFS=$'\t' read -r n b k st u; do
    [ -n "$n" ] || continue
    br="${b%%#*}" bn="${b#*#}"
    if [ "$st" = "?" ] && [ "$b" != error ]; then
      st=""
      if [ "$br" = "$repo" ]; then st="$(jqr -s -r --argjson n "$bn" '[.[] | select(.number == $n) | .status // ""] | first // ""' <<<"$issues")"
      elif [[ ",$scope_repos," == *",$br,"* ]]; then
        st="$(ghs api "${status_api[@]}" "repos/$br/issues/$bn" --jq '.status.name // ""' 2>/dev/null | tr -d '\r')" || st=""
      fi
    fi
    if [ "${u:--}" = - ] && [ "$br" = "$repo" ]; then u="$(jqr -s -r --argjson n "$bn" '[.[] | select(.number == $n) | .updated_at // "-"] | first // "-"' <<<"$issues")"; fi
    resolved+="$n"$'\t'"$b"$'\t'"$k"$'\t'"${st:-}"$'\t'"${u:--}"$'\n'
  done <<<"$links"
  jqr -c 'select(.blocked_by > 0) | {n: .number, title}' <<<"$issues" >"$td/is.json" 2>"$td/is.err" || step_failed blocked "$td/is.err"
  jqr -s -c --arg r "$repo" 'map({key: "\($r)#\(.number)", value: {st: ((.status // "") | ascii_downcase), lb: (.labels | map(ascii_downcase)), up: (.updated_at // "-")}}) | from_entries' \
    <<<"$issues" >"$td/known.json" 2>"$td/known.err" || step_failed stuck-chain "$td/known.err"
  jqr -R -s -r --arg r "$repo" --arg sc "$scope_repos" --slurpfile is "$td/is.json" "$bk_defs"'
    ($sc | split(",") | map(select(. != ""))) as $scope
    | split("\n") | map(select(. != "") | split("\t") | {n: (.[0] | tonumber), ref: .[1], lb: ((.[2] // "") | ascii_downcase | split(",")),
        st: ((.[3] // "") | ascii_downcase), inscope: ((.[1] | sub("#.*"; "")) as $br | ($br == $r) or ($scope | index($br) != null))}) as $all
    | $is[] | .n as $n | .title as $t | [$all[] | select(.n == $n)] as $bs | select($bs | length > 0)
    | ($bs | map(.st | IN("todo", "ready", "in progress"))) as $rd
    | (if all($bs[]; {status: .st, labels: (.lb - ["-"]), outside: (.inscope | not)} | blocker_kind | blocks_kind | not) then "chain" else "blocked" end) as $k
    | (if all($rd[]; .) then "ready" else "unrefined" end) as $w
    | (if any($bs[]; .ref == "error") then "error" else ($bs | map(.ref) | join(",")) end) as $refs
    | "\($r)\tblocked\t#\($n)\t\($t)\t\($refs)\t\($k)\t\($w)"' <<<"$resolved" 2>"$td/blocked.err" || step_failed blocked "$td/blocked.err"
  ! $blocked_only || return 0

  # Stuck chains and cycles (optivem/claude-skills#745), from the same links: the graph is this repo's blocked tickets and
  # their blockers; a node is known from the open list (this repo) or from the link (labels, status, last update).
  local days; days="$(cfg_get triage.stuckChainDays "$path")"; [[ "$days" =~ ^[0-9]+$ ]] || days=14
  jqr -R -s -r --arg r "$repo" --argjson days "$days" --argjson now "${STATUS_NOW:-0}" \
    --slurpfile is "$td/is.json" --slurpfile knownf "$td/known.json" '
    ($knownf[0]) as $known
    | ($now | if . == 0 then (now | floor) else . end) as $t
    | split("\n") | map(select(. != "") | split("\t") | select(.[1] != "error")
        | {from: "\($r)#\(.[0])", ref: .[1], lb: ((.[2] // "") | ascii_downcase | split(",")), st: ((.[3] // "") | ascii_downcase), up: (.[4] // "-")}) as $all
    | (([$all[] | {key: .ref, value: {st, lb, up}}] | from_entries) + $known) as $node
    | (reduce $all[] as $e ({}; .[$e.from] += [$e.ref])) as $edges
    | def why($x): ($node[$x] // null) as $d
        | if $d == null then null
          elif any($d.lb[]; . == "deferred" or . == "parked") then "deferred"
          elif any($d.lb[]; . == "human") then "human"
          elif $d.st == "backlog" then "in Backlog" elif $d.st == "" or $d.st == "?" then "no status"
          elif $d.up != "-" and (($t - ($d.up | sub("\\.[0-9]+"; "") | fromdateiso8601)) / 86400) > $days
            then "no update for \((($t - ($d.up | sub("\\.[0-9]+"; "") | fromdateiso8601)) / 86400) | floor) days" else null end;
      def chain($x; $seen): if ($seen | index([$x])) != null or ($seen | length) > 30 then $seen
        else (($edges[$x] // [])[0]) as $nx | if $nx == null then $seen + [$x] else chain($nx; $seen + [$x]) end end;
      def cyc($x; $stack): if ($stack | index([$x])) != null then [$stack[($stack | index([$x])):]]
        elif ($stack | length) > 30 then [] else [($edges[$x] // [])[] as $y | cyc($y; $stack + [$x])[]] end;
      ([$edges | keys[] as $s | cyc($s; [])[] | (index([min])) as $i | .[$i:] + .[:$i]] | unique) as $cycles
      | ($cycles[] | "\($r)\tcycle\t\(. + [.[0]] | join(" -> "))"),
        ($is[] | .n as $n | .title as $tt | "\($r)#\($n)" as $me
         | first(($edges[$me] // [])[] as $b | chain($b; [$me]) | .[1:] as $c
             | ([$c[] | why(.) | select(. != null)] | first) as $w | select($w != null) | {root: ($c | last), why: $w})
         | "\($r)\tstuck-chain\t#\($n)\t\($tt)\t\(.root)\t\(.why)")' <<<"$resolved" 2>"$td/stuck.err" || step_failed stuck-chain "$td/stuck.err"
}

list="$(targets)" || { echo "optivem: could not resolve the repo(s) of '$dir'" >&2; exit 1; }
[ -n "$list" ] || { echo "optivem: no repo found for '$dir'" >&2; exit 1; }
# The repos are read in parallel (one background job each, 1-3 minutes per repo, mostly the pipelines), so a
# multi-repo read takes as long as the slowest repo, not the sum (optivem/home#51); the output keeps the list order.
first_repo="" out_dir="$(mktemp -d)" n=0
scope_repos="$(awk '{ print $1 }' <<<"$list" | paste -sd, -)"  # the repos read: a blocker outside them is never a chain
trap 'rm -rf "$out_dir"' EXIT
pids=()
[ "$(grep -c . <<<"$list")" -le 1 ] || gh_pace   # a larger batch: slowed down when the allowance is low (#1106)
while read -r repo path; do
  [ -n "${repo:-}" ] || continue
  [ -n "$first_repo" ] || first_repo="$repo"
  one "$repo" "$path" >"$out_dir/$n" </dev/null & pids+=("$!")
  n=$((n + 1))
done <<<"$list"
bad=0; for p in "${pids[@]}"; do wait "$p" || bad=1; done
# --stages: the table over all the repos read (optivem/claude-skills#1035), instead of the fact lines.
if $stages_only; then
  from="$since"; [ -n "$from" ] || from="$(date -u -d '7 days ago' +%Y-%m-%d 2>/dev/null || date -u -v-7d +%Y-%m-%d)"
  for ((i = 0; i < n; i++)); do cat "$out_dir/$i"; done | awk -F'\t' -v from="$from" '
    function row(s, who) { printf "| %s | %d | %s |\n", s, c[s], who; total += c[s] }
    function miss(r) { if (!(r in seen)) { seen[r] = 1; missed = missed (missed == "" ? "" : ", ") r } }
    $2 == "stage" && $3 != "error" { c[$3]++; next }
    $2 == "flow" && $3 != "error" { created += $3; closed += $4; next }
    $2 == "error" || $3 == "error" { print; miss($1) }
    END {
      print "| Stage | Open | Who moves it |"; print "|---|---|---|"
      row("can be refined", "you, with /optivem:refine")
      row("ready to code", "Claude, with /optivem:implement")
      row("in progress", "Claude, the run coding it")
      row("in review", "a deploy, a later step, a test or a PR review")
      row("blocked", "whoever moves its blocker, or its Not before date")
      row("human", "you, with /optivem:unblock")
      row("waiting on a decision or information", "you (/optivem:refine), or the reporter")
      row("deferred", "you, when you want it back")
      row("parent", "closes with its last sub-issue")
      if (c["other status"]) row("other status", "you: a status the plugin does not use")
      printf "| total | %d | |\n\n", total
      d = created - closed
      printf "Since %s: %d created, %d closed (%s)\n", from, created, closed, (d > 0 ? "grew by " d : (d < 0 ? "shrank by " (-d) : "no change"))
      if (missed != "") printf "Incomplete, not fully counted: %s\n", missed
    }' || { echo "optivem: status: the stages table failed" >&2; exit 1; }
  exit "$bad"
fi
for ((i = 0; i < n; i++)); do cat "$out_dir/$i"; done
# A repo whose report stopped on a failed step (its error line and stderr name the step): the script stops too (#830).
[ "$bad" -eq 0 ] || exit 1
! $blocked_only || exit 0

# The last implement run, in the tracking repo.
track="$(cfg_get homeRepo "$dir")"
[ "$track" = none ] && exit 0
[ -n "$track" ] || track="$first_repo"
# The open runs (one query), then the last run.
run_ticket_sh="${OPTIVEM_RUN_TICKET_SH:-$here/run-ticket.sh}"  # a stub in scripts/tests/status.test.sh
if runs="$(bash "$run_ticket_sh" -C "$dir" runs --repo "$track" 2>&1)"; then
  [ -z "$runs" ] || tr -d '\r' <<<"$runs" | awk -v t="$track" 'BEGIN { FS = OFS = "\t" } { if ($1 == "item") $1 = "run-item"; print t, $0 }'
else
  printf '%s\trun\terror\t%s\n' "$track" "$(tr -d '\r' <<<"$runs" | head -n1)"
fi
gh_t api -X GET search/issues -f q="repo:$track is:issue in:title \"Implement run\"" -f sort=created -f per_page=1 \
  --jq '.items[] | [.number, .state, ((.body // "") | [scan("(?m)^\\s*- \\[[ xX]\\]")] | length),
         ((.body // "") | [scan("(?m)^\\s*- \\[[xX]\\]")] | length), .title]
       | "#\(.[0])\t\(.[1])\t\(.[3])/\(.[2])\t\(.[4])"' 2>/dev/null \
  | while IFS= read -r l; do printf '%s\tlast-run\t%s\n' "$track" "$l"; done || true
