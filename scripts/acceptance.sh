#!/usr/bin/env bash
# Record an acceptance-test run on the tickets it covered. Runs on GitHub at the end of the acceptance
# pipeline (templates/workflows/acceptance-result.yml), but works anywhere gh is authenticated: with a board, a
# token with project access; in label mode (`statusSource`, board.sh source: labels) one that can write issues
# (GITHUB_TOKEN with issues: write) is enough.
#
# Usage: acceptance.sh [-C <clone-dir>] [-R <owner/repo>] refs                       (commit messages on stdin)
#        acceptance.sh [-C <clone-dir>] [-R <owner/repo>] pass <run-url> <issue>...
#        acceptance.sh [-C <clone-dir>] [-R <owner/repo>] fail <run-url> [--tests <text>] <issue>...
#   refs   print the distinct owner/repo#N references found in the text on stdin, one per line
#   pass   per open issue: comment "Acceptance passed: <run-url>", remove the `acceptance-failed` label, move it
#          to the next status (`inQa`, or `done` when `inQa` is not set; a ticket moved to Done is also closed)
#   fail   per open issue: comment "Acceptance failed: <run-url>" (+ the failing tests from --tests), add the
#          `acceptance-failed` label and move it back to `inProgress` (its assignee is left as it is)
# <issue> is owner/repo#N. Closed issues are skipped. Statuses move through board.sh: the board, or in label mode
# the `status: <role>` labels. Does nothing (exit 0) when `statuses.inAcceptance` is not set, or the repo opted out
# of the board (repoBoard: none) and isn't in label mode. The repo's settings come from -C (default: the current
# directory), so the repo's .claude/optivem.json must hold its statuses.
# Exit codes: 0 ok, 1 an issue failed (the others are still processed), 2 bad arguments.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '7,19p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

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

if [ "$cmd" = refs ]; then
  [ $# -eq 0 ] || usage
  grep -oE '[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[0-9]+' | awk '!seen[$0]++' || true
  exit 0
fi

case "$cmd" in pass|fail) ;; *) usage ;; esac
[ $# -ge 1 ] || usage
url="$1"; shift
tests=
if [ "${1:-}" = --tests ]; then [ -n "${2:-}" ] || usage; tests="$2"; shift 2; fi
[ $# -ge 1 ] || usage

. "$here/lib.sh"
cfg="$(bash "$here/config.sh" "$dir")"
if [ -z "$(jqr '.statuses.inAcceptance // empty' <<<"$cfg")" ]; then
  echo "optivem: no inAcceptance status; nothing to record" >&2
  exit 0
fi
board=(bash "$here/board.sh" -C "$dir")
[ -z "$slug" ] || board+=(-R "$slug")
if [ "$(jqr '.repoBoard // "auto"' <<<"$cfg")" = none ] && [ "$("${board[@]}" source 2>/dev/null)" != labels ]; then
  echo "optivem: repoBoard: none and no status labels (statusSource); nothing to record" >&2
  exit 0
fi
if [ "$cmd" = pass ]; then
  next=done
  [ -z "$(jqr '.statuses.inQa // empty' <<<"$cfg")" ] || next=inQa
else
  next=inProgress
fi

rc=0
for ref in "$@"; do
  if [[ ! "$ref" =~ ^([^/]+/[^#]+)#([0-9]+)$ ]]; then echo "optivem: '$ref' is not owner/repo#N" >&2; rc=1; continue; fi
  repo="${BASH_REMATCH[1]}" n="${BASH_REMATCH[2]}"
  state="$(gh api "repos/$repo/issues/$n" --jq '.state + " " + (.pull_request|tostring)' 2>/dev/null | tr -d '\r')" \
    || { echo "optivem: could not read $ref" >&2; rc=1; continue; }
  case "$state" in
    "open null") ;;
    *) echo "optivem: $ref is closed or not an issue; skipped"; continue ;;
  esac
  if [ "$cmd" = pass ]; then
    body="Acceptance passed: $url"
  else
    body="Acceptance failed: $url"
    [ -z "$tests" ] || body="$body"$'\n\nFailing tests:\n'"$tests"
  fi
  {
    gh api "repos/$repo/issues/$n/comments" -f body="$body" >/dev/null
    if [ "$cmd" = pass ]; then
      gh api -X DELETE "repos/$repo/issues/$n/labels/acceptance-failed" >/dev/null 2>&1 || true
    else
      gh api "repos/$repo/issues/$n/labels" -f 'labels[]=acceptance-failed' >/dev/null
    fi
    "${board[@]}" move "$ref" "$next" >/dev/null
    if [ "$next" = done ]; then
      # Not close.sh (optivem/claude-skills#154): the comment is already posted above, with the label and board
      # move before the close, and this runs on GitHub Actions (GITHUB_TOKEN, no auto mode to deny a raw close).
      gh api -X PATCH "repos/$repo/issues/$n" -f state=closed -f state_reason=completed >/dev/null
    fi
  } || { echo "optivem: could not record $cmd on $ref" >&2; rc=1; continue; }
  echo "$ref: acceptance $cmd -> $next"
done
exit "$rc"
