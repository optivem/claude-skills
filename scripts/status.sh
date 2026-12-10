#!/usr/bin/env bash
# The counting behind /optivem:board (read-only, REST apart from board.sh on a board): per repo the open tickets
# per status, the pipelines and what waits on the user. The skill only formats and explains the output.
# Usage: status.sh [-C <dir>] [--workspace | --scope | --repo <x>...]
#   (default)    the repo of the clone (-C, default: the current directory)
#   --repo <x>   (repeatable) only the named repos (<owner/repo>, a folder name or a path, as workspace.sh --repo), same order as --workspace
#   --workspace  every repo `workspace.sh --code-workspace` lists, in `repoPriority` order (then alphabetically)
#   --scope      every repo `workspace.sh --scope` lists (the default scope: the repos file), in the file order; fails when there is none
# Output, tab-separated, one fact per line, each starting with <owner/repo>:
#   source  board | labels | priority <why: board.sh exit 3 opted out, 4 no board, 5 unreachable>
#   status  <status name>  <role[,role]>  <count>    per status set in statuses.* (board or labels), board order
#   status  (intake)  -  <count>                     open issues on no status (board only)
#   ready   <ref>  <title>                           the top 3 of ready
#   priority  <P0|P1|P2|P3|assigned|deferred>  <count> without a board or status labels (no label = P2)
#   pipeline  <actions.sh fields: pass | none | error <msg> | fail <workflow> <sha7> <run-id> <url> tracked <#N,..> <run|title|body-weak|error> | untracked [stale <N>d] | waiting <workflow> <sha7> <run-id> <url> <env> <N>h overdue|ok>
#   pipeline  custom  <command>                      actionsStatusCommand is set: run it instead
#   waiting  <decision|deferred|human|review|qa>  #<N>  <title>
#   stability  <closed>  <reopened>  <bugs>  <refs>  post-close stability (optivem/claude-skills#504): of the tickets closed
#                in the last 7 days, how many were reopened after closing and how many pipeline Bugs ("Pipeline red: "
#                titles) filed in those days name one of them (#N); <refs> the reopened tickets and the Bugs, comma-
#                separated (empty when none). `stability error <message>` when the events can't be read
#   last-run  #<N>  <open|closed>  <ticked>/<boxes>  <title>   in the tracking repo (strategyRepo; none: no line)
#   run  <ref>  <ticked>/<total>  <stale|ok>  <kind>  <age>h  <title>   an open run ticket of the tracking repo (label `run`, run-ticket.sh runs, optivem/claude-skills#600); stale: no update for longer than the runStaleHours setting
#   run-item  <run ref>  <done|open>  <ref>  <title and outcome>   a ticket on that run's checklist
#   run  error  <message>                            the open runs couldn't be read
#   error  <message>                                 the repo couldn't be read; the others are still checked
# The repos are read in parallel; the output is in the list order.
# Exit codes: 0 ok (errors per repo are output lines), 1 no repo, 2 bad arguments.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
board_sh="${OPTIVEM_BOARD_SH:-$here/board.sh}"  # a stub in scripts/tests/status.test.sh

usage() { sed -n '4,7p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
blocked_msg="the board can't be reached from this session; counting by priority label"
. "$here/lib.sh"

dir=. ws=false sc=false repos=()
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --workspace) ws=true; shift ;;
    --scope) sc=true; shift ;;
    --repo) [ -n "${2:-}" ] || usage; repos+=(--repo "$2"); shift 2 ;;
    *) usage ;;
  esac
done
cfg_get() { bash "$here/config.sh" --get "$1" "$2" 2>/dev/null | tr -d '\r'; }

# "<owner/repo> <path>" per repo, in repoPriority order (--scope: in the repos file order).
targets() {
  local prio list
  if [ "${#repos[@]}" -gt 0 ]; then ws=true; fi
  if $sc && [ "${#repos[@]}" -eq 0 ]; then bash "$here/workspace.sh" --scope "$dir" || exit 1; return; fi
  if ! $ws; then echo "$(repo_of "$dir" || exit 1) $dir"; return; fi
  prio="$(cfg_get repoPriority "$dir")"; [ -n "$prio" ] || prio='[]'
  if [ "${#repos[@]}" -gt 0 ]; then list="$(bash "$here/workspace.sh" "${repos[@]}" "$dir")" || exit 1
  else list="$(bash "$here/workspace.sh" --code-workspace "$dir")" || exit 1; fi
  awk '{ r = $1; p = $0; sub(/^[^ ]+ /, "", p); n = r; sub(/^.*\//, "", n); print n "\t" r "\t" p }' <<<"$list" \
    | jqr -R -s --argjson p "$prio" 'split("\n") | map(select(length > 0) | split("\t"))
        | sort_by([(($p | index([.[0]])) // 1e9), .[0]]) | .[] | "\(.[1]) \(.[2])"'
}

roles=(backlog ready inProgress inReview inAcceptance inQa)

one() {
  local repo="$1" path="$2" issues src rc out role name seen="" listed="" r ready_out first_rc
  issues="$(ghs api --paginate "repos/$repo/issues?state=open&per_page=100" \
    --jq '.[] | select(.pull_request | not) | select([.labels[].name | ascii_downcase] | index(["run"]) | not) | {number, title, body: (.body // ""), labels: [.labels[].name],
           assigned: (.assignees | length > 0)}' 2>/dev/null)" \
    || { printf '%s\terror\tcould not list the open issues\n' "$repo"; return; }
  say() { printf '%s\t%s\n' "$repo" "$(IFS=$'\t'; echo "$*")"; }

  # Statuses: board or labels via board.sh; exit 3/4/5 counts by priority instead.
  out="$(bash "$board_sh" -C "$path" list backlog 2>/dev/null)"; first_rc=$?
  if [ "$first_rc" -eq 0 ]; then
    src="$(bash "$board_sh" -C "$path" source 2>/dev/null)"; [ -n "$src" ] || src=board
    say source "$src"
    for role in "${roles[@]}"; do
      name="$(cfg_get "statuses.$role" "$path")"; [ -n "$name" ] || continue
      if grep -qxF "$name" <<<"$seen"; then continue; fi
      seen+="$name"$'\n'
      r="$role"
      for x in "${roles[@]}"; do
        [ "$x" != "$role" ] && [ "$(cfg_get "statuses.$x" "$path")" = "$name" ] && r+=",$x"
      done
      if [ "$role" = backlog ]; then rc=0; else out="$(bash "$board_sh" -C "$path" list "$role" 2>/dev/null)"; rc=$?; fi
      if [ "$rc" -ne 0 ]; then say status "$name" "$r" "error (board.sh exit $rc)"; continue; fi
      say status "$name" "$r" "$(grep -c . <<<"$out")"
      listed+="$(awk '{ print $2 }' <<<"$out")"$'\n'
      case ",$r," in *,ready,*) ready_out="$(head -3 <<<"$out")"
        [ -z "$ready_out" ] || while IFS= read -r l; do
          say ready "$(awk '{ print $2 }' <<<"$l")" "$(cut -d' ' -f3- <<<"$l")"; done <<<"$ready_out" ;; esac
      case "$role" in inReview|inQa)
        [ -z "$out" ] || while IFS= read -r l; do
          say waiting "$([ "$role" = inReview ] && echo review || echo qa)" "$(awk '{ print $2 }' <<<"$l")" \
            "$(cut -d' ' -f3- <<<"$l")"; done <<<"$out" ;; esac
    done
    if [ "$src" = board ]; then
      say status "(intake)" - "$(jqr -s --arg l "$listed" '($l | split("\n")) as $on
        | [.[] | select(("#\(.number)" | IN($on[])) | not)] | length' <<<"$issues")"
    fi
  else
    case "$first_rc" in 3) why="opted out (repoBoard: none)" ;; 4) why="no open board" ;;
      5) why="board unreachable from this session" ;; *) why="board.sh exit $first_rc" ;; esac
    say source priority "$why"
    jqr -s --arg r "$repo" '
      (map([.labels[] | ascii_upcase | select(test("^P[0-3]$"))] | sort | .[0] // "P2") | group_by(.)
        | map({key: .[0], value: length}) | from_entries) as $p
      | (["P0","P1","P2","P3"][] | "\($r)\tpriority\t\(.)\t\($p[.] // 0)"),
        "\($r)\tpriority\tassigned\t\(map(select(.assigned)) | length)",
        "\($r)\tpriority\tdeferred\t\(map(select(.labels | index(["deferred"]))) | length)"' <<<"$issues"
  fi

  # Pipelines.
  cmd="$(cfg_get actionsStatusCommand "$path")"
  if [ -n "$cmd" ]; then say pipeline custom "$cmd"
  else bash "$here/actions.sh" --repo "$path" 2>/dev/null | awk -v r="$repo" 'BEGIN { FS = OFS = "\t" } $1 == r { $1 = r OFS "pipeline" } 1'
  fi

  # Post-close stability: issue events (closed / reopened) and the issues touched in the last 7 days.
  local cutoff ev bugs
  cutoff="$(date -u -d '7 days ago' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-7d +%Y-%m-%dT%H:%M:%SZ)"
  if ev="$(ghs api --paginate "repos/$repo/issues/events?per_page=100" --jq '.[] | select(.event == "closed" or .event == "reopened")
        | select(.issue.pull_request | not) | {e: .event, n: .issue.number, t: .created_at}' 2>/dev/null)"      && bugs="$(ghs api --paginate "repos/$repo/issues?state=all&since=$cutoff&per_page=100" --jq '.[] | select(.pull_request | not)
        | select(.title | startswith("Pipeline red: ")) | {n: .number, t: .created_at, text: (.title + "
" + (.body // ""))}' 2>/dev/null)"; then
    jqr -n --arg r "$repo" --arg c "$cutoff" --argjson ev "$(jq -s . <<<"$ev")" --argjson b "$(jq -s . <<<"$bugs")" '
      ($ev | map(select(.e == "closed" and .t >= $c))) as $cl
      | ($cl | map(.n) | unique) as $closed
      | [$closed[] as $n | ([$cl[] | select(.n == $n) | .t] | min) as $at
         | select(any($ev[]; .e == "reopened" and .n == $n and .t > $at)) | $n] as $reopened
      | ($r | ascii_downcase | gsub("\\."; "\\.")) as $re
      | [$b[] | select(.t >= $c) | . as $x | ($x.text | ascii_downcase) as $t
         | select(any($closed[]; . as $n | $x.n != $n
             and ($t | test("(^|[^0-9a-z_/])#\($n)([^0-9]|$)") or test("(^|[^0-9a-z_.-])\($re)#\($n)([^0-9]|$)"))))] as $bug
      | "\($r)	stability	\($closed | length)	\($reopened | length)	\($bug | length)	\(($reopened | map("#\(.)")) + ($bug | map("#\(.n)")) | join(","))"'
  else say stability error "could not read the issue events"; fi

  # Waiting on the user, from the same list.
  jqr -s --arg r "$repo" "$nld_jq"'.[] | . as $i
    | ((select((.title | test("^Decide:"; "i")) or (.body | test("(?m)^## Open questions"))
         or (.body | split("\n## ") | any(.[]; test("^(## )?Decisions") and test("(?m)^\\s*- \\[ \\]")))
         or ((any(.labels[]; ascii_downcase | IN("decision", "discussion"))) and (.body | no_longer_decision | not))) | "decision"),
       (select(.labels | index(["deferred"])) | "deferred"),
       (select(.labels | index(["human"])) | "human"))
    | "\($r)\twaiting\t\(.)\t#\($i.number)\t\($i.title)"' <<<"$issues"
}

list="$(targets)" || { echo "optivem: could not resolve the repo(s) of '$dir'" >&2; exit 1; }
[ -n "$list" ] || { echo "optivem: no repo found for '$dir'" >&2; exit 1; }
# The repos are read in parallel (one background job each, 1-3 minutes per repo, mostly the pipelines), so a
# multi-repo read takes as long as the slowest repo, not the sum (optivem/home#51); the output keeps the list order.
first_repo="" out_dir="$(mktemp -d)" n=0
trap 'rm -rf "$out_dir"' EXIT
while read -r repo path; do
  [ -n "${repo:-}" ] || continue
  [ -n "$first_repo" ] || first_repo="$repo"
  one "$repo" "$path" >"$out_dir/$n" </dev/null &
  n=$((n + 1))
done <<<"$list"
wait
for ((i = 0; i < n; i++)); do cat "$out_dir/$i"; done

# The last implement run, in the tracking repo.
track="$(cfg_get strategyRepo "$dir")"
[ "$track" = none ] && exit 0
[ -n "$track" ] || track="$first_repo"
# The open runs (one query), then the last run.
run_ticket_sh="${OPTIVEM_RUN_TICKET_SH:-$here/run-ticket.sh}"  # a stub in scripts/tests/status.test.sh
if runs="$(bash "$run_ticket_sh" -C "$dir" runs --repo "$track" 2>&1)"; then
  [ -z "$runs" ] || tr -d '\r' <<<"$runs" | awk -v t="$track" 'BEGIN { FS = OFS = "\t" } { if ($1 == "item") $1 = "run-item"; print t, $0 }'
else
  printf '%s\trun\terror\t%s\n' "$track" "$(tr -d '\r' <<<"$runs" | head -n1)"
fi
gh api -X GET search/issues -f q="repo:$track is:issue in:title \"Implement run\"" -f sort=created -f per_page=1 \
  --jq '.items[] | [.number, .state, ((.body // "") | [scan("(?m)^\\s*- \\[[ xX]\\]")] | length),
         ((.body // "") | [scan("(?m)^\\s*- \\[[xX]\\]")] | length), .title]
       | "#\(.[0])\t\(.[1])\t\(.[3])/\(.[2])\t\(.[4])"' 2>/dev/null \
  | while IFS= read -r l; do printf '%s\tlast-run\t%s\n' "$track" "$l"; done || true
