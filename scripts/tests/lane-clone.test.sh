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

mk 1; c="$tmp/sp/shop-1"
ok "make: exit 0" "$rc"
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
lc; ok "no command: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"; mk x; ok "a bad --lane: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"

echo "lane-clone.test.sh: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
