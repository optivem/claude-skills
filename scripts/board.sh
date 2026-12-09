#!/usr/bin/env bash
# Read and move items on a repo's board: the repo's first open linked GitHub project (org- or user-owned).
# Status names come from the plugin settings (config.sh `statuses.*`).
#
# Usage: board.sh [-C <clone-dir>] [-R <owner/repo>] <command> [args]
#   find                      print the board: number=, id=, owner=, title=, url=, then one status=<name> per Status option
#   list <status> [--json]    print the open issues (never `run` tickets, optivem/claude-skills#597) in that status, in board order: <item-id> <ref> <title>
#                             (<ref> is #N for the repo's own issues, owner/repo#N for others).
#                             --json: one JSON object per line (JSON Lines) with the fields of `priority.sh open-list`
#                             {number, title, priority, labels, assignees, created_at, updated_at, workable, not_before,
#                             author_association, outside} plus
#                             ref (owner/repo#N) and, on a board, item (the board item id); workable: unassigned and
#                             not labelled deferred, human or decision (a decision whose ## Decisions say "No longer a decision" is workable), and not opened by an outside account
#                             (author not OWNER, MEMBER or COLLABORATOR: untrusted, optivem/claude-skills#290); the text output stays the
#                             default for existing callers (optivem/claude-skills#180)
#   list intake [--json]      what triage may add to the queue (optivem/claude-skills#306): the Backlog items, items on the
#                             board with no Status, and the repo's open issues that are not on the board at all (item `-`,
#                             `item: null`); deferred, human and decision ones are `workable: false`. Label mode: the same
#                             as `list backlog`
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
#   source                    print where statuses live for this repo: labels (label mode, or would be once the repo
#                             has the status labels) or board (also when board steps are skipped)
#   labels                    print the status labels of label mode, one per line (no network)
#
# Label mode (the `statusSource` setting: labels, or auto when the repo has no reachable board and has the status
# labels): statuses are the issue labels `status: <role>` (status: ready, status: in-progress, ...; roles sharing a
# status name share the label of the last of them), for the roles set in `statuses.*`, over REST, with no token.
# list prints the open issues with that label by priority label (P0..P3, none = P2), then oldest:
# <owner/repo#N> #N <title>; backlog also lists those with no status label (unless it shares ready's label).
# move swaps the issue's `status: *` label (it must exist: priority.sh create); BOARD_DRY_RUN=1 prints the writes.
# position is a no-op there (no rank). In auto, an unreachable board (exit 5) in a clone with board-move.yml still
# counts as the board. With a board in use, labels are never written. find, create and dep-add are board-only.
# OPTIVEM_STATUS_SOURCE=board|labels|auto overrides the `statusSource` setting (the board-move workflow pins board).
#
# <status> is a role key from `statuses.*` (backlog, ready, inProgress, inReview, inAcceptance, inQa, done),
# which resolves to its configured name, or a literal Status name (e.g. Ready).
# <item> is a board item id (PVTI_...) or an issue: #N, N, owner/repo#N or an issue URL. An issue not yet on the
# board is added to it.
# -C picks the clone whose settings and GitHub repo are used (default: the current directory);
# -R overrides the GitHub repo.
#
# Exit codes: 0 ok, 1 error, 2 bad arguments, 3 the repo opted out (repoBoard: none), 4 the repo has no open board,
# 5 the board can't be reached from this session (GitHub GraphQL blocked, e.g. a cloud/phone session, or the repo
# isn't attached to it, and no board-move workflow could take the move): skip board steps. In label mode list, move
# and position don't exit 3 or 4 (5 only when the repo isn't attached to the session).
# create can't switch on the project's "Item closed -> Done" workflow (no API): do it at <url>/workflows.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '5,50p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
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
# --json (list only) may sit anywhere after the options; the inner board call gets it through $orig.
json=0 args=()
for a in "$@"; do if [ "$a" = --json ]; then json=1; else args+=("$a"); fi; done
set -- ${args[@]+"${args[@]}"}
[ $# -ge 1 ] || usage
cmd="$1"; shift
[ "$json" -eq 0 ] || [ "$cmd" = list ] || usage
case "$cmd:$#" in
  find:0|list:1|move:2|position:1|position:2|dep-add:1|source:0|labels:0) ;;
  create:0) usage ;;
  create:*) for s in "$@"; do [ -n "$s" ] || usage; done
            dup="$(printf '%s\n' "$@" | sort | uniq -d | paste -sd, -)"
            [ -z "$dup" ] || die "status names must be unique; repeated: $dup" ;;
  *) usage ;;
esac

cfg="$(bash "$here/config.sh" "$dir")"
if [ -z "$slug" ]; then
  slug="$(repo_of "$dir")" \
    || die "could not resolve the GitHub repo of '$dir' (run it in a clone, or pass -R owner/repo)"
fi
# --- label mode: statuses as `status: <role>` issue labels, over REST ---------
roles='["backlog","ready","inProgress","inReview","inAcceptance","inQa","done"]'
# The status labels of the roles that are set, one per line, in workflow order.
status_labels() {
  jqr --argjson r "$roles" '.statuses as $s | [$r[] | select($s[.] != null)] as $set
    | [$set[] as $k | [$set[] | select($s[.] == $s[$k])] | last | "status: " + gsub("(?<c>[A-Z])"; "-" + (.c | ascii_downcase))]
    | reduce .[] as $l ([]; if index([$l]) then . else . + [$l] end) | .[]' <<<"$cfg"
}
# Whether the repo has every status label (label names are case-insensitive on GitHub).
has_status_labels() { [ -z "$(missing_status_labels)" ]; }
# The status labels the repo lacks, comma-separated (empty: none; unreadable labels: reported, and every label counts as missing).
missing_status_labels() {
  local have l out=""
  have="$(ghs api --paginate "repos/$slug/labels?per_page=100" --jq '.[].name')" || { echo "(could not read the labels)"; return; }
  while IFS= read -r l; do grep -qixF "$l" <<<"$have" || out="${out:+$out, }$l"; done < <(status_labels)
  echo "$out"
}
# A role key or a status name -> its label.
label_of() {
  local arg="$1" name
  if jq -e --arg k "$arg" '.statuses | has($k)' <<<"$cfg" >/dev/null; then
    name="$(jqr --arg k "$arg" '.statuses[$k] // empty' <<<"$cfg")"
    [ -n "$name" ] || die "statuses.$arg is not set, so there is no '$arg' status; set it in ~/.claude/optivem.json or <repo>/.claude/optivem.json (/optivem:setup)"
  else
    name="$arg"
  fi
  jqr --argjson r "$roles" --arg n "$name" '.statuses as $s | [$r[] | select($s[.] == $n)] | last // empty
    | "status: " + gsub("(?<c>[A-Z])"; "-" + (.c | ascii_downcase))' <<<"$cfg" | grep . \
    || die "'$arg' is neither a status role nor a status name in statuses.* ($(jqr '[.statuses | to_entries[] | select(.value != null) | .key] | join(", ")' <<<"$cfg"))"
}
uri() { jqr -n --arg s "$1" '$s | @uri'; }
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
label_mode() {
  local label items repo num have l
  case "$cmd" in
    source) echo labels ;;
    list)
      [ "$1" != intake ] || set -- backlog  # `list intake` (optivem/claude-skills#306): label mode's backlog already is the intake
      label="$(label_of "$1")"
      # backlog (when it has its own label) also holds the open issues with no status label.
      intake=0
      [ "$label" != "$(label_of backlog)" ] || [ "$label" = "$(label_of ready)" ] || intake=1
      if [ "$intake" -eq 1 ]; then set -- -f state=open; else set -- -f state=open -f labels="$label"; fi
      items="$(ghs api -X GET --paginate "repos/$slug/issues" "$@" -f per_page=100 \
        --jq '.[] | select(.pull_request | not) | {number, title, body, created_at, updated_at, labels: [.labels[].name], author_association,
                assignees: [.assignees[].login], l: [.labels[].name | ascii_downcase],
                p: ([.labels[].name | ascii_upcase | select(test("^P[0-3]$"))] | sort | .[0] // "P2")}')" \
        || die "could not list the open issues of $slug labelled '$label'"
      [ -z "$items" ] || jqr -s --arg r "$slug" --arg w "$label" --argjson i "$intake" --argjson j "$json" "$nb_jq$outside_jq$nld_jq"'
        map(select((.l | index(["run"]) | not) and ((.l | index([$w | ascii_downcase])) or ($i == 1 and (.l | all(startswith("status: ") | not))))))
        | sort_by([.p, .created_at]) | .[]
        | if $j == 1 then (.author_association | outside) as $o | {number, title, priority: .p, labels, assignees, created_at, updated_at, ref: "\($r)#\(.number)",
            workable: (($o | not) and (.assignees | length) == 0 and (held(.labels; .body) | not)),
            not_before: (if $o then null else .body | not_before end), author_association: (.author_association // null), outside: $o} | tojson
          else "\($r)#\(.number) #\(.number) \(.title)" end' <<<"$items"
      ;;
    move)
      label="$(label_of "$2")"
      case "$1" in PVTI_*) die "'$1' is a board item id, but $slug uses status labels; pass the issue (#N, owner/repo#N)" ;; esac
      read -r repo num <<<"$(issue_of "$1")"
      have="$(ghs api "repos/$repo/issues/$num" --jq '.labels[].name')" || die "could not read issue $repo#$num"
      ghs api "repos/$repo/labels/$(uri "$label")" >/dev/null 2>&1 \
        || die "$repo has no '$label' label; create the status labels first (priority.sh create, a default)"
      if ! grep -qixF "$label" <<<"$have"; then
        if [ -n "${BOARD_DRY_RUN:-}" ]; then echo "dry run: gh api -X POST repos/$repo/issues/$num/labels -f labels[]=$label"
        else ghs api -X POST "repos/$repo/issues/$num/labels" -f "labels[]=$label" >/dev/null || die "could not label $repo#$num '$label'"; fi
      fi
      while IFS= read -r l; do
        [ -n "$l" ] || continue
        if [ -n "${BOARD_DRY_RUN:-}" ]; then echo "dry run: gh api -X DELETE repos/$repo/issues/$num/labels/$(uri "$l")"
        else ghs api -X DELETE "repos/$repo/issues/$num/labels/$(uri "$l")" >/dev/null || die "could not remove label '$l' from $repo#$num"; fi
      done < <(grep -i '^status: ' <<<"$have" | grep -vixF "$label" || true)
      echo "$repo#$num $label"
      ;;
    position) echo "optivem: $slug uses status labels: no rank to set (order is priority label, then oldest)" >&2 ;;
  esac
  exit 0
}

# Pick the status source for list, move, position and source: the board (as below) or label mode.
if [ "$cmd" = labels ]; then status_labels; exit 0; fi
case "$cmd" in
  list|move|position|source)
    if [ -z "${BOARD_INNER:-}" ]; then
      src="${OPTIVEM_STATUS_SOURCE:-$(jqr '.statusSource // "auto"' <<<"$cfg")}"
      case "$src" in auto|board|labels) ;; *) die "OPTIVEM_STATUS_SOURCE must be auto, board or labels, not '$src'" ;; esac
      [ "$src" != labels ] || label_mode "$@"
      errs="$(mktemp)"; rc=0
      if [ "$cmd" = source ]; then
        BOARD_INNER=1 bash "${BASH_SOURCE[0]}" "${orig[@]:0:${#orig[@]}-1}" find >/dev/null 2>"$errs" || rc=$?
      else
        out="$(BOARD_INNER=1 bash "${BASH_SOURCE[0]}" "${orig[@]}" 2>"$errs")" || rc=$?
      fi
      # auto: no board (opted out or none) or an unreachable one not known to exist -> label mode, once the repo
      # has the status labels (source: whether or not it has them).
      if [ "$src" = auto ] && { [ "$rc" -eq 3 ] || [ "$rc" -eq 4 ] \
          || { [ "$rc" -eq 5 ] && [ ! -f "$dir/.github/workflows/board-move.yml" ]; }; }; then
        if [ "$cmd" = source ]; then rm -f "$errs"; label_mode "$@"; fi
        lack="$(missing_status_labels)"
        if [ -z "$lack" ]; then rm -f "$errs"; label_mode "$@"; fi
        echo "optivem: $slug lacks the status label(s) $lack, so label mode is off; priority.sh create adds them (optivem/claude-skills#298)" >>"$errs"
      fi
      if [ "$cmd" = source ]; then rm -f "$errs"; echo board; exit 0; fi
      cat "$errs" >&2; rm -f "$errs"
      [ -z "$out" ] || echo "$out"
      [ "$rc" -eq 5 ] && [ "$cmd" = move ] || exit "$rc"
      # move from a session that can't reach the board: queue the board-move workflow instead (issues only).
      [ -z "${BOARD_NO_DISPATCH:-}" ] || exit 5
      wf=board-move.yml
      case "$1" in PVTI_*) exit 5 ;; esac
      [ -f "$dir/.github/workflows/$wf" ] || exit 5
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
    ;;
esac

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
    # `list intake`: what triage may add to the queue (optivem/claude-skills#306): Backlog, items on the board with
    # no Status, and the repo's open issues that are not on the board at all (off-board ones print `-` as the item).
    intake=0; onboard="$(mktemp)"
    if [ "$1" = intake ]; then intake=1; set -- backlog; fi
    resolve_status "$1"
    after=""
    # The body only for --json (its not_before field).
    body=""; [ "$json" -eq 0 ] || body=body
    while :; do
      page="$(gql -f id="$board_id" ${after:+-f after="$after"} -f query='
query($id:ID!,$after:String){node(id:$id){... on ProjectV2{items(first:100,after:$after,orderBy:{field:POSITION,direction:ASC}){
  pageInfo{hasNextPage endCursor}
  nodes{id fieldValueByName(name:"Status"){... on ProjectV2ItemFieldSingleSelectValue{name}}
    content{... on Issue{number title '"$body"' authorAssociation state createdAt updatedAt repository{nameWithOwner}
      labels(first:50){nodes{name}} assignees(first:20){nodes{login}}}}}}}}}')" \
        || die "could not read the items of $board_name"
      [ "$intake" -eq 0 ] || jqr --arg r "$slug" '.data.node.items.nodes[] | select(.content.repository.nameWithOwner == $r) | .content.number' <<<"$page" >>"$onboard"
      jqr --arg s "$status_name" --arg r "$slug" --argjson j "$json" --argjson i "$intake" "$nb_jq$outside_jq$nld_jq"'.data.node.items.nodes[]
        | select((.fieldValueByName.name == $s or ($i == 1 and .fieldValueByName == null)) and .content.state == "OPEN" and ([(.content.labels.nodes // [])[].name | ascii_downcase] | index(["run"]) | not))
        | if $j == 1 then .content as $c | [$c.labels.nodes[].name] as $l | [$c.assignees.nodes[].login] as $a
            | ($c.authorAssociation | outside) as $o | {number: $c.number, title: $c.title,
               priority: ([$l[] | ascii_upcase | select(test("^P[0-3]$"))] | sort | .[0] // "P2"),
               labels: $l, assignees: $a, created_at: $c.createdAt, updated_at: $c.updatedAt,
               ref: "\($c.repository.nameWithOwner)#\($c.number)", item: .id,
               workable: (($o | not) and ($a | length) == 0 and (held($l; $c.body) | not)),
               not_before: (if $o then null else $c.body | not_before end), author_association: ($c.authorAssociation // null), outside: $o} | tojson
          else "\(.id) \(if .content.repository.nameWithOwner == $r then "" else .content.repository.nameWithOwner end)#\(.content.number) \(.content.title)" end' <<<"$page"
      [ "$(jqr '.data.node.items.pageInfo.hasNextPage' <<<"$page")" = true ] || break
      after="$(jqr '.data.node.items.pageInfo.endCursor' <<<"$page")"
    done
    if [ "$intake" -eq 1 ]; then
      items="$(ghs api -X GET --paginate "repos/$slug/issues" -f state=open -f per_page=100         --jq '.[] | select(.pull_request | not) | {number, title, body, created_at, updated_at, labels: [.labels[].name], author_association,
                assignees: [.assignees[].login]}')" || die "could not list the open issues of $slug"
      [ -z "$items" ] || jqr -s --arg r "$slug" --argjson j "$json" --rawfile on "$onboard" "$nb_jq$outside_jq$nld_jq"'
        ($on | split("
") | map(select(. != "") | tonumber)) as $on
        | map(select((.labels | map(ascii_downcase) | index(["run"]) | not) and (.number as $n | $on | index($n) | not))) | .[] | . as $c | .labels as $l | .assignees as $a
        | if $j == 1 then ($c.author_association | outside) as $o | {number: $c.number, title: $c.title,
             priority: ([$l[] | ascii_upcase | select(test("^P[0-3]$"))] | sort | .[0] // "P2"),
             labels: $l, assignees: $a, created_at: $c.created_at, updated_at: $c.updated_at,
             ref: "\($r)#\($c.number)", item: null,
             workable: (($o | not) and ($a | length) == 0 and (held($l; $c.body) | not)),
             not_before: (if $o then null else $c.body | not_before end), author_association: ($c.author_association // null), outside: $o} | tojson
          else "- #\($c.number) \($c.title)" end' <<<"$items"
    fi
    rm -f "$onboard"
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
