#!/usr/bin/env bash
# Tests for scripts/lane-cleanup.sh: the memory of kept clones, and a Windows scratchpad path
# (the other cases: lane-cleanup.test.sh). Run: bash scripts/tests/lane-cleanup-memory.test.sh
# Also named, so that run.sh selects this part for them: gh-optivem-stub.sh, lane-clone.sh.
set -uo pipefail
. "$(dirname "$0")/lane-cleanup-lib.sh"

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

echo "lane-cleanup-memory: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
