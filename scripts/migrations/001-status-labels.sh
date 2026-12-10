#!/usr/bin/env bash
# Migration: `status: <role>` labels become native issue statuses (optivem/claude-skills#259)
# Called by migrate.sh as: 001-status-labels.sh check|show|apply <owner/repo> <clone>
# Pending while the repo still has a `status: *` label. apply sets each open issue's native status from its label
# (backlog -> Backlog; ready, selected -> Todo; in-progress -> In progress; in-review, in-acceptance, in-qa -> In review;
# done -> Done), then deletes the labels from the repo (which removes them from every issue, closed ones too). A label
# with no native status (e.g. `status: blocked`) stops it with that label named. check: exit 0 pending, 1 none, 3 error.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$here/lib.sh"
cmd="${1:?usage: 001-status-labels.sh check|show|apply <owner/repo> <clone>}" repo="${2:?owner/repo}"

# `status: <role>` label -> native status name; empty when it has none.
native_of() {
  local role="${1#*: }"
  case "$(tr '[:upper:]' '[:lower:]' <<<"$role")" in
    selected) echo Todo ;;
    in-acceptance|in-qa) echo "In review" ;;
    *) native_status "$(tr -d '-' <<<"$role")" || true ;;
  esac
}
labels="$(ghs api --paginate "repos/$repo/labels?per_page=100" --jq '.[].name | select(ascii_downcase | startswith("status: "))')" \
  || { echo "could not read the labels of $repo" >&2; exit 3; }

if [ "$cmd" = check ]; then
  [ -n "$labels" ] || exit 1
  echo "$(grep -c . <<<"$labels") status label(s) left: $(paste -sd, - <<<"$labels" | sed 's/,/, /g')"
  exit 0
fi
[ -n "$labels" ] || exit 0

# Every label must map before anything is written.
while IFS= read -r l; do
  [ -n "$(native_of "$l")" ] || { echo "label '$l' of $repo has no native status (Backlog, Todo, In progress, In review, Done): rename or delete it, then run /optivem:migrate again" >&2; exit 3; }
done <<<"$labels"
while IFS= read -r l; do
  st="$(native_of "$l")"
  issues="$(ghs api -X GET --paginate "repos/$repo/issues" -f state=open -f labels="$l" -f per_page=100 \
    --jq '.[] | select(.pull_request | not) | .number')" || { echo "could not list the issues of $repo labelled '$l'" >&2; exit 3; }
  if [ "$cmd" = show ]; then
    echo "label '$l' -> status $st on $(grep -c . <<<"$issues") open issue(s)${issues:+: $(sed 's/^/#/' <<<"$issues" | paste -sd, - | sed 's/,/, /g')}; then the label is deleted"
    continue
  fi
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    ghs api "${status_api[@]}" -X PATCH "repos/$repo/issues/$n" -f status="$st" >/dev/null \
      || { echo "could not set the status of $repo#$n to '$st'" >&2; exit 3; }
  done <<<"$issues"
  ghs api -X DELETE "repos/$repo/labels/$(jqr -n --arg s "$l" '$s | @uri')" >/dev/null \
    || { echo "set the statuses, but could not delete label '$l' of $repo" >&2; exit 3; }
  echo "label '$l' -> $st on $(grep -c . <<<"$issues") issue(s); label deleted"
done <<<"$labels"
