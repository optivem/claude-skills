#!/usr/bin/env bash
# The answers of a refine sitting, kept on this computer first and written to their tickets in the background, so no
# GitHub call stands between two questions and a crash or a /clear loses nothing (optivem/claude-skills#1008). Each
# answer is one file in the per-user folder ~/.claude/optivem-answers (OPTIVEM_ANSWERS_DIR overrides it), removed only
# once issue-body.sh has it on the ticket. A replay writes nothing twice: issue-body.sh skips what is already there.
#
# Usage: answers.sh add <owner/repo#N> [--draft "<text>"] [--decision "<line>"] [--tick "<text>"]... [--later "<text>"]... [--append-section <file>]
#                        [--mockup-comment "<text>"]... [--mockup-result "<text>" --mockup-note "<outcome>: <what>"]...
#          store the answer (issue-body.sh's options; the section file is copied), start the background write and return
#          at once. Prints `stored: <ref>`, then what earlier background writes reported since the last call.
#        answers.sh send
#          wait for a running background write, write everything left, print what was reported. Run it first thing in the
#          next run (the replay) and before any other write to these tickets.
#        answers.sh pending
#          the answers not on their ticket yet, one line each: <id> <ref> <decision> <ticked questions>, tab-separated
#        answers.sh drop <id>
#          remove one stored answer for good (only after it was written or settled another way); prints what it held
# Before each write the ticket is compared with what was read (fingerprints.sh note, optivem/claude-skills#1032): a
# changed one is not written until it is noted again, a closed one is not written at all and its answer is dropped with
# the line in the report. The note is that of the session that gave the answer (fingerprints.sh). A ticket it never noted
# is not written when closed, and otherwise written with a line saying it was not compared. After the writes, noted
# tickets closed elsewhere are reported. What is reported goes to the session that answered (and to the one writing).
# `send` also shows, once, what other sessions of this computer were not told yet, as `from another session on this
# computer: <line>`: such a session may be over (a /clear, a crash), and the line is then the only trace of its answer.
# It stays there for that session, until it is a day old.
# Report lines: `closed elsewhere: <ref> (<reason>): ...`, `already on the ticket: <ref>`, `already decided elsewhere on <ref>: <line>` (the other answer stands),
# `not on the ticket yet: <ref> (<id>): <decision>: <error>` (kept, tried again by the next call; a later answer for the
# same ticket waits behind it).
# OPTIVEM_ANSWERS_WAIT: seconds `send` waits for a running write (default 300).
# Exit codes: 0 ok, 1 error or (send) an answer is still not on its ticket, 2 bad arguments.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dir="${OPTIVEM_ANSWERS_DIR:-$HOME/.claude/optivem-answers}"
lock="$dir/lock"
scope="${OPTIVEM_SEEN_SCOPE-${CLAUDE_CODE_SESSION_ID:-${CLAUDE_SESSION_ID:-}}}"
scope="${scope//[^A-Za-z0-9._-]/_}"
usage() {
  echo 'Usage: answers.sh add <owner/repo#N> [--draft "<text>"] [--decision "<line>"] [--tick "<text>"]... [--later "<text>"]... [--append-section <file>] [--mockup-comment "<text>"]... [--mockup-result "<text>" --mockup-note "<outcome>: <what>"]...
       answers.sh send | pending | drop <id>' >&2
  exit 2
}
die() { echo "optivem: $*" >&2; exit 1; }

# The record's arguments (NUL-separated): the folder it was answered in, the ref, then issue-body.sh's options.
load() { rec=(); local a; while IFS= read -r -d '' a; do rec+=("$a"); done < "$1"; }
option() { local i; for ((i = 2; i + 1 < ${#rec[@]}; i += 2)); do [ "${rec[i]}" != "$1" ] || printf '%s\n' "${rec[i+1]}"; done; }
label() { local l; l="$(option --decision)"; [ -n "$l" ] || l="$(option --mockup-comment | head -n1)"; [ -n "$l" ] || l="$(option --mockup-result | head -n1)"; [ -n "$l" ] || l="$(option --tick | head -n1)"; [ -n "$l" ] || l="$(option --later | head -n1)"; printf '%s' "${l:-section}"; }

# The report of session $1 (empty: of no known session).
report_of() { echo "$dir/report${1:+-$1}"; }
# $1 = the line, to the session of the record being written ($asker), and to this one when it is another.
report() {
  printf '%s\n' "$1" >> "$(report_of "$asker")"
  [ "$asker" = "$scope" ] || printf '%s\n' "$1" >> "$(report_of "$scope")"
}
asker="$scope"
# Print and clear what the writes reported; $1: a line prefix to leave out.
drain() {
  local f t
  for f in "$dir/report" "$(report_of "$scope")"; do
    [ -s "$f" ] || continue
    t="$f.$$"; mv "$f" "$t" 2>/dev/null || continue
    if [ -n "${1:-}" ]; then grep -v "^$1" "$t" || [ $? -eq 1 ]; else cat "$t"; fi
    rm -f "$t"
  done
}

# Show what other sessions were not told yet, each line once per session ($dir/shown-<session>); see the header.
drain_others() {
  local f new shown="$dir/shown-${scope:-none}"
  touch "$shown" || die "could not write $shown"
  for f in "$dir"/report "$dir"/report-*; do
    [ -s "$f" ] && [ "$f" != "$(report_of "$scope")" ] && [[ "${f##*/}" != *.[0-9]* ]] || continue  # <report>.<pid>: being read
    # `not on the ticket yet`: send lists every answer still kept itself.
    new="$(awk -v shown="$shown" 'BEGIN { while ((r = (getline l < shown)) > 0) seen[l] = 1; if (r < 0) exit 1 }
      !($0 in seen) && !/^not on the ticket yet: /' "$f")" || die "could not read $f"
    if [ -n "$new" ]; then
      sed 's/^/from another session on this computer: /' <<<"$new"
      printf '%s\n' "$new" >> "$shown"
    fi
    [ -z "$(find "$f" -mmin +1440)" ] || rm -f "$f"
  done
}

# The lock's holder is gone (killed, rebooted), or it has not moved for 15 minutes (its pid may be reused).
stale() {
  local pid; pid="$(cat "$lock/pid" 2>/dev/null || true)"
  [ -z "$pid" ] || kill -0 "$pid" 2>/dev/null || return 0
  [ -n "$(find "$lock" -maxdepth 0 -mmin +15 2>/dev/null)" ]
}
# $1 = true: give up quietly when another write is running.
take_lock() {
  local waited=0 nopid=0
  until mkdir "$lock" 2>/dev/null; do
    if [ -d "$lock" ] && [ ! -s "$lock/pid" ]; then nopid=$((nopid + 1)); else nopid=0; fi
    # A lock with no pid for 3 seconds: its holder died between making it and signing it.
    if [ "$nopid" -ge 3 ] || { [ -s "$lock/pid" ] && stale; }; then
      if mv "$lock" "$lock.stale.$$" 2>/dev/null; then rm -rf "$lock.stale.$$"; fi
      nopid=0; continue
    fi
    ! $1 || return 1
    [ "$waited" -lt "${OPTIVEM_ANSWERS_WAIT:-300}" ] \
      || die "another write of the answers is still running after ${waited}s (pid $(cat "$lock/pid" 2>/dev/null)); run answers.sh send again, the answers are kept in $dir"
    sleep 1; waited=$((waited + 1))
  done
  echo "$$" > "$lock/pid"
  trap 'rm -rf "$lock"' EXIT
}

write_one() {  # $1 = record file; fails when the answer is not on its ticket
  local f="$1" id ref out rc=0 line said seen
  id="$(basename "$f" .rec)"; load "$f"; ref="${rec[1]}"
  [ ! -f "$dir/$id.scope" ] || asker="$(cat "$dir/$id.scope")"
  seen="$(OPTIVEM_SEEN_SCOPE="$asker" bash "$here/fingerprints.sh" check --if-noted "$ref" 2>&1)" || rc=$?
  if [ "$rc" -eq 3 ] && [[ "$seen" == closed\ * ]]; then
    line="${seen#closed "$ref"}"
    report "closed elsewhere: $ref (${line# }): answer not written: $(label)"
    rm -f "$f" "$dir/$id.err" "$dir/$id.section" "$dir/$id.scope"
    return 0
  fi
  if [ "$rc" -ne 0 ]; then
    if [ "$rc" -eq 3 ]; then said="changed since it was read: read it again, then fingerprints.sh note ${asker:+--scope $asker }$ref and answers.sh send"
    else said="not compared with what was read: $(tail -n1 <<<"$seen")"; fi
    printf '%s\n' "$said" > "$dir/$id.err"
    report "not on the ticket yet: $ref ($id): $(label): $said"
    return 1
  fi
  out="$( { cd "${rec[0]}" 2>/dev/null || { echo "note: ${rec[0]} is gone, settings are read from $HOME"; cd "$HOME"; }; } \
    && bash "$here/issue-body.sh" "${rec[@]:1}" 2>&1 )" || rc=$?
  ! grep -q '^note: ' <<<"$out" || report "$(grep '^note: ' <<<"$out")"
  if [ "$rc" -ne 0 ]; then
    said="$(grep -m1 '^optivem:' <<<"$out" || tail -n1 <<<"$out")"
    printf '%s\n' "${said:-issue-body.sh exit $rc}" > "$dir/$id.err"
    report "not on the ticket yet: $ref ($id): $(label): $(cat "$dir/$id.err")"
    return 1
  fi
  line="$(sed -n 's/^already decided elsewhere: //p' <<<"$out")"
  if [ -n "$line" ]; then
    if [ "$line" = "$(option --decision)" ]; then report "already on the ticket: $ref"
    else
      report "already decided elsewhere on $ref: $line"
      ! grep -q '^their answer: ' <<<"$out" || report "$(grep '^their answer: ' <<<"$out")"
    fi
  fi
  rm -f "$f" "$dir/$id.err" "$dir/$id.section" "$dir/$id.scope"
  if [[ "$seen" == unnoted\ * ]]; then
    report "note: $ref was written without comparing: it was never noted, so what it looked like when it was asked about is unknown; it is open, look at it"
  elif [ -n "$seen" ]; then
    # Our own write is no change: the next one compares with the ticket as it is now.
    out="$(OPTIVEM_SEEN_SCOPE="$asker" bash "$here/fingerprints.sh" note "$ref" 2>&1)" || report "note: $ref was not noted again, its next write will say it changed: $(tail -n1 <<<"$out")"
  fi
}

write_all() {
  local f id tried=" " held=" " found ref
  while :; do
    found=false
    for f in "$dir"/*.rec; do
      [ -e "$f" ] || continue
      id="$(basename "$f" .rec)"
      case "$tried" in *" $id "*) continue ;; esac
      tried+="$id " found=true
      load "$f"; ref="${rec[1]}"
      case "$held" in *" $ref "*) continue ;; esac   # its earlier answer failed: keep the order
      touch "$lock"
      write_one "$f" || held+="$ref "
      asker="$scope"
    done
    $found || break
  done
  local gone line
  if gone="$(bash "$here/fingerprints.sh" gone 2>&1)"; then
    while read -r _ ref line; do
      [ -z "$ref" ] || report "closed elsewhere: $ref (${line:-no reason}): drop its remaining questions"
    done <<<"$gone"
  else
    report "note: could not look for tickets closed elsewhere: $(tail -n1 <<<"$gone")"
  fi
}

cmd="${1:-}"; [ -n "$cmd" ] || usage; shift
mkdir -p "$dir" || die "could not create $dir"
case "$cmd" in
  add)
    ref="${1:-}"; case "$ref" in */*#[0-9]*) shift ;; *) usage ;; esac
    args=() section=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --draft|--decision|--tick|--later|--mockup-comment|--mockup-result|--mockup-note) [ -n "${2:-}" ] || usage; args+=("$1" "$2"); shift 2 ;;
        --append-section) [ -n "${2:-}" ] || usage; [ -s "$2" ] || die "the section file '$2' is missing or empty"; section="$2"; shift 2 ;;
        *) usage ;;
      esac
    done
    [ "${#args[@]}" -gt 0 ] || [ -n "$section" ] || usage
    # Ids sort in answer order, also two in the same instant (or with a `date` that has no %N).
    n="$(date +%s%N)"; case "$n" in *[!0-9]*) n="$(date +%s)000000000" ;; esac
    for f in "$dir"/*.rec; do
      [ -e "$f" ] || continue
      last="$(basename "$f" .rec)"; last="${last%-*}"
      [ "$n" -gt "$last" ] || n=$((last + 1))
    done
    id="$n-$$"
    if [ -n "$section" ]; then
      cp "$section" "$dir/$id.section" || die "could not store the section; the answer is NOT saved"
      args+=(--append-section "$dir/$id.section")
    fi
    [ -z "$scope" ] || echo "$scope" > "$dir/$id.scope" || die "could not store the answer in $dir; it is NOT saved"
    { printf '%s\0' "$PWD" "$ref" "${args[@]}" > "$dir/$id.tmp" && mv "$dir/$id.tmp" "$dir/$id.rec"; } \
      || die "could not store the answer in $dir; it is NOT saved"
    echo "stored: $ref"
    # An `if`, never `test || nohup ... &`: that backgrounds a subshell which keeps the caller's output open.
    if [ -z "${OPTIVEM_ANSWERS_NO_BACKGROUND:-}" ]; then
      nohup bash "$here/answers.sh" send --background >/dev/null 2>>"$dir/sender.log" </dev/null &
    fi
    drain
    ;;
  send)
    background=false; case "${1:-}" in "") ;; --background) background=true ;; *) usage ;; esac
    take_lock $background || exit 0
    write_all
    $background && exit 0
    drain "not on the ticket yet: "
    drain_others
    left=0
    for f in "$dir"/*.rec; do
      [ -e "$f" ] || continue
      left=$((left + 1)); id="$(basename "$f" .rec)"; load "$f"
      echo "not on the ticket yet: ${rec[1]} ($id): $(label): $(cat "$dir/$id.err" 2>/dev/null || echo "waits for the ticket's earlier answer")"
    done
    [ "$left" -eq 0 ] || die "$left answer(s) kept in $dir, not on their ticket; fix the error above and run answers.sh send again"
    echo "all answers are on their tickets"
    ;;
  pending)
    [ $# -eq 0 ] || usage
    for f in "$dir"/*.rec; do
      [ -e "$f" ] || continue
      load "$f"
      printf '%s\t%s\t%s\t%s\n' "$(basename "$f" .rec)" "${rec[1]}" "$(option --decision)" "$(option --tick | paste -sd '|' -)"
    done
    ;;
  drop)
    id="${1:-}"; [ -n "$id" ] && [ $# -eq 1 ] || usage
    [ -f "$dir/$id.rec" ] || die "no stored answer '$id' in $dir (answers.sh pending lists them)"
    load "$dir/$id.rec"
    echo "dropped: ${rec[1]}: $(label)"
    rm -f "$dir/$id.rec" "$dir/$id.err" "$dir/$id.section" "$dir/$id.scope"
    ;;
  *) usage ;;
esac
