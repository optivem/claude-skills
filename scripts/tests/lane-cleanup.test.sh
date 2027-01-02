#!/usr/bin/env bash
# Tests for lane-cleanup.sh (optivem/claude-skills#991): which clone and branch is deleted, which is kept and why.
# Everything lives in one mktemp folder: the scratchpads (OPTIVEM_SCRATCH_ROOT), the transcripts (CLAUDE_CONFIG_DIR) and
# "GitHub" (a bare repo); gh is a stub. No real link is made: find and readlink are stubbed to report one.
# Run: bash scripts/tests/lane-cleanup.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)" || exit 1; tmp="$(cd "$tmp" && pwd -P)"; trap 'rm -rf "$tmp"' EXIT
. "$scripts/tests/gh-optivem-stub.sh"; gh_optivem_stub "$tmp/bin"; mv "$tmp/bin/gh" "$tmp/bin/gh-optivem"
cat >"$tmp/bin/gh" <<STUB
#!/usr/bin/env bash
[ "\${1:-}" = api ] || exec "$tmp/bin/gh-optivem" "\$@"
case "\$*" in
  *"/pulls?"*) [ ! -f "$tmp/pr-fail" ] || exit 1; cat "$tmp/prs" ;;
  *"/issues/"*) n="\${2##*/}"; [ -f "$tmp/issues/\$n" ] || exit 1; cat "$tmp/issues/\$n" ;;
  *) exit 1 ;;
esac
STUB
# a "link" in every clone named linked*: find reports <clone>/alink, readlink says it points at $tmp/outside
cat >"$tmp/bin/find" <<STUB
#!/usr/bin/env bash
if [ "\${3:-}" = -type ] && [ "\${4:-}" = l ]; then case "\$2" in */linked*) echo "\$2/alink"; exit 0 ;; esac; fi
# FIND_FAIL: the transcript search fails; the search for clones finds them and fails
# WALK_FAIL: the walk over a clone's own files fails
if [ -n "\${WALK_FAIL:-}" ]; then case " \$* " in *" -exec stat "*) echo 1000; exit 1 ;; esac; fi
if [ -n "\${FIND_FAIL:-}" ]; then case " \$* " in *" -mmin "*) exit 1 ;; *" -maxdepth 4 "*) "$(command -v find)" "\$@"; exit 1 ;; esac; fi
exec "$(command -v find)" "\$@"
STUB
cat >"$tmp/bin/readlink" <<STUB
#!/usr/bin/env bash
case "\${1:-}" in */alink) echo "$tmp/outside" ;; *) exec "$(command -v readlink)" "\$@" ;; esac
STUB
# GREP_FAIL: the search of the transcripts for scratchpads fails
cat >"$tmp/bin/grep" <<STUB
#!/usr/bin/env bash
if [ -n "\${GREP_FAIL:-}" ] && [ "\${1:-}" = -rHoE ]; then exit 2; fi
exec "$(command -v grep)" "\$@"
STUB
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" HOME="$tmp/home" GIT_CONFIG_NOSYSTEM=1
export OPTIVEM_SCRATCH_ROOT="$tmp/claude" CLAUDE_CONFIG_DIR="$tmp/cfg"
unset CLAUDE_CODE_SESSION_ID LOCALAPPDATA
mkdir -p "$HOME" "$tmp/claude" "$tmp/cfg/projects/p" "$tmp/cfg/sessions" "$tmp/issues" "$tmp/outside" "$tmp/o"
echo precious >"$tmp/outside/file"; : >"$tmp/prs"
pass=0; fail=0; out=""
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n%s\n' "$1" "$out"; fi; }
has() { ok "$1" "$(grep -qE -- "$2" <<<"$out"; echo $?)"; }
# $1 = name, $2 = a clone path suffix, $3 = what its block of the report must say
block() { awk -v c="$2" '/^(clone|branch|clones)/ { on = ($1 == "clone" && substr($2, length($2) - length(c) + 1) == c) } on' <<<"$out"; }
says() { ok "$1" "$(block x "$2" | grep -qE -- "$3"; echo $?)"; }
lc() { out="$(bash "$scripts/lane-cleanup.sh" "$@" 2>&1)"; rc=$?; }
commit() { git -C "$1" add -A && git -C "$1" commit -qm "$2"; }
old() { GIT_COMMITTER_DATE="$(($(date +%s) - 300000)) +0000" "$@"; }

git init -q --bare -b main "$tmp/o/shop.git"
git init -q -b main "$tmp/main"; m="$tmp/main"
git -C "$m" config user.name "Ana Test"; git -C "$m" config user.email ana@test; git -C "$m" config core.autocrlf false
export GIT_AUTHOR_NAME="Ana Test" GIT_AUTHOR_EMAIL=ana@test GIT_COMMITTER_NAME="Ana Test" GIT_COMMITTER_EMAIL=ana@test
seq 1 30 >"$m/a.txt"; printf 'build/\n.phpunit.cache/\n' >"$m/.gitignore"; commit "$m" start
git -C "$m" remote add origin "$tmp/o/shop.git"; git -C "$m" push -q -u origin main

# scratchpads: s/1 ended, s/2 running (fresh transcript), s/3 open, s/4 unknown, <project>/<uuid> ended
u=11111111-2222-3333-4444-555555555555
pad() { mkdir -p "$tmp/claude/$1/scratchpad"; }
transcript() { printf '{"attachment":{"type":"environment","scratchpadDirectory":"%s"}}\n' "$tmp/claude/$2/scratchpad" >"$tmp/cfg/projects/p/$1.jsonl"; }
for d in s/1 s/2 s/3 s/4 "proj/$u"; do pad "$d"; done
transcript ended1 s/1; transcript running2 s/2; transcript open3 s/3; echo '{}' >"$tmp/cfg/projects/p/$u.jsonl"
touch -d '3 days ago' "$tmp/cfg/projects/p/ended1.jsonl" "$tmp/cfg/projects/p/open3.jsonl" "$tmp/cfg/projects/p/$u.jsonl"
echo '{"pid":1,"sessionId":"open3"}' >"$tmp/cfg/sessions/1.json"
e="$tmp/claude/s/1/scratchpad"
clone() { git clone -q "$m" "$1"; git -C "$1" remote set-url origin "$tmp/o/shop.git"; }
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

# a session whose transcript is gone (optivem/claude-skills#1070): only the user's yes deletes, and not while anything
# says the clone may be in use
export OPTIVEM_SCRATCH_ROOT="$tmp/gone"
ll() { lc list -C "$m"; }
g="$tmp/gone/s/9/scratchpad/g"; mkdir -p "${g%/g}"; clone "$g"
printf 'session\tghost\nheartbeat\t1000\n' >"$g/.git/optivem-lane"
age_g() { find "$g" -exec touch -h -d '3 days ago' {} +; }
since="$(date -d '3 days ago' +%Y-%m-%d)"
refused() { lc delete -C "$m" --unsaved-ok "$g"; ok "$1: refused" "$([ "$rc" -eq 3 ] && [ -d "$g/.git" ]; echo $?)"; has "$1: said" "$2"; }
age_g; ll
says "gone: said, and since when nothing changed" /scratchpad/g "session: ghost, transcript gone, nothing in it changed since $since"
says "gone: only a yes deletes it" /scratchpad/g 'kept: .*only the user.s yes deletes it'
ok "gone: never would delete" "$(! block x /scratchpad/g | grep -q 'would delete'; echo $?)"
# objects are hardlinked to the main clone's, whose own git touches them
find "$g/.git/objects" -type f -exec touch {} +
ll; says "gone: a touched object file is no change of the clone" /scratchpad/g 'transcript gone'
lc run -C "$m"; ok "gone: run keeps a clean one" "$([ -d "$g/.git" ]; echo $?)"

touch "$g/a.txt"; refused "gone, a file changed recently" 'a file in it changed recently'
age_g; touch "$g/.git"; refused "gone, its .git changed recently" 'a file in it changed recently'
age_g; echo '{"pid":2,"sessionId":"ghost"}' >"$tmp/cfg/sessions/3.json"; refused "gone, its session open" 'open on this computer'
rm "$tmp/cfg/sessions/3.json"
printf 'session\topen3\n' >>"$g/.git/optivem-lane"; age_g; refused "gone, its other session open" 'open on this computer'
sed -i '/open3/d' "$g/.git/optivem-lane"
mkdir "$tmp/cfg/sessions/2.json"; age_g; refused "gone, the open sessions unreadable" 'open sessions cannot be read'
rmdir "$tmp/cfg/sessions/2.json"
FIND_FAIL=1 lc delete -C "$m" --unsaved-ok "$g"
ok "gone, the transcripts unsearchable: refused" "$([ "$rc" -eq 3 ] && [ -d "$g/.git" ]; echo $?)"
export WALK_FAIL=1; refused "gone, the clone's files unreadable" 'its files cannot be read'; unset WALK_FAIL
git -C "$g" rev-parse HEAD >"$g/.git/MERGE_HEAD"; age_g
refused "gone, an operation in progress" 'a git operation is in progress, so it is not deleted'
rm "$g/.git/MERGE_HEAD"
sed -i 's/^heartbeat	.*/heartbeat	'"$(date +%s)"'/' "$g/.git/optivem-lane"; age_g; refused "gone, a fresh heartbeat" 'its heartbeat is recent'
sed -i 's/^heartbeat	.*/heartbeat	1000/' "$g/.git/optivem-lane"

echo x >"$g/scrap.txt"; age_g
lc delete -C "$m" "$g"; ok "gone, no yes: bad arguments" "$([ "$rc" -eq 2 ] && [ -d "$g/.git" ]; echo $?)"
lc delete -C "$m" --unsaved-ok "$g"; ok "gone, yes: deleted" "$([ "$rc" -eq 0 ] && [ ! -e "$g" ]; echo $?)"
has "gone, yes: names what went" 'uncommitted: scrap.txt'
has "gone, yes: says so" "transcript gone, nothing in it changed since $since"

# no session at all: the clone was known only from its transcript, which is removed
export OPTIVEM_SCRATCH_ROOT="$tmp/lost"
g="$tmp/lost/s/8/scratchpad/g"; mkdir -p "${g%/g}"; clone "$g"
printf 'heartbeat\t1000\n' >"$g/.git/optivem-lane"
mkdir -p "$g/.phpunit.cache"; echo x >"$g/.phpunit.cache/x"; age_g; ll
says "unknown: said, and since when" /scratchpad/g "session: unknown, not known \(no open session can own it\), nothing in it changed since $since"
says "unknown: only a yes deletes it" /scratchpad/g 'kept: its session is not known; only the user.s yes deletes it'
says "unknown: list names the tool caches" /scratchpad/g 'would discard cache: .*phpunit'
lc run -C "$m"; ok "unknown: run keeps it" "$([ -d "$g/.git" ]; echo $?)"
says "unknown: run names the tool caches" /scratchpad/g 'would discard cache: .*phpunit'
echo '{"pid":3,"sessionId":"nopad"}' >"$tmp/cfg/sessions/3.json"; refused "unknown, an open session with no known scratchpad" 'an open session has no known scratchpad'
rm "$tmp/cfg/sessions/3.json"
export CLAUDE_CODE_SESSION_ID=unlisted; refused "unknown, this session neither listed nor with a known scratchpad" 'this session has no known scratchpad'; unset CLAUDE_CODE_SESSION_ID
mkdir "$tmp/cfg/sessions/2.json"; refused "unknown, the open sessions unreadable" 'open sessions cannot be read'
rmdir "$tmp/cfg/sessions/2.json"
GREP_FAIL=1 lc delete -C "$m" --unsaved-ok "$g"
ok "unknown, the transcript search failed: refused" "$([ "$rc" -eq 3 ] && [ -d "$g/.git" ]; echo $?)"
has "unknown, the transcript search failed: said" 'the transcripts could not be searched'
export WALK_FAIL=1; refused "unknown, the clone's files unreadable" 'its files cannot be read'; unset WALK_FAIL
lc delete -C "$m" --unsaved-ok "$g"; ok "unknown, yes: deleted" "$([ "$rc" -eq 0 ] && [ ! -e "$g" ]; echo $?)"
export OPTIVEM_SCRATCH_ROOT="$tmp/claude"

# the memory of kept clones (optivem/claude-skills#1105): an unchanged one is not examined again
export OPTIVEM_SCRATCH_ROOT="$tmp/mem"
d="$tmp/mem/s/1/scratchpad/d"; mkdir -p "${d%/d}"; clone "$d"; echo x >"$d/scrap.txt"
remembered() { block x /scratchpad/d | grep -q '^  remembered: '; }
fresh() { lc run -C "$m"; ok "$1: examined again" "$(! remembered && block x /scratchpad/d | grep -q '^  kept: '; echo $?)"; }
again() { lc run -C "$m"; ok "$1: remembered" "$(remembered && block x /scratchpad/d | grep -q 'kept: possibly unsaved work'; echo $?)"; }
fresh "memory, first look"
again "memory, second look"
says "memory: the unsaved work is still named" /scratchpad/d 'uncommitted: scrap.txt'
says "memory: the session is still said" /scratchpad/d 'session: ended1, ended'
lc list -C "$m"; ok "memory: list repeats it too" "$(remembered; echo $?)"
sleep 1; echo y >"$d/more.txt"; fresh "memory, a new file"; says "memory: the new file is named" /scratchpad/d 'uncommitted: .*more.txt'
again "memory, after the new file"
sleep 1; rm "$d/more.txt"; fresh "memory, a removed file"
sleep 1; git -C "$d" add -A; git -C "$d" commit -qm "Only here (o/shop#3)"; fresh "memory, a commit"
again "memory, after the commit"
says "memory: the commit is still named" /scratchpad/d 'commit not pushed: .*Only here'
echo t >"$m/trunk.txt"; commit "$m" "Trunk moves"; git -C "$m" push -q; fresh "memory, trunk moved"
again "memory, after trunk moved"
for f in "$tmp/cfg/optivem/lane-cleanup/"kept-*; do echo garbage >"$f"; done; fresh "memory, unreadable content"
for f in "$tmp/cfg/optivem/lane-cleanup/"kept-*; do rm "$f"; mkdir "$f"; done; fresh "memory, not a file"
rm -rf "$tmp/cfg/optivem"
: >"$tmp/cfg/optivem"; fresh "memory, cannot be written"; has "memory, cannot be written: said" 'nothing is remembered'
rm "$tmp/cfg/optivem"
fresh "memory, written again"; again "memory, again"
mkdir -p "$d/.git"; printf 'heartbeat\t%s\n' "$(date +%s)" >"$d/.git/optivem-lane"; lc run -C "$m"
says "memory: a session now running is said, not the memory" /scratchpad/d 'kept: its session is running'
rm "$d/.git/optivem-lane"; sleep 1; fresh "memory, after running"
lc delete -C "$m" --unsaved-ok "$d"; ok "memory, yes: deleted" "$([ "$rc" -eq 0 ] && [ ! -e "$d" ]; echo $?)"
ok "memory, yes: examined, not remembered" "$(! grep -q 'remembered:' <<<"$out" && grep -q 'commit not pushed' <<<"$out"; echo $?)"
ok "memory: removed with the clone" "$(! ls "$tmp/cfg/optivem/lane-cleanup/"kept-* >/dev/null 2>&1; echo $?)"
export OPTIVEM_SCRATCH_ROOT="$tmp/claude"

# the scratchpad of a transcript, as Windows writes it (escaped backslashes), also a subagent's
export OPTIVEM_SCRATCH_ROOT="$tmp/win"
d="$tmp/win/s/6/scratchpad/d"; mkdir -p "${d%/d}" "$tmp/cfg/projects/p/winmain/subagents"; clone "$d"
printf '{"scratchpadDirectory":"C:\\\\Temp\\\\claude\\\\s\\\\6\\\\scratchpad"}\n' >"$tmp/cfg/projects/p/winmain.jsonl"
cp "$tmp/cfg/projects/p/winmain.jsonl" "$tmp/cfg/projects/p/winmain/subagents/agent-a.jsonl"
touch -d '3 days ago' "$tmp/cfg/projects/p/winmain.jsonl" "$tmp/cfg/projects/p/winmain/subagents/agent-a.jsonl"
echo x >"$d/scrap.txt"; lc list -C "$m"; says "a Windows scratchpad path names its session, once" /scratchpad/d 'session: winmain, ended'
export OPTIVEM_SCRATCH_ROOT="$tmp/claude"

# branches (only the running session's clone stays: the clone cases are done)
rm -rf "$tmp/claude/s/1" "$tmp/claude/s/3" "$tmp/claude/s/4" "$tmp/claude/proj"
# $1 = branch, $2 = file, $3 = subject: one old commit on top of main, pushed
br() { git -C "$m" switch -q -c "$1" main && echo "$1" >"$m/$2" && git -C "$m" add -A && old git -C "$m" commit -qm "$3" && git -C "$m" push -q origin "$1" && git -C "$m" switch -q main && git -C "$m" branch -q -D "$1"; }
br merged f1 "m (o/shop#1)"; br squashed f2 "s1"; br reverted f3 "r"; br gone-tracking f4 "g"
br issue-5-done f5 "five"; br issue-6-open f6 "six"; br issue-8-unread f8 "eight"; br issue-9-dropped f9 "nine"
br issue-10-tracked f15 "ten"; br tracked-kept f16 "unmerged, then gone from origin"; br in-review f10 "pr"; br rehearsal/x f11 "keep"; br no-ticket f12 "loose work"
git -C "$m" switch -q -c issue-7-young main; echo y >"$m/f7"; commit "$m" seven; git -C "$m" push -q origin issue-7-young; git -C "$m" switch -q main
git -C "$m" branch -q -D issue-7-young
git -C "$m" fetch -q origin
git -C "$m" merge -q --ff-only origin/merged
git -C "$m" cherry-pick origin/squashed >/dev/null
git -C "$m" cherry-pick origin/reverted >/dev/null; git -C "$m" revert --no-edit HEAD >/dev/null
git -C "$m" cherry-pick origin/gone-tracking >/dev/null
git -C "$m" push -q origin main
for b in gone-tracking issue-10-tracked tracked-kept; do git -C "$tmp/o/shop.git" update-ref -d "refs/heads/$b"; done
ten="$(git -C "$m" rev-parse origin/issue-10-tracked)"; kept_sha="$(git -C "$m" rev-parse --short=9 origin/tracked-kept)"
echo 'closed completed' >"$tmp/issues/10"
git -C "$m" branch -q local-merged main
git -C "$m" branch -q local-only origin/no-ticket
echo 'closed completed' >"$tmp/issues/5"; echo 'open ' >"$tmp/issues/6"; echo 'closed completed' >"$tmp/issues/7"; echo 'closed not_planned' >"$tmp/issues/9"
echo in-review >"$tmp/prs"
on_origin() { git -C "$tmp/o/shop.git" rev-parse --verify -q "refs/heads/$1" >/dev/null; }

touch "$tmp/pr-fail"
lc run -C "$m"
has "PR list unreadable: kept and said" '^branch remote merged: kept: the open pull requests cannot be read'
ok "PR list unreadable: nothing deleted" "$(on_origin merged && on_origin issue-5-done; echo $?)"
rm "$tmp/pr-fail"

five="$(git -C "$tmp/o/shop.git" rev-parse issue-5-done)"
lc run -C "$m"
has "merged: deleted" '^branch remote merged: deleted'
has "squash or picked: deleted" '^branch remote squashed: deleted'
has "ticket closed: deleted, SHA named" "^branch remote issue-5-done: deleted, was $five \\(ticket closed: o/shop#5 closed completed\\)"
has "tracking entry gone: removed" '^branch tracking gone-tracking: deleted'
has "tracking entry not on main, ticket closed: removed, SHA named" "^branch tracking issue-10-tracked: deleted, was $ten \\(ticket closed"
has "tracking entry not on main: kept, SHA named" "^branch tracking tracked-kept: kept, at $kept_sha: 1 commit"
has "local merged: deleted" '^branch local local-merged: deleted'
for b in merged squashed issue-5-done; do ok "gone from origin: $b" "$(! on_origin $b; echo $?)"; done
for b in main reverted issue-6-open issue-7-young issue-8-unread issue-9-dropped in-review rehearsal/x no-ticket; do ok "kept on origin: $b" "$(on_origin $b; echo $?)"; done
has "reverted work: kept" '^branch remote reverted: kept'
has "open ticket: kept, one line" '^branch remote issue-6-open: kept.*1 commit\(s\).*o/shop#6 open'
has "young: left alone" '^branch remote issue-7-young: left alone \(younger'
has "unreadable ticket: kept and said" '^branch remote issue-8-unread: kept.*o/shop#8 could not be read'
has "not planned: kept" '^branch remote issue-9-dropped: kept'
has "open PR" '^branch remote in-review: left alone \(open pull request\)'
has "keepBranches" '^branch remote rehearsal/x: left alone \(keepBranches\)'
has "local work: kept" '^branch local local-only: kept'
ok "local work: still there" "$(git -C "$m" rev-parse --verify -q refs/heads/local-only >/dev/null; echo $?)"

# a running session's branch; a refused delete
br mine f13 "mine (o/shop#1)"; br refused f14 "no (o/shop#5)"
git -C "$m" fetch -q origin; git -C "$tmp/claude/s/2/scratchpad/busy" branch -q mine
printf '#!/bin/sh\n[ "$1" != refs/heads/refused ]\n' >"$tmp/o/shop.git/hooks/update"; chmod +x "$tmp/o/shop.git/hooks/update"
echo 'closed completed' >"$tmp/issues/1"
lc run -C "$m"
has "running session's branch" '^branch remote mine: left alone \(a running'
has "refused: kept, the command printed" '^branch remote refused: kept: .*push origin --delete "refused"'

# A check that fails or is unclear keeps: one clean clone of an ended session, one thing wrong at a time; `list` only.
export OPTIVEM_SCRATCH_ROOT="$tmp/probe"
p="$tmp/probe/s/1/scratchpad/p"; mkdir -p "${p%/p}"; clone "$p"
kept_p() { ok "$1" "$(block x /scratchpad/p | grep -qE -- "$2" && ! block x /scratchpad/p | grep -q 'would delete'; echo $?)"; }
ll; says "probe: the clone as it is would be deleted" /scratchpad/p 'would delete'


mkdir "$tmp/cfg/sessions/2.json"
ll; kept_p "the open sessions cannot be read: running" 'open sessions cannot be read'
rmdir "$tmp/cfg/sessions/2.json"

FIND_FAIL=1 lc list -C "$m"
kept_p "the transcripts cannot be searched: running" 'transcripts cannot be searched'
has "a scratchpad not searched completely: no branch is judged" '^branch local local-only: kept: a scratchpad could not be searched'

head="$(git -C "$p" rev-parse HEAD)"
mkdir "$p/.git/rebase-merge" "$p/.git/rebase-apply"
for f in MERGE_HEAD MERGE_AUTOSTASH CHERRY_PICK_HEAD REVERT_HEAD BISECT_LOG; do echo "$head" >"$p/.git/$f"; done
ll; kept_p "an operation in progress: possibly unsaved" 'kept: possibly unsaved work'
for f in rebase-merge rebase-apply MERGE_HEAD MERGE_AUTOSTASH CHERRY_PICK_HEAD REVERT_HEAD BISECT_LOG; do
  says "operation named: $f" /scratchpad/p "operation is in progress \(.*$f"
done
rm -rf "$p/.git/rebase-merge" "$p/.git/rebase-apply"; rm "$p/.git/"{MERGE_HEAD,MERGE_AUTOSTASH,CHERRY_PICK_HEAD,REVERT_HEAD,BISECT_LOG}

# Windows' junction listing, stubbed: what cmd says decides
mkdir "$tmp/winbin" "$tmp/cygonly"
printf '#!/bin/sh\necho "$2"\n' >"$tmp/winbin/cygpath"; cp "$tmp/winbin/cygpath" "$tmp/cygonly/cygpath"
cat >"$tmp/winbin/cmd" <<'STUB'
#!/usr/bin/env bash
if [ "$3" = //a ]; then [ "$CMD_CASE" != unreadable ] || { echo 'File Not Found'; exit 1; }; printf '.git\r\n'; exit 0; fi
printf 'File Not Found\r\n'; [ "$CMD_CASE" != extra ] || echo 'Access is denied.'
exit 1
STUB
chmod +x "$tmp/winbin/"* "$tmp/cygonly/"*
win() { out="$(CMD_CASE="$1" PATH="$tmp/winbin:$PATH" bash "$scripts/lane-cleanup.sh" list -C "$m" 2>&1)"; }
win none; says "cmd: no junctions" /scratchpad/p 'would delete'
win unreadable; kept_p "cmd cannot find the folder: kept" 'cmd cannot list'
win extra; kept_p "File Not Found beside another line: kept" 'cannot list the junctions'
nocmd=""; while IFS= read -r d; do [ -n "$d" ] && [ ! -e "$d/cmd" ] && [ ! -e "$d/cmd.exe" ] && nocmd="$nocmd:$d"; done <<<"$(tr ':' '\n' <<<"$PATH")"
out="$(PATH="$tmp/cygonly$nocmd" bash "$scripts/lane-cleanup.sh" list -C "$m" 2>&1)"
kept_p "Windows without cmd: kept and said" 'cmd is not on PATH'

# git stub: diff-tree and the listing of the origin/ entries fail when asked to
mkdir "$tmp/gitbin"
cat >"$tmp/gitbin/git" <<STUB
#!/usr/bin/env bash
case " \$* " in *" diff-tree "*|*" for-each-ref "*"lstrip=3"*) exit 128 ;; esac
exec "$(command -v git)" "\$@"
STUB
chmod +x "$tmp/gitbin/git"
cp -a "$p" "$tmp/p.bak"
echo mine >"$p/mine.txt"; commit "$p" "mine (o/shop#1)"
PATH="$tmp/gitbin:$PATH" lc list -C "$m"
kept_p "a comparison that fails: kept and said" 'could not be compared'
kept_p "a comparison that fails: a failed check, not a question" 'kept: a check failed'
has "origin/ entries not listed: said" '^branches: the origin/ entries cannot be read'

# unpushed merge commits: one adds a line in the resolution, one only removes
rm -rf "$p"; cp -a "$tmp/p.bak" "$p"
merge() { git -C "$p" add -A; t="$(git -C "$p" write-tree)"; git -C "$p" reset -q --hard "$(git -C "$p" commit-tree -p HEAD -p 'HEAD~1' -m "$1" "$t")"; }
echo 'resolved only here' >>"$p/a.txt"; merge "Merge adds"
ll; says "merge: its missing line is named" /scratchpad/p 'missing on main: a.txt: resolved only here'
rm -rf "$p"; cp -a "$tmp/p.bak" "$p"
sed -i '/^7$/d' "$p/a.txt"; merge "Merge removes"
ll; says "merge: could not be compared" /scratchpad/p 'could not be compared'
ok "merge: never all on main" "$(! block x /scratchpad/p | grep -q 'are all on main'; echo $?)"

# the main clone's own never-pushed commits: the default branch, a checked-out one, a detached HEAD
echo 1 >"$m/own1"; commit "$m" "own on main"
git -C "$m" worktree add -q -b checked "$tmp/wt" main; echo 2 >"$tmp/wt/own2"; commit "$tmp/wt" "own checked out"
git -C "$m" switch -q --detach; echo 3 >"$m/own3"; commit "$m" "own detached"
ll
has "main clone: the default branch's commit" '^main clone: commit not pushed on main: [0-9a-f]+ own on main$'
has "main clone: a checked-out branch's" '^main clone: commit not pushed on checked: [0-9a-f]+ own checked out$'
has "main clone: a detached HEAD's" '^main clone: commit not pushed on a detached HEAD: [0-9a-f]+ own detached$'

echo "lane-cleanup: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
