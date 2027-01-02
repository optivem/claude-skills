#!/usr/bin/env bash
# Tests for scripts/lane-clone.sh: pick, and delete of a clone only once its work is pushed
# (the other cases: lane-clone.test.sh). Run: bash scripts/tests/lane-clone-pick.test.sh
# Also named, so that run.sh selects this part for them: gh-optivem-stub.sh, run.sh.
set -uo pipefail
. "$(dirname "$0")/lane-clone-lib.sh"

mk 1; c="$tmp/sp/shop-1"; mk 2 --skip-deps; mk 3
# pick: two lanes on different parts of one file, in order, beside the main clone's own open files
d="$tmp/sp/shop-2"
sed -i.bak 's/^2$/two/' "$c/a.txt"; rm "$c/a.txt.bak"; commit "$c" "one (o/r#1)"; s1="$(git -C "$c" rev-parse --short HEAD)"
echo new > "$c/new.txt"; commit "$c" "two (o/r#2)"; s2="$(git -C "$c" rev-parse --short HEAD)"
sed -i.bak 's/^28$/late/' "$d/a.txt"; rm "$d/a.txt.bak"; commit "$d" "three (o/r#3)"; s3="$(git -C "$d" rev-parse --short HEAD)"
sed -i.bak 's/^2$/zwei/' "$d/a.txt"; rm "$d/a.txt.bak"; commit "$d" "four (o/r#4)"; s4="$(git -C "$d" rev-parse --short HEAD)"
git -C "$d" reset -q --hard; echo five > "$d/five.txt"; commit "$d" "five (o/r#5)"; s5="$(git -C "$d" rev-parse --short HEAD)"
lc pick -C "$m" "$c" "$s1" "$s2"; ok "pick: exit 0" "$rc"; has "pick: one line per commit" "^picked $s2 [0-9a-f]+ two \(o/r#2\)$"
lc pick -C "$m" "$c" "$s1"; has "pick: a commit that is there already" "^already $s1 "
lc pick -C "$m" "$d" "$s3" "$s4" "$s5"
ok "pick: a conflict stops with exit 6" "$([ "$rc" -eq 6 ]; echo $?)"; has "pick: another part of the same file combines" "^picked $s3 "; has "pick: the conflict names the commit and its files" "^conflict $s4 four \(o/r#4\): a.txt$"
ok "pick: the conflict is aborted, the later commit not tried" "$([ -z "$(git -C "$m" status --porcelain -uno)" ] && [ ! -e "$m/.git/CHERRY_PICK_HEAD" ] && [ "$(git -C "$m" log -1 --format=%s)" = "three (o/r#3)" ] && [ ! -e "$m/five.txt" ]; echo $?)"
ok "pick: both changes, and the open file kept" "$(grep -qx two "$m/a.txt" && grep -qx late "$m/a.txt" && [ -e "$m/open.txt" ]; echo $?)"
lc pick -C "$c" "$d" "$s5"; ok "pick: into a lane's clone, for a ticket that builds on it" "$([ "$rc" -eq 0 ] && [ -e "$c/five.txt" ]; echo $?)"
lc pick -C "$m" "$d" 1234567; ok "pick: an unknown commit fails" "$([ "$rc" -eq 1 ]; echo $?)"

# delete: only a clone it made, only when all its work is pushed
lc delete -C "$m" "$c"; kept "delete: not before the push" "$c"; has "delete: names the commits" 'one \(o/r#1\)'
lc pick -C "$m" "$d" "$s5"; git -C "$m" push -q
echo left > "$c/left.txt"; lc delete -C "$m" "$c"; kept "delete: not with an uncommitted file" "$c"; has "delete: names the file" 'uncommitted files.*left.txt'
git -C "$c" add left.txt; git -C "$c" stash -q; lc delete -C "$m" "$c"; kept "delete: not with a stash" "$c"; git -C "$c" stash drop -q
git -C "$c" branch side "$(git -C "$c" commit-tree -p HEAD -m side "$(git -C "$d" rev-parse 'HEAD^{tree}')")"
lc delete -C "$m" "$c"; kept "delete: not with a commit on another branch" "$c"; git -C "$c" branch -qD side
lc delete -C "$m" "$c"; ok "delete: after the push, under other SHAs" "$([ "$rc" -eq 0 ] && [ ! -e "$c" ]; echo $?)"; has "delete: says it" '^deleted '
lc delete -C "$m" "$d"; kept "delete: not with a commit that never got in" "$d"; ok "delete: names only that one" "$(grep -q 'four' <<<"$out" && ! grep -q 'three' <<<"$out"; echo $?)"
lc delete -C "$m" "$m"; kept "delete: never the main clone" "$m"
git clone -q "$tmp/shop.git" "$tmp/sp/other"; lc delete -C "$m" "$tmp/sp/other"; kept "delete: never a clone it did not make" "$tmp/sp/other"
e="$tmp/sp/shop-3"; mv "$e" "$tmp/sp/moved"; lc delete -C "$m" "$tmp/sp/moved"; kept "delete: never a folder its marker does not name" "$tmp/sp/moved"
git clone -q "$tmp/shop.git" "$tmp/main2"; mv "$tmp/sp/moved" "$e"; lc delete -C "$tmp/main2" "$e"; kept "delete: never another main clone's" "$e"
mkdir -p "$m/sub"; lc delete -C "$m" "$m/sub"; kept "delete: never a folder inside the main clone" "$m/sub"
lc delete -C "$m" "$tmp/nowhere"; ok "delete: a missing folder fails" "$([ "$rc" -eq 1 ]; echo $?)"
# a make stopped by a timeout removes its folder: the next command says so (#1065)
has "delete: a missing folder is said to be missing" 'nowhere does not exist.*lane-clone\.sh make.*did not finish'
lc pick -C "$m" "$tmp/nowhere" HEAD; ok "pick: a missing clone fails" "$([ "$rc" -eq 1 ]; echo $?)"; has "pick: and says make did not finish" 'nowhere does not exist.*lane-clone\.sh make.*did not finish'
# pick: a change that was picked and then reverted never passes as "already" (#959)
git -C "$m" revert --no-edit HEAD >/dev/null; five="$(git -C "$m" log -1 --skip=1 --format=%h)"
lc pick -C "$m" "$d" "$s5"
ok "pick: a reverted commit: exit 5, not picked again" "$([ "$rc" -eq 5 ] && [ ! -e "$m/five.txt" ]; echo $?)"; has "pick: and says so" "^reverted $s5 five \(o/r#5\)"
sed -i.bak 's/^late$/LATE/' "$m/a.txt"; rm "$m/a.txt.bak"; git -C "$m" commit -qm "later (o/r#6)" a.txt
lc pick -C "$m" "$d" "$s3"; ok "pick: one a later commit built on is there already" "$([ "$rc" -eq 0 ] && grep -q "^already $s3 " <<<"$out"; echo $?)"
git -C "$m" push -q

echo "lane-clone-pick.test.sh: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
