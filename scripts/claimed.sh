#!/usr/bin/env bash
# Whether another session holds a ticket only locally (optivem/claude-skills#253): an uncommitted diff that names the
# ticket leaves no trace on GitHub (no assignee, no comment).
# Usage: claimed.sh <owner/repo#N> [-C <clone>]   (default clone: the current directory); the owner marker: below
# Prints one line, exit 0:
#   taken <reason>   the ticket's own ref (`<owner/repo>#N` or `#N`, not `#N0`) appears in the clone's uncommitted
#                    diff (with the changed files' age in minutes)
#   fyi <reason>     the clone has tracked changes but no diff names the ticket: not a claim, the run goes on (an untracked
#                    file that does not name the ticket, e.g. a crash dump, is no change worth an FYI: `free`, #359)
#   free             nothing local
#
# The clone's owner marker (optivem/claude-skills#587): an implement run whose lane workers own a clone marks it, so
# another session is told which run owns it (every `gh optivem commit` and `gh optivem sync` there prints it) and waits or
# works elsewhere. The marker is <git dir>/optivem-owner (next to optivem.lock): line 1 who, line 2 when (epoch).
#        claimed.sh --own "<who>" [-C <clone>]       mark the clone owned by <who> (e.g. "implement run optivem/hq#110");
#                                                    prints `owned <who>`; exit 3 `taken <other> (N min ago)` while another
#                                                    owner's marker is not stale (a stale one is taken over:
#                                                    `owned <who> (took over a stale marker of <other>)`)
#        claimed.sh --release "<who>" [-C <clone>]   remove the marker if <who> holds it; prints `released` or `free`;
#                                                    exit 3 `taken <other>` when another owner holds it (left as it is)
#        claimed.sh --owner [-C <clone>]             prints `owner <who> (N min ago)`, `stale <who> (N min ago)` (a run that
#                                                    ended without releasing it) or `free`
#        claimed.sh --wait-owner "<who>" [--max-hours <N>] [-C <clone>]
#                                                    wait (in the background) until neither the owner marker nor the push
#                                                    hold (sync.sh --hold) of anyone but <who> is left, at most <N> hours
#                                                    (default 3; optivem/claude-skills#979). It only reads. A holder that names a
#                                                    run ticket is judged by `run-ticket.sh alive`, any other by the marker's age.
#                                                    Prints one line: `free ...` (exit 0), `timeout ...` (4), `dead ...` (5: the
#                                                    holder is dead, paused or stale, seen twice in a row) or `failed ...` (6:
#                                                    several checks in a row failed). OPTIVEM_WAIT_POLL (seconds, 120),
#                                                    OPTIVEM_WAIT_FAILS (5) and OPTIVEM_WAIT_MAX_SECONDS override the defaults.
# Stale (optivem/claude-skills#1067): a marker that names a run ticket when `run-ticket.sh alive` says dead or closed,
# whatever its age (live, paused or unreadable, named on stderr: never stale); any other when older than runStaleHours.
# Exit codes: 0 ok, 2 bad arguments, 1 not a git clone, 3 (--own, --release) another owner holds the clone.
set -euo pipefail
usage() { sed -n '3,4p;15,34p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ref="" dir="." mode="" who="" max_hours=""
run_ref='[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[0-9]+'
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] || usage; dir="$2"; shift 2 ;;
    --own|--release) [ -z "$mode" ] && [ -n "${2:-}" ] || usage; mode="${1#--}"; who="$2"; shift 2 ;;
    --owner) [ -z "$mode" ] || usage; mode=owner; shift ;;
    --wait-owner) [ -z "$mode" ] && [ -n "${2:-}" ] || usage; mode=wait; who="$2"; shift 2 ;;
    --max-hours) [ $# -ge 2 ] && [[ "$2" =~ ^[1-9][0-9]*$ ]] || usage; max_hours="$2"; shift 2 ;;
    -h|--help|-*) usage ;;
    *) [ -z "$ref" ] || usage; ref="$1"; shift ;;
  esac
done
[ -z "$max_hours" ] || [ "$mode" = wait ] || usage

# One look at who holds the clone: `free`, `wait <holder>` or `gone <why>|<holder>`; non-zero when the look failed,
# never read as free. Every step checks its own result: `set -e` is off inside `||`.
wait_look() {
  local out owner="" hold="" stale=0 gd f holder run state
  # By age only: this look asks `alive` itself below, for the state and not only stale or not.
  out="$(OPTIVEM_CLAIMED_AGE_ONLY=1 bash "${OPTIVEM_CLAIMED_OWNER_SH:-${BASH_SOURCE[0]}}" --owner -C "$dir")" || { echo "$out"; return 1; }
  case "$out" in
    free) ;;
    "owner "*" min ago)") owner="${out#owner }"; owner="${owner% (*}" ;;
    "stale "*" min ago)") owner="${out#stale }"; owner="${owner% (*}"; stale=1 ;;
    *) echo "unexpected --owner answer: $out"; return 1 ;;
  esac
  gd="$(cd "$dir" && c="$(git rev-parse --git-common-dir)" && cd "$c" && pwd)" || return 1
  f="$gd/optivem-push-hold"
  if [ -f "$f" ]; then hold="$(sed -n 1p "$f")" || return 1; hold="${hold%$'\r'}"; hold="${hold:-an unnamed run}"; fi
  [ "$owner" != "$who" ] || owner=""
  [ "$hold" != "$who" ] || hold=""
  holder="${owner:-$hold}"
  if [ -z "$holder" ]; then echo free; return 0; fi
  if [[ "$holder" =~ $run_ref ]]; then
    # A run's heartbeats say more than the marker's age: the marker is written once, at the run's start.
    run="${BASH_REMATCH[0]}"
    state="$(bash "${OPTIVEM_RUN_TICKET_SH:-$here/run-ticket.sh}" -C "$dir" alive "$run")" || { echo "$state"; return 1; }
    case "$state" in
      "live "*) echo "wait $holder" ;;
      "dead "*|"paused "*|"closed "*) echo "gone its run ticket is ${state%% *}|$holder" ;;
      *) echo "unexpected alive answer: $state"; return 1 ;;
    esac
  elif [ -z "$owner" ]; then echo "gone a push hold with no owner marker|$holder"
  elif [ "$stale" = 1 ]; then echo "gone its marker is older than runStaleHours|$holder"
  else echo "wait $holder"; fi
}

if [ "$mode" = wait ]; then
  [ -z "$ref" ] && [[ "$who" != *$'\n'* ]] || usage
  [ -d "$dir" ] || { echo "optivem: $dir is not a git clone" >&2; exit 1; }
  poll="${OPTIVEM_WAIT_POLL:-120}" max_fails="${OPTIVEM_WAIT_FAILS:-5}"
  limit="${OPTIVEM_WAIT_MAX_SECONDS:-$(( ${max_hours:-3} * 3600 ))}"
  [[ "$poll" =~ ^[0-9]+$ && "$max_fails" =~ ^[1-9][0-9]*$ && "$limit" =~ ^[0-9]+$ ]] \
    || { echo "optivem: OPTIVEM_WAIT_POLL, OPTIVEM_WAIT_FAILS and OPTIVEM_WAIT_MAX_SECONDS take whole numbers" >&2; exit 2; }
  SECONDS=0 fails=0 gone=0 holder="an unknown run (no check succeeded)"
  while :; do
    if look="$(wait_look 2>&1)"; then
      fails=0
      look="$(tail -n 1 <<<"$look")"
      case "$look" in
        free) echo "free $dir (waited $(( SECONDS / 60 )) min)"; exit 0 ;;
        "wait "*) holder="${look#wait }"; gone=0 ;;
        "gone "*)
          holder="${look#*|}" why="${look#gone }"; why="${why%%|*}"; gone=$(( gone + 1 ))
          # Twice in a row: a run that is just ending, or just setting its hold, is not reported as dead.
          if [ "$gone" -ge 2 ]; then
            if [[ "$holder" =~ $run_ref ]]; then
              fix="finish it with \`/optivem:implement --finish ${BASH_REMATCH[0]}\` or drop it with \`/optivem:implement --abandon ${BASH_REMATCH[0]}\`"
            else
              fix="if that run is gone, lift its hold with \`bash $here/sync.sh --release --no-push $dir\` and its marker with \`bash $here/claimed.sh --release \"$holder\" -C $dir\`"
            fi
            echo "dead $holder still holds $dir ($why), not taken over: $fix"; exit 5
          fi ;;
      esac
    else
      fails=$(( fails + 1 ))
      if [ "$fails" -ge "$max_fails" ]; then
        echo "failed $fails checks of $dir in a row, last: $(tr '\n' ' ' <<<"$look")(held by $holder; not read as free)"; exit 6
      fi
    fi
    if [ "$SECONDS" -ge "$limit" ]; then echo "timeout $holder still holds $dir after $(( SECONDS / 60 )) min"; exit 4; fi
    left=$(( limit - SECONDS ))
    sleep "$(( poll < left ? poll : left ))"
  done
fi

if [ -n "$mode" ]; then
  [ -z "$ref" ] || usage
  [[ "$who" != *$'\n'* ]] || usage
  gd="$(cd "$dir" 2>/dev/null && c="$(git rev-parse --git-common-dir 2>/dev/null)" && cd "$c" 2>/dev/null && pwd)" \
    || { echo "optivem: $dir is not a git clone" >&2; exit 1; }
  f="$gd/optivem-owner" now="$(date +%s)"
  hours="$(bash "$here/config.sh" --get runStaleHours "$dir" 2>/dev/null | tr -d '\r')" || hours=""
  [[ "$hours" =~ ^[0-9]+$ ]] || hours=2
  cur="" age=0
  if [ -f "$f" ]; then
    cur="$(sed -n 1p "$f" | tr -d '\r')"; since="$(sed -n 2p "$f" | tr -d '\r')"
    [[ "$since" =~ ^[0-9]+$ ]] || since=0
    age=$(( (now - since) / 60 ))
  fi
  # Staleness is asked for only by --owner, and by --own over another owner's marker.
  stale=false
  if [ -n "$cur" ] && { [ "$mode" = owner ] || { [ "$mode" = own ] && [ "$cur" != "$who" ]; }; }; then
    if [[ "$cur" =~ $run_ref ]] && [ "${OPTIVEM_CLAIMED_AGE_ONLY:-}" != 1 ]; then
      run="${BASH_REMATCH[0]}"
      state="$(bash "${OPTIVEM_RUN_TICKET_SH:-$here/run-ticket.sh}" -C "$dir" alive "$run")" || state=""
      case "$state" in
        "live "*|"paused "*) ;;
        "dead "*|"closed "*) stale=true ;;
        *) echo "optivem: could not read whether the run $run is alive, so its owner marker is held, not stale" >&2 ;;
      esac
    elif [ "$age" -ge $(( hours * 60 )) ]; then stale=true; fi
  fi
  case "$mode" in
    owner)
      if [ -z "$cur" ]; then echo free; elif $stale; then echo "stale $cur ($age min ago)"; else echo "owner $cur ($age min ago)"; fi ;;
    own)
      if [ -n "$cur" ] && [ "$cur" != "$who" ] && ! $stale; then echo "taken $cur ($age min ago)"; exit 3; fi
      printf '%s\n%s\n' "$who" "$now" > "$f.$$" && mv -f "$f.$$" "$f"
      if [ -n "$cur" ] && [ "$cur" != "$who" ]; then echo "owned $who (took over a stale marker of $cur)"; else echo "owned $who"; fi ;;
    release)
      if [ -z "$cur" ]; then echo free; elif [ "$cur" = "$who" ]; then rm -f "$f"; echo released; else echo "taken $cur ($age min ago)"; exit 3; fi ;;
  esac
  exit 0
fi
[[ "$ref" =~ ^([^/]+/[^/#]+)#([0-9]+)$ ]] || usage
slug="${BASH_REMATCH[1]}" n="${BASH_REMATCH[2]}"
top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || { echo "optivem: $dir is not a git clone" >&2; exit 1; }

# The ticket's ref as a whole token: `owner/repo#N` or `#N`, not followed by another digit.
pat="(${slug}|[^0-9A-Za-z])?#${n}([^0-9]|\$)"

# An uncommitted diff (tracked changes, and untracked files' contents) naming the ticket.
now="$(date +%s)"
files="$(git -C "$top" status --porcelain 2>/dev/null | sed 's/^...//' | sed 's/^"//; s/"$//; s/.* -> //')"
if [ -z "$files" ]; then echo free; exit 0; fi
hit=""
while IFS= read -r f; do
  [ -n "$f" ] || continue
  if git -C "$top" ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then
    git -C "$top" diff HEAD -U0 -- "$f" 2>/dev/null | grep -E '^[+-][^+-]' | grep -qE "$pat" || continue
  else
    [ -f "$top/$f" ] && grep -qE "$pat" "$top/$f" || continue
  fi
  mt="$(stat -c %Y "$top/$f" 2>/dev/null || echo "$now")"
  hit="${hit:+$hit, }$f ($(( (now - mt) / 60 )) min ago)"
done <<<"$files"
if [ -n "$hit" ]; then echo "taken the uncommitted diff names $ref: $hit"; exit 0; fi
# Only untracked files left (none names the ticket): not another session's work worth an FYI per ticket (optivem/claude-skills#359).
if ! git -C "$top" status --porcelain 2>/dev/null | grep -qv '^??'; then echo free; exit 0; fi
echo "fyi the clone has uncommitted changes that do not name $ref (another session's work?)"
