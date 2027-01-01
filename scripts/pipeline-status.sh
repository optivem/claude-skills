#!/usr/bin/env bash
# The one mapping of a GitHub run's (or job's) status and conclusion to the marker and word every pipeline report
# shows (optivem/claude-skills#915): /optivem:fix-pipelines' table and run-report.sh. The word is always printed.
#   status completed, by conclusion:
#     success          🟢 passed
#     neutral          🟢 passed (neutral)          GitHub counts it as not failing
#     failure          🔴 failed
#     timed_out        🔴 failed (timed out)
#     startup_failure  🔴 failed (startup failure)
#     action_required  🔴 failed (action required)  red for pipelines.sh too, so the list and the status agree
#     cancelled        ⚫ cancelled
#     skipped          ⚫ cancelled (skipped)       nothing ran, so never passed
#     stale            ⚫ cancelled (stale)         GitHub gave up on it before it finished
#   not completed: in_progress 🟡 in progress; queued, requested ⚪ queued; waiting, pending ⚪ pending
#   anything else, empty or unreadable: ❓ unknown (<reason>), never queued or passed
#
# Usage: pipeline-status.sh <status> [<conclusion>]                        prints "<marker> <word>"
#        pipeline-status.sh --current <owner/repo> <workflow> [--branch <b>]
#        pipeline-status.sh --jq                  prints the mapping as jq's `def pstatus(s; c)`, for another script
#   --current  the workflow's newest attempt or run (the latest start, so a re-run of an older run counts; pull
#              requests left out; --branch keeps one branch's runs, left out for a tag-push pipeline). Prints
#              "<marker> <word><TAB><run url>"; "-" for the url when there is no run or it could not be read.
# Exit codes: 0 a status was printed (unknown included), 2 bad arguments.
set -uo pipefail
OPTIVEM_GH_LIB_ONLY=1 . "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

usage() { sed -n '18,23p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

mapping='def pstatus(s; c):
  (s // "") as $s | (c // "") as $c
  | if $s == "completed" then
      {success: "🟢 passed", neutral: "🟢 passed (neutral)", failure: "🔴 failed", timed_out: "🔴 failed (timed out)",
       startup_failure: "🔴 failed (startup failure)", action_required: "🔴 failed (action required)",
       cancelled: "⚫ cancelled", skipped: "⚫ cancelled (skipped)", stale: "⚫ cancelled (stale)"}[$c]
      // (if $c == "" then "❓ unknown (completed without a conclusion)" else "❓ unknown (unrecognised conclusion \($c))" end)
    else
      {in_progress: "🟡 in progress", queued: "⚪ queued", requested: "⚪ queued", waiting: "⚪ pending",
       pending: "⚪ pending"}[$s]
      // (if $s == "" then "❓ unknown (no status given)" else "❓ unknown (unrecognised status \($s))" end)
    end;'

case "${1:-}" in
  --jq) [ $# -eq 1 ] || usage; printf '%s\n' "$mapping" ;;
  --current)
    repo="${2:-}" wf="${3:-}" br=""
    [[ "$repo" == */* ]] && [ -n "$wf" ] || usage
    shift 3
    if [ $# -gt 0 ]; then [ "$1" = --branch ] && [ $# -eq 2 ] && [ -n "$2" ] || usage; br="$2"; fi
    ef="$(mktemp)"; trap 'rm -f "$ef"' EXIT
    unknown() { printf '❓ unknown (%s)\t-\n' "$1"; exit 0; }
    body="$(gh_t run list -R "$repo" --workflow "$wf" ${br:+--branch "$br"} -L 30 \
      --json status,conclusion,url,event,createdAt,startedAt 2>"$ef")" \
      || unknown "could not read the runs: $(tr -d '\r' <"$ef" | grep -m1 .)"
    out="$(jq -r "$mapping"'
      if type != "array" then error("not a list") else . end
      | map(select(.event | IN("pull_request", "pull_request_target") | not))
      | if length == 0 then "❓ unknown (no run found)\t-"
        else max_by([.createdAt, .startedAt] | max) | "\(pstatus(.status; .conclusion))\t\(.url // "-")" end' \
      <<<"$body" 2>/dev/null | tr -d '\r')" && [ -n "$out" ] || unknown "could not parse the runs"
    printf '%s\n' "$out" ;;
  -*) usage ;;
  *) [ $# -le 2 ] || usage
     jq -rn --arg s "${1:-}" --arg c "${2:-}" "$mapping"'pstatus($s; $c)' | tr -d '\r' ;;
esac
