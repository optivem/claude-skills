#!/usr/bin/env bash
# One status line per ticket of an implement run's tracking issue (optivem/claude-skills#390), for /optivem:flow.
#
# Usage: tracking-status.sh <owner/repo#N>
#   <owner/repo#N>   the tracking issue (#N or N: the current directory's repo)
# Reads the issue body's checklist (`- [x] owner/repo#N title`, also indented) and prints, per line, in order:
#   <ref> - done      the line is ticked
#   <ref> - deferred    unticked and the ticket carries the `deferred` label
#   <ref> - waiting   unticked otherwise (queued or running)
# Lines that are not a checklist line with a ticket ref are skipped. A ticket that cannot be read is an error.
#
# Exit codes: 0 ok, 1 error, 2 bad arguments, 5 the repo isn't attached to this session (cloud session).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '5,6p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"

ref=""
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help|-*) usage ;;
    *) if [ -z "$ref" ]; then ref="$1"; else usage; fi; shift ;;
  esac
done
[ -n "$ref" ] || usage

case "$ref" in
  */*#*) repo="${ref%%#*}"; num="${ref#*#}" ;;
  \#*|[0-9]*) repo="$(repo_of)" || die "could not resolve the current repo for '$ref'; write it as owner/repo#N"
              num="${ref#\#}" ;;
  *) echo "optivem: '$ref' is not an issue ref (owner/repo#N or #N)" >&2; exit 2 ;;
esac
[[ "$num" =~ ^[0-9]+$ ]] || { echo "optivem: '$ref' is not an issue ref (owner/repo#N or #N)" >&2; exit 2; }

body="$(ghs api "repos/$repo/issues/$num" --jq '.body // ""' | tr -d '\r')" || die "could not read the tracking issue $repo#$num"
re='^[[:space:]]*- \[([ xX])\] ([^/[:space:]]+/[^#[:space:]]+#[0-9]+)'
while IFS= read -r line; do
  [[ "$line" =~ $re ]] || continue
  box="${BASH_REMATCH[1]}" t="${BASH_REMATCH[2]}"
  if [ "$box" != " " ]; then echo "$t - done"; continue; fi
  labels="$(ghs api "repos/${t%%#*}/issues/${t#*#}" --jq '[.labels[].name] | join(",")' | tr -d '\r')" \
    || die "could not read the labels of $t"
  if [[ ",$labels," == *,deferred,* ]]; then echo "$t - deferred"; else echo "$t - waiting"; fi
done <<<"$body"
