#!/usr/bin/env bash
# The tickets /optivem:refine takes next (optivem/claude-skills#367): one rule for refine and triage, so the two can't
# drift apart. The backlog's (and no-status board items') workable tickets, by priority label (P0 first, none counts as P2), then oldest, cut to
# --top or the `refineLimit` setting (null: all).
# Usage: next-refine.sh [-C <dir>] [--top <N>]
#   -C <dir>    the clone (default: the current directory)
#   --top <N>   at most N tickets (overrides refineLimit)
# Source: `board.sh list intake --json` (optivem/claude-skills#387: the Backlog items plus board items with no Status and
# open issues not on the board; label mode: the backlog) (board or label mode); when it exits 3, 4 or 5 (no board: opted out, none,
# unreachable), `priority.sh open-list` instead, which has no status, so tickets already refined are not dropped here.
# Output, tab-separated, one line per ticket: <owner/repo#N>  <priority>  <title>. None: no output, exit 0.
# Exit codes: 0 ok, 1 error (a script failed: the message says which), 2 bad arguments.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '5,7p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
board_sh="${OPTIVEM_BOARD_SH:-$here/board.sh}"          # stubs in scripts/tests/next-refine.test.sh
priority_sh="${OPTIVEM_PRIORITY_SH:-$here/priority.sh}"

dir=. top=""
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage ;;
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --top) [ -n "${2:-}" ] || usage; top="$2"; shift 2 ;;
    *) usage ;;
  esac
done
if [ -z "$top" ]; then
  top="$(bash "$here/config.sh" --get refineLimit "$dir" | tr -d '\r')" || die "could not read the refineLimit setting (config.sh failed)"
  [ "$top" != null ] || top=""
fi
[ -z "$top" ] || [[ "$top" =~ ^[1-9][0-9]*$ ]] || { echo "optivem: '$top' is not a count of tickets (a whole number, 1 or more)" >&2; exit 2; }

out="$(bash "$board_sh" -C "$dir" list intake --json)"; rc=$?
case "$rc" in
  0) ;;
  3|4|5) out="$(bash "$priority_sh" -C "$dir" open-list)" || die "could not list the open issues (priority.sh open-list failed); the board gave exit $rc" ;;
  *) die "could not list the backlog and the no-status items (board.sh exit $rc)" ;;
esac
out="$(tr -d '\r' <<<"$out")"
[ -n "$out" ] || exit 0
repo="$(repo_of "$dir")" || die "could not resolve the repo of '$dir' from its origin remote"
jq -r -s --arg r "$repo" --arg top "$top" '
  map(select(.workable == true)) | sort_by([.priority, .created_at])
  | (if $top == "" then . else .[: ($top | tonumber)] end)[]
  | [(.ref // "\($r)#\(.number)"), .priority, .title] | @tsv' <<<"$out" | tr -d '\r'
[ "${PIPESTATUS[0]}" -eq 0 ] || die "could not read the ticket list (jq failed)"
