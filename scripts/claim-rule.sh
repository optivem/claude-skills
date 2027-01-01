# Sourced after lib.sh ($here set), never run: the one rule of what an assignee holds (optivem/claude-skills#1055).
# An assignment to the current account alone holds a ticket only while a live claim does: the ticket's lock
# (ticket-lock.sh, optivem/claude-skills#1084), or an `optivem-claim: run <id>` comment (plugin 2.66.0 and older) newer
# than the last `unassigned` event of its own account, whose run is still open. Anybody else assigned, alone or with the
# current account, holds it as ever, and so does the status In progress or In review.
# A read that fails stops the caller: never read as free or as taken.
run_ticket_sh="${OPTIVEM_RUN_TICKET_SH:-$here/run-ticket.sh}"  # a stub in scripts/tests
ticket_lock_sh="${OPTIVEM_TICKET_LOCK_SH:-$here/ticket-lock.sh}"  # a stub in scripts/tests

is_ref() { [[ "$1" =~ ^[^/#[:space:]]+/[^/#[:space:]]+#[0-9]+$ ]]; }

# Whether the marker written at $1 is younger than the runStaleHours setting of clone $2: how a run that is no issue
# ref is judged, `run-ticket.sh alive` takes refs only.
young_marker() {
  local hours t
  hours="$(bash "$here/config.sh" --get runStaleHours "$2" | tr -d '\r')" || die "could not read the runStaleHours setting (config.sh failed)"
  [[ "$hours" =~ ^[1-9][0-9]*$ ]] || die "the runStaleHours setting '$hours' is not a whole number of hours, 1 or more"
  [[ "$1" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T ]] && t="$(date -d "$1" +%s 2>/dev/null)" || die "could not read the date of a run marker (got '$1')"
  if [ $(( $(date +%s) - t )) -lt $(( hours * 3600 )) ]; then echo yes; else echo no; fi
}

# The claim comments of issue $1 #$2 posted after the last `unassigned` event that removed the commenter's own login (an
# earlier claim belongs to a run that handed back or was returned as stale; somebody else's removal, e.g. a losing rival
# of another account taking itself off, says nothing about this claim), oldest first: `<comment id> <time> <login>
# <run id>` lines. Only a comment of an OWNER, MEMBER or COLLABORATOR is a claim (as in run-clash.sh).
claim_comments() {
  local ev off
  ev="$(ghs api --paginate "repos/$1/issues/$2/events" --jq '.[] | select(.event == "unassigned") | select(.assignee.login != null)
      | "\(.assignee.login | ascii_downcase)\t\(.created_at)"')" || die "could not read the events of $1#$2"
  off="$(jq -Rnc '[inputs | rtrimstr("\r") | select(. != "") | split("\t")] | sort_by(.[1]) | map({(.[0]): .[1]}) | add // {}' <<<"$ev" | tr -d '\r')" \
    || die "could not read the unassigned events of $1#$2"
  ghs api --paginate "repos/$1/issues/$2/comments" \
    --jq "$off as \$off | .[] | select((.body // \"\") | startswith(\"optivem-claim: run \"))
          | select((.author_association // \"OWNER\") | IN(\"OWNER\", \"MEMBER\", \"COLLABORATOR\"))
          | select(.created_at > (\$off[.user.login | ascii_downcase] // \"\"))
          | \"\(.id) \(.created_at) \(.user.login) \(.body | split(\"\n\")[0] | ltrimstr(\"optivem-claim: run \"))\"" \
    | tr -d '\r' | sort -n || die "could not read the comments of $1#$2"
}

# `yes` when the lock of $1 (<repo>#<N>, or <repo>#choose) of run $2, last renewed at $3, still holds it; $4 the clone for
# the settings. A closed run's lock does not. One not renewed for runStaleHours does not either, unless its run ticket
# says live or paused. The choosing lock holds for 10 minutes (OPTIVEM_CHOOSE_LOCK_SECONDS).
lock_holds() {
  local state="" at
  if [ "${1##*#}" = choose ]; then
    at="$(date -d "$3" +%s 2>/dev/null)" || die "could not read the date of the lock of $1 (got '$3')"
    if [ $(( $(date +%s) - at )) -lt "${OPTIVEM_CHOOSE_LOCK_SECONDS:-600}" ]; then echo yes; else echo no; fi
    return 0
  fi
  if is_ref "$2"; then
    state="${5:-}"   # $5: what `alive` already answered for this run, so it is not asked again
    [ -n "$state" ] || state="$(bash "$run_ticket_sh" -C "$4" alive "$2" </dev/null)" || die "could not read whether the run $2, which locks $1, is alive"
    case "$state" in
      live\ *|paused\ *) echo yes; return 0 ;;
      closed\ *) echo no; return 0 ;;
      dead\ *) ;;
      *) die "could not read whether the run $2, which locks $1, is alive (got '$state')" ;;
    esac
  fi
  young_marker "$3" "$4"
}

# The lock of $1 #$2 when it holds the ticket, as `lock <taken> <login> <run>`; nothing when none does. $3 the clone;
# $4 a run that holds without being asked (the caller's own).
lock_claim() {
  local out held taken renewed login run holds
  out="$(bash "$ticket_lock_sh" read "$1#$2" </dev/null)" || exit $?
  read -r held _ taken renewed login _ run <<<"$out"
  [ "$held" = held ] || return 0
  if [ "$run" != "${4:-}" ]; then
    holds="$(lock_holds "$1#$2" "$run" "$renewed" "$3")" || exit $?
    [ "$holds" = yes ] || return 0
  fi
  echo "lock $taken $login $run"
}

# What holds the ticket $1 #$2, nothing when nothing does: its lock (lock_claim), else a claim comment (comment_claim).
# Arguments as comment_claim.
open_claim() {
  local out
  out="$(lock_claim "$1" "$2" "$3" "${4:-}")" || exit $?
  if [ -n "$out" ]; then echo "$out"; return 0; fi
  comment_claim "$@"
}

# The first line of claim_comments $1 $2 that holds the ticket, nothing when none does: its run is open (live or paused;
# a run that is no issue ref: its comment younger than runStaleHours, else it is named on stderr). $3 the clone for the
# settings; $4 a run and $5 a comment id that hold without being asked (the caller's own).
comment_claim() {
  local out id at login run state
  out="$(claim_comments "$1" "$2")" || exit $?
  while read -r id at login run; do
    [ -n "$id" ] || continue
    if [ "$id" != "${5:-}" ] && [ "$run" != "${4:-}" ]; then
      if is_ref "$run"; then
        state="$(bash "$run_ticket_sh" -C "$3" alive "$run" </dev/null)" || die "could not read whether the run $run, which claims $1#$2, is alive"
        case "$state" in
          live\ *|paused\ *) ;;
          dead\ *|closed\ *) continue ;;
          *) die "could not read whether the run $run, which claims $1#$2, is alive (got '$state')" ;;
        esac
      else
        state="$(young_marker "$at" "$3" </dev/null)" || exit $?
        [ "$state" = yes ] || { echo "optivem: $1#$2: the claim of run $run ($at) is older than runStaleHours and that run can't be asked whether it is alive; it no longer holds the ticket" >&2; continue; }
      fi
    fi
    echo "$id $at $login $run"; return 0
  done <<<"$out"
}

# True when the assignees $1 (one login per line) are the account $2 and nobody else.
only_me() {
  local a n=0
  while IFS= read -r a; do
    [ -n "$a" ] || continue
    [ "${a,,}" = "${2,,}" ] || return 1
    n=1
  done <<<"$1"
  [ "$n" = 1 ]
}

# Ticket JSON lines on stdin (.ref or .number, .assignees as logins or {login}, .status a name or null) of repo $1,
# printed back with `"own_free": true` on every one assigned to the current account alone that no live claim holds.
# $2: the clone for the settings. The login is read once, the claims only for the current account's tickets.
mark_own_free() {
  local rows cands me free="" ref who claim
  rows="$(cat)"
  [ -n "$rows" ] || return 0
  cands="$(jq -r --arg r "$1" 'select((.status // "" | ascii_downcase | IN("in progress", "in review", "done")) | not)
      | [.assignees[]? | .login? // .] as $a | select($a | length > 0)
      | [(.ref // "\($r)#\(.number)"), ($a | join(" "))] | @tsv' <<<"$rows" | tr -d '\r')" \
    || die "could not read the ticket lines of $1 for the claim rule (not JSON)"
  if [ -n "$cands" ]; then
    me="$(ghs api user --jq .login | tr -d '\r')" || die "could not read the current account (gh api user)"
    [ -n "$me" ] || die "could not read the current account (gh api user printed no login)"
    while IFS=$'\t' read -r ref who; do
      only_me "${who// /$'\n'}" "$me" || continue
      claim="$(open_claim "${ref%%#*}" "${ref#*#}" "$2" </dev/null)" || exit $?
      [ -n "$claim" ] || free+="$ref"$'\n'
    done <<<"$cands"
  fi
  if [ -z "$free" ]; then printf '%s\n' "$rows"; return 0; fi
  jq -c --arg r "$1" --arg f "$free" '($f | split("\n")) as $f
    | if (.ref // "\($r)#\(.number)") | IN($f[]) then .own_free = true else . end' <<<"$rows" | tr -d '\r'
}
