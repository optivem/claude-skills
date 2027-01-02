#!/usr/bin/env bash
# Tests for scripts/lane-cleanup.sh: which branches are deleted and which are kept
# (the other cases: lane-cleanup.test.sh). Run: bash scripts/tests/lane-cleanup-branches.test.sh
# Also named, so that run.sh selects this part for them: gh-optivem-stub.sh, lane-clone.sh.
set -uo pipefail
. "$(dirname "$0")/lane-cleanup-lib.sh"

clone "$tmp/claude/s/2/scratchpad/busy"
# branches (only the running session's clone stays: the clone cases are done)
rm -rf "$tmp/claude/s/1" "$tmp/claude/s/3" "$tmp/claude/s/4" "$tmp/claude/proj"
# $1 = branch, $2 = file, $3 = subject: one old commit on top of main, pushed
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

echo "lane-cleanup-branches: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
