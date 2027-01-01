#!/usr/bin/env bash
# The one next command for an epic (optivem/claude-skills#939), read-only: `/optivem:implement <epic>` and
# `/optivem:refine <epic>` end their hand-back with it, so the user drives a whole epic by alternating the commands this
# line names on one ref, each run taking the epic one step further, until it is done.
#
# Usage: epic-next.sh [-C <clone dir>] <epic ref>
#   <epic ref>: owner/repo#N, or #N / N for the clone's repo.
# Prints one line:
#   Next: /clear, then <command>     the epic still has open work; <command> is the first that applies:
#     /optivem:implement <epic>      a sub-issue implement can work (refined, not held by a label or a blocker), or a
#                                    root blocker in Ready or In progress (queue-wait)
#     /optivem:refine <refs>         sub-issues that are not refined, are stuck or are decisions, root blockers that need
#                                    refining and root blockers that wait on your answer (no `human` label)
#     continue <ref>                 a started trial or hand check (a `live-check` or `human` sub-issue) with a hand-off
#                                    comment ("Hand-off", "continue in a fresh session", "continue at step ..."), once
#                                    every blocker of it is closed: typed as a message in a fresh session
#     /optivem:implement --after-release <refs>   refined sub-issues that only wait on a `Not before:` release
#     /optivem:unblock <refs>        only work a person acts on next is left (`human` sub-issues and root blockers)
#     /optivem:triage <refs>         only deferred (parked) sub-issues or root blockers are left: the user's choice
#   wait <epic>: <ref> <why>, ...    the only open work is in other hands (assigned to someone else, handled by
#                                    gh optivem orchestrate, an ignored label, an outside author) or waits outside the run
#                                    (In review, or blocked by a ticket In review): no command to run
#   done <epic>: no open sub-issue   nothing is left (close.sh closes the epic with its last sub-issue)
# Reads the epic through expand-parent.sh --roots (its open sub-issues, recursively, and their root blockers), the
# sub-issues through one prework.sh call, and only the comments of a hand check whose blockers are all closed
# (comments.sh: the repo's own people only).
#
# Exit codes: 0 printed, 1 a read failed or no rule applies (the message names it; never a guessed line), 2 bad
# arguments, 5 as lib.sh (the repo isn't attached to this session).
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/lib.sh"
usage() { sed -n '6,7p' "$0" | sed 's/^# //' >&2; exit 2; }
die() { echo "optivem: epic-next: $*" >&2; exit 1; }

clone="." epic=""
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] || usage; clone="$2"; shift 2 ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) [ -z "$epic" ] || usage; epic="$1"; shift ;;
  esac
done
[ -n "$epic" ] || usage
case "$epic" in
  */*#*) ;;
  \#*|[0-9]*) repo="$(repo_of "$clone" 2>/dev/null)" && [ -n "$repo" ] \
                || die "can't tell the repo of $clone for $epic; pass owner/repo#N"
              epic="$repo#${epic#\#}" ;;
  *) usage ;;
esac

out="$(bash "$here/expand-parent.sh" -C "$clone" --roots "$epic")"; rc=$?
[ "$rc" -ne 5 ] || exit 5
[ "$rc" -eq 0 ] || die "can't read the sub-issues of $epic (expand-parent.sh exit $rc)"
subs=() roots=()
while IFS= read -r line; do
  line="${line%$'\r'}"
  case "$line" in
    '') ;;
    root\ *) roots+=("$line") ;;
    parent\ *) ;;
    *) subs+=("$line") ;;
  esac
done <<<"$out"
if [ ${#subs[@]} -eq 0 ] || { [ ${#subs[@]} -eq 1 ] && [ "${subs[0]}" = "$epic" ]; }; then
  echo "done $epic: no open sub-issue"; exit 0
fi

pw="$(bash "$here/prework.sh" -C "$clone" "${subs[@]}")"; rc=$?
[ "$rc" -ne 5 ] || exit 5
[ "$rc" -eq 0 ] || die "can't read the sub-issues of $epic (prework.sh exit $rc)"
bad="$(jq -r 'select(.error != null) | .ref' <<<"$pw" | tr -d '\r' | paste -sd' ' -)"
[ -z "$bad" ] || die "can't read $bad (prework.sh error line); run again"

# Each sub-issue's class, first match wins: closed (skipped), wait (pending-verification), parked (deferred), refine (stuck), hand (a
# live-check or human sub-issue whose blockers are all closed: a hand-off candidate), you (human or decision, still
# blocked, or no hand-off), wait (In review: coded, it waits outside the run), refine (a decision, or not refined), wait (refined work implement skips: ignored label, outside author, orchestrate's, assigned
# with no stale claim; checked only after the hand and refine classes, so the user's own hand check is never held),
# release (a Not before wait), ready (refined, not blocked), wait (blocked by a ticket In review), held (blocked: its
# blockers are classified themselves, inside the list or as roots).
classes="$(jq -r '
  ((.labels // []) | map(ascii_downcase)) as $l
  | (.blocked_kind // "none") as $b
  | if .state == "closed" then empty
    elif $l | index("pending-verification") then "wait \(.ref) waits for its reporter"
    elif any($l[]; IN("deferred", "parked")) then "parked \(.ref)"
    elif $l | index("stuck") then "refine \(.ref)"
    elif any($l[]; IN("live-check", "human")) and $b == "none" then "hand \(.ref)"
    elif any($l[]; IN("live-check", "human")) then "you \(.ref)"
    elif $l | index("decision") then "refine \(.ref)"
    elif ((.status // "") | ascii_downcase) == "in review" then "wait \(.ref) In review (waits outside the run)"
    elif .refined != true then "refine \(.ref)"
    elif .ignored != null then "wait \(.ref) ignored label \(.ignored)"
    elif .outside == true then "wait \(.ref) outside author"
    elif .autonomous != null then "wait \(.ref) handled by gh optivem orchestrate"
    elif ((.assignees // []) | length) > 0 and .own_free != true and .stale_claim == null then "wait \(.ref) assigned to \(.assignees | join("+"))"
    elif (.not_before.verdict // "none") | IN("waiting", "unknown") then "release \(.ref)"
    elif $b | IN("none", "queue-wait", "live-check") then "ready \(.ref)"
    elif $b == "outside-wait" then "wait \(.ref) blocked by \([.blocker_kinds[]? | select(.kind == "outside-wait") | .ref] | join("+")) (In review)"
    else "held \(.ref)" end' <<<"$pw" | tr -d '\r')" || die "can't parse prework.sh output for $epic"

pick() { awk -v k="$1" '$1 == k { print $2 }' <<<"$classes"; }
rootpick() { printf '%s\n' "${roots[@]}" | awk -v k="$1" '$1 == "root" && $3 == k { print $2 }'; }
join() { sed '/^$/d' | awk '!seen[$0]++' | paste -sd' ' -; }
next() { echo "Next: /clear, then $1"; exit 0; }

[ -z "$(pick ready)$(rootpick queue-wait)" ] || next "/optivem:implement $epic"
# A needs-you root without the human label is a question (decision, stuck): refine asks it, unblock does not.
asks="" acts=""
if [ ${#roots[@]} -gt 0 ]; then
  mine="$(rootpick needs-you | join)"
  if [ -n "$mine" ]; then
    rw="$(bash "$here/prework.sh" -C "$clone" $mine)"; rc=$?
    [ "$rc" -ne 5 ] || exit 5
    [ "$rc" -eq 0 ] || die "can't read the root blockers of $epic (prework.sh exit $rc)"
    for ref in $mine; do
      human="$(jq -r --arg r "$ref" 'select(.ref == $r and .error == null) | (.labels // []) | map(ascii_downcase) | index("human") != null' <<<"$rw" | tr -d '\r')"
      case "$human" in
        true) acts="$acts $ref" ;;
        false) asks="$asks $ref" ;;
        *) die "can't read $ref (no prework.sh line); run again" ;;
      esac
    done
  fi
fi
refine="$( { pick refine; [ ${#roots[@]} -eq 0 ] || rootpick needs-refining; printf '%s\n' $asks; } | join)"
[ -z "$refine" ] || next "/optivem:refine $refine"
you=""
[ "$(pick hand | grep -c .)" -le 1 ] || gh_pace
for ref in $(pick hand); do
  body="$(bash "$here/comments.sh" "$ref")"; rc=$?
  [ "$rc" -ne 5 ] || exit 5
  [ "$rc" -eq 0 ] || die "can't read the comments of $ref (comments.sh exit $rc)"
  # awk, not grep: no kept comment (none, or only the outside-accounts line) is an empty list, not an error.
  texts="$(awk '/^\{/' <<<"$body" | jq -r '.body // empty')" || die "can't parse the comments of $ref"
  if grep -qiE 'hand-?off|continue in a fresh session|continue at step' <<<"$texts"; then
    next "continue $ref"
  fi
  you="$you $ref"
done
you="$( { printf '%s\n' $you $acts; pick you; } | join)"
[ -z "$you" ] || next "/optivem:unblock $you"
release="$(pick release | join)"
[ -z "$release" ] || next "/optivem:implement --after-release $release"
parked="$( { pick parked; [ ${#roots[@]} -eq 0 ] || rootpick parked; } | join)"
[ -z "$parked" ] || next "/optivem:triage $parked"
waits="$( { awk '$1 == "wait" { $1 = ""; sub(/^ /, ""); print }' <<<"$classes"
            [ ${#roots[@]} -eq 0 ] || rootpick outside-wait | sed '/^$/d; s/$/ blocker In review (waits outside the run)/'; } | paste -sd',' - | sed 's/,/, /g')"
if [ -n "$waits" ]; then echo "wait $epic: $waits"; exit 0; fi
held="$(pick held | join)"
die "no next command for $epic: open sub-issues ${held:-none} are blocked by work none of the rules names; read their blockers"
