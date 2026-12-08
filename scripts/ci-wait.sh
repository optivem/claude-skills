#!/usr/bin/env bash
# Polls the CI runs of one pushed commit until they finish, for implement's "CI check after a push" (optivem/claude-skills#451).
# Usage: ci-wait.sh <owner/repo> <sha> [--timeout 30m] [--interval 2m] [--grace 3m]
#   --timeout   how long a run may stay queued or in progress (30m, 90s, 2h or plain seconds; default 30m)
#   --interval  time between polls (default 2m)
#   --grace     how long to wait for a first run to appear before saying `none` (default 3m)
# Prints one line (exit code):
#   pass                  every run completed without failure (0)
#   fail <url> [<url>...] a run ended `failure`, `timed_out` or `startup_failure` (1); its error: gh run view <id> --log-failed
#   timeout <url>         a run was still queued or in progress at --timeout (3)
#   none                  no run for that commit within --grace: a repo with no workflows, or none on push (4)
# Exit codes: 0 pass, 1 fail, 2 bad arguments, 3 timeout, 4 none, 5 the repo isn't attached to this session.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '3,4p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
secs() { # 30m / 90s / 2h / 45 -> seconds
  [[ "$1" =~ ^([0-9]+)([smh]?)$ ]] || usage
  case "${BASH_REMATCH[2]}" in m) echo $((BASH_REMATCH[1] * 60)) ;; h) echo $((BASH_REMATCH[1] * 3600)) ;; *) echo "${BASH_REMATCH[1]}" ;; esac
}
repo="" sha="" timeout=1800 interval=120 grace=180
while [ $# -gt 0 ]; do
  case "$1" in
    --timeout) [ $# -ge 2 ] || usage; timeout="$(secs "$2")"; shift 2 ;;
    --interval) [ $# -ge 2 ] || usage; interval="$(secs "$2")"; shift 2 ;;
    --grace) [ $# -ge 2 ] || usage; grace="$(secs "$2")"; shift 2 ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) if [ -z "$repo" ]; then repo="$1"; elif [ -z "$sha" ]; then sha="$1"; else usage; fi; shift ;;
  esac
done
[[ "$repo" == */* ]] && [ -n "$sha" ] || usage

start=$SECONDS
while :; do
  runs="$(ghs run list -R "$repo" --commit "$sha" --json databaseId,status,conclusion,url --limit 50)" || die "could not list the runs of $repo@$sha"
  n="$(jqr 'length' <<<"${runs:-[]}")"
  if [ "$n" -gt 0 ]; then
    fails="$(jqr '[.[] | select(.status == "completed" and (.conclusion | IN("failure", "timed_out", "startup_failure"))) | .url] | join(" ")' <<<"$runs")"
    if [ -n "$fails" ]; then echo "fail $fails"; exit 1; fi
    open="$(jqr '[.[] | select(.status != "completed") | .url] | .[0] // ""' <<<"$runs")"
    if [ -z "$open" ]; then echo pass; exit 0; fi
    if [ $((SECONDS - start)) -ge "$timeout" ]; then echo "timeout $open"; exit 3; fi
  elif [ $((SECONDS - start)) -ge "$grace" ]; then
    echo none; exit 4
  fi
  sleep "$interval"
done
