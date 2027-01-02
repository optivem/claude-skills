#!/usr/bin/env bash
# Tests for scripts/run-clash.sh: who holds a ticket, named tickets, locks, failed reads, --any-file and --among
# (the other cases: run-clash.test.sh). Run: bash scripts/tests/run-clash-holders.test.sh
# Also named, so that run.sh selects this part for them: LAYOUT.md, README.md, gh-optivem.sh, run-ticket.sh, speedup.sh, ticket-lock-stub.sh.
set -uo pipefail
. "$(dirname "$0")/run-clash-lib.sh"

# This run's own tickets.
reset; t 10 > "$STUB/inProgress"; body 10 "scripts/b.sh"; body 2 "scripts/b.sh"
echo '[{"author_association":"OWNER","body":"In run o/h#7"}]' > "$STUB/comments-10"
clash --run o/h#7 o/r#2
ok "this run's own ticket is never a clash" "$(is 0 "clear${T}o/r#2")"
echo '[{"author_association":"OWNER","body":"optivem-claim: run o/h#7\n(x)"}]' > "$STUB/comments-10"
clash --run o/h#7 o/r#2
ok "its claim comment counts too" "$(is 0 "clear${T}o/r#2")"
echo '[{"author_association":"OWNER","body":"In run o/h#7"},{"author_association":"OWNER","body":"In run o/h#8"},{"author_association":"NONE","body":"In run o/h#7"}]' > "$STUB/comments-10"
clash --run o/h#7 o/r#2
ok "the latest own-people marker decides" "$(is 0 "clash${T}o/r#2${T}o/r#10${T}scripts/b.sh")"

# Only a ticket another live run holds counts.
reset; { t 10; t 15; } > "$STUB/inProgress"; body 10 "scripts/b.sh"; body 15 "scripts/b.sh"; body 2 "scripts/b.sh"
clash o/r#2
ok "one liveness check per run, not per ticket" "$([ "$(is 0 "clash${T}o/r#2${T}o/r#10,o/r#15${T}scripts/b.sh")" -eq 0 ] && [ "$(cat "$STUB/alive.calls")" = "o/h#9" ]; echo $?)"
for s in dead closed; do
  echo "$s" > "$STUB/state-9"
  clash o/r#2
  ok "a $s run holds nothing" "$([ "$(is 0 "clear${T}o/r#2")" -eq 0 ] && [ -z "$held" ] && [ "$(cat "$STUB/alive.calls")" = "o/h#9" ]; echo $?)"
done
echo paused > "$STUB/state-9"
clash o/r#2
ok "a paused run still holds" "$(is 0 "clash${T}o/r#2${T}o/r#10,o/r#15${T}scripts/b.sh")"
touch "$STUB/nostate"
clash o/r#2
ok "a liveness that can't be read: exit 1, no line" "$([ "$rc" -eq 1 ] && [ -z "$out$held" ]; echo $?)"
rm "$STUB/nostate" "$STUB/state-9"; echo '[]' > "$STUB/comments-10"; echo '[]' > "$STUB/comments-15"
clash o/r#2
ok "a ticket with no run marker is not held" "$([ "$(is 0 "clear${T}o/r#2")" -eq 0 ] && [ -z "$held" ]; echo $?)"

# A run that is no issue ref (homeRepo none) can't be asked `alive`: the age of its marker decides.
reset; t 10 > "$STUB/inProgress"; body 10 "scripts/b.sh"; body 2 "scripts/b.sh"
mark() { echo "[{\"author_association\":\"OWNER\",\"created_at\":\"$1\",\"body\":\"optivem-claim: run 2026-x1\"}]" > "$STUB/comments-10"; }
ago() { date -u -d "$1 hours ago" +%Y-%m-%dT%H:%M:%SZ; }
mark "$(ago 1)"
clash o/r#2
ok "a non-ref run with a marker under runStaleHours holds, alive not asked" "$([ "$(is 0 "clash${T}o/r#2${T}o/r#10${T}scripts/b.sh")" -eq 0 ] && [[ "$held" == "held${T}o/r#10${T}2026-x1${T}scripts/b.sh"* ]] && [ ! -f "$STUB/alive.calls" ]; echo $?)"
clash --run 2026-x1 o/r#2
ok "a non-ref run that is this run's own is never a clash" "$(is 0 "clear${T}o/r#2")"
mark "$(ago 3)"
clash o/r#2
ok "a non-ref run with an older marker holds nothing, and is named as stale" "$([ "$(is 0 "clear${T}o/r#2")" -eq 0 ] && [[ "$held" == "stale${T}o/r#10${T}2026-x1${T}20"* ]] && [ ! -f "$STUB/alive.calls" ]; echo $?)"
for d in "" soon; do
  mark "$d"
  clash o/r#2
  ok "a marker date that can't be read ('$d'): exit 1, no line" "$([ "$rc" -eq 1 ] && [ -z "$out$held" ]; echo $?)"
done

# In review holds nothing (coded and pushed, optivem/claude-skills#1103); epics and parents don't either; a ticket is never compared with itself.
reset; t 12 > "$STUB/inReview"; body 12 "scripts/b.sh"; body 2 "scripts/b.sh"
clash o/r#2 o/r#12
ok "an In review ticket holds no file (optivem/claude-skills#1103)" "$(is 0 "clear${T}o/r#2"$'\n'"clear${T}o/r#12")"
reset; { t 13 '"labels":["Epic"]'; t 14 '"parent":true'; } > "$STUB/inProgress"; body 2 "scripts/b.sh"
clash o/r#2
ok "epics and parents are left out" "$(is 0 "clear${T}o/r#2")"

# A ticket named by ref.
reset; t 10 > "$STUB/inProgress"; body 10 "scripts/b.sh"; body 2 "scripts/b.sh"; body 3 "scripts/b.sh"
clash --named o/r#2 o/r#2 o/r#3
ok "a named ticket is warned, the other left out" "$(is 0 "warn${T}o/r#2${T}o/r#10${T}scripts/b.sh"$'\n'"clash${T}o/r#3${T}o/r#10${T}scripts/b.sh")"

# A ticket lock written by hand: <number> <run> <renewed>
plant() {
  local tree sha blob
  [ -d "$LOCK_GIT" ] || git init -q --bare "$LOCK_GIT"
  blob="$(printf optivem-lock | git --git-dir="$LOCK_GIT" hash-object -w --stdin)"
  tree="$(printf '100644 blob %s\tlock\n' "$blob" | git --git-dir="$LOCK_GIT" mktree)"
  sha="$(printf 'tree %s\nauthor t <t@t> 0 +0000\ncommitter t <t@t> 0 +0000\n\noptivem-lock\nrun: %s\ncomputer: pc9\nlogin: me\ntaken: %s\nrenewed: %s\n' "$tree" "$2" "$3" "$3" \
    | git --git-dir="$LOCK_GIT" hash-object -t commit -w --stdin)"
  git --git-dir="$LOCK_GIT" update-ref "refs/optivem/locks/ticket-$1/1" "$sha"
}
holder() { bash "$scripts/ticket-lock.sh" read "o/r#$1" | awk '$1 == "held" { sub(/^([^ ]+ ){6}/, ""); print }'; }

# A `clash` makes this run skip the ticket, so it releases the lock this run holds on it (optivem/claude-skills#1084).
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
export OPTIVEM_TICKET_LOCK_SH="$scripts/ticket-lock.sh"  # the real script from here, on the locks in $LOCK_GIT
plant 2 o/h#1 "$now"; plant 3 o/h#2 "$now"
clash --run o/h#1 --named o/r#4 o/r#2 o/r#3
ok "clash: this run's lock released, another run's kept" "$([ "$rc" = 0 ] && [ -z "$(holder 2)" ] && [ "$(holder 3)" = o/h#2 ]; echo $?)"
rm -rf "$LOCK_GIT"; plant 2 o/h#1 "$now"; clash --run o/h#1 --named o/r#2 o/r#2
ok "a warned ticket is worked: its lock stays" "$([ "$(holder 2)" = o/h#1 ]; echo $?)"

# A failed read is an error, never clear.
touch "$STUB/nobody-10"
clash o/r#2
ok "a held ticket that can't be read: exit 1, no line" "$([ "$rc" -eq 1 ] && [ -z "$out" ]; echo $?)"
rm "$STUB/nobody-10"; touch "$STUB/down"
clash o/r#2
ok "a list that can't be read: exit 1, no line" "$([ "$rc" -eq 1 ] && [ -z "$out" ]; echo $?)"
rm "$STUB/down"; git -C "$tmp/r" remote set-url origin "$tmp/gone.git"
clash o/r#2
ok "a failed fetch: exit 1, no line" "$([ "$rc" -eq 1 ] && [ -z "$out" ]; echo $?)"

clash o/x#1
ok "a candidate with no clone: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"

# --any-file: the all-day round's rule, any shared code file (optivem/claude-skills#1085).
git -C "$tmp/r" remote set-url origin "$tmp/origin.git"
reset; t 1 > "$STUB/inProgress"; body 1 "a.sh, p.sh::one, docs/x.md"
body 2 "a.sh, c.sh, d.sh"; body 3 "p.sh::two, docs/x.md"
clash o/r#2 o/r#3
ok "without --any-file, one file of three does not clash" "$(is 0 "clear"$'\t'"o/r#2"$'\n'"clear"$'\t'"o/r#3")"
clash --any-file o/r#2 o/r#3
ok "--any-file: one shared file clashes; docs and another part don't" "$(is 0 "clash"$'\t'"o/r#2"$'\t'"o/r#1"$'\t'"a.sh"$'\n'"clear"$'\t'"o/r#3")"
# --among: the round's own tickets, tied by a common `::` entry for brief.sh groups.
reset
among() { out="$(printf '%b' "$1" | bash "$scripts/run-clash.sh" -C "$tmp/r" --any-file --among 2>"$tmp/err")"; rc=$?; }
among 'o/r#1\tsmall\ta.sh b.sh c.sh\no/r#2\tsmall\tc.sh d.sh e.sh\no/r#3\tsmall\tscripts/\no/r#4\tsmall\tscripts/x.sh p.sh::one\no/r#5\tsmall\tp.sh::two\n'
ok "--among tags the pairs that share a file" "$(is 0 "o/r#1"$'\t'"small"$'\t'"a.sh b.sh c.sh ::overlap-1-2"$'\n'"o/r#2"$'\t'"small"$'\t'"c.sh d.sh e.sh ::overlap-1-2"$'\n'"o/r#3"$'\t'"small"$'\t'"scripts/ ::overlap-3-4"$'\n'"o/r#4"$'\t'"small"$'\t'"scripts/x.sh p.sh::one ::overlap-3-4"$'\n'"o/r#5"$'\t'"small"$'\t'"p.sh::two")"
out="$(bash "$scripts/brief.sh" groups --workers 5 <<<"$out")"; rc=$?
ok "brief.sh groups keeps each tagged pair in one worker" "$([ "$rc" -eq 0 ] && [ "$(grep -c '^group' <<<"$out")" -eq 3 ]; echo $?)"

echo "run-clash-holders.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
