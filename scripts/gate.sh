#!/usr/bin/env bash
# Does a scheduled loop have work? (optivem/claude-skills#491) A free check with `gh` only, no AI, so a scheduler
# starts Claude only when the loop's queue has work: an empty wake-up costs no AI turn.
# Usage: gate.sh <triage|refine|implement> [-C <clone>] [--skip <refs>]
#   triage     a full pass is due (triage-set.sh anchor: mode=full), or an open issue has no priority label, or one
#              was opened since the last pass (its anchor); issues opened by an outside account don't count
#   refine     the ready queue is below the readyTarget setting and the backlog has workable tickets
#              (next-refine.sh --to-target prints at least one)
#   implement  the ready queue has a workable ticket (board.sh list ready --json); with no board (board exit 3 or 4)
#              a workable open issue (priority.sh open-list), as /optivem:implement then works the open list
#   -C <clone> the clone (default: the current directory)
#   --skip <refs>  implement only: refs (owner/repo#N, or a bare number) pre-work skipped; they don't count as workable
# Prints one line saying why. Exit codes: 0 the loop has work, 1 it has none, 2 bad arguments, 3 an error (a script
# or gh call failed, or the board can't be reached: exit 5): never read as "no work".
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '4,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
fail() { echo "optivem gate: $*" >&2; exit 3; }
board_sh="${OPTIVEM_BOARD_SH:-$here/board.sh}"          # stubs in scripts/tests/gate.test.sh
priority_sh="${OPTIVEM_PRIORITY_SH:-$here/priority.sh}"
next_refine_sh="${OPTIVEM_NEXT_REFINE_SH:-$here/next-refine.sh}"
triage_set_sh="${OPTIVEM_TRIAGE_SET_SH:-$here/triage-set.sh}"

loop="${1:-}"; [ $# -gt 0 ] && shift
case "$loop" in triage|refine|implement) ;; -h|--help|*) usage ;; esac
dir=. skip=""
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --skip) skip="$skip ${2:-}"; shift 2 ;;
    *) usage ;;
  esac
done
[ -d "$dir" ] || fail "no such clone: $dir"

work() { echo "work: $*"; exit 0; }
none() { echo "no work: $*"; exit 1; }

case "$loop" in
  triage)
    tracking="$(bash "$here/config.sh" --get strategyRepo "$dir" | tr -d '\r')" || fail "could not read the strategyRepo setting"
    args=(anchor -C "$dir"); [ -z "$tracking" ] || args+=(--tracking "$tracking")
    anchor="$(bash "$triage_set_sh" "${args[@]}" | tr -d '\r')" || fail "could not read the last triage pass (triage-set.sh failed)"
    grep -qx 'mode=full' <<<"$anchor" && work "a full triage pass is due"
    since="$(sed -n 's/^since=//p' <<<"$anchor")"
    [ -n "$since" ] || fail "triage-set.sh gave no anchor time"
    list="$(bash "$priority_sh" -C "$dir" open-list | tr -d '\r')" || fail "could not list the open issues (priority.sh open-list failed)"
    n="$(jq -s --arg since "$since" '[.[] | select(.outside != true)
      | select(([.labels[] | select(test("^P[0-3]$"))] | length == 0) or .created_at > $since)] | length' <<<"$list")" \
      || fail "could not read the open issues (jq failed)"
    [ "$n" -gt 0 ] && work "$n open issues without a priority or opened since the last pass ($since)"
    none "every open issue has a priority and none was opened since the last pass ($since)" ;;
  refine)
    out="$(bash "$next_refine_sh" -C "$dir" --to-target 2>"${TMPDIR:-/tmp}/optivem-gate.$$")"; rc=$?
    msg="$(tr -d '\r' <"${TMPDIR:-/tmp}/optivem-gate.$$" 2>/dev/null)"; rm -f "${TMPDIR:-/tmp}/optivem-gate.$$"
    [ "$rc" -eq 0 ] || fail "next-refine.sh failed (exit $rc): $msg"
    n="$(tr -d '\r' <<<"$out" | grep -c .)"
    [ "$n" -gt 0 ] && work "$n backlog tickets to refine toward readyTarget"
    [ -n "$msg" ] && none "$msg"
    none "no workable backlog ticket" ;;
  implement)
    out="$(bash "$board_sh" -C "$dir" list ready --json)"; rc=$?
    case "$rc" in
      0) src="the ready queue" ;;
      3|4) out="$(bash "$priority_sh" -C "$dir" open-list)" || fail "could not list the open issues (priority.sh open-list failed)"; src="the open issues (no board)" ;;
      5) fail "the board can't be reached from here (board.sh exit 5)" ;;
      *) fail "could not list the ready queue (board.sh exit $rc)" ;;
    esac
    n="$(tr -d '\r' <<<"$out" | jq -s --arg skip "$skip" '($skip | split(" ") | map(select(length > 0))) as $s
      | [.[] | select(.workable == true) | select((.ref // "") as $r | ((.number | tostring) as $n
          | [$s[] | select(. == $r or . == $n or (($r == "") and endswith("#" + $n)))] | length) == 0)] | length')" || fail "could not read $src (jq failed)"
    [ "$n" -gt 0 ] && work "$n workable tickets in $src"
    none "no workable ticket in $src" ;;
esac
