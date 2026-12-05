#!/usr/bin/env bash
# Priority labels P0 (drop everything) to P3 (someday), Jira-style. An issue without one counts as P2.
# Usage: priority.sh [-C <dir>] missing                  print the labels the repo lacks (P0-P3, discussion, human, parked, status)
#        priority.sh [-C <dir>] create [--dry-run]       create the missing ones (--dry-run: only print them)
#        priority.sh [-C <dir>] set <issue> <P0|P1|P2|P3>  label the issue, removing its other priority labels
#        priority.sh [-C <dir>] open-list                open, unassigned, non-parked issues by priority, then
#                                                        oldest: "#<N> <P> <title>" per line
# The repo is the clone's origin remote (-C, default: the current directory). <issue> is owner/repo#N, or #N / N.
# `missing` and `create` also cover `discussion` (discussion, spike, research: closed only with a person's approval),
# `human` (an action only a person can do), `parked` (not for now, or waiting on a decision) and, when the repo uses label mode (board.sh source prints labels), the `status: <role>` labels (board.sh labels).
# REST only, so it also works where GraphQL is blocked (phone and web sessions).
#
# Exit codes: 0 ok, 1 error, 2 bad arguments, 3 (set) the repo lacks the label: run `create` first (with the
# user's approval), 5 the repo isn't attached to this session (cloud session): attach it.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '3,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"

color() { case "$1" in P0) echo b60205 ;; P1) echo d93f0b ;; P2) echo fbca04 ;; P3) echo c5def5 ;; discussion) echo d4c5f9 ;; human) echo 0e8a16 ;; parked) echo ededed ;; *) echo bfdadc ;; esac; }
desc() {
  case "$1" in
    status:*) echo "Status (label mode: used instead of a board)" ;;
    P0) echo "Priority: drop everything" ;; P1) echo "Priority: high" ;;
    P2) echo "Priority: normal (the default when unlabelled)" ;; P3) echo "Priority: someday" ;;
    discussion) echo "Discussion, spike or research: closed only with a person's approval" ;;
    human) echo "An action only a person can do: closed when they confirm it (status --walk)" ;;
    parked) echo "Not for now, or waiting on a decision: skipped by implement-issues" ;;
  esac
}

dir=.
if [ "${1:-}" = -C ]; then [ $# -ge 2 ] || usage; dir="$2"; shift 2; fi
[ $# -ge 1 ] || usage
cmd="$1"; shift
case "$cmd" in -h|--help) usage ;; esac

repo_here() { repo_of "$dir" || die "could not resolve the repo of '$dir' from its origin remote"; }

# The labels to have: priorities, discussion, human, parked, and (unless $1 is "priority") the status labels in label mode.
names() {
  printf '%s\n' P0 P1 P2 P3 discussion
  [ "${1:-}" != priority ] || return 0
  printf '%s\n' human parked
  [ "$(bash "$here/board.sh" -C "$dir" source 2>/dev/null)" != labels ] || bash "$here/board.sh" -C "$dir" labels
}
# The labels <repo> lacks (label names are case-insensitive on GitHub); $2 as for names.
missing() {
  local have n
  have="$(ghs api --paginate "repos/$1/labels?per_page=100" --jq '.[].name')" || die "could not list the labels of $1"
  while IFS= read -r n; do grep -qixF "$n" <<<"$have" || echo "$n"; done < <(names "${2:-}")
}

case "$cmd" in
  missing)
    [ $# -eq 0 ] || usage
    missing "$(repo_here)"
    ;;
  create)
    dry=0
    case "${1:-}" in --dry-run) dry=1; shift ;; esac
    [ $# -eq 0 ] || usage
    repo="$(repo_here)"
    todo="$(missing "$repo")"
    [ -n "$todo" ] || { echo "$repo has all priority, discussion, human, parked and status labels"; exit 0; }
    while IFS= read -r n; do
      if [ "$dry" -eq 1 ]; then echo "would create $repo label $n ($(desc "$n"))"; continue; fi
      ghs api -X POST "repos/$repo/labels" -f name="$n" -f color="$(color "$n")" -f description="$(desc "$n")" \
        >/dev/null || die "could not create label $n in $repo (no write access?)"
      echo "created $repo label $n"
    done <<<"$todo"
    ;;
  set)
    [ $# -eq 2 ] || usage
    case "$2" in P0|P1|P2|P3) p="$2" ;; *) echo "optivem: '$2' is not a priority (P0, P1, P2 or P3)" >&2; exit 2 ;; esac
    case "$1" in
      */*#*) repo="${1%%#*}"; num="${1#*#}" ;;
      \#*|[0-9]*) repo="$(repo_here)"; num="${1#\#}" ;;
      *) num="" ;;
    esac
    [[ "$num" =~ ^[0-9]+$ ]] || { echo "optivem: '$1' is not an issue ref (owner/repo#N or #N)" >&2; exit 2; }
    have="$(ghs api "repos/$repo/issues/$num" --jq '.labels[].name')" || die "could not read issue $repo#$num"
    if ! grep -qxF "$p" <<<"$have"; then
      if grep -qx "$p" <<<"$(missing "$repo" priority)"; then
        echo "optivem: $repo has no $p label; create the priority labels first (priority.sh create, with the user's approval, or /optivem:setup)" >&2
        exit 3
      fi
      ghs api -X POST "repos/$repo/issues/$num/labels" -f "labels[]=$p" >/dev/null || die "could not label $repo#$num $p"
    fi
    for l in $(grep -ixE 'P[0-3]' <<<"$have" || true); do
      [ "$l" = "$p" ] || ghs api -X DELETE "repos/$repo/issues/$num/labels/$l" >/dev/null \
        || die "could not remove label $l from $repo#$num"
    done
    echo "$repo#$num $p"
    ;;
  open-list)
    [ $# -eq 0 ] || usage
    repo="$(repo_here)"
    items="$(ghs api -X GET --paginate search/issues -f per_page=100 \
      -f q="repo:$repo is:issue is:open no:assignee -label:parked sort:created-asc" \
      --jq '.items[] | {number, title, created_at,
              p: ([.labels[].name | ascii_upcase | select(test("^P[0-3]$"))] | sort | .[0] // "P2")}')" \
      || die "could not list the open issues of $repo"
    [ -z "$items" ] || jqr -s 'sort_by([.p, .created_at]) | .[] | "#\(.number) \(.p) \(.title)"' <<<"$items"
    ;;
  *) usage ;;
esac
