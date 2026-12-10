#!/usr/bin/env bash
# Comment on an issue, then close it (REST). One script call, so a single allow rule covers it: auto mode has
# denied a raw `gh api -X PATCH ... state=closed` in unattended runs (optivem/claude-skills#122).
#
# Usage: close.sh <owner/repo#N> <comment-file> [--reason completed|not_planned|duplicate]
#   <owner/repo#N>   the issue (#N or N: the current directory's repo)
#   <comment-file>   the closing comment's body (e.g. "Done in <sha>."); posted first
#   --reason         the close reason (default completed; /optivem:triage uses not_planned for obsolete and duplicates)
# An issue already closed is left as it is (no comment); prints `closed <ref>` or `already closed <ref>`.
# Its native status is then set to Done (optivem/claude-skills#259), also for an issue already closed (a retry after a
# failed move): closing does not move the status itself.
# A parent follows its children (optivem/claude-skills#708): when the closed issue is a sub-issue and its open parent then
# has no open sub-issue left, the parent is closed as completed too (this script, so up the chain), with a comment listing
# the closed sub-issues; prints `closed parent <ref>`. Also checked for an issue already closed (a retry).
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

# Set the native status to Done, or the closed ticket keeps In progress (optivem/claude-skills#355, #259). Idempotent.
st="$(bash "$here/board.sh" -R "$repo" get "$repo#$num")" \
  || die "closed $repo#$num, but could not read its status, so it was not moved to Done (run close.sh again to retry)"
if [ "$st" != Done ]; then
  bash "$here/board.sh" -R "$repo" move "$repo#$num" done >/dev/null \
    || die "closed $repo#$num, but could not move it to Done (run close.sh again to retry)"
  echo "moved $repo#$num to Done"
fi

# A parent follows its children (optivem/claude-skills#708): the last sub-issue closed closes its parent.
par="$(bash "$here/link.sh" parent "$repo#$num")" \
  || die "closed $repo#$num, but could not read its parent (run close.sh again to retry)"
read -r pref pstate <<<"$par"
if [ -n "${pref:-}" ] && [ "$pstate" = open ]; then
  subs="$(bash "$here/link.sh" sub-issues "$pref")" \
    || die "closed $repo#$num, but could not read the sub-issues of its parent $pref (run close.sh again to retry)"
  if [ -n "$subs" ] && ! awk -F'\t' '$2 == "open" { found = 1 } END { exit !found }' <<<"$subs"; then
    pfile="$(mktemp)"; trap 'rm -f "$errf" "$pfile"' EXIT
    { echo "Closed: every sub-issue is closed (optivem/claude-skills#708), the last one $repo#$num."
      echo
      awk -F'\t' '{ printf "- %s %s (%s)\n", $1, $4, ($3 == "-" ? "closed" : $3) }' <<<"$subs"; } > "$pfile"
    pout="$(bash "$here/close.sh" "$pref" "$pfile")" \
      || die "closed $repo#$num, but could not close its parent $pref (run close.sh again to retry)"
    sed '1s/^closed /closed parent /' <<<"$pout"
  fi
fi
