#!/usr/bin/env bash
# Read and set a ticket's status: GitHub's native issue status (optivem/claude-skills#259), over REST, no project and
# no token scope beyond `repo`. The flow is fixed: Backlog -> Todo -> In progress -> In review -> Done.
#
# Usage: board.sh [-C <clone-dir>] [-R <owner/repo>] <command> [args]
#   list <status> [--json]    print the open issues (never `run` tickets, optivem/claude-skills#597) in that status, by
#                             priority label (P0..P3, none = P2), then oldest: <owner/repo#N> #N <title>.
#                             --json: one JSON object per line (JSON Lines) with the fields of `priority.sh open-list`
#                             {number, title, priority, labels, assignees, created_at, updated_at, workable, not_before,
#                             author_association, outside, status} plus ref (owner/repo#N); workable: unassigned and
#                             not labelled deferred, human or decision (a decision whose ## Decisions say "No longer a
#                             decision" is workable), and not opened by an outside account (author not OWNER, MEMBER or
#                             COLLABORATOR: untrusted, optivem/claude-skills#290)
#   list intake [--json]      what triage may add to the queue (optivem/claude-skills#306): the Backlog issues plus the
#                             open issues with no status yet; deferred, human and decision ones are `workable: false`
#   move <issue> <status>     set the issue's status (PATCH status); BOARD_DRY_RUN=1 prints the request instead
#   get <issue>               print the issue's status name (empty line: none set)
#   position <issue> [after]  a no-op (statuses have no rank: the order is priority label, then oldest); exit 0
#   dep-add <issue>           add an issue to the dependency board (the `dependencyBoard` setting: a project number
#                             under the repo's owner), with no Status; exit 4 when dependencyBoard is not set
#
# <status> is a role key or a native status name (any case): backlog = Backlog, ready = Todo (refined and selected for
# development), inProgress = In progress, inReview = In review, done = Done.
# <issue> is #N, N, owner/repo#N or an issue URL.
# -C picks the clone whose settings and GitHub repo are used (default: the current directory); -R overrides the repo.
# Statuses are read from `.status.name` of the REST issue (the `status` filter of the issues list is ignored by the
# API) and written with `status` on PATCH, both with the header X-GitHub-Api-Version: 2026-03-10.
#
# Exit codes: 0 ok, 1 error, 2 bad arguments, 4 (dep-add) no dependency board set, 5 the repo isn't attached to this
# session (cloud session; dep-add: GraphQL blocked).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '5,26p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"

dir=. slug=
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    -R) [ -n "${2:-}" ] || usage; slug="$2"; shift 2 ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) break ;;
  esac
done
# --json (list only) may sit anywhere after the options.
json=0 args=()
for a in "$@"; do if [ "$a" = --json ]; then json=1; else args+=("$a"); fi; done
set -- ${args[@]+"${args[@]}"}
[ $# -ge 1 ] || usage
cmd="$1"; shift
[ "$json" -eq 0 ] || [ "$cmd" = list ] || usage
case "$cmd:$#" in
  list:1|move:2|get:1|position:1|position:2|dep-add:1) ;;
  *) usage ;;
esac

if [ -z "$slug" ]; then
  slug="$(repo_of "$dir")" \
    || die "could not resolve the GitHub repo of '$dir' (run it in a clone, or pass -R owner/repo)"
fi

# A role key or a native status name -> the native status name.
status_of() {
  native_status "$1" || die "'$1' is not a status: use a role (backlog, ready, inProgress, inReview, done) or a native status ($native_names)"
}
# An issue ref (#N, N, owner/repo#N or issue URL) -> "owner/repo N".
issue_of() {
  local arg="$1" repo num
  case "$arg" in
    https://github.com/*/issues/*) repo="$(sed -E 's#^https://github\.com/([^/]+/[^/]+)/issues/.*#\1#' <<<"$arg")"; num="${arg##*/issues/}"; num="${num%%[/?#]*}" ;;
    */*#*) repo="${arg%%#*}"; num="${arg#*#}" ;;
    \#*) repo="$slug"; num="${arg#\#}" ;;
    *) repo="$slug"; num="$arg" ;;
  esac
  [[ "$num" =~ ^[0-9]+$ ]] || die "'$arg' is not an issue (#N, owner/repo#N, issue URL)"
  echo "$repo $num"
}

case "$cmd" in
  list)
    intake=0
    if [ "$1" = intake ]; then intake=1; name=Backlog; else name="$(status_of "$1")"; fi
    items="$(ghs api "${status_api[@]}" -X GET --paginate "repos/$slug/issues" -f state=open -f per_page=100 \
      --jq '.[] | select(.pull_request | not) | {number, title, body, created_at, updated_at, labels: [.labels[].name], author_association,
              assignees: [.assignees[].login], status: (.status.name // null),
              p: ([.labels[].name | ascii_upcase | select(test("^P[0-3]$"))] | sort | .[0] // "P2")}')" \
      || die "could not list the open issues of $slug"
    [ -z "$items" ] || jqr -s --arg r "$slug" --arg s "$name" --argjson i "$intake" --argjson j "$json" "$nb_jq$outside_jq$nld_jq"'
      map(select(([.labels[] | ascii_downcase] | index(["run"]) | not)
        and (((.status // "") | ascii_downcase) == ($s | ascii_downcase) or ($i == 1 and .status == null))))
      | sort_by([.p, .created_at]) | .[]
      | if $j == 1 then (.author_association | outside) as $o | {number, title, priority: .p, labels, assignees, created_at, updated_at, ref: "\($r)#\(.number)",
          status, workable: (($o | not) and (.assignees | length) == 0 and (held(.labels; .body) | not)),
          not_before: (if $o then null else .body | not_before end), author_association: (.author_association // null), outside: $o} | tojson
        else "\($r)#\(.number) #\(.number) \(.title)" end' <<<"$items"
    ;;
  move)
    name="$(status_of "$2")"
    read -r repo num <<<"$(issue_of "$1")"
    if [ -n "${BOARD_DRY_RUN:-}" ]; then
      echo "dry run: gh api -H X-GitHub-Api-Version: 2026-03-10 -X PATCH repos/$repo/issues/$num -f status=$name"
    else
      ghs api "${status_api[@]}" -X PATCH "repos/$repo/issues/$num" -f status="$name" >/dev/null \
        || die "could not set the status of $repo#$num to '$name'"
    fi
    echo "$repo#$num $name"
    ;;
  get)
    read -r repo num <<<"$(issue_of "$1")"
    ghs api "${status_api[@]}" "repos/$repo/issues/$num" --jq '.status.name // ""' || die "could not read issue $repo#$num"
    ;;
  position)
    echo "optivem: native statuses have no rank (the order is priority label, then oldest); nothing to do" >&2
    ;;
  dep-add)
    case "$1" in PVTI_*) die "dep-add takes an issue (#N, owner/repo#N, issue URL), not a board item id" ;; esac
    cfg="$(bash "$here/config.sh" "$dir")"
    number="$(jqr '.dependencyBoard // empty' <<<"$cfg")"
    if [ -z "$number" ]; then
      echo "optivem: the dependencyBoard setting is not set, so there is no dependency board; skip this step" >&2
      exit 4
    fi
    blocked_msg="the dependency board can't be reached from this session (GitHub GraphQL is blocked); skipping it"
    owner="${slug%%/*}"
    board="$(ghs api graphql -f owner="$owner" -F number="$number" -f query='
query($owner:String!,$number:Int!){repositoryOwner(login:$owner){
  ... on Organization{projectV2(number:$number){id number title closed}}
  ... on User{projectV2(number:$number){id number title closed}}}}' --jq '.data.repositoryOwner.projectV2 // empty')" \
      || die "could not read project #$number of $owner (dependencyBoard; check 'gh auth status' has the project scope)"
    [ -n "$board" ] || die "$owner has no project #$number; fix dependencyBoard (/optivem:setup)"
    read -r repo num <<<"$(issue_of "$1")"
    node="$(ghs api "repos/$repo/issues/$num" --jq .node_id)" || die "could not read issue $repo#$num"
    item="$(ghs api graphql -f project="$(jqr '.id' <<<"$board")" -f content="$node" --jq '.data.addProjectV2ItemById.item.id' -f query='
mutation($project:ID!,$content:ID!){addProjectV2ItemById(input:{projectId:$project,contentId:$content}){item{id}}}')" \
      || die "could not add $repo#$num to the dependency board #$number"
    echo "$item dependency board #$number ($(jqr '.title' <<<"$board"))"
    ;;
esac
