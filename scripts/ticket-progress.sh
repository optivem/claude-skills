#!/usr/bin/env bash
# Where given tickets stand (optivem/claude-skills#649), read-only: one block per ticket for `/optivem:progress <ref>`.
#
# Usage: ticket-progress.sh [-C <clone dir>] [<ref>...]
#   <ref>: owner/repo#N, or #N / N for the clone's repo. No refs: the tickets in progress in the clone's repo
#   (board.sh list inProgress); the skill runs it once per repo in scope.
# Per ticket (REST, gh api; 4 calls, one more for CI when a commit names it), plus one `run-ticket.sh runs` query for
# the whole call:
#   <ref> <title>
#     state: open | closed <completed|not planned> <YYYY-MM-DD> · status: <native status or status: label | none>
#            · <P0-P3 | no priority> · assignee: <logins | none>[ · waiting: <human, decision, deferred, stuck>]
#     flow: done | closed, not planned | in progress in run <run ref> (open | ticked) | shipped, not verified (<sha>)
#           | in review | in progress, no live run | ready | not refined (no Done when) | backlog
#     commits: <sha> <subject>[; ...] (newest first, at most 3; CI on <sha>: <conclusion | running | no runs>) | none
#     blockers: <ref>[, ...] (open blocked-by links) | none
#     sub-issues: <open> open of <total>: <open refs> | none
#     open questions: <N> unanswered: <first question> | none
#     Next: <what moves it on>
# Commits come from the local clone (`git log --all --grep`, no gh call) when the clone is that ticket's repo; another
# repo's ticket says `commits: not read (no clone of <repo> here)`. A pushed commit (on origin/HEAD as last fetched)
# naming an open ticket makes it shipped, not verified. No logs are read.
# A ref it cannot read (not found, no access) prints `<ref> cannot be read: <why>` and the exit is 1; the others are
# still shown. Never writes.
#
# Exit codes: 0 ok, 1 a ref could not be read, 2 bad arguments, 5 as lib.sh (session block).
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/lib.sh"
gh_time_limit
usage() { sed -n '4,6p' "$0" | sed 's/^# //' >&2; exit 2; }

clone="." refs=()
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] || usage; clone="$2"; shift 2 ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) refs+=("$1"); shift ;;
  esac
done
here_repo="$(repo_of "$clone" 2>/dev/null)" || here_repo=""

if [ ${#refs[@]} -eq 0 ]; then
  list="$(bash "$here/board.sh" -C "$clone" list inProgress)" || { echo "ticket-progress: could not read the tickets in progress" >&2; exit 1; }
  while read -r r _; do [ -n "$r" ] && refs+=("$r"); done <<<"$(tr -d '\r' <<<"$list")"
  [ ${#refs[@]} -gt 0 ] || { echo "No ticket in progress in ${here_repo:-this repo}."; exit 0; }
fi

# The live runs' items, once: `item<TAB><run><TAB>done|open<TAB><ticket><TAB>...` lines.
runs="$(bash "$here/run-ticket.sh" -C "$clone" runs 2>/dev/null | tr -d '\r')" || runs=""

rc=0 first=true
for raw in "${refs[@]}"; do
  case "$raw" in
    */*#*) ref="$raw" ;;
    \#*|[0-9]*) [ -n "$here_repo" ] || { echo "$raw cannot be read: no repo for a bare number here (use owner/repo#N)"; rc=1; continue; }
                ref="$here_repo#${raw#\#}" ;;
    *) echo "$raw cannot be read: not a ticket ref (owner/repo#N or #N)"; rc=1; continue ;;
  esac
  repo="${ref%#*}" num="${ref##*#}"
  case "$num" in ''|*[!0-9]*) echo "$raw cannot be read: not a ticket ref (owner/repo#N or #N)"; rc=1; continue ;; esac
  $first || echo; first=false

  if ! issue="$(ghs api "${status_api[@]}" "repos/$repo/issues/$num" 2>"$errf.why")"; then
    why="$(grep -oE 'HTTP [0-9]+[^(]*' "$errf.why" | head -1)"; echo "$ref cannot be read: ${why:-$(head -1 "$errf.why")}"; rc=1; continue
  fi
  if [ "$(jq -r 'has("pull_request")' <<<"$issue")" = true ]; then echo "$ref cannot be read: it is a pull request"; rc=1; continue; fi
  blockers="$(ghs api "repos/$repo/issues/$num/dependencies/blocked_by" --jq '[.[] | select(.state == "open") | "\(.repository_url | sub(".*/repos/"; ""))#\(.number)"] | join(", ")' 2>/dev/null)" || blockers="(not read)"
  subs="$(ghs api "repos/$repo/issues/$num/sub_issues" --jq '[.[] | {r: "\(.repository_url | sub(".*/repos/"; ""))#\(.number)", o: (.state == "open")}] | "\(map(select(.o)) | length) \(length) \(map(select(.o) | .r) | join(", "))"' 2>/dev/null)" || subs="(not read)"

  IFS=$'\t' read -r title state reason closed status prio assignees waiting refined questions firstq < <(jq -r '
    (.body // "" | gsub("\r"; "")) as $b
    | ([.labels[].name]) as $l
    | ($b | split("\n")) as $lines
    | ([$lines | to_entries[] | select(.value | test("^## *Open questions"))] | .[0].key) as $oq
    | (if $oq == null then [] else [$lines[($oq + 1):][] ] | (.[0:((map(test("^## ")) | index(true)) // length)]) | map(select(test("^\\s*- \\[ \\]"))) end) as $open
    | [ .title, .state, (.state_reason // ""), ((.closed_at // "")[0:10]),
        (.status.name // ([$l[] | select(startswith("status:")) | sub("^status: *"; "")] | .[0]) // "none"),
        (([$l[] | ascii_upcase | select(test("^P[0-3]$"))] | sort | .[0]) // "no priority"),
        (([.assignees[].login] | join(", ")) | if . == "" then "none" else . end),
        ([$l[] | select(. == "human" or . == "decision" or . == "deferred" or . == "stuck")] | join(", ")),
        (if ($b | test("(?m)^#+ *Done when")) then "yes" else "no" end),
        ($open | length | tostring),
        ($open[0] // "" | sub("^\\s*- \\[ \\] *"; "") | .[0:120])
      ] | map(if . == "" then "-" else . end) | @tsv' <<<"$issue" | tr -d '\r')
  [ "$waiting" = - ] && waiting=""

  # Commits naming it, from the local clone of its repo.
  commits="" ci="" shipped=""
  if [ "$repo" = "$here_repo" ]; then
    commits="$(git -C "$clone" log --all --format='%h %s' -F --grep="$ref" 2>/dev/null | head -3 | tr -d '\r')"
    if [ -n "$commits" ]; then
      newest="${commits%% *}"
      if git -C "$clone" rev-parse -q --verify origin/HEAD >/dev/null 2>&1; then
        shipped="$(git -C "$clone" log origin/HEAD --format=%h -F --grep="$ref" 2>/dev/null | head -1 | tr -d '\r')"
      fi
      full="$(git -C "$clone" rev-parse "$newest" 2>/dev/null | tr -d '\r')"
      ci="$(ghs api "repos/$repo/actions/runs?head_sha=$full&per_page=20" --jq '[.workflow_runs[] | .conclusion // "running"] | if length == 0 then "no runs" elif any(. == "failure") then "failure" elif any(. == "running") then "running" else (unique | join(", ")) end' 2>/dev/null)" || ci="not read"
    fi
  fi

  run_line="$(awk -F'\t' -v t="$ref" '$1 == "item" && $4 == t { print $2 " " $3; exit }' <<<"$runs")"
  if [ "$state" = closed ]; then
    if [ "$reason" = not_planned ]; then flow="closed, not planned"; else flow="done"; fi
  elif [ -n "$run_line" ] && [ "${run_line#* }" = open ]; then flow="in progress in run ${run_line%% *} (open)"
  elif [ -n "$shipped" ]; then flow="shipped, not verified ($shipped)"
  elif [ "$status" = "In review" ]; then flow="in review"
  elif [ "$status" = "In progress" ]; then flow="in progress, no live run"
  elif [ "$refined" = no ]; then flow="not refined (no Done when)"
  elif [ "$status" = Todo ] || [ "$status" = ready ]; then flow="ready"
  else flow="backlog"; fi

  read -r subo subt subrefs <<<"$subs"
  # Next: what moves it on.
  if [ "$state" = closed ]; then next="nothing, it is closed"
  elif [ -n "$blockers" ] && [ "$blockers" != "(not read)" ]; then next="wait for $blockers (or /optivem:unblock)"
  elif [[ ",$waiting," == *",human"* ]]; then next="/optivem:unblock (a human ticket waits on you)"
  elif [[ "$waiting" == *decision* || "$waiting" == *stuck* || "$waiting" == *deferred* ]] || [ "${questions:-0}" != 0 ] || [ "$refined" = no ]; then next="/optivem:refine $ref"
  elif [[ "$flow" == "in progress in run"* ]]; then next="wait for run ${run_line%% *} (/optivem:progress shows it)"
  elif [[ "$flow" == shipped* ]]; then next="/optivem:implement $ref (verifies it and closes it)"
  elif [ "$flow" = "in progress, no live run" ]; then next="/optivem:implement (returns it to ready, then works it)"
  elif [ "$flow" = ready ] && [ "${subo:-0}" != 0 ] && [ "$subs" != "(not read)" ]; then next="/optivem:implement $subrefs (its open sub-issues first)"
  elif [ "$flow" = ready ]; then next="/optivem:implement $ref"
  else next="/optivem:refine $ref"; fi

  closed_part=""; [ "$state" = closed ] && closed_part=" ${reason/not_planned/not planned} $closed"
  echo "$ref $title"
  echo "  state: $state${closed_part} · status: $status · $prio · assignee: $assignees${waiting:+ · waiting: $waiting}"
  echo "  flow: $flow"
  if [ "$repo" != "$here_repo" ]; then echo "  commits: not read (no clone of $repo here)"
  elif [ -n "$commits" ]; then echo "  commits: $(paste -sd';' - <<<"$commits" | sed 's/;/; /g') (CI on ${commits%% *}: $ci)"
  else echo "  commits: none"; fi
  echo "  blockers: ${blockers:-none}"
  if [ "$subs" = "(not read)" ]; then echo "  sub-issues: (not read)"
  elif [ "${subt:-0}" = 0 ]; then echo "  sub-issues: none"
  else echo "  sub-issues: $subo open of $subt${subrefs:+: $subrefs}"; fi
  if [ "${questions:-0}" = 0 ]; then echo "  open questions: none"; else echo "  open questions: $questions unanswered: $firstq"; fi
  echo "  Next: $next"
done
rm -f "$errf.why"
exit "$rc"
