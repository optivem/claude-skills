#!/usr/bin/env bash
# Between two rounds of a looping /optivem:implement (optivem/claude-skills#407): stop, or wait until the ready queue
# has a workable ticket again (moved there by /optivem:refine in another session). Read-only: gate.sh, gh-optivem.sh, prework.sh and gh only.
#
# Usage: await-ready.sh [-C <clone>] [--closed N --left M] [--tokens T (--tickets K | --state <file>)] [--idle-seconds S] [--interval S]
#                       [--skipped <refs>] [--left-out <refs>] [--rule-left <ref>=<held refs>]... [--run <id>]
#                       [--clone <dir>]... [--files <ref>=<files>]...
#   -C <clone>            the clone whose ready queue is read (default: the current directory)
#   --closed N --left M   the round just finished closed N tickets and left M of its tickets unfinished (failed,
#                         blocked): N 0 with M above 0 is no progress, so the loop stops rather than retry them
#   --tokens T --tickets K  this run's measured tokens so far (the Agent results' sum; 45k works) over K tickets:
#                         over the run's token budget (token-budget.sh implement exits 1, over 2x) stops the loop
#   --state <file>        in place of --tickets: the run's progress state file, whose worked tickets (less --skipped) are
#                         budgeted by size (optivem/claude-skills#1021)
#   --skipped <refs>      the refs the round's pre-work skipped (blocked, waiting on a release, outside input, ...), space or
#                         comma separated: they never count as work, so a queue holding only them waits (stop idle)
#                         instead of starting another round (optivem/claude-skills#601); ending the loop is this script's call
#   --left-out <refs>     the refs the run left out because another run's work in progress clashes with them
#                         (optivem/claude-skills#1049): those still workable in Ready are compared again at every read by
#                         run-clash.sh, and a `clear` one is work. --run <id>: this run's id; --clone <dir>: a clone of
#                         another repo they are in; --files: passed on to run-clash.sh (the files pre-work found)
#   --rule-left <ref>=<held refs>  a ticket left out by the repo's own stricter rule, for those held tickets (comma
#                         separated): work once it is still workable in Ready and run-clash.sh lists none of them as held
#   --idle-seconds S      stop after S seconds with no workable ready ticket (default 1800: 30 minutes)
#   --interval S          seconds between two reads of the ready queue (default 60, at least 1)
# The checks run in that order: no progress, budget, then the ready queue (read at once, then every interval).
# A ready ticket counts as work only when pre-work would take it (optivem/claude-skills#616): once gate.sh finds workable
# tickets, their refs (gh-optivem.sh tickets list ready --json, or priority.sh open-list without a board) go through prework.sh, and a
# ticket with an open blocked-by link or a `Not before:` release still waiting is held: not work, and added to the
# skipped refs for the rest of the wait. A ticket prework.sh can't read counts as work (the round's pre-work reports it).
# Prints one line: `work: <why>` (exit 0: start the next round), or `stop no-progress: <why>`, `stop budget: <why>`,
# `stop idle: <why>` (exit 1: hand back, naming that stop). Exit 2: bad arguments; 3: the ready queue could not be
# read (gate.sh failed: never read as "no work").
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '5,25p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
gate_sh="${OPTIVEM_GATE_SH:-$here/gate.sh}"   # stubs in scripts/tests/await-ready.test.sh
gho_sh="${OPTIVEM_GHO_SH:-$here/gh-optivem.sh}" priority_sh="${OPTIVEM_PRIORITY_SH:-$here/priority.sh}"
prework_sh="${OPTIVEM_PREWORK_SH:-$here/prework.sh}"
clash_sh="${OPTIVEM_CLASH_SH:-$here/run-clash.sh}"
sleep_cmd="${OPTIVEM_SLEEP:-sleep}"

dir=. skipped="" closed="" left="" tokens="" tickets="" state="" idle=1800 interval=60
left_out="" rule_left="" clash_args=() ready_dirs=()
num() { [[ "${1:-}" =~ ^[0-9]+$ ]] || usage; }
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --closed) num "${2:-}"; closed="$2"; shift 2 ;;
    --left) num "${2:-}"; left="$2"; shift 2 ;;
    --tokens) [[ "${2:-}" =~ ^[0-9]+[kK]?$ ]] || usage; tokens="$2"; shift 2 ;;
    --tickets) num "${2:-}"; tickets="$2"; shift 2 ;;
    --state) [ -n "${2:-}" ] || usage; state="$2"; shift 2 ;;
    --skipped) skipped="${skipped} ${2:-}"; shift 2 ;;
    --left-out) left_out="${left_out} ${2:-}"; shift 2 ;;
    --rule-left) [[ "${2:-}" == ?*=?* ]] || usage; rule_left+="${2%%=*}"$'\t'"${2#*=}"$'\n'; shift 2 ;;
    --files) [[ "${2:-}" == ?*=?* ]] || usage; clash_args+=(--files "$2"); shift 2 ;;
    --run) [ -n "${2:-}" ] || usage; clash_args+=(--run "$2"); shift 2 ;;
    --clone) [ -n "${2:-}" ] || usage; clash_args+=(-C "$2"); ready_dirs+=("$2"); shift 2 ;;
    --idle-seconds) num "${2:-}"; idle="$2"; shift 2 ;;
    --interval) num "${2:-}"; interval="$2"; shift 2 ;;
    *) usage ;;
  esac
done
{ [ -n "$closed" ] && [ -z "$left" ]; } || { [ -z "$closed" ] && [ -n "$left" ]; } && usage
[ -z "$tickets" ] || [ -z "$state" ] || usage
{ [ -n "$tokens" ] && [ -z "$tickets$state" ]; } || { [ -z "$tokens" ] && [ -n "$tickets$state" ]; } && usage

if [ -n "$closed" ] && [ "$closed" -eq 0 ] && [ "$left" -gt 0 ]; then
  echo "stop no-progress: the last round closed nothing and left $left tickets unfinished; they are not retried"; exit 1
fi
if [ -n "$tokens" ] && [ "${tickets:-1}" -gt 0 ]; then
  if [ -n "$state" ]; then
    # only a ref can name a state-file row; a bare number in --skipped matches none
    refs="$(tr ', ' '\n\n' <<<"$skipped" | grep '#' | tr '\n' ' ')"
    line="$(bash "$here/token-budget.sh" implement "$tokens" --state "$state" --skipped "$refs")"; brc=$?
  else
    line="$(bash "$here/token-budget.sh" implement "$tokens" "$tickets")"; brc=$?
  fi
  case "$brc" in
    0) ;;
    1) echo "stop budget: the run's token budget is used up ($line)"; exit 1 ;;
    *) echo "optivem: token-budget.sh failed (exit $brc)" >&2; exit 3 ;;
  esac
fi

# The ready queue of clone $1, as tickets list prints it (open-list without a board); 3 when it can't be read.
ready_list() {
  local out rc
  out="$(bash "$gho_sh" tickets -C "$1" list ready --json)"; rc=$?
  case "$rc" in
    0) ;;
    3|4) out="$(bash "$priority_sh" -C "$1" open-list)" || return 3 ;;
    *) return 3 ;;
  esac
  printf '%s\n' "$out"
}

# The workable, not skipped tickets of the queue that pre-work would take (optivem/claude-skills#616). Prints a `work:`
# line and returns 0, or sets msg and adds the held refs to skipped and returns 1; returns 3 when a read failed.
takeable() {
  local out rc refs lines n held
  out="$(ready_list "$dir")" || return 3
  refs="$(tr -d '\r' <<<"$out" | jq -rs --arg skip "$(tr ',' ' ' <<<"$skipped")" '($skip | split(" ") | map(select(length > 0))) as $s
    | .[] | select(.workable == true) | (.ref // ("#" + (.number | tostring))) as $r | (.number | tostring) as $n
    | select([$s[] | select(. == $r or . == $n or . == ("#" + $n))] | length == 0)
    | $r' | tr -d '\r')" || return 3
  [ -n "$refs" ] || { msg="no work: no workable ticket in the ready queue"; return 1; }
  # shellcheck disable=SC2086
  lines="$(bash "$prework_sh" -C "$dir" $refs)"; rc=$?
  case "$rc" in 0|1) ;; *) return 3 ;; esac
  lines="$(tr -d '\r' <<<"$lines" | grep '^{')" || lines=""
  n="$(jq -s '[.[] | select(has("error") or (((.blockers // []) | length) == 0 and (.not_before.verdict // "none") != "waiting"))] | length' <<<"$lines" | tr -d '\r')" || return 3
  held="$(jq -rs '[.[] | select((has("error") | not) and ((((.blockers // []) | length) > 0) or (.not_before.verdict // "none") == "waiting")) | .ref] | join(" ")' <<<"$lines" | tr -d '\r')" || return 3
  if [ "$n" -gt 0 ]; then echo "work: $n workable tickets in the ready queue${held:+ (held: $held)}"; return 0; fi
  skipped="$skipped $held"
  msg="no work: the ready queue holds only blocked or release-waiting tickets (${held:-none})"; return 1
}

# The left-out refs that are still workable in Ready: one taken or closed by the other run never counts
# (optivem/claude-skills#1049). 3 when a queue can't be read.
still_left_out() {
  local d out all="" r
  for d in "$dir" ${ready_dirs[@]+"${ready_dirs[@]}"}; do
    out="$(ready_list "$d")" || return 3
    out="$(tr -d '\r' <<<"$out" | jq -r 'select(.workable == true) | .ref // empty' | tr -d '\r')" || return 3
    all+=" $(tr '\n' ' ' <<<"$out")"
  done
  for r in $(tr ' ' '\n' <<<"$left_out $(cut -f1 <<<"$rule_left" | tr '\n' ' ')" | awk 'NF && !seen[$0]++'); do
    [[ "$all " != *" $r "* ]] || printf '%s ' "$r"
  done
}

# The compared refs $2 that run-clash.sh's output $1 frees: a --left-out one needs its `clear` line, a --rule-left one
# needs none of its held refs on a `held` line.
freed() {
  local r h others clear held out=""
  clear=" $(awk -F'\t' '$1 == "clear" { print $2 }' <<<"$1" | tr '\n' ' ') "
  held=" $(awk -F'\t' '$1 == "held" { print $2 }' <<<"$1" | tr '\n' ' ') "
  for r in $2; do
    [[ " $left_out " != *" $r "* ]] || [[ "$clear" == *" $r "* ]] || continue
    others="$(awk -F'\t' -v r="$r" '$1 == r { print $2 }' <<<"$rule_left" | tr ',\n' '  ')"
    for h in $others; do [[ "$held" != *" $h "* ]] || continue 2; done
    out+="${out:+ }$r"
  done
  printf '%s' "$out"
}

[ "$interval" -ge 1 ] || usage
left_out="${left_out//,/ }"
waited=0   # the seconds slept so far (each read of the queue takes a moment more)
while :; do
  gargs=(implement -C "$dir")
  # shellcheck disable=SC2086
  [ -z "${skipped// /}" ] || gargs+=(--skip $(tr ',' ' ' <<<"$skipped"))
  msg="$(bash "$gate_sh" "${gargs[@]}")"; rc=$?
  case "$rc" in
    0) takeable; trc=$?
       case "$trc" in 0) exit 0 ;; 1) ;; *) echo "optivem: could not read the ready queue's tickets (gh optivem tickets, priority.sh or prework.sh failed)" >&2; exit 3 ;; esac ;;
    1) ;;
    *) echo "optivem: could not read the ready queue (gate.sh exit $rc)" >&2; exit 3 ;;
  esac
  still=""
  if [ -n "${left_out// /}$rule_left" ]; then
    still="$(still_left_out)" || { echo "optivem: could not read the ready queue for the left-out tickets (gh optivem tickets or priority.sh failed)" >&2; exit 3; }
  fi
  if [ -n "$still" ]; then
    # shellcheck disable=SC2086
    clashes="$(bash "$clash_sh" -C "$dir" ${clash_args[@]+"${clash_args[@]}"} $still)" || { echo "optivem: could not compare the left-out tickets (run-clash.sh failed)" >&2; exit 3; }
    free="$(freed "$(tr -d '\r' <<<"$clashes")" "$still")"
    [ -z "$free" ] || { echo "work: no longer clashing with another run: $free"; exit 0; }
  fi
  if [ $((waited + interval)) -gt "$idle" ]; then
    echo "stop idle: no new ready ticket for $((idle / 60)) min ($idle s): ${msg#no work: }"; exit 1
  fi
  "$sleep_cmd" "$interval"; waited=$((waited + interval))
done
