#!/usr/bin/env bash
# Read and move items on a repo's board: the repo's first open linked GitHub project (org- or user-owned).
# Status names come from the plugin settings (config.sh `statuses.*`).
#
# Usage: board.sh [-C <clone-dir>] [-R <owner/repo>] <command> [args]
#   find                      print the board: number=, id=, owner=, title=, url=, then one status=<name> per Status option
#   list <status>             print the open issues in that status, in board order: <item-id> <ref> <title>
#                             (<ref> is #N for the repo's own issues, owner/repo#N for others)
#   move <item> <status>      set the item's Status. When the board can't be reached (exit 5) and the clone has
#                             .github/workflows/board-move.yml, dispatches that workflow instead (REST) for an issue
#                             <item>, prints "move queued: <run list url>" and exits 0. BOARD_DRY_RUN=1 prints the
#                             dispatch request instead of sending it
#   position <item> [after]   put the item right after another item; no [after] = top of the board
#   create <status>...        create the repo board: a project titled after the repo, under its owner, with Status
#                             options set to exactly these names in this order, linked to the repo; prints as find.
#                             Fails if the repo already has an open linked project
#   dep-add <item>            add an issue to the dependency board (the `dependencyBoard` setting: a project number
#                             under the repo's owner), with no Status. Ignores repoBoard; exit 4 when dependencyBoard
#                             is not set
#
# <status> is a role key from `statuses.*` (backlog, selected, ready, inProgress, inReview, inAcceptance, inQa, done),
# which resolves to its configured name, or a literal Status name (e.g. Ready).
# <item> is a board item id (PVTI_...) or an issue: #N, N, owner/repo#N or an issue URL. An issue not yet on the
# board is added to it.
# -C picks the clone whose settings and GitHub repo are used (default: the current directory);
# -R overrides the GitHub repo.
#
# Exit codes: 0 ok, 1 error, 2 bad arguments, 3 the repo opted out (repoBoard: none), 4 the repo has no open board,
# 5 the board can't be reached from this session (GitHub GraphQL blocked, e.g. a cloud/phone session, or the repo
# isn't attached to it, and no board-move workflow could take the move): skip board steps.
# create can't switch on the project's "Item closed -> Done" workflow (no API): do it at <url>/workflows.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '5,32p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
blocked_msg="the board can't be reached from this session (GitHub GraphQL is blocked, e.g. a cloud/phone session); skipping board steps"
. "$here/lib.sh"
gql() { ghs api graphql "$@"; }

orig=("$@")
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
[ $# -ge 1 ] || usage
cmd="$1"; shift
case "$cmd:$#" in
  find:0|list:1|move:2|position:1|position:2|dep-add:1) ;;
  create:0) usage ;;
  create:*) for s in "$@"; do [ -n "$s" ] || usage; done
            dup="$(printf '%s\n' "$@" | sort | uniq -d | paste -sd, -)"
            [ -z "$dup" ] || die "status names must be unique; repeated: $dup" ;;
  *) usage ;;
esac

# move from a session that can't reach the board: queue the board-move workflow instead (issues only).
if [ "$cmd" = move ] && [ -z "${BOARD_NO_DISPATCH:-}" ]; then
  rc=0; BOARD_NO_DISPATCH=1 bash "${BASH_SOURCE[0]}" "${orig[@]}" || rc=$?
  [ "$rc" -eq 5 ] || exit "$rc"
  wf=board-move.yml
  case "$1" in PVTI_*) exit 5 ;; esac
  [ -f "$dir/.github/workflows/$wf" ] || exit 5
  [ -n "$slug" ] || slug="$(repo_of "$dir")" || exit 5
  ref="$(git -C "$dir" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##')" || ref=""
  [ -n "$ref" ] || [ -n "${BOARD_DRY_RUN:-}" ] || ref="$(ghs api "repos/$slug" --jq .default_branch)" || exit 5
  ref="${ref:-main}"
  if [ -n "${BOARD_DRY_RUN:-}" ]; then
    echo "dry run: gh api -X POST repos/$slug/actions/workflows/$wf/dispatches -f ref=$ref -f inputs[issue]=$1 -f inputs[status]=$2"
  else
    ghs api -X POST "repos/$slug/actions/workflows/$wf/dispatches" -f ref="$ref" -f "inputs[issue]=$1" -f "inputs[status]=$2" >/dev/null \
      || die "could not dispatch $wf on $slug"
  fi
  echo "move queued: https://github.com/$slug/actions/workflows/$wf"
  exit 0
fi

cfg="$(bash "$here/config.sh" "$dir")"
if [ -z "$slug" ]; then
  slug="$(repo_of "$dir")" \
    || die "could not resolve the GitHub repo of '$dir' (run it in a clone, or pass -R owner/repo)"
fi
# --- the dependency board (owner-level, independent of the repo board) ---------
read_dep_board() {
  local number owner data
  number="$(jqr '.dependencyBoard // empty' <<<"$cfg")"
  if [ -z "$number" ]; then
    echo "optivem: the dependencyBoard setting is not set, so there is no dependency board; skip this step" >&2
    exit 4
  fi
  owner="${slug%%/*}"
  data="$(gql -f owner="$owner" -F number="$number" -f query='
query($owner:String!,$number:Int!){repositoryOwner(login:$owner){
  ... on Organization{projectV2(number:$number){id number title closed}}
  ... on User{projectV2(number:$number){id number title closed}}}}')" \
    || die "could not read project #$number of $owner (dependencyBoard; check it exists and 'gh auth status' has the project scope: gh auth refresh -s project)"
  board="$(jq -c '.data.repositoryOwner.projectV2 // empty' <<<"$data" | tr -d '\r')"
  [ -n "$board" ] || die "$owner has no project #$number; fix dependencyBoard in ~/.claude/optivem.json or <repo>/.claude/optivem.json (/optivem:setup)"
  [ "$(jqr '.closed' <<<"$board")" != true ] || die "the dependency board, project #$number of $owner, is closed; reopen it or fix dependencyBoard"
  board_id="$(jqr '.id' <<<"$board")"
  board_name="dependency board #$number ($(jqr '.title' <<<"$board"))"
}

if [ "$(jqr '.repoBoard // "auto"' <<<"$cfg")" = none ] && [ "$cmd" != dep-add ]; then
  echo "optivem: $slug opted out of the board workflow (repoBoard: none); skip every board step" >&2
  exit 3
fi

# --- the board -------------------------------------------------------------
read_board() {
  boards="$(gql -f owner="${slug%%/*}" -f name="${slug#*/}" -f query='
query($owner:String!,$name:String!){repository(owner:$owner,name:$name){projectsV2(first:20){nodes{
  id number title url closed owner{... on Organization{login} ... on User{login}}
  field(name:"Status"){... on ProjectV2SingleSelectField{id options{id name}}}}}}}')" \
    || die "could not read the projects of $slug (check 'gh auth status' has the project scope: gh auth refresh -s project)"
  board="$(jq -c '[.data.repository.projectsV2.nodes[] | select(.closed | not)][0] // empty' <<<"$boards" | tr -d '\r')"
}

# Create the repo board with the given Status options, linked to the repo.
create_board() {
  local owner_id repo_id project url field
  owner_id="$(ghs api "users/${slug%%/*}" --jq .node_id)" || die "could not read the owner of $slug"
  repo_id="$(ghs api "repos/$slug" --jq .node_id)" || die "could not read $slug"
  project="$(gql -f owner="$owner_id" -f title="${slug#*/}" -f repo="$repo_id" -f query='
mutation($owner:ID!,$title:String!,$repo:ID!){createProjectV2(input:{ownerId:$owner,title:$title,repositoryId:$repo}){projectV2{
  url field(name:"Status"){... on ProjectV2SingleSelectField{id}}}}}')" \
    || die "could not create a project for $slug (check 'gh auth status' has the project scope: gh auth refresh -s project, and that you may create projects under ${slug%%/*})"
  url="$(jqr '.data.createProjectV2.projectV2.url' <<<"$project")"
  field="$(jqr '.data.createProjectV2.projectV2.field.id // empty' <<<"$project")"
  [ -n "$field" ] || die "created $url, but it has no Status field; add a single-select Status field with: $* ($url/settings)"
  jq -n --arg f "$field" '{query: "mutation($f:ID!,$o:[ProjectV2SingleSelectFieldOptionInput!]){updateProjectV2Field(input:{fieldId:$f,singleSelectOptions:$o}){projectV2Field{... on ProjectV2SingleSelectField{id}}}}",
    variables: {f: $f, o: ($ARGS.positional | map({name: ., description: "",
      color: ({"Backlog":"GRAY","Selected":"PURPLE","Ready":"BLUE","In Progress":"YELLOW","In Review":"ORANGE","In Acceptance":"PINK","In QA":"RED","Done":"GREEN"}[.] // "GRAY")}))}}' \
    --args "$@" | gql --input - >/dev/null \
    || die "created $url, but could not set its Status options; set them by hand to: $* ($url/settings)"
}

# Resolve an item id or an issue ref to a board item id, adding the issue to the board if needed.
resolve_item() {
  local arg="$1" repo num node
  case "$arg" in
    PVTI_*) echo "$arg"; return ;;
    https://github.com/*/issues/*) repo="$(sed -E 's#^https://github\.com/([^/]+/[^/]+)/issues/.*#\1#' <<<"$arg")"; num="${arg##*/issues/}"; num="${num%%[/?#]*}" ;;
    */*#*) repo="${arg%%#*}"; num="${arg#*#}" ;;
    \#*) repo="$slug"; num="${arg#\#}" ;;
    *) repo="$slug"; num="$arg" ;;
  esac
  [[ "$num" =~ ^[0-9]+$ ]] || die "'$arg' is not a board item id (PVTI_...) or an issue (#N, owner/repo#N, issue URL)"
  node="$(ghs api "repos/$repo/issues/$num" --jq .node_id)" || die "could not read issue $repo#$num"
  gql -f project="$board_id" -f content="$node" --jq '.data.addProjectV2ItemById.item.id' -f query='
mutation($project:ID!,$content:ID!){addProjectV2ItemById(input:{projectId:$project,contentId:$content}){item{id}}}' \
    || die "could not add $repo#$num to $board_name"
}

if [ "$cmd" = dep-add ]; then
  case "$1" in PVTI_*) die "dep-add takes an issue (#N, owner/repo#N, issue URL), not a board item id" ;; esac
  read_dep_board
  item="$(resolve_item "$1")"
  echo "$item $board_name"
  exit 0
fi

read_board
if [ "$cmd" = create ]; then
  [ -z "$board" ] || die "$slug already has an open linked project, $(jqr '"board #\(.number) (\(.title)) \(.url)"' <<<"$board"); use it (board.sh find), or close or unlink it first"
  create_board "$@"
  read_board
  [ -n "$board" ] || die "created the project, but it is not linked to $slug; link it with: gh project link <number> --owner ${slug%%/*} --repo $slug"
fi
if [ -z "$board" ]; then
  echo "optivem: $slug has no open linked project, so there is no repo board; skip every board step (board.sh create makes one)" >&2
  exit 4
fi
board_id="$(jqr '.id' <<<"$board")"
board_no="$(jqr '.number' <<<"$board")"
board_name="board #$board_no ($(jqr '.title' <<<"$board"))"
field_id="$(jqr '.field.id // empty' <<<"$board")"
[ -n "$field_id" ] || die "$board_name has no single-select Status field; add one, or set repoBoard to \"none\" for $slug"

# Resolve a role key or a Status name to the option id; sets status_name and status_opt.
resolve_status() {
  local arg="$1" key="" options
  if jq -e --arg k "$arg" '.statuses | has($k)' <<<"$cfg" >/dev/null; then
    key="$arg"
    status_name="$(jqr --arg k "$key" '.statuses[$k] // empty' <<<"$cfg")"
    [ -n "$status_name" ] || die "statuses.$key is not set, so there is no '$key' status; set it in ~/.claude/optivem.json or <repo>/.claude/optivem.json (/optivem:setup)"
  else
    status_name="$arg"
    key="$(jqr --arg n "$arg" '[.statuses | to_entries[] | select(.value == $n) | .key][0] // empty' <<<"$cfg")"
  fi
  status_opt="$(jqr --arg n "$status_name" '[.field.options[] | select(.name == $n) | .id][0] // empty' <<<"$board")"
  [ -z "$status_opt" ] || return 0
  options="$(jqr '[.field.options[].name] | join(", ")' <<<"$board")"
  if [ -n "$key" ]; then
    die "status '$status_name' (statuses.$key) is not an option of the Status field on $board_name. Options: $options. Fix statuses.$key in ~/.claude/optivem.json or <repo>/.claude/optivem.json (/optivem:setup), or add the status to the board"
  fi
  die "'$status_name' is neither a status role ($(jqr '.statuses | keys_unsorted | join(", ")' <<<"$cfg")) nor an option of the Status field on $board_name. Options: $options"
}


case "$cmd" in
  find|create)
    jqr '"number=\(.number)", "id=\(.id)", "owner=\(.owner.login)", "title=\(.title)", "url=\(.url)", (.field.options[] | "status=\(.name)")' <<<"$board"
    ;;
  list)
    resolve_status "$1"
    after=""
    while :; do
      page="$(gql -f id="$board_id" ${after:+-f after="$after"} -f query='
query($id:ID!,$after:String){node(id:$id){... on ProjectV2{items(first:100,after:$after,orderBy:{field:POSITION,direction:ASC}){
  pageInfo{hasNextPage endCursor}
  nodes{id fieldValueByName(name:"Status"){... on ProjectV2ItemFieldSingleSelectValue{name}}
    content{... on Issue{number title state repository{nameWithOwner}}}}}}}}')" \
        || die "could not read the items of $board_name"
      jqr --arg s "$status_name" --arg r "$slug" '.data.node.items.nodes[]
        | select(.fieldValueByName.name == $s and .content.state == "OPEN")
        | "\(.id) \(if .content.repository.nameWithOwner == $r then "" else .content.repository.nameWithOwner end)#\(.content.number) \(.content.title)"' <<<"$page"
      [ "$(jqr '.data.node.items.pageInfo.hasNextPage' <<<"$page")" = true ] || break
      after="$(jqr '.data.node.items.pageInfo.endCursor' <<<"$page")"
    done
    ;;
  move)
    resolve_status "$2"
    item="$(resolve_item "$1")"
    gql -f project="$board_id" -f item="$item" -f field="$field_id" -f option="$status_opt" -f query='
mutation($project:ID!,$item:ID!,$field:ID!,$option:String!){updateProjectV2ItemFieldValue(input:{projectId:$project,itemId:$item,fieldId:$field,value:{singleSelectOptionId:$option}}){projectV2Item{id}}}' >/dev/null \
      || die "could not set $1 to '$status_name' on $board_name"
    echo "$item $status_name"
    ;;
  position)
    item="$(resolve_item "$1")"
    prev=""
    [ $# -lt 2 ] || prev="$(resolve_item "$2")"
    gql -f project="$board_id" -f item="$item" ${prev:+-f after="$prev"} -f query='
mutation($project:ID!,$item:ID!,$after:ID){updateProjectV2ItemPosition(input:{projectId:$project,itemId:$item,afterId:$after}){clientMutationId}}' >/dev/null \
      || die "could not reorder $1 on $board_name; ask the user to drag the item instead"
    echo "$item after ${prev:-top}"
    ;;
esac
