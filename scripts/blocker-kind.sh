#!/usr/bin/env bash
# The one blocker-kind rule (optivem/claude-skills#811, decided on #785): what an open blocked-by link means, for the
# dashboard and every gate (board, refine's Ready rule, implement's blocked check), so they never disagree.
# Usage: blocker-kind.sh link [<json>]     one kind per blocker: a JSON object or array, as the argument or on stdin
#        blocker-kind.sh ticket [<json>]   one kind for a ticket from the JSON array of its blockers
#        blocker-kind.sh jq                print the jq definitions (blocker_kind, ticket_block_kind) for a caller's filter
#        blocker-kind.sh human-step [-C <clone dir>] [<links file>]    blockers that only a human step keeps open (below)
# A blocker is an object: status (the blocker's status name, "Backlog", "Todo"/"Ready", "In progress", ...; null or
#   missing: no status or outside the repos read), labels (names or {name} objects), optional stuck (bool), outside
#   (bool: in a repo outside the caller's run scope), state (a closed one is "closed" and never counts) and title (a
#   "Decide:" title is a decision), unread (bool: in a repo the caller did not read, so its status is unknown; set only
#   by a caller that reads whole repos, the dashboard, optivem/claude-skills#885) and inherited (the blocker's own ticket
#   kind when it is itself blocked, resolved by the caller down the chain, optivem/claude-skills#885).
# The kinds of one link, first match wins:
#   live-check      a `live-check` blocker: the code shipped, only a person's check is left; it never blocks
#                   (the same for `pending-verification`: fixed, waits for its reporter, optivem/claude-skills#960)
#   parked          a `deferred` (or `parked`) blocker: the work waits on purpose until the user un-defers it
#   needs-you       a `human` or `decision` blocker, or a stuck one: the user acts next (/optivem:unblock for a human step, /optivem:refine for a question)
#   needs-refining  a `spike` blocker (its findings refine the ticket it blocks, whatever its status), or one outside
#                   the run's scope (outside): /optivem:refine
#   unknown         a blocker in a repo not read (unread): its status can't be told
#   outside-wait    a blocker In review: coded and pushed, it waits for something outside the run (a deploy, a step after it,
#                   a test, a PR review), which implement can't clear: blocked until it closes (optivem/claude-skills#1103)
#   queue-wait      a blocker that is Ready or In progress: nobody acts, implement clears it; not blocked
#   <inherited>     a blocker in Backlog or with no status that is itself held (its inherited kind blocks): the kind at
#                   the root of the chain, so a ticket behind a human ticket needs you, behind deferred work is parked
#   needs-refining  any other blocker in Backlog or with no status: /optivem:refine
# A ticket's kind, first found among its links: needs-you, needs-refining, unknown, parked, outside-wait, queue-wait,
# live-check; none with no open link. needs-you, needs-refining, unknown, parked and outside-wait block (hold a ticket out
# of Ready); the dashboard counts only the first three and outside-wait as Blocked: a parked ticket waits on the user's own deferral.
# human-step (optivem/claude-skills#1036, triage's Stale blockers; the one subcommand that reads GitHub, through prework.sh,
# read-only; it changes no kind above): the blockers whose code is on the default branch and whose only remaining work is
# a human step, with the tickets they hold. The links are `issue.sh blockers` output (the argument, or stdin). One JSON line
# per blocker, none when there is none:
#   {"blocker","verdict","commits":["<sha>",...],"left":["<human ticket>",...],"why","holds":["<held ticket>",...]}
#   human-step  commits on the default branch name it, it is In review or itself a `human` ticket, and every open blocker
#               of it is a `human` or `live-check` one (left: those, or itself when it has none)
#   check       In review with commits and no open blocker: what is left is in no field; the caller reads the ticket
#   unproven    the code or what is left can't be read (no clone, not read, only parking commits, no status): never assumed
# Left out: a blocker no commit names, one Ready or In progress, one that waits on a ticket which is not a human step, and
# a `live-check`, `pending-verification`, `deferred`, `parked`, `decision` or `spike` one.
# Exit codes: 0 printed, 1 the tickets could not be read (human-step), 2 bad arguments or JSON.
set -uo pipefail

defs='
def blocks_kind: IN("needs-you", "needs-refining", "unknown", "parked", "outside-wait");
def blocker_kind:
  ((.labels // []) | map(if type == "object" then (.name // "") else . end | ascii_downcase)) as $l
  | ((.status // "") | if type == "object" then (.name // "") else . end | ascii_downcase) as $s
  | if ((.state // "open") | ascii_downcase) == "closed" then "closed"
    elif any($l[]; IN("live-check", "pending-verification")) then "live-check"
    elif any($l[]; IN("deferred", "parked")) then "parked"
    elif any($l[]; IN("human", "decision", "discussion", "stuck")) or (.stuck // false) or ((.title // "") | test("^Decide:"; "i")) then "needs-you"
    elif any($l[]; . == "spike") or (.outside // false) then "needs-refining"
    elif .unread // false then "unknown"
    elif $s == "in review" then "outside-wait"
    elif $s | IN("todo", "ready", "in progress") then "queue-wait"
    elif (.inherited // null) != null and (.inherited | blocks_kind) then .inherited
    else "needs-refining" end;
def ticket_block_kind:
  [.[] | blocker_kind] as $k
  | first(("needs-you", "needs-refining", "unknown", "parked", "outside-wait", "queue-wait", "live-check") as $x | select($k | index($x)) | $x) // "none";
'

human_step() {
  local dir=. links="" here out held open nodes more
  while [ $# -gt 0 ]; do
    case "$1" in
      -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
      -*) usage ;;
      *) [ -z "$links" ] || usage; links="$1"; shift ;;
    esac
  done
  here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  if [ -n "$links" ]; then
    [ -r "$links" ] || { echo "optivem: blocker-kind: cannot read the links file '$links'" >&2; exit 2; }
    out="$(tr -d '\r' <"$links")"
  else out="$(tr -d '\r')"; fi
  # {"<open blocker>": [<held>, ...]} from the tab-separated lines: ticket, blocker, open|closed, reason.
  held="$(jq -R -s -c 'split("\n") | map(select(length > 0) | split("\t")
      | if length < 3 or (.[0] | test("#[0-9]+$") | not) or (.[1] | test("#[0-9]+$") | not) then error("bad line") else . end)
    | map(select(.[2] == "open")) | group_by(.[1]) | map({key: .[0][1], value: (map(.[0]) | unique)}) | from_entries' <<<"$out" 2>/dev/null)" \
    || { echo "optivem: blocker-kind: the links are not \`issue.sh blockers\` output" >&2; exit 2; }
  open="$(jq -r 'keys[]' <<<"$held" | tr -d '\r')"
  [ -n "$open" ] || return 0
  nodes="$(read_tickets "$here" "$dir" $open)" || exit 1
  # The blockers of the blockers, for their labels.
  more="$(jq -r --argjson held "$held" '[.[].blockers[]?] | unique | map(select(in($held) | not)) | .[]' <<<"$(jq -s -c . <<<"$nodes")" | tr -d '\r')"
  [ -z "$more" ] || { more="$(read_tickets "$here" "$dir" $more)" || exit 1; nodes+=$'\n'"$more"; }
  jq -s -c --argjson held "$held" '
    def labels: [(.labels // [])[] | ascii_downcase];
    (map(select(.ref and (.error | not)) | {key: .ref, value: .}) | from_entries) as $t
    | $held | to_entries[] | .key as $b | .value as $holds
    | def line($v; $commits; $left; $why): {blocker: $b, verdict: $v, commits: $commits, left: $left, why: $why, holds: $holds};
    $t[$b] as $r
    | if $r == null then line("unproven"; []; []; "the ticket could not be read")
      else ($r | labels) as $l | (($r.status // "") | ascii_downcase) as $s | ($r.blockers // []) as $o
      | (any($l[]; . == "human")) as $human
      | (($r.shipped // []) - ($r.shipped_uncertain // [])) as $c
      | if any($l[]; IN("live-check", "pending-verification", "deferred", "parked", "decision", "spike")) then empty
        elif ($s == "in review" or $human or ($s == "" and ($o | length) > 0)) | not then empty
        elif any($o[]; . as $x | $t[$x] != null and ($t[$x] | labels | any(. == "human" or . == "live-check") | not)) then empty
        elif any($o[]; $t[.] == null) then line("unproven"; $c; $o; "a ticket it waits on could not be read")
        elif $r.shipped == null then line("unproven"; []; $o; "no clone of its repo, so its commits were not read")
        elif ($r.shipped | length) == 0 then empty
        elif ($c | length) == 0 then line("unproven"; $r.shipped; $o; "its commits only park or disable: read their diff")
        elif $s == "" and ($human | not) then line("unproven"; $c; $o; "no status read, so it is not shown as coded")
        elif ($o | length) > 0 then line("human-step"; $c; $o; "waits only on a human ticket")
        elif $human then line("human-step"; $c; [$b]; "it is itself a human ticket")
        else line("check"; $c; []; "In review with no open blocker: read what is left") end
      end' <<<"$nodes" | tr -d '\r'
}
# read_tickets <scripts dir> <clone dir> <ref>...: prework.sh's line per ticket; a failure that gave no line at all fails.
read_tickets() {
  local here="$1" dir="$2" o rc=0; shift 2
  o="$(bash "${OPTIVEM_PREWORK_SH:-$here/prework.sh}" -C "$dir" "$@" | tr -d '\r')" || rc=$?
  [ -n "$o" ] || { echo "optivem: blocker-kind: prework.sh read none of the tickets (exit $rc): $*" >&2; return 1; }
  printf '%s\n' "$o"
}

usage() { sed -n '4,7p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
input() { if [ -n "${1:-}" ]; then printf '%s' "$1"; else cat; fi; }

case "${1:-}" in
  jq) printf '%s\n' "$defs" ;;
  link) input "${2:-}" | jq -r "$defs"' if type == "array" then .[] else . end | blocker_kind' 2>/dev/null | tr -d '\r' \
          || { echo "optivem: blocker-kind: not a blocker object or array" >&2; exit 2; } ;;
  ticket) input "${2:-}" | jq -r "$defs"' if type == "array" then ticket_block_kind else error("not an array") end' 2>/dev/null | tr -d '\r' \
          || { echo "optivem: blocker-kind: not an array of blockers" >&2; exit 2; } ;;
  human-step) shift; human_step "$@" ;;
  *) usage ;;
esac
