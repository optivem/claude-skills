#!/usr/bin/env bash
# Tests for scripts/lane-cleanup.sh: clones whose session's transcript is gone or was never known
# (the other cases: lane-cleanup.test.sh). Run: bash scripts/tests/lane-cleanup-gone.test.sh
# Also named, so that run.sh selects this part for them: gh-optivem-stub.sh, lane-clone.sh.
set -uo pipefail
. "$(dirname "$0")/lane-cleanup-lib.sh"

# a session whose transcript is gone (optivem/claude-skills#1070): only the user's yes deletes, and not while anything
# says the clone may be in use
export OPTIVEM_SCRATCH_ROOT="$tmp/gone"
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

echo "lane-cleanup-gone: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
