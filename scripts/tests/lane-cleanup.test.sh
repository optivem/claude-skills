#!/usr/bin/env bash
# Tests for lane-cleanup.sh (optivem/claude-skills#991): which clone and branch is deleted, which is kept and why.
# Everything lives in one mktemp folder: the scratchpads (OPTIVEM_SCRATCH_ROOT), the transcripts (CLAUDE_CONFIG_DIR) and
# "GitHub" (a bare repo); gh is a stub. No real link is made: find and readlink are stubbed to report one.
# Run: bash scripts/tests/lane-cleanup.test.sh
# More cases: lane-cleanup-gone.test.sh, lane-cleanup-memory.test.sh, lane-cleanup-branches.test.sh, lane-cleanup-probe.test.sh; the shared set-up: lane-cleanup-lib.sh.
# Also named, so that run.sh selects this part for them: gh-optivem-stub.sh.
set -uo pipefail
. "$(dirname "$0")/lane-cleanup-lib.sh"

clone "$e/clean"; clone "$e/cached"; clone "$e/unpushed"; clone "$e/reworked"; clone "$e/dirty"; clone "$e/stashed"; clone "$e/ignored"; clone "$e/linked"
clone "$tmp/claude/s/2/scratchpad/busy"; clone "$tmp/claude/s/3/scratchpad/open"; clone "$tmp/claude/s/4/scratchpad/nobody"
clone "$tmp/claude/proj/$u/scratchpad/long"; clone "$tmp/elsewhere"
git init -q "$e/other-repo"; git -C "$e/other-repo" remote add origin https://example.invalid/o/other.git
made="$(bash "$scripts/lane-clone.sh" make -C "$m" --dir "$e" --run o/home#1 --lane 1 2>&1)"
ok "make: a clone with a heartbeat" "$(grep -q '^heartbeat	[0-9]' "$e/shop-1/.git/optivem-lane" 2>/dev/null; echo $?)"
out="$made"
# the made clone's heartbeat is fresh: running until it ages
lc delete -C "$m" --unsaved-ok "$e/shop-1"
ok "a fresh heartbeat: running, refused" "$([ "$rc" -eq 3 ] && [ -d "$e/shop-1" ]; echo $?)"
has "a fresh heartbeat: said" 'its heartbeat is recent'
sed -i 's/^heartbeat	.*/heartbeat	1000/' "$e/shop-1/.git/optivem-lane"

echo one >"$e/unpushed/new.txt"; commit "$e/unpushed" "Add the thing (o/shop#3)"
printf 'on main\nonly in the clone\n' >"$e/reworked/r.txt"; commit "$e/reworked" "Reworked (o/shop#4)"
echo 'on main' >"$m/r.txt"; commit "$m" "Reworked, merged with changes"; git -C "$m" push -q
echo x >"$e/dirty/scrap.txt"
echo y >>"$e/stashed/a.txt"; git -C "$e/stashed" stash -q
mkdir "$e/ignored/build"; echo z >"$e/ignored/build/out"
mkdir "$e/cached/.phpunit.cache"; echo z >"$e/cached/.phpunit.cache/results"

lc list -C "$m"
ok "list: exit 0" "$rc"
says "list: clean would be deleted" /s/1/scratchpad/clean 'would delete: nothing unsaved'
ok "list: deletes nothing" "$([ -d "$e/clean" ] && [ -d "$e/shop-1" ]; echo $?)"
says "session and age" /unpushed 'session: ended1, ended'
says "age" /unpushed 'age: [0-9]+ hours'
ok "a deleted clone is short" "$(! block x /s/1/scratchpad/clean | grep -q 'session:'; echo $?)"
has "the report starts with the counts" '^clones: [0-9]+ found, [0-9]+ would be deleted, 0 on main in a changed form, [0-9]+ doubtful, [0-9]+ of a running session$'
ok "the counts come first" "$(head -n 1 <<<"$out" | grep -q '^clones: '; echo $?)"
says "unpushed commit, ticket and session" /unpushed 'commit not pushed: [0-9a-f]+ Add the thing \(o/shop#3\) \(ticket o/shop#3, session ended\)'
says "reworked: the lines missing on main" /reworked 'missing on main: r.txt: only in the clone'
says "uncommitted files" /dirty 'uncommitted: scrap.txt'
says "stash" /stashed 'stash: stash@'
says "ignored files" /ignored 'ignored files: build/'
says "a tool cache is no unsaved work" /cached 'would delete: nothing unsaved'
says "a tool cache is named" /cached 'would discard cache: \.phpunit\.cache/'
says "a link out of the clone" /linked 'a link points out of it: alink -> '
says "a running session" /busy 'kept: its session is running'
says "an open session" /open 'running \(open on this computer\)'
says "an unknown session" /nobody 'not known'
ok "another repo's clone is not listed" "$(! grep -q 'other-repo' <<<"$out"; echo $?)"
ok "a clone outside the scratchpads is not listed" "$(! grep -q 'elsewhere' <<<"$out"; echo $?)"

lc run -C "$m"
ok "run: exit 0" "$rc"
says "run: names the discarded cache" /cached 'discarded cache: \.phpunit\.cache/'
ok "run: deleted the clone with only a cache" "$([ ! -e "$e/cached" ]; echo $?)"
for d in "$e/clean" "$e/shop-1" "$tmp/claude/proj/$u/scratchpad/long"; do ok "run: deleted ${d##*/}" "$([ ! -e "$d" ]; echo $?)"; done
for d in "$e/unpushed" "$e/reworked" "$e/dirty" "$e/stashed" "$e/ignored" "$e/linked" "$tmp/claude/s/2/scratchpad/busy" \
  "$tmp/claude/s/3/scratchpad/open" "$tmp/claude/s/4/scratchpad/nobody" "$tmp/elsewhere" "$m"; do ok "run: kept $d" "$([ -d "$d/.git" ]; echo $?)"; done

# delete on the user's yes
lc delete -C "$m" --unsaved-ok "$tmp/claude/s/2/scratchpad/busy"; ok "yes: a running session's clone is refused" "$([ "$rc" -eq 3 ] && [ -d "$tmp/claude/s/2/scratchpad/busy" ]; echo $?)"
lc delete -C "$m" --unsaved-ok "$tmp/elsewhere"; ok "yes: outside the scratchpads is refused" "$([ "$rc" -eq 3 ] && [ -d "$tmp/elsewhere" ]; echo $?)"
lc delete -C "$m" --unsaved-ok "$m"; ok "yes: the main clone is refused" "$([ "$rc" -eq 3 ] && [ -d "$m/.git" ]; echo $?)"
lc delete -C "$m" --unsaved-ok "$e/linked"; ok "yes: a link out is still refused, its target kept" "$([ "$rc" -eq 3 ] && [ -d "$e/linked" ] && [ -f "$tmp/outside/file" ]; echo $?)"
lc delete -C "$m" --unsaved-ok "$e/dirty"; ok "yes: deleted" "$([ "$rc" -eq 0 ] && [ ! -e "$e/dirty" ]; echo $?)"
has "yes: names what went" 'uncommitted: scrap.txt'
lc delete -C "$m" "$e/stashed"; ok "without --unsaved-ok: bad arguments" "$([ "$rc" -eq 2 ] && [ -d "$e/stashed" ]; echo $?)"

# origin unreadable: every clone and branch is kept, also on a yes
mv "$tmp/o/shop.git" "$tmp/o/gone.git"
lc run -C "$m"; has "no origin: branches not checked" '^branches: not checked'
lc delete -C "$m" --unsaved-ok "$e/stashed"; ok "no origin: kept even on a yes" "$([ "$rc" -eq 3 ] && [ -d "$e/stashed" ]; echo $?)"
mv "$tmp/o/gone.git" "$tmp/o/shop.git"

echo "lane-cleanup: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
