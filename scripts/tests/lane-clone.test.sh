#!/usr/bin/env bash
# Tests for lane-clone.sh (optivem/claude-skills#959): make (branch, origin, no push, settings, dependencies, disk space,
# cleanup after a failure), pick (order, a conflict aborted) and delete (only its own clone, only once it is pushed).
# "GitHub" is a bare repo; gh and df are stubs. Run: bash scripts/tests/lane-clone.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
. "$scripts/tests/gh-optivem-stub.sh"; gh_optivem_stub "$tmp/bin"
# df: the free KB of $tmp/free, on a file system whose name has a space (Git Bash)
printf '#!/usr/bin/env bash\necho "Filesystem 1024-blocks Used Available Capacity Mounted on"\necho "C:/Program Files/Git 999999999 1 $(cat "%s/free") 7%% /"\n' "$tmp" > "$tmp/bin/df"; chmod +x "$tmp/bin/df"
export PATH="$tmp/bin:$PATH" HOME="$tmp/home" GIT_CONFIG_NOSYSTEM=1; mkdir -p "$HOME" "$tmp/sp"
echo 50000000 > "$tmp/free"
pass=0; fail=0
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n%s\n' "$1" "$out"; fi; }
lc() { out="$(bash "$scripts/lane-clone.sh" "$@" 2>&1)"; rc=$?; }
has() { ok "$1" "$(grep -qE -- "$2" <<<"$out"; echo $?)"; }
commit() { git -C "$1" add -A && git -C "$1" commit -qm "$2"; }

git init -q --bare -b main "$tmp/shop.git"
git init -q -b main "$tmp/main"; m="$(git -C "$tmp/main" rev-parse --show-toplevel)"
git -C "$m" config user.name "Ana Test"; git -C "$m" config user.email ana@test; git -C "$m" config core.autocrlf false; git -C "$m" config core.longpaths true
seq 1 30 > "$m/a.txt"; printf 'node_modules/\nvendor/\n.venv/\n' > "$m/.gitignore"; mkdir -p "$m/web"; echo '{}' > "$m/web/package-lock.json"
commit "$m" start; git -C "$m" remote add origin "$tmp/shop.git"; git -C "$m" push -q -u origin main
mkdir -p "$m/web/node_modules/dep" "$m/vendor/other"; echo dep > "$m/web/node_modules/dep/index.js"; echo x > "$m/vendor/other/x"
echo open > "$m/open.txt"
mk() { lc make -C "$m" --dir "$tmp/sp" --run "o/home#311" --lane "$@"; }

find "$m/.git/objects" -type f -exec touch -t 202601010000 {} +   # an old main clone (#1117)
mk 1; c="$tmp/sp/shop-1"
ok "make: exit 0" "$rc"
old="$(find "$c/.git" -type f -mtime +0)"; ok "make: no git file keeps an old date: $old" "$([ -z "$old" ]; echo $?)"
has "make: prints the clone" '^clone: .*/sp/shop-1$'; has "make: prints the branch" '^branch: o-home-311-1$'
has "make: prints the worker's commit command, without a push" '^commit: gh optivem commit --yes --no-push --repo .*/sp/shop-1 '
has "make: a dependency folder with a lock file is copied, one without is not" '^deps: web/node_modules$'
ok "make: the dependencies are there" "$([ "$(cat "$c/web/node_modules/dep/index.js")" = dep ] && [ ! -e "$c/vendor" ]; echo $?)"
ok "make: on its own local branch" "$([ "$(git -C "$c" symbolic-ref --short HEAD)" = o-home-311-1 ]; echo $?)"
ok "make: origin is the main clone's" "$([ "$(git -C "$c" remote get-url origin)" = "$(git -C "$m" remote get-url origin)" ]; echo $?)"
ok "make: it cannot push" "$(! git -C "$c" push -q origin HEAD:main 2>/dev/null; echo $?)"
ok "make: the main clone's name, email and line endings" "$([ "$(git -C "$c" config --local user.name)|$(git -C "$c" config --local user.email)|$(git -C "$c" config --local core.autocrlf)|$(git -C "$c" config --local core.longpaths)" = "Ana Test|ana@test|false|true" ]; echo $?)"
ok "make: the main clone's uncommitted files stay out" "$([ ! -e "$c/open.txt" ]; echo $?)"
ok "make: nothing uncommitted in it" "$([ -z "$(git -C "$c" status --porcelain)" ]; echo $?)"
mk 1; ok "make: never over an existing folder" "$([ "$rc" -eq 1 ] && [ -d "$c" ]; echo $?)"; has "make: and says so" 'exists already'
lc make -C "$c" --dir "$tmp/sp" --run r --lane 8; ok "make: not from a lane's clone" "$([ "$rc" -eq 1 ]; echo $?)"

# too little disk space, and dependencies that cannot be copied: a clear failure, nothing left behind
echo 2000000 > "$tmp/free"; mk 2
ok "disk: exit 1, no folder" "$([ "$rc" -eq 1 ] && [ ! -e "$tmp/sp/shop-2" ]; echo $?)"; has "disk: says what is needed and free" 'too little disk space .*needs ~.* MB .*only 1953 MB is free'
echo nonsense > "$tmp/free"; mk 2; ok "disk: an unreadable size fails" "$([ "$rc" -eq 1 ] && [ ! -e "$tmp/sp/shop-2" ]; echo $?)"
echo 50000000 > "$tmp/free"
echo '{"a":1}' > "$m/web/package-lock.json"; mk 2; ok "deps: a changed lock file fails" "$([ "$rc" -eq 1 ] && [ ! -e "$tmp/sp/shop-2" ]; echo $?)"; has "deps: and names it" 'web/package-lock.json has uncommitted changes'
mk 2 --skip-deps; ok "deps: --skip-deps goes on" "$rc"; has "deps: and says it" '^deps: skipped'
git -C "$m" checkout -q -- web/package-lock.json
mv "$m/web/node_modules" "$tmp/nm"; mk 3; has "deps: a lock file with nothing installed is said" '^note: web/package-lock.json has nothing installed'; has "deps: none" '^deps: none$'; mv "$tmp/nm" "$m/web/node_modules"
if ln -s "$m/web" "$m/web/node_modules/linked" 2>/dev/null && [ -L "$m/web/node_modules/linked" ]; then
  mk 4; ok "deps: an absolute link fails" "$([ "$rc" -eq 1 ] && [ ! -e "$tmp/sp/shop-4" ]; echo $?)"; has "deps: and says why" 'links with an absolute path'
fi
rm -rf "$m/web/node_modules/linked"
echo x > "$m/uv.lock"; git -C "$m" add uv.lock; git -C "$m" commit -qm uv; mkdir -p "$m/.venv"; echo x > "$m/.venv/x"
mk 4; ok "deps: a Python environment fails" "$([ "$rc" -eq 1 ] && [ ! -e "$tmp/sp/shop-4" ]; echo $?)"; has "deps: and names it" '\.venv .*is a Python environment'
rm -rf "$m/.venv"
mv "$tmp/bin/gh" "$tmp/bin/gh.off"; printf '#!/usr/bin/env bash\nexit 1\n' > "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"
mk 4; ok "make: a failure after the clone removes it" "$([ "$rc" -eq 1 ] && [ ! -e "$tmp/sp/shop-4" ]; echo $?)"; mv "$tmp/bin/gh.off" "$tmp/bin/gh"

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
kept() { ok "$1" "$([ "$rc" -eq 3 ] && [ -d "$2" ]; echo $?)"; }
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

# delete: what git status hides, and what only the reflog knows (#959)
mkdir -p "$m/.claude"; echo '{}' > "$m/.claude/optivem.json"
git clone -q "$tmp/shop.git" "$m/lib" && git -C "$m" add lib 2>/dev/null && git -C "$m" commit -qm lib && git -C "$m" push -q
mk 5; f="$tmp/sp/shop-5"
git -C "$f" config status.showUntrackedFiles no; echo new > "$f/unseen.txt"
lc delete -C "$m" "$f"; kept "delete: an untracked file the user's config hides" "$f"; has "delete: names it" 'uncommitted files.*unseen.txt'
mk 6; f="$tmp/sp/shop-6"
git -C "$f" config diff.ignoreSubmodules all; git clone -q "$tmp/shop.git" "$f/lib"; git -C "$f/lib" -c user.name=a -c user.email=a@b commit -q --allow-empty -m inner
lc delete -C "$m" "$f"; kept "delete: a submodule change the user's config hides" "$f"
mk 7; f="$tmp/sp/shop-7"
mkdir -p "$f/vendor"; echo result > "$f/vendor/result.txt"; echo '{"x":1}' > "$f/.claude/optivem.json"
lc delete -C "$m" "$f"; kept "delete: not with ignored files" "$f"; has "delete: names the ignored folder" '^  vendor/'; has "delete: and a changed settings copy" '^  \.claude/optivem\.json$'
ok "delete: what make copied is not named" "$(! grep -q node_modules <<<"$out"; echo $?)"
lc delete -C "$m" --discard-ignored "$f"; ok "delete: --discard-ignored deletes" "$([ "$rc" -eq 0 ] && [ ! -e "$f" ]; echo $?)"; has "delete: lists what it discarded" '^discarded vendor/'
mk 8; f="$tmp/sp/shop-8"
lc delete -C "$m" "$f"; ok "delete: only what make put there needs no flag" "$([ "$rc" -eq 0 ] && [ ! -e "$f" ]; echo $?)"
mk 9; f="$tmp/sp/shop-9"
git -C "$f" switch -q --detach; echo left > "$f/detached.txt"; commit "$f" "detached (o/r#7)"; git -C "$f" switch -q o-home-311-9
lc delete -C "$m" "$f"; kept "delete: a commit left on a detached HEAD" "$f"; has "delete: names it" 'detached \(o/r#7\)'
mk 10; f="$tmp/sp/shop-10"
echo one > "$f/am.txt"; commit "$f" "draft"; echo two > "$f/am.txt"; git -C "$f" add am.txt; git -C "$f" commit -q --amend -m "amended (o/r#8)"
echo base > "$m/base.txt"; git -C "$m" add base.txt; git -C "$m" commit -qm base; git -C "$f" fetch -q "$m" HEAD
echo r > "$f/re.txt"; commit "$f" "rebased (o/r#9)"; git -C "$f" rebase -q FETCH_HEAD
lc pick -C "$m" "$f" "$(git -C "$f" rev-parse HEAD~1)" "$(git -C "$f" rev-parse HEAD)"; git -C "$m" push -q
lc delete -C "$m" "$f"; ok "delete: amended and rebased away commits do not block" "$([ "$rc" -eq 0 ] && [ ! -e "$f" ]; echo $?)"

# delete: a known tool cache does not stop it, and each one is named (#1063)
printf '.phpunit.cache\n__pycache__/\n*.log\nmy.pytest_cache/\n.pytest_cache.bak\n' >> "$m/.gitignore"; git -C "$m" commit -qm ignores .gitignore; git -C "$m" push -q
mk 12; f="$tmp/sp/shop-12"
mkdir -p "$f/.phpunit.cache" "$f/web/__pycache__"; echo c > "$f/.phpunit.cache/results"; echo c > "$f/web/__pycache__/x.pyc"; echo mine > "$f/notes.log"
lc delete -C "$m" "$f"; kept "cache: any other ignored file still stops it" "$f"; has "cache: and is named" '^  notes\.log$'
rm "$f/notes.log"
for near in my.pytest_cache/x .pytest_cache.bak; do
  mkdir -p "$(dirname "$f/$near")"; echo mine > "$f/$near"; lc delete -C "$m" "$f"; kept "cache: a name only holding a cache name stops it: $near" "$f"; rm -rf "$f/${near%%/*}"
done
lc delete -C "$m" "$f"; ok "cache: only caches: deleted without the flag" "$([ "$rc" -eq 0 ] && [ ! -e "$f" ]; echo $?)"
has "cache: names the cache folder" '^discarded \.phpunit\.cache/$'; has "cache: and a nested one" '^discarded web/__pycache__/$'

# make: a failing git ls-files is not "no lock files"; an environment without a lock file is said
mkdir -p "$tmp/bad"; printf '#!/usr/bin/env bash\nfor a in "$@"; do [ "$a" = ls-files ] && exit 128; done\nexec "%s" "$@"\n' "$(command -v git)" > "$tmp/bad/git"; chmod +x "$tmp/bad/git"
PATH="$tmp/bad:$PATH" mk 11; ok "deps: a failing git ls-files fails" "$([ "$rc" -eq 1 ] && [ ! -e "$tmp/sp/shop-11" ]; echo $?)"; has "deps: and says so" 'git ls-files failed'
git -C "$m" rm -q uv.lock; echo x > "$m/requirements.txt"; git -C "$m" add requirements.txt; git -C "$m" commit -qm req; mkdir -p "$m/.venv"; echo x > "$m/.venv/x"
mk 11; ok "deps: an environment without a lock file goes on" "$rc"; has "deps: and is said" '^note: requirements.txt has \.venv beside it'

lc; ok "no command: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"; mk x; ok "a bad --lane: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"

# a clone with a git operation in progress is not deleted (#991)
rm "$tmp/sp/shop-5/unseen.txt"
cp -a "$tmp/sp/shop-5" "$tmp/shop-5.bak"
echo x > "$tmp/sp/shop-5/.git/BISECT_LOG"
lc delete -C "$m" "$tmp/sp/shop-5"; kept "delete: not during a git operation" "$tmp/sp/shop-5"; has "delete: names the operation" 'operation in progress \(BISECT_LOG\)'
# the heartbeat keeps a line another process appends while it is written (#991); date runs in the middle of that
mkdir -p "$tmp/beat" "$tmp/datebin"; cp -a "$tmp/shop-5.bak" "$tmp/beat/shop-5"; marker="$tmp/beat/shop-5/.git/optivem-lane"
printf '#!/usr/bin/env bash\nprintf "dep\\tmeanwhile\\n" >>"%s"\nexec "%s" "$@"\n' "$marker" "$(command -v date)" > "$tmp/datebin/date"; chmod +x "$tmp/datebin/date"
PATH="$tmp/datebin:$PATH" lc pick -C "$m" "$tmp/beat/shop-5" 1234567
ok "heartbeat: a line appended meanwhile stays" "$(grep -q '^dep	meanwhile$' "$marker" && [ "$(grep -c '^heartbeat	' "$marker")" -ge 2 ]; echo $?)"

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
line 8 lane "$w" "rebased (o/r#33)"; line 8 trunk "$r" "trunk (o/r#3)"
git -C "$w" fetch -q "$r" HEAD; git -C "$w" rebase -q FETCH_HEAD >/dev/null 2>&1
sed -i.bak '/^<<<<<<< /,/^>>>>>>> /c\joined' "$w/a.txt"; rm "$w/a.txt.bak"; git -C "$w" add a.txt; GIT_EDITOR=true git -C "$w" rebase --continue >/dev/null 2>&1
lc pick -C "$r" "$w" "$(git -C "$w" rev-parse HEAD)"; git -C "$r" push -q
lc delete -C "$r" "$w"; ok "rebased in the lane, picked and pushed: deleted" "$([ "$rc" -eq 0 ] && [ ! -e "$w" ]; echo $?)"
mk_r 34; p="$n"; mk_r 35; lc pick --resolve -C "$p" "$n" HEAD; ok "resolve: only into the main clone" "$([ "$rc" -eq 1 ]; echo $?)"

echo "lane-clone.test.sh: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
