#!/usr/bin/env bash
# Read and set a ticket's status: GitHub's native issue status (optivem/claude-skills#259), over REST, no project and
# no token scope beyond `repo`. The flow is fixed: Backlog -> Todo -> In progress -> In review -> Done.
#
# Usage: board.sh [-C <clone-dir>] [-R <owner/repo>] <command> [args]
#   list <status> [--json]    print the open issues (never `run` tickets, optivem/claude-skills#597) in that status, by
#                             priority label (P0..P3, none = P2), then oldest: <owner/repo#N> #N <title>; the in-flight
#                             epic first (optivem/claude-skills#805): the places the epics' sub-issues take in that order
#                             go to the in-flight epic's sub-issues first, then the other epics'; a ticket outside any
#                             epic keeps its place. The in-flight epic: the open `epic` issue with an open sub-issue (of
#                             this repo) In progress or In review, the highest priority, then oldest, when several; its
#                             sub-issues are read with expand-parent.sh (recursively; unreadable: no epic order).
#                             --json: one JSON object per line (JSON Lines) with the fields of `priority.sh open-list`
#                             {number, title, priority, labels, assignees, created_at, updated_at, workable, not_before,
#                             author_association, outside, status} plus ref (owner/repo#N); workable: unassigned and
#                             not labelled deferred, human, epic or decision (a decision whose ## Decisions say "No longer a
#                             decision" is workable), and not opened by an outside account (author not OWNER, MEMBER or
#                             COLLABORATOR: untrusted, optivem/claude-skills#290), and not a parent: open_sub_issues
#                             (the open sub-issue count) is 0, else `parent: true` (optivem/claude-skills#708: a parent
#                             follows its children, never worked itself), epic (the epic it is a sub-issue of, or
#                             null), in_flight (a sub-issue of the in-flight epic) and order (its 1-based place)
#   list intake [--json]      what triage may add to the queue (optivem/claude-skills#306): the Backlog issues plus the
#                             open issues with no status yet; deferred, human, epic and decision ones are `workable: false`
#                             (a parent keeps its workable value here: next-refine.sh skips it with its reason)
#   move <issue> <status>     set the issue's status (PATCH status); BOARD_DRY_RUN=1 prints the request instead.
#                             A sub-issue moved to inProgress moves its open parent too, when the parent is in Backlog,
#                             Todo or no status (optivem/claude-skills#708: a parent follows its children), up the chain;
#                             prints `parent <owner/repo#N> In progress` for it
#   get <issue>               print the issue's status name (empty line: none set)
#   epics [<owner/repo>...] [--json]
#                             the open `epic`-labelled issues (optivem/claude-skills#804) of the repos given (default: the
#                             current repo), by priority label, then oldest, across all of them: one line each:
#                             <owner/repo#N> <P> <title> | <closed> / <total> done | <ready> ready | <inProgress> in progress | <blocked> blocked
#                             (an epic with no sub-issues: `0 / 0, not split yet`); --json: one object per line {ref, number,
#                             title, priority, created_at, total, closed, ready, in_progress, in_review, blocked, in_flight};
#                             ready = open sub-issues in Todo that are not blocked, blocked = open sub-issues with an open
#                             blocker; the in-flight epic (an open sub-issue In progress or In review; several: the first
#                             in this order, optivem/claude-skills#805) ends its line with ` | in flight`
#   position <issue> [after]  a no-op (statuses have no rank: the order is priority label, then oldest, the in-flight epic first); exit 0
#
# <status> is a role key or a native status name (any case): backlog = Backlog, ready = Todo (refined and selected for
# development), inProgress = In progress, inReview = In review, done = Done.
# <issue> is #N, N, owner/repo#N or an issue URL.
# -C picks the clone whose settings and GitHub repo are used (default: the current directory); -R overrides the repo.
# Statuses are read from `.status.name` of the REST issue (the `status` filter of the issues list is ignored by the
# API) and written with `status` on PATCH, both with the header X-GitHub-Api-Version: 2026-03-10.
#
# Every gh call has a time limit (optivem/claude-skills#861): OPTIVEM_GH_TIMEOUT seconds per call (default 60, 0: none);
# a call over it prints `optivem: gh timed out after <N>s (<owner/repo>): gh <call>` and exits 124.
#
# Exit codes: 0 ok, 1 error, 2 bad arguments, 5 the repo isn't attached to this session (cloud session), 124 a gh call
# timed out.
# No GitHub project is read or written (optivem/claude-skills#281).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '5,43p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
gh_time_limit
expand_sh="${OPTIVEM_EXPAND_PARENT_SH:-$here/expand-parent.sh}"   # stubbed in scripts/tests/board.test.sh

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
[ "$json" -eq 0 ] || [ "$cmd" = list ] || [ "$cmd" = epics ] || usage
case "$cmd:$#" in
  list:1|move:2|get:1|position:1|position:2|epics:*) ;;
  *) usage ;;
esac

if [ "$cmd" = epics ]; then epic_repos=("$@"); [ $# -gt 0 ] || epic_repos=(""); fi
if [ -z "$slug" ] && { [ "$cmd" != epics ] || [ $# -eq 0 ]; }; then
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
  epics)
    rows=""
    for r in "${epic_repos[@]}"; do
      [ -n "$r" ] || r="$slug"
      il="$(ignore_labels "$dir")" || exit 1
      epics="$(ghs api "${status_api[@]}" -X GET --paginate "repos/$r/issues" -f state=open -f labels=epic -f per_page=100 \
        --jq '.[] | select(.pull_request | not) | '"$(ignore_select "$il")"' | select([.labels[].name | ascii_downcase] | index(["epic"])) | {number, title, created_at,
              total: (.sub_issues_summary.total // 0), closed: (.sub_issues_summary.completed // 0),
              priority: ([.labels[].name | ascii_upcase | select(test("^P[0-3]$"))] | sort | .[0] // "P2")}')" \
        || die "could not list the open epics of $r"
      epics="$(jqr -c . <<<"$epics")"
      while IFS= read -r e; do
        [ -n "$e" ] || continue
        n="$(jqr -r .number <<<"$e")"
        # The open sub-issues with their status and open-blocker flag: ready, in progress and blocked counts.
        subs="$(ghs api "${status_api[@]}" -X GET --paginate "repos/$r/issues/$n/sub_issues" -f per_page=100 \
          --jq '.[] | select(.state == "open") | {status: (.status.name // ""), blocked: ((.issue_dependencies_summary.blocked_by // 0) > 0)}')" \
          || die "could not read the sub-issues of $r#$n"
        counts="$(jqr -c -s '{ready: (map(select((.status | ascii_downcase) == "todo" and (.blocked | not))) | length),
            in_progress: (map(select((.status | ascii_downcase) == "in progress")) | length),
            in_review: (map(select((.status | ascii_downcase) == "in review")) | length),
            blocked: (map(select(.blocked)) | length)}' <<<"${subs:-}")" || die "could not count the sub-issues of $r#$n"
        rows+="$(jqr -c --arg r "$r" --argjson c "$counts" '. + $c + {ref: "\($r)#\(.number)"}' <<<"$e")"$'\n'
      done <<<"$epics"
    done
    [ -z "$rows" ] || jqr -r -s --argjson j "$json" 'sort_by([.priority, .created_at])
      | ([.[] | select(.in_progress + .in_review > 0) | .ref] | .[0]) as $fly | .[] | . + {in_flight: (.ref == $fly)}
      | if $j == 1 then tojson
        else "\(.ref) \(.priority) \(.title) | " + (if .total == 0 then "0 / 0, not split yet"
          else "\(.closed) / \(.total) done | \(.ready) ready | \(.in_progress) in progress | \(.blocked) blocked" end)
          + (if .in_flight then " | in flight" else "" end) end' <<<"$rows"
    ;;
  list)
    intake=0
    if [ "$1" = intake ]; then intake=1; name=Backlog; else name="$(status_of "$1")"; fi
    il="$(ignore_labels "$dir")" || exit 1
    items="$(ghs api "${status_api[@]}" -X GET --paginate "repos/$slug/issues" -f state=open -f per_page=100 \
      --jq '.[] | select(.pull_request | not) | '"$(ignore_select "$il")"' | {number, title, body, created_at, updated_at, labels: [.labels[].name], author_association, user: .user.login,
              assignees: [.assignees[].login], status: (.status.name // null),
              subs: ((.sub_issues_summary.total // 0) - (.sub_issues_summary.completed // 0)),
              p: ([.labels[].name | ascii_upcase | select(test("^P[0-3]$"))] | sort | .[0] // "P2")}')" \
      || die "could not list the open issues of $slug"
    # The open epics' open sub-issues (optivem/claude-skills#805), one expand-parent.sh call: {<epic ref>: [<refs>]}.
    members='{}'
    erefs="$( [ -z "$items" ] || jqr -s -r --arg r "$slug" '.[] | select(any(.labels[]; ascii_downcase == "epic")) | "\($r)#\(.number)"' <<<"$items")"
    if [ -n "$erefs" ]; then
      # shellcheck disable=SC2086 # one ref per word
      eerr="$(mktemp)"
      members="$(bash "$expand_sh" --report $erefs 2>"$eerr" | tr -d '\r' | { grep '^parent ' || true; } \
        | jqr -R -s 'split("\n") | map(select(length > 0) | capture("^parent (?<e>[^:]+): (?<m>.*)$") | {key: .e, value: (.m | split(", "))}) | from_entries')" \
        || members='{}'
      # Unreadable sub-issues only drop the epic order, but a timed-out call stops the list (optivem/claude-skills#861).
      if grep -q 'gh timed out after' "$eerr"; then
        grep 'gh timed out after' "$eerr" >&2; rm -f "$eerr"; echo "optivem: could not read the epics' sub-issues of $slug" >&2; exit 124
      fi
      rm -f "$eerr"
      [ -n "$members" ] || members='{}'
    fi
    # The members go to jq as a file, never as an argument: many epics would pass Windows' ~32k command-line limit
    # (optivem/claude-skills#845).
    mfile="$(mktemp)"; if command -v cygpath >/dev/null 2>&1; then mfile="$(cygpath -m "$mfile")"; fi
    printf '%s\n' "$members" >"$mfile"
    [ -z "$items" ] || jqr -s --arg r "$slug" --arg s "$name" --argjson i "$intake" --argjson j "$json" --slurpfile mm "$mfile" "$nb_jq$outside_jq$nld_jq$pipeline_bug_jq"'
      $mm[0] as $m
      | (map(select(any(.labels[]; ascii_downcase == "epic"))) | sort_by([.p, .created_at]) | map("\($r)#\(.number)")) as $epics
      | (map({key: "\($r)#\(.number)", value: (.status // "" | ascii_downcase)}) | from_entries) as $st
      | ([$epics[] | select(($m[.] // []) | any(($st[.] // "") | IN("in progress", "in review")))] | .[0]) as $fly
      | ([$epics[] as $e | ($m[$e] // [])[] | {key: ., value: $e}] | reverse | from_entries) as $of
      | map(select(([.labels[] | ascii_downcase] | index(["run"]) | not)
        and (((.status // "") | ascii_downcase) == ($s | ascii_downcase) or ($i == 1 and .status == null))))
      | sort_by([.p, .created_at]) | map(. + {epic: $of["\($r)#\(.number)"]})
      | ([to_entries[] | select(.value.epic != null) | .key]) as $slots
      | ([.[] | select(.epic != null)] | map(select(.epic == $fly)) + map(select(.epic != $fly))) as $refill
      | reduce range(0; $slots | length) as $k (.; .[$slots[$k]] = $refill[$k])
      | to_entries | map(.value + {order: (.key + 1)}) | .[]
      | if $j == 1 then ((pipeline_bug | not) and (.author_association | outside)) as $o | {number, title, priority: .p, labels, assignees, created_at, updated_at, ref: "\($r)#\(.number)",
          status, workable: (($o | not) and (.assignees | length) == 0 and (held(.labels; .body) | not) and ($i == 1 or .subs == 0)),
          open_sub_issues: .subs, parent: (.subs > 0), epic, in_flight: (.epic != null and .epic == $fly), order,
          not_before: (if $o then null else .body | not_before end), author_association: (.author_association // null), outside: $o} | tojson
        else "\($r)#\(.number) #\(.number) \(.title)" end' <<<"$items"
    rm -f "$mfile"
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
    # A parent follows its children (optivem/claude-skills#708): a child In progress moves its waiting parent too.
    if [ "$name" = "In progress" ] && [ -z "${BOARD_DRY_RUN:-}" ]; then
      par="$(bash "$here/link.sh" parent "$repo#$num")" \
        || die "moved $repo#$num, but could not read its parent, so the parent was not moved (run the move again to retry)"
      read -r pref pstate <<<"$par"
      if [ -n "${pref:-}" ] && [ "$pstate" = open ]; then
        pst="$(bash "$here/board.sh" -R "${pref%%#*}" get "$pref")" \
          || die "moved $repo#$num, but could not read the status of its parent $pref (run the move again to retry)"
        case "$pst" in
          ""|Backlog|Todo)
            pout="$(bash "$here/board.sh" -R "${pref%%#*}" move "$pref" inProgress)" \
              || die "moved $repo#$num, but could not move its parent $pref to In progress (run the move again to retry)"
            sed '1s/^/parent /' <<<"$pout" ;;
        esac
      fi
    fi
    ;;
  get)
    read -r repo num <<<"$(issue_of "$1")"
    ghs api "${status_api[@]}" "repos/$repo/issues/$num" --jq '.status.name // ""' || die "could not read issue $repo#$num"
    ;;
  position)
    echo "optivem: native statuses have no rank (the order is priority label, then oldest); nothing to do" >&2
    ;;
esac
