#!/usr/bin/env bash
# One atomic lock per ticket, so two computers never take the same one (optivem/claude-skills#1084).
# Usage: ticket-lock.sh take <target> --run <id> [--login <login>] [--computer <name>] [-C <clone>]
#                                           take the lock, or take it over when nothing holds it any more
#        ticket-lock.sh renew <target> --run <id>       note that this run still holds it
#        ticket-lock.sh release <target> (--run <id> | --login <login> | --any)
#                                           free it when it is that run's or login's (--any: whoever holds it)
#        ticket-lock.sh read <target>       `free <target>`, or `held <target> <taken> <renewed> <login> <computer> <run>`
#                                           as written, whether or not it can be taken over
#        ticket-lock.sh list <owner/repo>   every lock of the repo not released, one line each:
#                                           `<target> <taken> <renewed> <login> <computer> <run>`
# <target>: <owner/repo>#<N>, or <owner/repo>#choose, the short lock a computer holds while it picks its next tickets.
# <clone> (default .): where the runStaleHours setting and the run tickets are read.
#
# How it is stored: refs/optivem/locks/<ticket-N|choose>/<generation>, outside the branches and tags (no pipeline
# starts), each pointing at a commit whose message is the lock. The highest generation is the lock. Every change (take,
# take over, renew, release) creates the next generation, which GitHub lets exactly one caller do, so there is no wait
# and no clock comparison to decide who wins. References are never updated: GitHub moves a reference outside the
# branches even when the update is not a fast forward. Lower generations are deleted, the highest one never.
# Released is a fixed commit, so `list` skips released locks without reading them.
# Update all computers that work the same repos together: plugin 2.66.0 and older takes and sees no locks.
#
# A held lock can be taken over (claim-rule.sh, lock_holds): when its run is closed; when it was not renewed for
# runStaleHours and its run is not an open run ticket that is live or paused; the choosing lock after 10 minutes
# (OPTIVEM_CHOOSE_LOCK_SECONDS). A lock that can't be read, written or judged is an error, never free.
# A lock's text is data from the repo: it is parsed line by line, never evaluated.
#
# Exit codes: 0 ok (take: this run holds it), 1 error, 2 bad arguments, 4 held by another (the holder is named),
# 5 the repo isn't attached to this session or the session blocks the call (cloud session), 124 gh timed out (a write may
# or may not have happened: running it again for the same run is safe).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '2,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
. "$here/claim-rule.sh"
. "$here/public-text.sh"
gh_time_limit

ns=optivem/locks
# The released commit: the tree of one file `lock` (`optivem-lock`), a fixed author and date, so the same id everywhere.
released_tree=89e65a196227664d4f79923276c9214a4ab091ad
released_sha=3aecf70c8973cd576c9d3991125566cde342cdab
released_msg='optivem-lock released'

[ $# -ge 2 ] || usage
cmd="$1"; target="${2%$'\r'}"; shift 2
run="" login="" computer="" clone=. any=0
while [ $# -gt 0 ]; do
  case "$1" in
    --run) [ -n "${2:-}" ] || usage; run="${2//[$'\r\n\t']/ }"; shift 2 ;;
    --login) [ -n "${2:-}" ] || usage; login="$2"; shift 2 ;;
    --computer) [ -n "${2:-}" ] || usage; computer="$2"; shift 2 ;;
    -C) [ -n "${2:-}" ] || usage; clone="$2"; shift 2 ;;
    --any) any=1; shift ;;
    *) usage ;;
  esac
done

bad_target() { echo "optivem: '$target' is not a lock target (owner/repo#N or owner/repo#choose)" >&2; exit 2; }
if [ "$cmd" = list ]; then
  [[ "$target" =~ ^[^/#[:space:]]+/[^/#[:space:]]+$ ]] || { echo "optivem: '$target' is not a repo (owner/repo)" >&2; exit 2; }
  repo="$target"
else
  [[ "$target" =~ ^[^/#[:space:]]+/[^/#[:space:]]+#([0-9]+|choose)$ ]] || bad_target
  repo="${target%%#*}" name="ticket-${target#*#}"
  [ "${target#*#}" != choose ] || name=choose
fi

now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
refs() { ghs api "repos/$repo/git/matching-refs/$ns/$1" --jq '.[] | "\(.ref) \(.object.sha)"'; }

# The message of the lock commit $1 into `msg`. A commit never changes, so each one is read from GitHub once per
# computer and kept under OPTIVEM_LOCK_CACHE (optivem/claude-skills#1141: one call per lock at every `list` was most of
# the calls of run-clash.sh). Which commit holds a ticket is always read fresh from the references.
cache="${OPTIVEM_LOCK_CACHE:-${HOME:-/tmp}/.claude/optivem-lock-cache}"
message_of() {
  local f="$cache/$1"
  if [[ "$1" =~ ^[0-9a-f]{40}$ ]] && [ -f "$f" ]; then
    msg="$(<"$f")"
    [ "${msg%%$'\n'*}" != optivem-lock ] || return 0
  fi
  msg="$(ghs api "repos/$repo/git/commits/$1" --jq .message)" || die "could not read the lock of $2 (commit $1)"
  [[ "$1" =~ ^[0-9a-f]{40}$ ]] && [ "${msg%%$'\n'*}" = optivem-lock ] || return 0
  { mkdir -p "$cache" && printf '%s\n' "$msg" >"$f.${BASHPID:-$$}" && mv -f "$f.${BASHPID:-$$}" "$f"; } 2>/dev/null \
    || echo "optivem: could not keep the lock text of $2 in $cache; it is read from GitHub again next time" >&2
}

# The fields of the lock commit $1 into l_taken, l_renewed, l_login, l_computer, l_run. Never evaluated.
parse_lock() {
  local msg key val first=1
  message_of "$1" "$2"
  l_taken="" l_renewed="" l_login="" l_computer="" l_run=""
  while IFS= read -r line; do
    if [ "$first" = 1 ]; then
      [ "$line" = optivem-lock ] || die "the lock of $2 (commit $1) is not a lock text: look at refs/$ns/ in $repo"
      first=0; continue
    fi
    key="${line%%: *}" val="${line#*: }"
    case "$key" in
      taken) l_taken="$val" ;; renewed) l_renewed="$val" ;; login) l_login="$val" ;; computer) l_computer="$val" ;; run) l_run="$val" ;;
    esac
  done <<<"$msg"
  [[ "$l_taken" =~ ^[0-9T:Z-]+$ && "$l_renewed" =~ ^[0-9T:Z-]+$ && "$l_login" =~ ^[^[:space:]]+$ && "$l_computer" =~ ^[^[:space:]]+$ && -n "$l_run" ]] \
    || die "the lock of $2 (commit $1) lacks a field: look at refs/$ns/ in $repo"
}

# The lock of $name: gen (0: never locked), state (free|held) and, when held, the l_ fields. gens: every generation.
current() {
  local out ref sha g top=""
  out="$(refs "$name/")" || die "could not read the lock of $target: it is not read as free"
  gen=0 state=free gens=""
  while read -r ref sha; do
    [ -n "$ref" ] || continue
    g="${ref##*/}"
    [[ "$g" =~ ^[1-9][0-9]*$ ]] || die "the lock of $target has a reference that is no generation: $ref"
    gens+="$g "
    if [ "$g" -gt "$gen" ]; then gen="$g" top="$sha"; fi
  done <<<"$out"
  [ "$gen" != 0 ] && [ "$top" != "$released_sha" ] || return 0
  parse_lock "$top" "$target"
  state=held
}

# The commit of a lock text $1 (the released one: a fixed author and date), printed.
commit_of() {
  local tree sha fixed=()
  tree="$(ghs api "repos/$repo/git/trees" -f 'tree[][path]=lock' -f 'tree[][mode]=100644' -f 'tree[][type]=blob' \
    -f 'tree[][content]=optivem-lock' --jq .sha)" || die "could not write the lock of $target (tree)"
  [ "$tree" = "$released_tree" ] || die "could not write the lock of $target: GitHub made another tree ($tree)"
  if [ "$1" = "$released_msg" ]; then
    for k in author committer; do
      fixed+=(-f "$k[name]=optivem" -f "$k[email]=lock@optivem.invalid" -f "$k[date]=2000-01-01T00:00:00Z")
    done
  fi
  sha="$(ghs api "repos/$repo/git/commits" -f "message=$1" -f "tree=$tree" ${fixed[@]+"${fixed[@]}"} --jq .sha)" \
    || die "could not write the lock of $target (commit)"
  [ "$1" != "$released_msg" ] || [ "$sha" = "$released_sha" ] || die "could not release the lock of $target: GitHub made another released commit ($sha)"
  echo "$sha"
}

# A gh call whose stderr is kept in $derr runs in a subshell: ghs exits on a timeout or a blocked session, and would
# otherwise end the script with its message still in the file.
delete_gen() {
  local rc=0
  (ghs api -X DELETE "repos/$repo/git/refs/$ns/$name/$1") >/dev/null 2>"$derr" || rc=$?
  case "$rc" in
    0) ;;
    124|5) cat "$derr" >&2
      echo "optivem: $target: the new reference is written, but the old one (generation $1) may be left; run it again for the same run (safe)" >&2
      exit "$rc" ;;
    *) grep -q 'Reference does not exist' "$derr" \
      || echo "optivem: could not delete the old lock reference refs/$ns/$name/$1 of $repo (it does no harm): $(head -n1 "$derr")" >&2 ;;
  esac
}

# Write the message $1 as generation gen+1 (`current` just read). 0: written; 1: somebody else wrote first.
write_next() {
  local sha next=$((gen + 1)) out g top rc=0
  sha="$(commit_of "$1")" || exit $?
  (ghs api "repos/$repo/git/refs" -f "ref=refs/$ns/$name/$next" -f "sha=$sha" --jq .ref) >/dev/null 2>"$derr" || rc=$?
  if [ "$rc" != 0 ]; then
    grep -q 'Reference already exists' "$derr" && return 1
    cat "$derr" >&2
    case "$rc" in
      124) echo "optivem: the lock of $target may or may not have been written; run it again for the same run (safe: a lock of this run is renewed or released, never refused)" >&2; exit 124 ;;
      5) exit 5 ;;
    esac
    die "could not write the lock of $target"
  fi
  # A generation deleted after a later one was written can be created again: the later one shows this write was stale.
  out="$(refs "$name/")" || die "wrote the lock of $target, but could not read it back; take it again"
  top="$(sed -n 's/^.*\/\([0-9]*\) .*/\1/p' <<<"$out" | sort -n | tail -n1)"
  if [ "${top:-0}" -gt "$next" ]; then delete_gen "$next"; return 1; fi
  for g in $gens; do [ "$g" -ge "$next" ] || delete_gen "$g"; done
}

lock_text() { printf 'optivem-lock\nrun: %s\ncomputer: %s\nlogin: %s\ntaken: %s\nrenewed: %s\n' "$run" "$computer" "$login" "$1" "$2"; }
held_by() { echo "optivem: $target is locked by run $l_run ($l_login on $l_computer) since $l_taken, renewed $l_renewed" >&2; exit 4; }

derr="$(mktemp)"; trap 'rm -f "$errf" "$derr"' EXIT

case "$cmd" in
  read)
    current
    if [ "$state" = free ]; then echo "free $target"; else echo "held $target $l_taken $l_renewed $l_login $l_computer $l_run"; fi ;;
  list)
    out="$(refs "")" || die "could not list the locks of $repo"
    mapfile -t rows < <(awk -v free="$released_sha" '{ n = split($1, p, "/"); name = p[n - 1]; if (p[n] + 0 > top[name]) { top[name] = p[n] + 0; sha[name] = $2 } }
      END { for (name in top) if (name != "" && sha[name] != free) print name, sha[name] }' <<<"$out" | sort -V)
    # One call per lock, several at a time: a refine run holds many.
    lock_line() {
      local name sha t
      read -r name sha <<<"$1"
      t="$repo#${name##ticket-}"
      parse_lock "$sha" "$t"
      echo "$t $l_taken $l_renewed $l_login $l_computer $l_run"
    }
    work="$(mktemp -d)"; trap 'rm -rf "$errf" "$derr" "$work"' EXIT
    # Lock texts of replaced generations pile up in the cache.
    [ ! -d "$cache" ] || find "$cache" -maxdepth 1 -type f -mtime +30 -delete 2>/dev/null || echo "optivem: could not prune $cache" >&2
    par_read "$work" lock_line ${rows[@]+"${rows[@]}"}
    for ((i = 0; i < ${#rows[@]}; i++)); do par_out "$work" "$i"; done ;;
  take|renew)
    [ -n "$run" ] || { echo "optivem: ticket-lock.sh $cmd needs --run <id>" >&2; exit 2; }
    [ -n "$computer" ] || computer="${COMPUTERNAME:-$(hostname)}"
    computer="${computer//[[:space:]]/-}"
    for _ in 1 2 3 4 5; do
      current
      taken="$(now)"
      if [ "$state" = held ] && [ "$l_run" = "$run" ]; then
        login="${login:-$l_login}" taken="$l_taken"
      elif [ "$cmd" = renew ]; then
        [ "$state" = held ] && held_by
        echo "optivem: $target is not locked, so run $run does not hold it" >&2; exit 4
      elif [ "$state" = held ]; then
        holds="$(lock_holds "$target" "$l_run" "$l_renewed" "$clone")" || exit $?
        [ "$holds" != yes ] || held_by
      fi
      if [ -z "$login" ]; then
        login="$(ghs api user --jq .login)" || die "could not read the logged-in user"
      fi
      text="$(lock_text "$taken" "$(now)")"
      [ "$cmd" = renew ] || check_public_text "$repo" "$clone" lock "$text" \
        || die "$target not locked: the lock would name a private repo; set homeRepo or namedPrivateRepos to the run-record repo"
      if write_next "$text"; then echo "locked $target (run $run)"; exit 0; fi
    done
    echo "optivem: $target changed hands 5 times while run $run tried to lock it; skip it" >&2; exit 4 ;;
  release)
    [ -n "$run$login" ] || [ "$any" = 1 ] || usage
    for _ in 1 2 3 4 5; do
      current
      if [ "$state" = free ]; then echo "not locked $target"; exit 0; fi
      if [ "$any" = 0 ]; then
        [ -z "$run" ] || [ "$l_run" = "$run" ] || held_by
        [ -z "$login" ] || [ "${l_login,,}" = "${login,,}" ] || held_by
      fi
      if write_next "$released_msg"; then echo "released $target"; exit 0; fi
    done
    die "$target changed hands 5 times while releasing it; run the release again" ;;
  *) usage ;;
esac
