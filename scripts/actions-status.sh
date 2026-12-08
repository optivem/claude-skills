#!/usr/bin/env bash
# The pipeline status for `implement` step 1 (optivem/claude-skills#269): the `actionsStatusCommand` setting run with
# a time limit, or scripts/actions.sh when it is null, times out or fails, so an unattended run never hangs on step 1.
# Usage: actions-status.sh [--repo <owner/repo|path>] [--timeout <seconds, default 60>]
#   --repo   single-repo mode: the custom command is run as `<command> --repo <repo>` so it does not scan the
#            workspace, so it must accept --repo (preflight.sh warns when its --help does not list it, optivem/claude-skills#378);
#            without --repo it is run as configured; actions.sh gets the same --repo
# Output: the custom command's output, or actions.sh's (see actions.sh). On a timeout or a non-zero exit it prints one
# line on stderr saying so, then actions.sh's output for the same scope.
# Exit codes: 0 ok, 2 bad arguments (actions.sh's own codes otherwise).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '3,4p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
repo="" secs=60
while [ $# -gt 0 ]; do
  case "$1" in
    --repo) [ $# -ge 2 ] || usage; repo="$2"; shift 2 ;;
    --timeout) [ $# -ge 2 ] || usage; secs="$2"; shift 2 ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
done
[[ "$secs" =~ ^[0-9]+$ ]] && [ "$secs" -gt 0 ] || usage
fallback() { bash "$here/actions.sh" ${repo:+--repo "$repo"}; }

cfgdir="."; [ -z "$repo" ] || [ ! -d "$repo" ] || cfgdir="$repo"
cmd="$(bash "$here/config.sh" --get actionsStatusCommand "$cfgdir")"
[ -n "$cmd" ] || { fallback; exit; }

full="$cmd"; [ -z "$repo" ] || full="$cmd --repo $(printf '%q' "$repo")"
out="$(mktemp)"; trap 'rm -f "$out"' EXIT
tmo=""; command -v timeout >/dev/null 2>&1 && tmo=timeout || { command -v gtimeout >/dev/null 2>&1 && tmo=gtimeout; } || true
[ -n "$tmo" ] || echo "optivem: no timeout command found; actionsStatusCommand runs without a time limit" >&2
rc=0
${tmo:+$tmo "$secs"} bash -c "$full" >"$out" || rc=$?
if [ "$rc" -eq 0 ]; then cat "$out"; exit 0; fi
if [ "$rc" -eq 124 ]; then why="timed out after ${secs}s"; else why="failed (exit $rc)"; fi
echo "optivem: actionsStatusCommand $why; using actions.sh${repo:+ for $repo}" >&2
fallback
