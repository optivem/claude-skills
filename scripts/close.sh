#!/usr/bin/env bash
# Comment on an issue, then close it (REST). One script call, so a single allow rule covers it: auto mode has
# denied a raw `gh api -X PATCH ... state=closed` in unattended runs (optivem/claude-skills#122).
#
# Usage: close.sh <owner/repo#N> <comment-file> [--reason completed|not_planned|duplicate]
#   <owner/repo#N>   the issue (#N or N: the current directory's repo)
#   <comment-file>   the closing comment's body (e.g. "Done in <sha>."); posted first
#   --reason         the close reason (default completed; /optivem:triage uses not_planned for obsolete and duplicates)
# An issue already closed is left as it is (no comment); prints `closed <ref>` or `already closed <ref>`.
# In label mode (statusSource labels) the issue's `status:` label is then swapped to `statuses.done`, also for an issue already
# closed (a retry after a failed move); settings are read from the current directory. On a board its Item closed workflow does this.
#
# Exit codes: 0 ok, 1 error, 2 bad arguments, 5 the repo isn't attached to this session (cloud session).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '5,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"

ref="" file="" reason=completed
while [ $# -gt 0 ]; do
  case "$1" in
    --reason) [ -n "${2:-}" ] || usage; reason="$2"; shift 2 ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) if [ -z "$ref" ]; then ref="$1"; elif [ -z "$file" ]; then file="$1"; else usage; fi; shift ;;
  esac
done
[ -n "$ref" ] && [ -n "$file" ] || usage
case "$reason" in completed|not_planned|duplicate) ;; *) echo "optivem: --reason must be completed, not_planned or duplicate" >&2; exit 2 ;; esac
[ -s "$file" ] || { echo "optivem: comment file '$file' is missing or empty" >&2; exit 2; }

case "$ref" in
  */*#*) repo="${ref%%#*}"; num="${ref#*#}" ;;
  \#*|[0-9]*) repo="$(repo_of)" || die "could not resolve the current repo for '$ref'; write it as owner/repo#N"
              num="${ref#\#}" ;;
  *) echo "optivem: '$ref' is not an issue ref (owner/repo#N or #N)" >&2; exit 2 ;;
esac
[[ "$num" =~ ^[0-9]+$ ]] || { echo "optivem: '$ref' is not an issue ref (owner/repo#N or #N)" >&2; exit 2; }

state="$(ghs api "repos/$repo/issues/$num" --jq .state)" || die "could not read $repo#$num"
if [ "$state" = closed ]; then
  echo "already closed $repo#$num"   # still falls through to the label swap, so a retry after a failed move fixes it
else
  ghs api "repos/$repo/issues/$num/comments" -F "body=@$file" --jq .html_url >/dev/null \
    || die "could not comment on $repo#$num"
  ghs api -X PATCH "repos/$repo/issues/$num" -f state=closed -f "state_reason=$reason" --jq .state >/dev/null \
    || die "commented, but could not close $repo#$num"
  echo "closed $repo#$num"
fi

# Label mode (statusSource labels) has no "Item closed" workflow, so swap the status label to `statuses.done` here,
# or the closed ticket keeps `status: in-progress` (optivem/claude-skills#355). On a board nothing is written: its
# Item closed workflow moves the item. Idempotent: board.sh move writes nothing when `status: done` is the only
# status label. Settings are read from the current directory.
[ "${OPTIVEM_STATUS_SOURCE:-}" != board ] || exit 0   # pinned to the board: nothing to swap
errf="$(mktemp)"; trap 'rm -f "$errf"' EXIT
src="$(bash "$here/board.sh" -R "$repo" source 2>"$errf")" \
  || die "closed $repo#$num, but could not determine the status source, so its status was not moved to done: $(tr '\n' ' ' <"$errf")(fix the cause, then run close.sh again: it only repeats the move)"
if [ "$src" = labels ]; then
  bash "$here/board.sh" -R "$repo" move "$repo#$num" done >/dev/null \
    || die "closed $repo#$num, but could not move it to done (its status label is unchanged; run close.sh again to retry)"
  echo "moved $repo#$num to done"
fi
