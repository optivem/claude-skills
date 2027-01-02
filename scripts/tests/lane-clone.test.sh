#!/usr/bin/env bash
# Tests for lane-clone.sh (optivem/claude-skills#959): make (branch, origin, no push, settings, dependencies, disk space,
# cleanup after a failure), pick (order, a conflict aborted) and delete (only its own clone, only once it is pushed).
# "GitHub" is a bare repo; gh and df are stubs. Run: bash scripts/tests/lane-clone.test.sh
# More cases: lane-clone-pick.test.sh, lane-clone-delete.test.sh, lane-clone-repos.test.sh; the shared set-up: lane-clone-lib.sh.
# Also named, so that run.sh selects this part for them: gh-optivem-stub.sh, run.sh.
set -uo pipefail
. "$(dirname "$0")/lane-clone-lib.sh"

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

# make: a failing git ls-files is not "no lock files"; an environment without a lock file is said
mkdir -p "$tmp/bad"; printf '#!/usr/bin/env bash\nfor a in "$@"; do [ "$a" = ls-files ] && exit 128; done\nexec "%s" "$@"\n' "$(command -v git)" > "$tmp/bad/git"; chmod +x "$tmp/bad/git"
PATH="$tmp/bad:$PATH" mk 11; ok "deps: a failing git ls-files fails" "$([ "$rc" -eq 1 ] && [ ! -e "$tmp/sp/shop-11" ]; echo $?)"; has "deps: and says so" 'git ls-files failed'
git -C "$m" rm -q uv.lock; echo x > "$m/requirements.txt"; git -C "$m" add requirements.txt; git -C "$m" commit -qm req; mkdir -p "$m/.venv"; echo x > "$m/.venv/x"
mk 11; ok "deps: an environment without a lock file goes on" "$rc"; has "deps: and is said" '^note: requirements.txt has \.venv beside it'

lc; ok "no command: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"; mk x; ok "a bad --lane: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"

echo "lane-clone.test.sh: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
