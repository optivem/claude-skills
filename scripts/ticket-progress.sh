#!/usr/bin/env bash
# Where given tickets stand (optivem/claude-skills#649), read-only: one block per ticket for `/optivem:progress <ref>`.
#
# Usage: ticket-progress.sh [-C <clone dir>] [<ref>...]
#   <ref>: owner/repo#N, or #N / N for the clone's repo. No refs: the tickets in progress in the clone's repo
#   (gh-optivem.sh tickets list inProgress); the skill runs it once per repo in scope.
# Per ticket (gh api: 3 REST calls, one more for CI when a commit names it, and one GraphQL query for its Projects v2
# boards), plus one `run-ticket.sh runs` query for the whole call:
#   <ref> <title>
#     state: open | closed <completed|not planned> <YYYY-MM-DD> · status: <native status or status: label | none>
#            · <P0-P3 | no priority> · assignee: <logins | none>[ · waiting: <human, decision, deferred, stuck>]
#     flow: done | closed, not planned | in progress in run <run ref> (open | ticked) | shipped, not verified (<sha>)
#           | in review | in progress, no live run | ready | not refined (no Done when) | backlog
#     commits: <sha> <subject>[; ...] (newest first, at most 3; CI on <sha>: <conclusion | running | no runs>) | none
#     blockers: <ref>[, ...] (open blocked-by links) | none
#     sub-issues: <closed> / <total> done, then one line per sub-issue: <ref> open | closed [not planned] | none
#     checklist: <ticked> / <total> ticked[ (unticked, covered by the closed sub-issues)] | none
#           (the body's checkboxes outside `## Open questions`; covered: the ticket and all its sub-issues are closed,
#           at least one as completed)
#     open questions: <N> unanswered: <first question> | none
#     warning: <open | closed>, but board <title> [still] says <status> (one per open board whose Status doesn't match:
#           closed and not Done, or open and Done; no line when every board matches or it is on none)
#     Next: <what moves it on>
# Commits come from the local clone (`git log --all --grep`, no gh call) when the clone is that ticket's repo; another
# repo's ticket says `commits: not read (no clone of <repo> here)`. A pushed commit (on origin/HEAD as last fetched)
# naming an open ticket makes it shipped, not verified. No logs are read.
# A sub-issue or board read that fails says `sub-issues: could not be read: <why>` or `boards: could not be read:
# <why>` in the block (GraphQL blocked in phone and web sessions, a token without the read:project scope), so it never
# looks like no sub-issues or no mismatch.
# A ref it cannot read (not found, no access) prints `<ref> cannot be read: <why>` and the exit is 1; the others are
# still shown. Never writes.
#
# Exit codes: 0 ok, 1 a ref could not be read, 2 bad arguments, 5 as lib.sh (session block).
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/lib.sh"
bk_defs="$(bash "$here/blocker-kind.sh" jq)"
gh_time_limit
usage() { sed -n '4,6p' "$0" | sed 's/^# //' >&2; exit 2; }
# One short line saying why the last captured gh call ($errf.why) failed with exit <rc>.
why_failed() {
  local rc="$1" w
  if grep -qE 'required scopes|INSUFFICIENT_SCOPES|read:project' "$errf.why"; then
    echo "the token lacks the project scope (read:project; gh auth refresh -s read:project)"; return
  fi
  if grep -q "isn't attached to this session" "$errf.why"; then echo "the repository isn't attached to this session"; return; fi
  if [ "$rc" -eq 5 ]; then echo "GitHub GraphQL is blocked in this session"; return; fi
  if [ "$rc" -eq 124 ]; then echo "gh timed out"; return; fi
  w="$(grep -oE 'HTTP [0-9]+[^(]*' "$errf.why" | head -1)"
  [ -n "$w" ] || w="$(grep -v '^$' "$errf.why" | head -1 | sed 's/^gh: //')"
  echo "${w:-gh exit $rc}"
}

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
  list="$(bash "$here/gh-optivem.sh" tickets -C "$clone" list inProgress)" || { echo "ticket-progress: could not read the tickets in progress" >&2; exit 1; }
  while read -r r _; do [ -n "$r" ] && refs+=("$r"); done <<<"$(tr -d '\r' <<<"$list")"
  [ ${#refs[@]} -gt 0 ] || { echo "No ticket in progress in ${here_repo:-this repo}."; exit 0; }
fi

# The live runs' items, once: `item<TAB><run><TAB>done|open<TAB><ticket><TAB>...` lines.
runs="$(bash "$here/run-ticket.sh" -C "$clone" runs 2>/dev/null | tr -d '\r')" || runs=""

[ ${#refs[@]} -le 1 ] || gh_pace   # a per-ticket batch: slowed down when the allowance is low (#1106)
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
  # Each open blocker names the command that can act on it, by the shared blocker-kind rule (optivem/claude-skills#917).
  blockers="(not read)" acts=""
  if blk="$(ghs api "${status_api[@]}" "repos/$repo/issues/$num/dependencies/blocked_by" --jq '[.[] | select(.state == "open") | {ref: "\(.repository_url | sub(".*/repos/"; ""))#\(.number)", title: (.title // ""), status: (.status.name // ""), labels: [.labels[]?.name]}]' 2>/dev/null)"; then
    if ! blockers="$(jqr 'map(.ref) | join(", ")' <<<"$blk")" || ! acts="$(jqr "$bk_defs"'
        def cmd: blocker_kind as $k
          | if $k == "live-check" or any(.labels[]; ascii_downcase == "human") then "unblock"
            elif $k == "queue-wait" then "implement" elif $k == "outside-wait" then "wait" else "refine" end;
        . as $b | [("unblock", "refine", "implement") as $c | [$b[] | select(cmd == $c) | .ref]
          | select(length > 0) | "/optivem:\($c) \(join(" "))"] | join(", ")' <<<"$blk")"; then
      blockers="(not read)" acts=""
    fi
  fi
  subo=0 subt=0 subdone=0 subrefs="" sublines="" subwhy="" src=0
  subs="$(ghs api --paginate "repos/$repo/issues/$num/sub_issues?per_page=100" --jq '.[] | "\(.repository_url | sub(".*/repos/"; ""))#\(.number)\t\(.state)\t\(.state_reason // "-")"' 2>"$errf.why")" || src=$?
  if [ "$src" -ne 0 ]; then subwhy="$(why_failed "$src")"
  else
    while IFS=$'\t' read -r sref sstate sreason; do
      [ -n "$sref" ] || continue
      subt=$((subt + 1))
      if [ "$sstate" = open ]; then subo=$((subo + 1)); subrefs+="${subrefs:+, }$sref"
      elif [ "$sreason" = not_planned ]; then sstate="closed not planned"
      else subdone=$((subdone + 1)); fi
      sublines+="    $sref $sstate"$'\n'
    done <<<"$(tr -d '\r' <<<"$subs")"
  fi

  IFS=$'\t' read -r title state reason closed status prio assignees waiting refined questions firstq ticked boxes < <(jq -r '
    (.body // "" | gsub("\r"; "")) as $b
    | ([.labels[].name]) as $l
    | ($b | split("\n")) as $lines
    | ([$lines | to_entries[] | select(.value | test("^## *Open questions"))] | .[0].key) as $oq
    | (if $oq == null then [] else [$lines[($oq + 1):][] ] | (.[0:((map(test("^## ")) | index(true)) // length)]) | map(select(test("^\\s*- \\[ \\]"))) end) as $open
    | (reduce $lines[] as $x ({skip: false, fence: false, t: 0, n: 0};
        if ($x | test("^\\s*(```|~~~)")) then .fence |= not
        elif .fence then .
        elif ($x | test("^## ")) then .skip = ($x | test("^## *Open questions"))
        elif .skip or ($x | test("^\\s*[-*] \\[[ xX]\\]") | not) then .
        else .n += 1 | .t += (if ($x | test("^\\s*[-*] \\[[xX]\\]")) then 1 else 0 end) end)) as $c
    | [ .title, .state, (.state_reason // ""), ((.closed_at // "")[0:10]),
        (.status.name // ([$l[] | select(startswith("status:")) | sub("^status: *"; "")] | .[0]) // "none"),
        (([$l[] | ascii_upcase | select(test("^P[0-3]$"))] | sort | .[0]) // "no priority"),
        (([.assignees[].login] | join(", ")) | if . == "" then "none" else . end),
        ([$l[] | select(. == "human" or . == "decision" or . == "deferred" or . == "stuck")] | join(", ")),
        (if ($b | test("(?m)^#+ *Done when")) then "yes" else "no" end),
        ($open | length | tostring),
        ($open[0] // "" | sub("^\\s*- \\[ \\] *"; "") | .[0:120]),
        ($c.t | tostring), ($c.n | tostring)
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
  elif [ "$status" = "In review" ]; then flow="in review"
  elif [ -n "$shipped" ]; then flow="shipped, not verified ($shipped)"
  elif [ "$status" = "In progress" ]; then flow="in progress, no live run"
  elif [ "$refined" = no ]; then flow="not refined (no Done when)"
  elif [ "$status" = Todo ] || [ "$status" = ready ]; then flow="ready"
  else flow="backlog"; fi

  # Projects v2 boards whose Status doesn't match the issue's state (one GraphQL query).
  warnings=() boardwhy="" brc=0 rows=""
  q="query{repository(owner:\"${repo%%/*}\",name:\"${repo#*/}\"){issue(number:$num){projectItems(first:50,includeArchived:false){nodes{project{title closed} fieldValueByName(name:\"Status\"){... on ProjectV2ItemFieldSingleSelectValue{name}}}}}}}"
  boards="$(ghs api graphql -f query="$q" 2>"$errf.why")" || brc=$?
  if [ "$brc" -ne 0 ]; then boardwhy="$(why_failed "$brc")"
  elif ! rows="$(set -o pipefail; jq -r '.data.repository.issue.projectItems.nodes
        | if type != "array" or any(.[]; .project == null) then error("unreadable") else .[] end
        | select(.project.closed != true) | "\(.project.title)\t\(.fieldValueByName.name // "-")"' <<<"$boards" 2>/dev/null | tr -d '\r')"; then
    boardwhy="GitHub did not return every board (a token without access to it?)"
  else
    while IFS=$'\t' read -r board bstatus; do
      [ -n "$board" ] || continue
      if [ "$state" = closed ] && [ "${bstatus,,}" != done ]; then
        if [ "$bstatus" = - ]; then warnings+=("closed, but board $board has no status")
        else warnings+=("closed, but board $board still says $bstatus"); fi
      elif [ "$state" != closed ] && [ "${bstatus,,}" = done ]; then warnings+=("open, but board $board says $bstatus"); fi
    done <<<"$rows"
  fi

  # Next: what moves it on.
  if [ "$state" = closed ]; then next="nothing, it is closed"
  elif [ -n "$blockers" ] && [ "$blockers" != "(not read)" ]; then next="wait for $blockers (or $acts)"
  elif [[ ",$waiting," == *",human"* ]]; then next="/optivem:unblock (a human ticket waits on you)"
  elif [[ "$waiting" == *decision* || "$waiting" == *stuck* || "$waiting" == *deferred* ]] || [ "${questions:-0}" != 0 ] || [ "$refined" = no ]; then next="/optivem:refine $ref"
  elif [[ "$flow" == "in progress in run"* ]]; then next="wait for run ${run_line%% *} (/optivem:progress shows it)"
  elif [[ "$flow" == shipped* ]]; then next="/optivem:implement $ref (verifies it and closes it)"
  elif [ "$flow" = "in progress, no live run" ]; then next="/optivem:implement (returns it to ready, then works it)"
  elif [ "$flow" = ready ] && [ "$subo" != 0 ]; then next="/optivem:implement $subrefs (its open sub-issues first)"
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
  if [ -n "$subwhy" ]; then echo "  sub-issues: could not be read: $subwhy"
  elif [ "$subt" = 0 ]; then echo "  sub-issues: none"
  else echo "  sub-issues: $((subt - subo)) / $subt done"; printf '%s' "$sublines"; fi
  covered=""
  if [ "$state" = closed ] && [ "$ticked" != "$boxes" ] && [ "$subdone" != 0 ] && [ "$subo" = 0 ]; then covered=" (unticked, covered by the closed sub-issues)"; fi
  if [ "$boxes" = 0 ]; then echo "  checklist: none"; else echo "  checklist: $ticked / $boxes ticked$covered"; fi
  if [ "${questions:-0}" = 0 ]; then echo "  open questions: none"; else echo "  open questions: $questions unanswered: $firstq"; fi
  [ -z "$boardwhy" ] || echo "  boards: could not be read: $boardwhy"
  [ ${#warnings[@]} -eq 0 ] || printf '  warning: %s\n' "${warnings[@]}"
  echo "  Next: $next"
done
rm -f "$errf.why"
exit "$rc"
