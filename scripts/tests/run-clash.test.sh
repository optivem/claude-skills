#!/usr/bin/env bash
# Tests for scripts/run-clash.sh (optivem/claude-skills#1049) with `gh` and gh-optivem.sh (OPTIVEM_GHO_SH) stubbed: no
# other run, no shared file, a shared file, the lane rule's cases (the twin of speedup.sh), a missing `Touches:` line,
# pushed commits, this run's own tickets, live, paused, dead, closed and unmarked holders, the `held` lines, In review holding nothing,
# epics and parents, a ticket named by ref, and a failed read. run-ticket.sh (OPTIVEM_RUN_TICKET_SH) is stubbed too.
# Local git repos only, no network. Run: bash scripts/tests/run-clash.test.sh
# More cases: run-clash-holders.test.sh; the shared set-up: run-clash-lib.sh.
# Also named, so that run.sh selects this part for them: brief.sh, ticket-lock-stub.sh, ticket-lock.sh.
set -uo pipefail
. "$(dirname "$0")/run-clash-lib.sh"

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

echo "run-clash.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
