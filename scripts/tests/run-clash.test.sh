#!/usr/bin/env bash
# Tests for scripts/run-clash.sh (optivem/claude-skills#1049) with `gh` and gh-optivem.sh (OPTIVEM_GHO_SH) stubbed: no
# other run, no shared file, a shared file, the lane rule's cases (the twin of speedup.sh), a missing `Touches:` line,
# pushed commits, this run's own tickets, live, paused, dead, closed and unmarked holders, the `held` lines, In review holding nothing,
# epics and parents, a ticket named by ref, and a failed read. run-ticket.sh (OPTIVEM_RUN_TICKET_SH) is stubbed too.
# Local git repos only, no network. Run: bash scripts/tests/run-clash.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0; out="" held="" rc=0
export HOME="$tmp/home"; mkdir -p "$HOME" "$tmp/bin" "$tmp/stub"
export LOCK_GIT="$tmp/locks.git" LOCK_STUB="$scripts/tests/ticket-lock-stub.sh"
export STUB="$tmp/stub" OPTIVEM_GHO_SH="$tmp/bin/gho.sh" PATH="$tmp/bin:$PATH"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

# The clone $tmp/r has a local origin, so `gh repo view` names its repo, o/r.
git init -q --bare -b main "$tmp/origin.git"
git clone -q "$tmp/origin.git" "$tmp/other" 2>/dev/null
push() { # <message> <file>...: a commit of another computer, pushed
  local m="$1" f; shift
  for f in "$@"; do mkdir -p "$tmp/other/$(dirname "$f")"; echo "$m" >> "$tmp/other/$f"; git -C "$tmp/other" add "$f"; done
  git -C "$tmp/other" commit -q -m "$m" && git -C "$tmp/other" push -q origin HEAD:main 2>/dev/null
}
push "init" seed
git clone -q "$tmp/origin.git" "$tmp/r" 2>/dev/null

# $STUB/inProgress and $STUB/inReview: the lists; $STUB/down: the listing fails.
cat > "$tmp/bin/gho.sh" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "$STUB/gho.calls"
[ ! -f "$STUB/down" ] || { echo "HTTP 502" >&2; exit 1; }
cat "$STUB/$5" 2>/dev/null || true
SH
# run-ticket.sh alive: $STUB/state-<run number> (default live); $STUB/nostate: the read fails.
export OPTIVEM_RUN_TICKET_SH="$tmp/bin/run-ticket.sh"
cat > "$OPTIVEM_RUN_TICKET_SH" <<'SH'
#!/usr/bin/env bash
echo "$4" >> "$STUB/alive.calls"
[ ! -f "$STUB/nostate" ] || { echo "HTTP 502" >&2; exit 1; }
s=live; [ ! -f "$STUB/state-${4#*#}" ] || s="$(cat "$STUB/state-${4#*#}")"
echo "$s $4"
SH
# ticket-lock.sh list: $STUB/locks (lines `<target> <taken> <renewed> <login> <computer> <run>`); $STUB/nolocks: it fails.
export OPTIVEM_TICKET_LOCK_SH="$tmp/bin/ticket-lock.sh"
cat > "$OPTIVEM_TICKET_LOCK_SH" <<'SH'
#!/usr/bin/env bash
[ ! -f "$STUB/nolocks" ] || { echo "HTTP 502" >&2; exit 1; }
cat "$STUB/locks" 2>/dev/null || true
SH
# $STUB/body-<N>, $STUB/comments-<N> (a JSON array); $STUB/nobody-<N>: the read fails.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
if [ "$1 $2" = "repo view" ]; then echo o/r; exit 0; fi
case "$*" in *"/git/"*) exec bash "$LOCK_STUB" "$@" ;; esac   # ticket locks (#1084)
filter="" path=""
while [ $# -gt 0 ]; do case "$1" in --jq) filter="$2"; shift 2 ;; api|--paginate) shift ;; *) path="$1"; shift ;; esac; done
echo "$path" >> "$STUB/gh.calls"
n="${path#repos/o/r/issues/}"
case "$n" in
  repos/o/h/issues/*) n="${n##*/}"   # a run ticket: $STUB/run-<N> its body; $STUB/norun-<N>: the read fails
     [ ! -f "$STUB/norun-$n" ] || { echo "HTTP 502" >&2; exit 1; }
     cat "$STUB/run-$n" 2>/dev/null; exit 0 ;;
  */comments) data="$(cat "$STUB/comments-${n%/comments}" 2>/dev/null || echo '[]')" ;;
  *) [ ! -f "$STUB/nobody-$n" ] || { echo "HTTP 502" >&2; exit 1; }
     cat "$STUB/body-$n" 2>/dev/null; exit 0 ;;
esac
jq -r "$filter" <<<"$data"
SH
chmod +x "$tmp/bin/gh"

t() { # <number> [extra JSON fields]: a list line, its ticket marked by another run, o/h#9
  [ -f "$STUB/comments-$1" ] || echo '[{"author_association":"OWNER","body":"In run o/h#9"}]' > "$STUB/comments-$1"
  printf '{"ref":"o/r#%s","labels":[],"workable":true%s}\n' "$1" "${2:+,$2}"
}
body() { printf '## Why\nx\n\nTouches: %s\n' "$2" > "$STUB/body-$1"; }
reset() { rm -f "$STUB"/*; }
clash() { # out: the candidates' lines; held: the `held` and `stale` lines before them
  rm -f "$STUB/gho.calls" "$STUB/gh.calls" "$STUB/alive.calls"
  local all l; all="$(bash "$scripts/run-clash.sh" -C "$tmp/r" "$@" 2>"$tmp/err")"; rc=$?; out="" held=""
  while IFS= read -r l; do
    if [[ "$l" == "held"$'\t'* || "$l" == "stale"$'\t'* ]]; then held+="${held:+$'\n'}$l"; else out+="${out:+$'\n'}$l"; fi
  done <<<"$all"
}
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s (exit %s, out: %s, err: %s)\n' "$1" "$rc" "$out" "$(cat "$tmp/err")"; fi; }
is() { [ "$rc" -eq "$1" ] && [ "$out" = "$2" ]; echo $?; }
T=$'\t'

# No other run: two list calls, nothing else read.
body 1 "scripts/a.sh"
clash o/r#1 o/r#2
ok "no other run: every candidate is clear" "$(is 0 "clear${T}o/r#1"$'\n'"clear${T}o/r#2")"
ok "no other run: only the In progress list is read" "$([ "$(wc -l < "$STUB/gho.calls")" -eq 1 ] && [ ! -f "$STUB/gh.calls" ] && [ -z "$held" ]; echo $?)"

reset; t 10 > "$STUB/inProgress"; body 10 "scripts/b.sh, scripts/tests/b.test.sh"; body 1 "scripts/a.sh, scripts/tests/a.test.sh"
clash o/r#1
ok "no shared file: clear" "$(is 0 "clear${T}o/r#1")"
ok "a held ticket and its files are listed, also when all is clear" "$([ "$held" = "held${T}o/r#10${T}o/h#9${T}scripts/b.sh,scripts/tests/b.test.sh" ]; echo $?)"

body 2 "scripts/b.sh, scripts/c.sh"
clash o/r#1 o/r#2
ok "a shared file, half of the code files: clash, with the ticket and the file" "$(is 0 "clear${T}o/r#1"$'\n'"clash${T}o/r#2${T}o/r#10${T}scripts/b.sh")"
body 2 "scripts/b.sh, scripts/c.sh, scripts/d.sh"
clash o/r#2
ok "under half of the code files: clear" "$(is 0 "clear${T}o/r#2")"
body 2 "scripts/b.sh, README.md, docs/x.md, LAYOUT.md"
clash o/r#2
ok "docs are not counted" "$(is 0 "clash${T}o/r#2${T}o/r#10${T}scripts/b.sh")"

# The parts.
body 10 "scripts/b.sh::parse"; body 2 "scripts/b.sh::print"
clash o/r#2
ok "two named parts of one file: clear" "$(is 0 "clear${T}o/r#2")"
body 2 "scripts/b.sh::parse, scripts/c.sh, scripts/d.sh, scripts/e.sh; build unit: plugin"
clash o/r#2
ok "the same part: clash, whatever the share" "$(is 0 "clash${T}o/r#2${T}o/r#10${T}scripts/b.sh::parse")"
body 2 "scripts/b.sh"
clash o/r#2
ok "a part named on one side only counts" "$(is 0 "clash${T}o/r#2${T}o/r#10${T}scripts/b.sh")"

# A directory or glob covers the files below it.
body 10 "scripts/"; body 2 "scripts/tests/a.test.sh"
clash o/r#2
ok "a directory covers the files below it" "$(is 0 "clash${T}o/r#2${T}o/r#10${T}scripts/tests/a.test.sh")"
body 10 'scripts/*.sh'
clash o/r#2
ok "a glob stays in its directory" "$(is 0 "clear${T}o/r#2")"

# The pushed commits that name the held ticket, by its exact ref.
push "Fix (o/r#10)" scripts/e.sh
push "Other (o/r#100)" scripts/f.sh
push "Bump to v2 (o/r#10)" scripts/g.sh
body 10 "scripts/b.sh::parse"
git -C "$tmp/r" status --porcelain > "$tmp/before"; head="$(git -C "$tmp/r" rev-parse HEAD)"
body 2 "scripts/e.sh"; body 3 "scripts/f.sh"; body 4 "scripts/g.sh"
clash o/r#2 o/r#3 o/r#4
ok "a fetched commit naming it adds its files; #100 and a bump do not" "$(is 0 "clash${T}o/r#2${T}o/r#10${T}scripts/e.sh"$'\n'"clear${T}o/r#3"$'\n'"clear${T}o/r#4")"
ok "the fetch leaves HEAD and the working tree alone" "$([ "$(git -C "$tmp/r" rev-parse HEAD)" = "$head" ] && git -C "$tmp/r" status --porcelain | cmp -s - "$tmp/before"; echo $?)"
push "More (o/r#10)" scripts/b.sh
body 2 "scripts/b.sh::print"
clash o/r#2
ok "a committed file that Touches names with a part keeps the part" "$(is 0 "clear${T}o/r#2")"

# A missing Touches line.
printf 'no line\n' > "$STUB/body-5"
clash o/r#5
ok "a candidate with no Touches line: unknown" "$(is 0 "unknown${T}o/r#5${T}o/r#5")"
clash --files "o/r#5=scripts/e.sh" o/r#5
ok "the files found in the code decide" "$(is 0 "clash${T}o/r#5${T}o/r#10${T}scripts/e.sh")"
t 11 >> "$STUB/inProgress"; printf 'no line\n' > "$STUB/body-11"; body 6 "scripts/z.sh"
clash o/r#6
ok "a held ticket with no files: unknown, never clear" "$(is 0 "unknown${T}o/r#6${T}o/r#11")"
clash --files "o/r#11=scripts/y.sh" o/r#6
ok "its files given: clear" "$(is 0 "clear${T}o/r#6")"

# Pushed commits show only the work so far: without a `Touches:` line a ticket stays unknown, a certain clash stands.
push "Part (o/r#11)" scripts/h.sh
clash o/r#6
ok "a held ticket with commits but no Touches line: unknown" "$(is 0 "unknown${T}o/r#6${T}o/r#11")"
ok "its committed files are listed as held" "$([[ "$held" == *"held${T}o/r#11${T}o/h#9${T}scripts/h.sh" ]]; echo $?)"
body 7 "scripts/h.sh"
clash o/r#7
ok "its committed files still make a certain clash" "$(is 0 "clash${T}o/r#7${T}o/r#11${T}scripts/h.sh")"
push "Part (o/r#5)" scripts/w.sh
clash --files "o/r#11=scripts/y.sh" o/r#5
ok "the same for a candidate: commits and no Touches line: unknown" "$(is 0 "unknown${T}o/r#5${T}o/r#5")"
printf 'no line\n' > "$STUB/body-8"; push "Part (o/r#8)" scripts/h.sh
clash o/r#8
ok "a candidate's committed files make a certain clash" "$(is 0 "clash${T}o/r#8${T}o/r#11${T}scripts/h.sh")"

# A locked ticket another run holds, not yet In progress; the ignored paths (optivem/claude-skills#1085).
reset; body 10 "scripts/b.sh, scripts/i.sh"; body 2 "scripts/b.sh"
lock() { local at; at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"; printf 'o/r#%s %s %s me pc %s\n' "$1" "$at" "$at" "$2" >> "$STUB/locks"; }
lock 10 o/h#9; lock choose o/h#9
clash o/r#2
ok "a ticket another live run locked is held" "$(is 0 "clash${T}o/r#2${T}o/r#10${T}scripts/b.sh")"
clash --run o/h#9 o/r#2
ok "this run's own lock is never a clash" "$(is 0 "clear${T}o/r#2")"
echo closed > "$STUB/state-9"
clash o/r#2
ok "the lock of a closed run holds nothing" "$(is 0 "clear${T}o/r#2")"
rm "$STUB/state-9"; mkdir -p "$HOME/.claude"; echo '{"implement":{"overlapIgnorePaths":["scripts/b.sh"]}}' > "$HOME/.claude/optivem.json"
clash o/r#2
ok "an ignored path never counts as overlap" "$(is 0 "clear${T}o/r#2")"
rm "$HOME/.claude/optivem.json"; touch "$STUB/nolocks"
clash o/r#2
ok "locks that can't be listed: exit 1, no line" "$([ "$rc" -eq 1 ] && [ -z "$out$held" ]; echo $?)"

# A lock of a refine run is never held: refining changes ticket texts, not code (optivem/claude-skills#1123).
reset; kind() { printf 'Run kind: %s\nSession: x\n' "$2" > "$STUB/run-$1"; }
kind 5 refine; body 2 "scripts/b.sh"
for n in $(seq 101 160); do lock "$n" o/h#5; done
clash o/r#2
ok "60 tickets locked by a refine run: clear, none held" "$([ "$(is 0 "clear${T}o/r#2")" -eq 0 ] && [ -z "$held" ]; echo $?)"
ok "their texts are not read, the run's kind once, alive not asked" "$([ "$(grep -c 'issues/1[0-9][0-9]' "$STUB/gh.calls")" -eq 0 ] && [ "$(grep -c '^repos/o/h/issues/5$' "$STUB/gh.calls")" -eq 1 ] && [ ! -f "$STUB/alive.calls" ]; echo $?)"
kind 9 implement; lock 20 o/h#9; body 20 "scripts/b.sh"; lock 21 o/h#9; body 21 "scripts/z.sh"
clash o/r#2
ok "an implement run's locked tickets beside them still count" "$([ "$(is 0 "clash${T}o/r#2${T}o/r#20${T}scripts/b.sh")" -eq 0 ] && [ "$held" = "held${T}o/r#20${T}o/h#9${T}scripts/b.sh"$'\n'"held${T}o/r#21${T}o/h#9${T}scripts/z.sh" ] && [ "$(cat "$STUB/alive.calls")" = "o/h#9" ]; echo $?)"
reset; kind 5 refine; body 2 "scripts/b.sh"; lock 101 o/h#5; body 101 "scripts/b.sh"; t 101 > "$STUB/inProgress"
echo '[]' > "$STUB/comments-101"
clash o/r#2
ok "a ticket In progress that a refine run locked still counts" "$(is 0 "clash${T}o/r#2${T}o/r#101${T}scripts/b.sh")"
reset; body 2 "scripts/b.sh"; lock 10 o/h#5; body 10 "scripts/b.sh"; touch "$STUB/norun-5"
clash o/r#2
ok "a run whose ticket can't be read counts, and is said" "$([ "$(is 0 "clash${T}o/r#2${T}o/r#10${T}scripts/b.sh")" -eq 0 ] && grep -q 'kind of run o/h#5' "$tmp/err"; echo $?)"
rm "$STUB/norun-5"; echo 'Session: x' > "$STUB/run-5"
clash o/r#2
ok "a run ticket without a kind counts" "$(is 0 "clash${T}o/r#2${T}o/r#10${T}scripts/b.sh")"
reset; body 2 "scripts/b.sh"; lock 10 refine-abc; body 10 "scripts/b.sh"
clash o/r#2
ok "a refine run without a run ticket is known by its id" "$(is 0 "clear${T}o/r#2")"
reset; body 2 "scripts/b.sh"; lock 10 2026-x1; body 10 "scripts/b.sh"
clash o/r#2
ok "an id that names no kind counts" "$(is 0 "clash${T}o/r#2${T}o/r#10${T}scripts/b.sh")"

# A triage run changes no code either (optivem/claude-skills#1133).
reset; kind 5 triage; body 2 "scripts/b.sh"; lock 10 o/h#5; body 10 "scripts/b.sh"
clash o/r#2
ok "a ticket locked by a triage run: clear, none held" "$([ "$(is 0 "clear${T}o/r#2")" -eq 0 ] && [ -z "$held" ]; echo $?)"
reset; body 2 "scripts/b.sh"; lock 10 triage-abc; body 10 "scripts/b.sh"
clash o/r#2
ok "a triage run without a run ticket is known by its id" "$(is 0 "clear${T}o/r#2")"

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

echo "run-clash.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
