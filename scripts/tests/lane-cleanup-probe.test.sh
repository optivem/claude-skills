#!/usr/bin/env bash
# Tests for scripts/lane-cleanup.sh: a check that fails or is unclear keeps, and the main clone's own commits
# (the other cases: lane-cleanup.test.sh). Run: bash scripts/tests/lane-cleanup-probe.test.sh
# Also named, so that run.sh selects this part for them: gh-optivem-stub.sh, lane-clone.sh.
set -uo pipefail
. "$(dirname "$0")/lane-cleanup-lib.sh"

echo "on main" >"$m/r.txt"; commit "$m" "A second commit on main"; git -C "$m" push -q
br no-ticket f12 "loose work"
git -C "$m" fetch -q origin; git -C "$m" branch -q local-only origin/no-ticket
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

echo "lane-cleanup-probe: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
