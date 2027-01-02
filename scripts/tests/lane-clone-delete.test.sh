#!/usr/bin/env bash
# Tests for scripts/lane-clone.sh: what stops a delete: hidden and ignored files, detached commits, a git operation; the heartbeat
# (the other cases: lane-clone.test.sh). Run: bash scripts/tests/lane-clone-delete.test.sh
# Also named, so that run.sh selects this part for them: gh-optivem-stub.sh, run.sh.
set -uo pipefail
. "$(dirname "$0")/lane-clone-lib.sh"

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

echo "lane-clone-delete.test.sh: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
