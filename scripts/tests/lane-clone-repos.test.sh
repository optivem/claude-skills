#!/usr/bin/env bash
# Tests for scripts/lane-clone.sh: origin/ after make, an unreadable source clone, and a resolved pick
# (the other cases: lane-clone.test.sh). Run: bash scripts/tests/lane-clone-repos.test.sh
# Also named, so that run.sh selects this part for them: gh-optivem-stub.sh.
set -uo pipefail
. "$(dirname "$0")/lane-clone-lib.sh"

# make: origin/ is what was pushed, not the main clone's own branch, so --changed picks the unpushed commits' tests (#1054)
git init -q --bare -b main "$tmp/up.git"; git init -q -b main "$tmp/unp"; u="$(git -C "$tmp/unp" rev-parse --show-toplevel)"
git -C "$u" config user.name "Ana Test"; git -C "$u" config user.email ana@test
mkdir -p "$u/scripts/tests"; cp "$scripts/tests/run.sh" "$u/scripts/tests/run.sh"; echo 'echo 1' > "$u/scripts/x.sh"; echo 'true' > "$u/scripts/tests/x.test.sh"
commit "$u" start; git -C "$u" remote add origin "$tmp/up.git"; git -C "$u" push -q -u origin main; git -C "$u" remote set-head origin main
sent="$(git -C "$u" rev-parse HEAD)"; echo 'echo 2' > "$u/scripts/x.sh"; commit "$u" "unpushed (o/r#10)"
mk_u() { lc make -C "$u" --dir "$tmp/sp" --run u --lane "$1"; }
mk_u 21; n="$(sed -n 's/^clone: //p' <<<"$out")"
ok "make: origin/main is the pushed commit" "$([ "$(git -C "$n" rev-parse origin/main)" = "$sent" ]; echo $?)"
ok "make: origin/HEAD still names the default branch" "$([ "$(git -C "$n" symbolic-ref -q refs/remotes/origin/HEAD)" = refs/remotes/origin/main ]; echo $?)"
out="$(bash "$n/scripts/tests/run.sh" --changed origin/main --list 2>&1)"
ok "make: the unpushed commit's test is picked" "$([ "$out" = scripts/tests/x.test.sh ]; echo $?)"
git -C "$u" remote set-head origin -d; git -C "$u" switch -q -c local-only; mk_u 22; n="$(sed -n 's/^clone: //p' <<<"$out")"
ok "make: a branch that was never pushed has no origin/ entry" "$([ "$rc" -eq 0 ] && ! git -C "$n" rev-parse -q --verify refs/remotes/origin/local-only >/dev/null && ! git -C "$n" symbolic-ref -q refs/remotes/origin/HEAD >/dev/null; echo $?)"

# pick: a source clone that lost old git files is named, with the fix, before anything is picked (#1026)
git init -q -b main "$tmp/old"; o="$(git -C "$tmp/old" rev-parse --show-toplevel)"
git -C "$o" config user.name "Ana Test"; git -C "$o" config user.email ana@test; git -C "$o" config core.autocrlf false
echo base > "$o/a.txt"; commit "$o" base; git -C "$o" gc -q
git clone -q --no-hardlinks "$o" "$tmp/take"; t="$(git -C "$tmp/take" rev-parse --show-toplevel)"
git -C "$t" config user.name "Ana Test"; git -C "$t" config user.email ana@test; git -C "$t" config core.autocrlf false
echo new > "$o/b.txt"; commit "$o" "new (o/r#11)"; n1="$(git -C "$o" rev-parse --short HEAD)"
git clone -q --no-hardlinks "$t" "$tmp/take2"; git -C "$tmp/take2" config user.name "Ana Test"; git -C "$tmp/take2" config user.email ana@test; lc pick -C "$tmp/take2" "$o" "$n1"; has "pick: a readable source clone is picked from" "^picked $n1 "
rm -f "$o"/.git/objects/pack/* "$o"/.git/objects/info/commit-graph
before="$(git -C "$t" rev-parse HEAD)"; lc pick -C "$t" "$o" "$n1"
ok "pick: an unreadable source clone: exit 1, nothing picked" "$([ "$rc" -eq 1 ] && [ "$(git -C "$t" rev-parse HEAD)" = "$before" ]; echo $?)"
has "pick: and says which clone cannot read its commits" "lane-clone\.sh: $o cannot read its commits"
has "pick: and names the fix" "copy the missing files from .*/take/\.git/objects into .*/old/\.git/objects.*fsck --connectivity-only"

# delete: a pick whose conflict was resolved counts once recorded and pushed, and nothing else does (#1037)
git init -q --bare -b main "$tmp/res.git"; git init -q -b main "$tmp/res"; r="$(git -C "$tmp/res" rev-parse --show-toplevel)"
git -C "$r" config user.name "Ana Test"; git -C "$r" config user.email ana@test; git -C "$r" config core.autocrlf false
seq 1 9 > "$r/a.txt"; commit "$r" start; git -C "$r" remote add origin "$tmp/res.git"; git -C "$r" push -q -u origin main
mk_r() { lc make -C "$r" --dir "$tmp/sp" --run res --lane "$1"; n="$tmp/sp/res-$1"; }
# $1 = the line, $2 = the text, $3 = the clone, $4 = the subject
line() { sed -i.bak "s/^$1\$/$2/" "$3/a.txt"; rm "$3/a.txt.bak"; commit "$3" "$4"; }
mk_r 31; p="$n"; mk_r 32; q="$n"; mk_r 33; w="$n"
line 2 lane "$p" "resolved (o/r#31)"; s="$(git -C "$p" rev-parse --short HEAD)"; line 2 trunk "$r" "trunk (o/r#1)"
before="$(git -C "$r" rev-parse HEAD)"
lc pick -C "$r" "$p" "$s"; ok "resolve: without --resolve the conflict is aborted" "$([ "$rc" -eq 6 ] && [ ! -e "$r/.git/CHERRY_PICK_HEAD" ]; echo $?)"
lc pick --continue -C "$r"; ok "resolve: nothing to continue fails" "$([ "$rc" -eq 1 ]; echo $?)"
lc pick --resolve -C "$r" "$p" "$s"; ok "resolve: the conflict stays, exit 6" "$([ "$rc" -eq 6 ] && [ -e "$r/.git/CHERRY_PICK_HEAD" ]; echo $?)"
has "resolve: says how to go on" 'pick --continue -C '
lc pick --continue -C "$r"; ok "resolve: not while a file is unresolved" "$([ "$rc" -eq 1 ] && [ "$(git -C "$r" rev-parse HEAD)" = "$before" ]; echo $?)"; has "resolve: names it" 'unresolved files.*a.txt'
sed -i.bak '/^<<<<<<< /,/^>>>>>>> /c\both' "$r/a.txt"; rm "$r/a.txt.bak"; git -C "$r" add a.txt
lc pick --continue -C "$r"; ok "resolve: committed" "$([ "$rc" -eq 0 ] && [ ! -e "$r/.git/CHERRY_PICK_HEAD" ] && [ "$(git -C "$r" log -1 --format=%s)" = "resolved (o/r#31)" ]; echo $?)"; has "resolve: says so" "^picked $s [0-9a-f]+ resolved"
lc delete -C "$r" "$p"; kept "resolve: recorded but not pushed keeps it" "$p"
git -C "$r" push -q
lc delete -C "$r" "$p"; ok "resolve: recorded and pushed: deleted" "$([ "$rc" -eq 0 ] && [ ! -e "$p" ]; echo $?)"

# recorded, but the pick was dropped before any push and the lane was reset: only the lane's reflog has the work
mk_r 36; d="$n"; line 4 lane "$d" "dropped (o/r#36)"; s="$(git -C "$d" rev-parse HEAD)"
lc pick -C "$r" "$d" "$s"; ok "dropped pick: recorded" "$([ "$rc" -eq 0 ] && grep -q "^$s" "$d/.git/optivem-lane-picked"; echo $?)"
git -C "$r" reset -q --hard HEAD~1; git -C "$d" reset -q --hard HEAD~1
lc delete -C "$r" "$d"; kept "dropped pick, reset away: kept" "$d"; has "dropped pick: names the commit" 'dropped \(o/r#36\)'

# resolved by hand, so nothing is recorded: the same title, author and date are on the trunk, and that proves nothing
line 5 lane "$q" "by hand (o/r#32)"; s="$(git -C "$q" rev-parse HEAD)"; line 5 trunk "$r" "trunk (o/r#2)"
git -C "$r" fetch -q "$q" "$s"; git -C "$r" cherry-pick "$s" >/dev/null 2>&1
sed -i.bak '/^<<<<<<< /,/^>>>>>>> /c\by-hand' "$r/a.txt"; rm "$r/a.txt.bak"; git -C "$r" add a.txt; GIT_EDITOR=true git -C "$r" cherry-pick --continue >/dev/null
git -C "$r" push -q
lc delete -C "$r" "$q"; kept "no record: kept" "$q"; has "no record: names the commit" 'by hand \(o/r#32\)'
git -C "$q" reset -q --hard HEAD~1
lc delete -C "$r" "$q"; kept "no record, reset away: kept" "$q"
git -C "$q" fetch -q "$r" HEAD; git -C "$q" reset -q --hard FETCH_HEAD
lc delete -C "$r" "$q"; kept "no record, the lane reset onto the trunk: kept" "$q"

# resolved in the lane's clone by a rebase, then picked: the old commit was replaced by the recorded one
# (within one second the pick of a commit already on top of the trunk is that same commit, as on a fast computer)
line 8 lane "$w" "rebased (o/r#33)"; line 8 trunk "$r" "trunk (o/r#3)"; export GIT_COMMITTER_DATE="2030-01-01T00:00:00Z"
git -C "$w" fetch -q "$r" HEAD; git -C "$w" rebase -q FETCH_HEAD >/dev/null 2>&1
sed -i.bak '/^<<<<<<< /,/^>>>>>>> /c\joined' "$w/a.txt"; rm "$w/a.txt.bak"; git -C "$w" add a.txt; GIT_EDITOR=true git -C "$w" rebase --continue >/dev/null 2>&1
lc pick -C "$r" "$w" "$(git -C "$w" rev-parse HEAD)"; git -C "$r" push -q; unset GIT_COMMITTER_DATE
ok "rebased: the pick is the same commit" "$([ "$(git -C "$w" rev-parse HEAD)" = "$(git -C "$r" rev-parse HEAD)" ]; echo $?)"
lc delete -C "$r" "$w"; ok "rebased in the lane, picked and pushed: deleted" "$([ "$rc" -eq 0 ] && [ ! -e "$w" ]; echo $?)"
mk_r 34; p="$n"; mk_r 35; lc pick --resolve -C "$p" "$n" HEAD; ok "resolve: only into the main clone" "$([ "$rc" -eq 1 ]; echo $?)"

echo "lane-clone-repos.test.sh: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
