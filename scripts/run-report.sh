#!/usr/bin/env bash
# One pipeline run's status in the shared run-report format (optivem/claude-skills#467), for /optivem:fix-pipelines --run:
# the run link, the tested commit (short SHA) with the ticket refs its message names, the overall state, start, last
# activity (or end) and elapsed time, and the jobs grouped by status in one table, each with the marker and word of
# pipeline-status.sh (🟢 passed, 🔴 failed, 🟡 in progress with the start window, ⚪ queued ...). A failed run prints only its failed jobs, one line each with the first real error
# (repo.sh run-log --errors), not the table. Tokens show only for the Claude work behind the run: the implement
# tracking issue ("Implement run" in the homeRepo, else the run's repo) whose progress table has a row for the
# tested commit; a run no implement run produced has no token figure (CI spends none).
#
# Usage: run-report.sh <owner/repo> <run-id> [--tracking <owner/repo> | --no-tokens]
# Prints Markdown. Exit codes: 0 ok, 1 the run could not be read, 2 bad arguments.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OPTIVEM_GH_LIB_ONLY=1 . "$here/lib.sh"
usage() { sed -n '10,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

repo="${1:-}" id="${2:-}"; shift 2 2>/dev/null || usage
[[ "$repo" == */* ]] && [[ "$id" =~ ^[0-9]+$ ]] || usage
track="" tokens=true
while [ $# -gt 0 ]; do
  case "$1" in
    --tracking) [ -n "${2:-}" ] || usage; track="$2"; shift 2 ;;
    --no-tokens) tokens=false; shift ;;
    *) usage ;;
  esac
done

run="$(gh_t api "repos/$repo/actions/runs/$id" 2>/dev/null | tr -d '\r')" \
  || { echo "optivem: run-report.sh: could not read run $id of $repo" >&2; exit 1; }
jobs="$(gh_t api --paginate "repos/$repo/actions/runs/$id/jobs?per_page=100" --jq '.jobs[]' 2>/dev/null | tr -d '\r')" \
  || { echo "optivem: run-report.sh: could not read the jobs of run $id of $repo" >&2; exit 1; }
sha7="$(jq -r '.head_sha[0:7]' <<<"$run")"

# Tokens: the tracking issue's progress-table row for this commit (`| ... | <tokens> | <sha> |`).
tok="" tref=""
if $tokens; then
  [ -n "$track" ] || track="$(bash "$here/config.sh" --get homeRepo 2>/dev/null | tr -d '\r')"
  [ -n "$track" ] && [ "$track" != none ] || track="$repo"
  hit="$(gh_t api -X GET search/issues -f q="repo:$track is:issue in:title \"Implement run\" $sha7" -f per_page=1 \
    --jq '.items[0] // empty | "\(.number)\t\(.body // "" | gsub("\r"; ""))"' 2>/dev/null)" || hit=""
  if [ -n "$hit" ]; then
    tok="$(cut -f2- <<<"$hit" | awk -F'|' -v s="$sha7" 'NF >= 4 {
        t = $(NF-2); h = $(NF-1); gsub(/ /, "", t); gsub(/ /, "", h)
        if (h != "" && (index(h, s) == 1 || index(s, h) == 1) && t ~ /^[0-9]+$/) { print t; exit } }')"
    [ -n "$tok" ] && tref="$track#${hit%%$'\t'*}"
  fi
fi

failed=""
mapping="$(bash "$here/pipeline-status.sh" --jq)"
if [[ "$(jq -r '.conclusion // ""' <<<"$run")" =~ ^(failure|timed_out|startup_failure|action_required)$ ]]; then
  err="$(bash "$here/repo.sh" run-log "$repo" "$id" --errors 2>/dev/null | tr -d '\r' | grep -m1 .)" || err=""
  failed="$err"
fi

jq -rs --argjson run "$run" --arg repo "$repo" --arg tok "$tok" --arg tref "$tref" --arg err "$failed" "$mapping"'
  def hm: if . then .[11:16] + "Z" else "?" end;
  def secs: if . then fromdateiso8601 else null end;
  def dur: if . == null then "?" elif . >= 3600 then "\(. / 3600 | floor)h\(. % 3600 / 60 | floor)m"
           else "\(. / 60 | floor)m" end;
  def names: map(.name) | if length > 4 then (.[0:3] | join(", ")) + ", … (\(length) jobs)" else join(", ") end;
  . as $jobs
  | ($run.head_commit.message // "") as $msg
  | ([$msg | scan("(?<![\\w/])([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)?#([0-9]+)")
      | "\(if .[0] then .[0] else $repo end)#\(.[1])"] | unique) as $refs
  | ($run.run_started_at // $run.created_at) as $start
  | ([$jobs[] | .completed_at, .started_at | select(.)] + [$run.updated_at] | max) as $last
  | ($run.status == "completed") as $done
  | (if $done then (($run.updated_at | secs) - ($start | secs)) else (($last | secs) - ($start | secs)) end) as $el
  | pstatus($run.status; $run.conclusion) as $state
  | "Run \($run.id) (\($run.html_url)): \($state). It tests commit \($run.head_sha[0:7])"
    + (if ($refs | length) > 0 then " (\($refs | join(", ")))" else "" end) + ".",
    "Started \($start | hm), \(if $done then "ended" else "last activity" end) \($last | hm), \($el | dur) elapsed"
    + (if $tok != "" then "; \($tok) tokens of Claude work (\($tref))" else "" end) + ".",
    "",
    ($jobs | map(. + {shown: pstatus(.status; .conclusion)})) as $jobs
    | if ($state | startswith("🔴")) then
        ($jobs | map(select(.shown | startswith("🔴")))) as $red
        | if ($red | length) == 0 then "\($state): no failed job" + (if $err != "" then ": \($err)" else "" end)
          else $red[] | "\(.shown): \(.name)" + (if $err != "" then " — \($err)" else "" end) end
      else
        "| Job | Status |", "|---|---|",
        ( $jobs | group_by(.shown)
          | sort_by(.[0].shown as $s | ["🟢", "🟡", "⚪", "🔴", "⚫", "❓"] | map(. as $m | $s | startswith($m)) | index(true))
          | .[]
          | .[0].shown as $s
          | "| \(names) | \($s)"
            + (if $s == "🟡 in progress" then " (started \(map(.started_at) | min | hm)–\(map(.started_at) | max | hm))" else "" end)
            + " |" )
      end' <<<"$jobs"
