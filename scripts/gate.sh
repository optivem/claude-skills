#!/usr/bin/env bash
# Does a scheduled loop have work? (optivem/claude-skills#491) A free check with `gh` only, no AI, so a scheduler
# starts Claude only when the loop's queue has work: an empty wake-up costs no AI turn.
# Usage: gate.sh <triage|refine|implement> [-C <clone>] [--skip <refs>] [--round] [--refs]
#        gate.sh units [-C <clone>] <changed file>...
#   triage     a full pass is due (triage-set.sh anchor: mode=full), or an open issue has no priority label, or one
#              was opened since the last pass (its anchor); issues opened by an outside account don't count
#   refine     the ready queue is below the readyTarget setting and the backlog has workable tickets
#              (next-refine.sh --to-target prints at least one)
#   implement  the ready queue has a workable ticket (gh-optivem.sh tickets list ready --json)
#   -C <clone> the clone (default: the current directory)
#   --skip <refs>  implement only: refs (owner/repo#N, or a bare number) pre-work skipped; they don't count as workable
#   --round    implement only: an all-day round (optivem/claude-skills#1085): work only when pick.sh --check says this
#              computer could take a ticket now (not when every ready one waits for another computer's work), and no more
#              tickets than implement.waitingLimit wait for the user (waiting-limit.sh, optivem/claude-skills#1112)
#   --refs     triage and refine only: on work, a second line `refs: <ref>...` names the tickets that wait, so a loop
#              can tell new work from work it already saw; no extra gh call, except that a due full triage pass lists
#              the open issues (a new ticket must show there too)
#   units      a ticket's verification gate for its changed files (optivem/claude-skills#580): the repo's gateUnits
#              setting maps path globs (`**` any depth) to commands; prints one `unit <command>` line per matched unit
#              (settings order, each once), or one `full <why>` line when gateUnits is empty or a file matches no unit:
#              then the repo's full gate runs. Exit 0 printed, 2 bad arguments, 3 an error.
# Prints one line saying why. Exit codes: 0 the loop has work, 1 it has none, 2 bad arguments, 3 an error (a script
# or gh call failed, or the repo isn't attached: gh-optivem.sh tickets exit 5): never read as "no work".
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '4,24p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
fail() { echo "optivem gate: $*" >&2; exit 3; }
gho_sh="${OPTIVEM_GHO_SH:-$here/gh-optivem.sh}"          # stubs in scripts/tests/gate.test.sh
priority_sh="${OPTIVEM_PRIORITY_SH:-$here/priority.sh}"
next_refine_sh="${OPTIVEM_NEXT_REFINE_SH:-$here/next-refine.sh}"
triage_set_sh="${OPTIVEM_TRIAGE_SET_SH:-$here/triage-set.sh}"
pick_sh="${OPTIVEM_PICK_SH:-$here/pick.sh}"
waiting_limit_sh="${OPTIVEM_WAITING_LIMIT_SH:-$here/waiting-limit.sh}"

loop="${1:-}"; [ $# -gt 0 ] && shift
case "$loop" in triage|refine|implement|units) ;; -h|--help|*) usage ;; esac
dir=. skip="" files=() round=0 refs=false
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --round) [ "$loop" = implement ] || usage; round=1; shift ;;
    --refs) case "$loop" in triage|refine) refs=true; shift ;; *) usage ;; esac ;;
    --skip) [ "$loop" = units ] && usage; skip="$skip ${2:-}"; shift 2 ;;
    -*) usage ;;
    *) [ "$loop" = units ] || usage; files+=("$1"); shift ;;
  esac
done
[ -d "$dir" ] || fail "no such clone: $dir"

if [ "$loop" = units ]; then
  [ ${#files[@]} -gt 0 ] || usage
  json="$(bash "$here/config.sh" --get gateUnits "$dir" | tr -d '\r')" || fail "could not read the gateUnits setting"
  [ -n "$json" ] || json='[]'
  n="$(jq 'length' <<<"$json" 2>/dev/null)" || fail "gateUnits is not a JSON list: $json"
  [ "$n" -gt 0 ] || { echo "full gateUnits is empty"; exit 0; }
  # glob to a bash pattern: `**/` and `**` match any depth ([[ == ]] lets `*` cross `/`)
  pat() { local g="$1"; g="${g//\*\*\//*}"; printf '%s' "${g//\*\*/*}"; }
  hit=()
  for f in "${files[@]}"; do
    f="${f#./}"; f="${f//\\//}"; found=0
    for ((i = 0; i < n; i++)); do
      while IFS= read -r g; do
        g="${g%$'\r'}"; [ -n "$g" ] || continue
        # shellcheck disable=SC2053
        if [[ "$f" == $(pat "$g") ]]; then found=1; hit[i]=1; break; fi
      done < <(jq -r --argjson i "$i" '.[$i].paths[]?' <<<"$json")
    done
    [ "$found" -eq 1 ] || { echo "full $f matches no gateUnits entry"; exit 0; }
  done
  for ((i = 0; i < n; i++)); do
    [ -n "${hit[i]:-}" ] || continue
    cmd="$(jq -r --argjson i "$i" '.[$i].command // empty' <<<"$json" | tr -d '\r')"
    [ -n "$cmd" ] || fail "gateUnits entry $i has no command"
    echo "unit $cmd"
  done
  exit 0
fi

work() { echo "work: $*"; ! $refs || echo "refs: ${waiting:-}"; exit 0; }
waiting=""
open_issues() { bash "$priority_sh" -C "$dir" open-list | tr -d '\r'; }
none() { echo "no work: $*"; exit 1; }

case "$loop" in
  triage)
    anchor="$(bash "$triage_set_sh" anchor -C "$dir" | tr -d '\r')" || fail "could not read the last triage pass (triage-set.sh failed)"
    if grep -qx 'mode=full' <<<"$anchor"; then
      if $refs; then
        list="$(open_issues)" || fail "could not list the open issues (priority.sh open-list failed)"
        waiting="$(jq -rs '[.[] | select(.outside != true) | "#\(.number)"] | join(" ")' <<<"$list" | tr -d '\r')" \
          || fail "could not read the open issues (jq failed)"
      fi
      work "a full triage pass is due"
    fi
    since="$(sed -n 's/^since=//p' <<<"$anchor")"
    [ -n "$since" ] || fail "triage-set.sh gave no anchor time"
    list="$(open_issues)" || fail "could not list the open issues (priority.sh open-list failed)"
    new="$(jq -rs --arg since "$since" '[.[] | select(.outside != true)
      | select(([.labels[] | select(test("^P[0-3]$"))] | length == 0) or .created_at > $since) | "#\(.number)"] | .[]' <<<"$list" | tr -d '\r')" \
      || fail "could not read the open issues (jq failed)"
    n="$(grep -c . <<<"$new")"
    waiting="$(paste -sd' ' - <<<"$new")"
    [ "$n" -gt 0 ] && work "$n open issues without a priority or opened since the last pass ($since)"
    none "every open issue has a priority and none was opened since the last pass ($since)" ;;
  refine)
    out="$(bash "$next_refine_sh" -C "$dir" --to-target 2>"${TMPDIR:-/tmp}/optivem-gate.$$")"; rc=$?
    msg="$(tr -d '\r' <"${TMPDIR:-/tmp}/optivem-gate.$$" 2>/dev/null)"; rm -f "${TMPDIR:-/tmp}/optivem-gate.$$"
    [ "$rc" -eq 0 ] || fail "next-refine.sh failed (exit $rc): $msg"
    n="$(tr -d '\r' <<<"$out" | grep -c .)"
    waiting="$(tr -d '\r' <<<"$out" | cut -f1 | grep . | paste -sd' ' -)"
    [ "$n" -gt 0 ] && work "$n backlog tickets to refine toward readyTarget"
    [ -n "$msg" ] && none "$msg"
    none "no workable backlog ticket" ;;
  implement)
    if [ "$round" = 1 ]; then
      # Asked here too, so no session starts just to find the limit reached (optivem/claude-skills#1112).
      out="$(bash "$waiting_limit_sh" -C "$dir")"; rc=$?
      case "$rc" in
        0) ;;
        1) none "$(cut -f2 <<<"$out" | tr -d '\r')" ;;
        3) echo "optivem gate: $(cut -f2 <<<"$out" | tr -d '\r')" >&2 ;;   # said, never read as a reached limit
        *) fail "could not check implement.waitingLimit (waiting-limit.sh exit $rc)" ;;
      esac
      out="$(bash "$pick_sh" -C "$dir" --check)"; rc=$?
      case "$rc" in
        0) work "a round can take $(awk -F'\t' '$1 == "pick" { print $2; exit }' <<<"$out")" ;;
        1) none "$(awk -F'\t' '$1 == "none" { print $2 }' <<<"$out" | tr -d '\r')" ;;
        *) fail "could not check what a round would take (pick.sh exit $rc)" ;;
      esac
    fi
    out="$(bash "$gho_sh" tickets -C "$dir" list ready --json)"; rc=$?
    case "$rc" in
      0) src="the ready queue" ;;
      5) fail "the repo isn't attached to this session (gh optivem tickets exit 5)" ;;
      *) fail "could not list the ready queue (gh optivem tickets exit $rc)" ;;
    esac
    n="$(tr -d '\r' <<<"$out" | jq -s --arg skip "$skip" '($skip | split(" ") | map(select(length > 0))) as $s
      | [.[] | select(.workable == true) | select((.ref // "") as $r | ((.number | tostring) as $n
          | [$s[] | select(. == $r or . == $n or (($r == "") and endswith("#" + $n)))] | length) == 0)] | length')" || fail "could not read $src (jq failed)"
    [ "$n" -gt 0 ] && work "$n workable tickets in $src"
    none "no workable ticket in $src" ;;
esac
