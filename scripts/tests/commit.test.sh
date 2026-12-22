#!/usr/bin/env bash
# Tests for scripts/commit.sh with long path lists and a leftover index.lock (optivem/claude-skills#286): a list
# of 300 paths is staged in chunks (a stubbed git logs how many paths each `add` got, none over the chunk size),
# --paths-from reads the list from a file or stdin, a deleted path in the list still commits, and a stale
# .git/index.lock fails the repo with the fix, is left in place, and leaves no optivem.lock behind; a push hold
# (sync.sh --hold, optivem/claude-skills#575, #689) keeps a commit without --no-push local, and unpulled
# (optivem/claude-skills#660), until --release.
# Local bare repo as origin, no network. Run: bash scripts/tests/commit.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; mkdir -p "$HOME"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
. "$scripts/tests/gh-optivem-stub.sh"; gh_optivem_stub "$tmp/ghbin"; export PATH="$tmp/ghbin:$PATH"  # a --release syncs with it
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }

git init -q --bare -b main "$tmp/origin.git"
git clone -q "$tmp/origin.git" "$tmp/w" 2>/dev/null
cd "$tmp/w" || exit 1
echo gone >gone.txt; git add gone.txt; git commit -q -m init && git push -q -u origin main

# Stubbed git: logs the number of pathspecs after `--` of every add.
real="$(command -v git)"; log="$tmp/add.log"; mkdir -p "$tmp/bin"
cat >"$tmp/bin/git" <<STUB
#!/usr/bin/env bash
a=("\$@"); i=0
while [ "\$i" -lt \${#a[@]} ]; do
  case "\${a[\$i]}" in -C|-c) i=\$((i + 2)) ;; -*) i=\$((i + 1)) ;; *) break ;; esac
done
if [ "\${a[\$i]:-}" = add ]; then n=0; seen=false; for x in "\${a[@]}"; do if \$seen; then n=\$((n + 1)); fi; [ "\$x" = -- ] && seen=true; done; echo "\$n" >>"$log"; fi
exec "$real" "\$@"
STUB
chmod +x "$tmp/bin/git"

# 300 paths as --paths, chunk size 40.
list=""; for i in $(seq 1 300); do echo "$i" >"f$i.txt"; list="$list f$i.txt"; done
rm gone.txt; list="$list gone.txt"
out="$(PATH="$tmp/bin:$PATH" OPTIVEM_PATH_CHUNK=40 bash "$scripts/commit.sh" --repo "$tmp/w" --include-untracked --paths "$list" "many via paths" 2>&1)"; rc=$?
check "300 paths via --paths exit 0" '[ "$rc" -eq 0 ] || { echo "$out"; false; }'
check "add was chunked" '[ "$(wc -l <"$log")" -ge 8 ] && [ "$(sort -n "$log" | tail -1)" -le 40 ]'
check "all 301 paths in one commit" '[ "$(git show --name-only --format= HEAD | wc -l)" -eq 301 ] && [ "$(git log --format=%s -1)" = "many via paths" ]'
check "pushed" '[ "$(git rev-list --count @{u}..HEAD)" -eq 0 ]'
check "locks released" '[ ! -e .git/optivem.lock ] && [ ! -e .git/index.lock ]'

# --paths-from a file, then stdin.
for i in $(seq 1 120); do echo "$i" >"g$i.txt"; done
seq 1 120 | sed 's/^/g/; s/$/.txt/' >"$tmp/paths"
out="$(OPTIVEM_PATH_CHUNK=40 bash "$scripts/commit.sh" --repo "$tmp/w" --include-untracked --no-push --paths-from "$tmp/paths" "from file" 2>&1)"; rc=$?
check "--paths-from file exits 0" '[ "$rc" -eq 0 ] || { echo "$out"; false; }'
check "--paths-from file committed 120 paths" '[ "$(git show --name-only --format= HEAD | wc -l)" -eq 120 ]'
for i in $(seq 1 30); do echo "$i" >"h$i.txt"; done
out="$(seq 1 30 | sed 's/^/h/; s/$/.txt/' | bash "$scripts/commit.sh" --repo "$tmp/w" --include-untracked --no-push --paths-from - "from stdin" 2>&1)"; rc=$?
check "--paths-from stdin exits 0" '[ "$rc" -eq 0 ] || { echo "$out"; false; }'
check "--paths-from stdin committed 30 paths" '[ "$(git show --name-only --format= HEAD | wc -l)" -eq 30 ]'
out="$(bash "$scripts/commit.sh" --repo "$tmp/w" --paths-from "$tmp/missing" "x" 2>&1)"; rc=$?
check "--paths-from missing file exits 2" '[ "$rc" -eq 2 ] && [[ "$out" == *"not found"* ]]'

# A stale index.lock: reported with the fix, left in place, the clone's own lock released.
echo new >new.txt; touch .git/index.lock
out="$(bash "$scripts/commit.sh" --repo "$tmp/w" --include-untracked --no-push --paths new.txt "locked" 2>&1)"; rc=$?
check "stale index.lock fails the repo" '[ "$rc" -eq 1 ]'
check "stale index.lock reported with the fix" '[[ "$out" == *"index.lock exists"*"remove it"* ]]'
check "stale index.lock left in place" '[ -f .git/index.lock ]'
check "own lock released after the failure" '[ ! -e .git/optivem.lock ]'
rm -f .git/index.lock
out="$(bash "$scripts/commit.sh" --repo "$tmp/w" --include-untracked --no-push --paths new.txt "unlocked" 2>&1)"; rc=$?
check "commits again once the lock is gone" '[ "$rc" -eq 0 ] && [ "$(git log --format=%s -1)" = unlocked ]'

# A mode-only change staged with update-index under core.filemode=false is committed with --paths
# (optivem/claude-skills#292); staged changes outside the list refuse it.
git config core.filemode false
echo m >mode.sh; echo o >other.sh; git add mode.sh other.sh; git commit -q -m "add scripts"
git update-index --chmod=+x mode.sh
out="$(bash "$scripts/commit.sh" --repo "$tmp/w" --no-push --paths mode.sh "mode only" 2>&1)"; rc=$?
check "mode-only change commits with --paths" '[ "$rc" -eq 0 ] && [ "$(git log --format=%s -1)" = "mode only" ] && git ls-tree HEAD mode.sh | grep -q "^100755"'
git update-index --chmod=+x other.sh; git update-index --chmod=-x mode.sh
out="$(bash "$scripts/commit.sh" --repo "$tmp/w" --no-push --paths mode.sh "mixed" 2>&1)"; rc=$?
check "staged change outside the paths refuses a mode-only commit" '[ "$rc" -eq 1 ] && [[ "$out" == *"outside the listed paths"* ]] && [ "$(git log --format=%s -1)" = "mode only" ]'
git update-index --chmod=-x other.sh; git restore --staged mode.sh 2>/dev/null; git update-index --chmod=+x mode.sh

# --files-only refuses a directory entry (optivem/claude-skills#340) and takes a file entry.
mkdir -p proj; echo a >proj/a.txt; echo b >proj/b.txt
out="$(bash "$scripts/commit.sh" --repo "$tmp/w" --no-push --include-untracked --files-only --paths proj "dir" 2>&1)"; rc=$?
check "--files-only refuses a directory" '[ "$rc" -eq 7 ] && [[ "$out" == *"is a directory"* ]] && [ "$(git log --format=%s -1)" = "mode only" ]'
out="$(bash "$scripts/commit.sh" --repo "$tmp/w" --no-push --include-untracked --files-only --paths proj/a.txt "file" 2>&1)"; rc=$?
check "--files-only commits only the listed file" '[ "$rc" -eq 0 ] && [ "$(git show --name-only --format= HEAD)" = proj/a.txt ]'

# A new file staged executable keeps its mode with --paths under core.filemode=false (optivem/claude-skills#388).
echo n >newx.sh; git add newx.sh; git update-index --chmod=+x newx.sh
out="$(bash "$scripts/commit.sh" --repo "$tmp/w" --no-push --paths newx.sh "new exec" 2>&1)"; rc=$?
check "new executable file keeps 100755 with --paths" '[ "$rc" -eq 0 ] && [ "$(git log --format=%s -1)" = "new exec" ] && git ls-tree HEAD newx.sh | grep -q "^100755"'
echo p >plain.sh; git add plain.sh
out="$(bash "$scripts/commit.sh" --repo "$tmp/w" --no-push --paths plain.sh "new plain" 2>&1)"; rc=$?
check "new non-executable file stays 100644" '[ "$rc" -eq 0 ] && git ls-tree HEAD plain.sh | grep -q "^100644"'

# A push hold (optivem/claude-skills#575): while an implement run holds the clone's pushes, a commit without --no-push
# (a worker's fallback, another session's /optivem:commit) commits and pulls but never pushes; --release pushes them.
bash "$scripts/sync.sh" --hold "implement run test" "$tmp/w" >/dev/null 2>&1
echo held >held.txt
out="$(bash "$scripts/commit.sh" --repo "$tmp/w" --include-untracked --paths held.txt "held" 2>&1)"; rc=$?
check "held: a commit without --no-push exits 0" '[ "$rc" -eq 0 ] || { echo "$out"; false; }'
check "held: committed, not pushed, says so" '[ "$(git log --format=%s -1)" = held ] && [ "$(git rev-list --count @{u}..HEAD)" -gt 0 ] && [[ "$out" == *"pull held by implement run test"* ]]'
# Under a hold nothing is pulled either (optivem/claude-skills#660): origin moves, yet a commit and a sync of the clean clone leave
# HEAD's upstream untouched, so a lane's local commits are never rebased mid-run; only --release integrates.
git clone -q "$tmp/origin.git" "$tmp/mover" 2>/dev/null
( cd "$tmp/mover" && echo moved >moved.txt && git add moved.txt && git commit -q -m moved && git push -q origin main )
up_before="$(git rev-parse @{u})"; base_before="$(git merge-base HEAD @{u})"
echo held2 >held2.txt
out="$(bash "$scripts/commit.sh" --repo "$tmp/w" --include-untracked --paths held2.txt "held2" 2>&1)"; rc=$?
check "held: a commit while origin moved doesn't pull" '[ "$rc" -eq 0 ] && [ "$(git rev-parse @{u})" = "$up_before" ] && [ "$(git merge-base HEAD @{u})" = "$base_before" ] && [ ! -e moved.txt ] && [[ "$out" == *"pull held by implement run test"* ]] || { echo "$out"; false; }'
out="$(bash "$scripts/commit.sh" --repo "$tmp/w" 2>&1)"; rc=$?
check "held: a clean clone's sync neither pulls nor pushes" '[ "$rc" -eq 0 ] && [ "$(git rev-parse @{u})" = "$up_before" ] && [ ! -e moved.txt ] && [ "$(git rev-list --count @{u}..HEAD)" -gt 0 ] && [[ "$out" == *"pull held by"* ]] || { echo "$out"; false; }'
out="$(bash "$scripts/sync.sh" --release "$tmp/w" 2>&1)"; rc=$?
check "--release lifts the hold, pulls and pushes" '[ "$rc" -eq 0 ] && [ -e moved.txt ] && [ "$(git rev-list --count @{u}..HEAD)" -eq 0 ] && [ ! -e .git/optivem-push-hold ] || { echo "$out"; false; }'

# A leak under a hold (optivem/claude-skills#689): a second run's hold or release in the same clone must not push the
# first run's held commits; a linked worktree sees the clone's hold; no plugin script pushes under a hold.
bash "$scripts/sync.sh" --hold "implement run A" "$tmp/w" >/dev/null 2>&1
echo a1 >a1.txt
bash "$scripts/commit.sh" --repo "$tmp/w" --include-untracked --paths a1.txt "a1" >/dev/null 2>&1
out="$(bash "$scripts/sync.sh" --hold "implement run B" "$tmp/w" 2>&1)"; rc=$?
check "hold: another run's --hold is refused (exit 3), the hold kept" '[ "$rc" -eq 3 ] && [ "$(head -n1 .git/optivem-push-hold)" = "implement run A" ] && [[ "$out" == *"already held by implement run A"* ]] || { echo "$out"; false; }'
out="$(bash "$scripts/sync.sh" --hold "implement run A" "$tmp/w" 2>&1)"; rc=$?
check "hold: the same run may hold again" '[ "$rc" -eq 0 ] || { echo "$out"; false; }'
out="$(bash "$scripts/sync.sh" --release --who "implement run B" "$tmp/w" 2>&1)"; rc=$?
check "hold: another run's --release --who is refused (exit 3), nothing pushed" '[ "$rc" -eq 3 ] && [ -e .git/optivem-push-hold ] && [ "$(git rev-list --count @{u}..HEAD)" -gt 0 ] && [ "$(git --git-dir="$tmp/origin.git" rev-parse main)" = "$(git rev-parse @{u})" ] || { echo "$out"; false; }'
git worktree add -q -b wt-side "$tmp/wt" 2>/dev/null
( cd "$tmp/wt" && echo wt >wt.txt )
out="$(bash "$scripts/commit.sh" --repo "$tmp/wt" --include-untracked --paths wt.txt "wt" 2>&1)"; rc=$?
check "hold: a commit in a linked worktree sees the clone's hold and doesn't push" '[ "$rc" -eq 0 ] && [[ "$out" == *"pull held by implement run A"* ]] && ! git --git-dir="$tmp/origin.git" rev-parse -q --verify refs/heads/wt-side >/dev/null || { echo "$out"; false; }'
out="$(bash "$scripts/sync.sh" --release --who "implement run A" "$tmp/w" 2>&1)"; rc=$?
check "hold: the holder's --release --who pushes" '[ "$rc" -eq 0 ] && [ ! -e .git/optivem-push-hold ] && [ "$(git rev-list --count @{u}..HEAD)" -eq 0 ] || { echo "$out"; false; }'
git worktree remove --force "$tmp/wt" 2>/dev/null; git branch -q -D wt-side 2>/dev/null

# A refused or failed run unstages exactly the paths it staged itself, never another lane's (optivem/claude-skills#603):
# another lane has other2.txt staged, a failing pre-commit hook makes our commit fail.
echo other >other2.txt; git add other2.txt
echo mine >mine.txt
printf '#!/bin/sh
exit 1
' >.git/hooks/pre-commit; chmod +x .git/hooks/pre-commit
head_before="$(git rev-parse HEAD)"
out="$(bash "${COMMIT_SH:-$scripts/commit.sh}" --repo "$tmp/w" --no-push --include-untracked --files-only --paths mine.txt "refused" 2>&1)"; rc=$?
rm -f .git/hooks/pre-commit
check "a failed commit exits 1 without a commit" '[ "$rc" -eq 1 ] && [ "$(git rev-parse HEAD)" = "$head_before" ]'
check "its own staged path is unstaged and the run says so" '! git diff --cached --name-only | grep -qx mine.txt && [[ "$out" == *"unstaged"* ]]'
check "the other lane's staged file stays staged" 'git diff --cached --name-only | grep -qx other2.txt'
git restore --staged other2.txt

# A --paths entry that matches nothing (a comma-separated list) fails with a message and commits nothing (optivem/claude-skills#586).
echo a >ca.txt; echo b >cb.txt
head_before="$(git rev-parse HEAD)"
out="$(bash "${COMMIT_SH:-$scripts/commit.sh}" --repo "$tmp/w" --no-push --include-untracked --paths "ca.txt,cb.txt" "csv" 2>&1)"; rc=$?
check "a comma-separated --paths list fails non-zero with a message, no commit" '[ "$rc" -ne 0 ] && [[ "$out" == *"matches no file"* ]] && [ "$(git rev-parse HEAD)" = "$head_before" ]'
out="$(bash "${COMMIT_SH:-$scripts/commit.sh}" --repo "$tmp/w" --no-push --include-untracked --paths "ca.txt cb.txt" "ok" 2>&1)"; rc=$?
check "the space-separated list commits" '[ "$rc" -eq 0 ] && [ "$(git rev-parse HEAD)" != "$head_before" ]'

# An unresolvable --repo fails loudly, never a silent "0 committed" (optivem/claude-skills#242).
echo x >cu.txt; head_before="$(git rev-parse HEAD)"
out="$(bash "${COMMIT_SH:-$scripts/commit.sh}" --repo no-such-repo --no-push --include-untracked --paths "cu.txt" "nope" 2>&1)"; rc=$?
check "unresolvable --repo: exit 1 naming the repo" '[ "$rc" -eq 1 ] && [[ "$out" == *"no-such-repo"*"is not a git repo"* ]] && [ "$(git rev-parse HEAD)" = "$head_before" ]'
rm -f cu.txt

# A generic "Sync changes" message from Claude on product code is refused centrally (optivem/claude-skills#399).
mkdir -p src; echo a >src/app.txt; echo d >notes.md; head_before="$(git rev-parse HEAD)"
trailer=$'\n\nCo-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>'
out="$(bash "${COMMIT_SH:-$scripts/commit.sh}" --repo "$tmp/w" --no-push --include-untracked --paths "src/app.txt" "Sync changes$trailer" 2>&1)"; rc=$?
check "generic message on src/: refused (exit 7) naming the file" '[ "$rc" -eq 7 ] && [[ "$out" == *"generic message"*"src/app.txt"* ]] && [ "$(git rev-parse HEAD)" = "$head_before" ]'
check "refused: nothing left staged" '[ -z "$(git diff --cached --name-only)" ]'
out="$(bash "${COMMIT_SH:-$scripts/commit.sh}" --repo "$tmp/w" --no-push --include-untracked --paths "notes.md" "Sync changes$trailer" 2>&1)"; rc=$?
check "generic message outside product code: committed" '[ "$rc" -eq 0 ] && [ "$(git log --format=%s -1)" = "Sync changes" ]'
out="$(bash "${COMMIT_SH:-$scripts/commit.sh}" --repo "$tmp/w" --no-push --include-untracked --paths "src/app.txt" "Add the app file (o/r#1)$trailer" 2>&1)"; rc=$?
check "a specific message on product code: committed" '[ "$rc" -eq 0 ] && [ "$(git log --format=%s -1)" = "Add the app file (o/r#1)" ]'
mkdir -p .claude; printf '{"productCodePaths":["lib/*"]}\n' >.claude/optivem.json; mkdir -p lib; echo b >lib/x.txt
out="$(bash "${COMMIT_SH:-$scripts/commit.sh}" --repo "$tmp/w" --no-push --include-untracked --paths "lib/x.txt" "Update$trailer" 2>&1)"; rc=$?
check "productCodePaths setting: its globs are product code" '[ "$rc" -eq 7 ] && [[ "$out" == *"lib/x.txt"* ]]'
rm -rf .claude lib

# Every listed path lands in the commit, or the run fails naming the ones left out (optivem/claude-skills#879): a
# newline-separated --paths list commits all its files, the line reports the file count, and a --files-only commit
# that leaves files staged exits non-zero naming them (the commit kept).
printf 'k\n' >k1.txt; printf 'k\n' >k2.txt; printf 'k\n' >k3.txt; git add k1.txt k2.txt k3.txt
out="$(bash "$scripts/commit.sh" --repo "$tmp/w" --no-push --files-only --paths $'k1.txt\nk2.txt\nk3.txt' "Kit files (o/r#5)" 2>&1)"; rc=$?
check "newline-separated --paths: all 3 files in the commit, nothing left staged" '[ "$rc" -eq 0 ] && [ "$(git show --name-only --format= HEAD | grep -c .)" -eq 3 ] && [ -z "$(git diff --cached --name-only)" ] || { echo "$out"; false; }'
check "the line reports the committed file count" '[[ "$out" == *"committed "*" (3 files)"* ]] || { echo "$out"; false; }'
printf 'l\n' >l1.txt; printf 'l\n' >l2.txt; git add l1.txt l2.txt
out="$(bash "$scripts/commit.sh" --repo "$tmp/w" --no-push --files-only --paths "l1.txt" "One of two (o/r#6)" 2>&1)"; rc=$?
check "--files-only leaving a file staged: non-zero, the file named, the commit kept" '[ "$rc" -ne 0 ] && [[ "$out" == *"still staged"*"l2.txt"* ]] && [ "$(git log --format=%s -1)" = "One of two (o/r#6)" ] || { echo "$out"; false; }'
git restore --staged l2.txt; rm -f l2.txt

# A pull --rebase conflict where both sides only added lines at the same place (optivem/claude-skills#813): both kept,
# the remote's lines first, then the local ones, the commit pushed and the file named; anywhere in the file, not only at
# its end. Any other conflict still aborts (exit 6, the file named, the commit kept local).
git init -q --bare -b main "$tmp/o2.git"; git clone -q "$tmp/o2.git" "$tmp/a2" 2>/dev/null
( cd "$tmp/a2" && printf '# Notes\n\none\n\n## Two\n\ntwo\n' >notes.md && echo x >other.md && git add -A && git commit -q -m base && git push -q -u origin main )
git clone -q "$tmp/o2.git" "$tmp/b2" 2>/dev/null
remote() { ( cd "$tmp/b2" && git pull -q --rebase && eval "$1" && git commit -q -am remote && git push -q origin main ); }
c2() { bash "$scripts/commit.sh" --repo "$tmp/a2" --paths "notes.md" "$1" 2>&1; }
remote 'echo "remote end" >>notes.md'
echo "local end" >>"$tmp/a2/notes.md"
out="$(c2 "Local end (o/r#1)")"; rc=$?
check "additions at the end on both sides: resolved and pushed" '[ "$rc" -eq 0 ] && [ "$(git -C "$tmp/a2" rev-list --count @{u}..HEAD)" -eq 0 ] && [ "$(git --git-dir="$tmp/o2.git" log -1 --format=%s main)" = "Local end (o/r#1)" ] || { echo "$out"; false; }'
check "the remote's lines first, then the local ones" '[ "$(tail -n2 "$tmp/a2/notes.md" | paste -sd"|" -)" = "remote end|local end" ] && ! grep -q "^<<<<<<<" "$tmp/a2/notes.md"'
check "the line names the resolved file" '[[ "$out" == *"notes.md: resolved: both sides added lines, kept both"* ]]'
remote 'awk "{print} /^one\$/{print \"remote mid\"}" notes.md >n && mv n notes.md'
awk '{print} /^one$/{print "local mid"}' "$tmp/a2/notes.md" >"$tmp/n" && mv "$tmp/n" "$tmp/a2/notes.md"
out="$(c2 "Local mid (o/r#2)")"; rc=$?
check "additions in the middle on both sides: resolved, remote first, pushed" '[ "$rc" -eq 0 ] && [ "$(sed -n "3,5p" "$tmp/a2/notes.md" | paste -sd"|" -)" = "one|remote mid|local mid" ] && [ "$(git -C "$tmp/a2" rev-list --count @{u}..HEAD)" -eq 0 ] || { echo "$out"; cat "$tmp/a2/notes.md"; false; }'
remote 'awk "{print (\$0 == \"two\" ? \"two (remote)\" : \$0)}" notes.md >n && mv n notes.md'
awk '{print ($0 == "two" ? "two (local)" : $0)}' "$tmp/a2/notes.md" >"$tmp/n" && mv "$tmp/n" "$tmp/a2/notes.md"
out="$(c2 "Local edit (o/r#3)")"; rc=$?
check "an edit on both sides: aborted, exit 6, the file named, the commit kept local" '[ "$rc" -eq 6 ] && [[ "$out" == *"conflict pulling main (pull --rebase) in notes.md; aborted"* ]] && [ "$(git -C "$tmp/a2" log -1 --format=%s)" = "Local edit (o/r#3)" ] && grep -qx "two (local)" "$tmp/a2/notes.md" && [ ! -d "$tmp/a2/.git/rebase-merge" ] || { echo "$out"; false; }'
git -C "$tmp/a2" reset -q --hard origin/main
remote 'echo "remote tail" >>notes.md'
awk '{print ($0 == "one" ? "one (local)" : $0)}' "$tmp/a2/notes.md" >"$tmp/n" && mv "$tmp/n" "$tmp/a2/notes.md"
echo "local tail" >>"$tmp/a2/notes.md"
out="$(c2 "Edit and add (o/r#4)")"; rc=$?
check "a local edit git merges cleanly, plus additions on both sides: resolved and pushed" '[ "$rc" -eq 0 ] && grep -qx "one (local)" "$tmp/a2/notes.md" && [ "$(tail -n2 "$tmp/a2/notes.md" | paste -sd"|" -)" = "remote tail|local tail" ] && [ "$(git -C "$tmp/a2" rev-list --count @{u}..HEAD)" -eq 0 ] || { echo "$out"; false; }'

# Only ahead of origin (nothing to pull): pushed without a rebase, so a merge commit made by hand is kept (optivem/claude-skills#813).
( cd "$tmp/a2" && git switch -q -c side && echo s >side.md && git add side.md && git commit -q -m side && git switch -q main \
  && echo m >main.md && git add main.md && git commit -q -m main-work && git merge -q --no-ff --no-edit side && git branch -q -D side )
out="$(bash "$scripts/commit.sh" --repo "$tmp/a2" 2>&1)"; rc=$?
check "only ahead: the hand-made merge commit is pushed as it is" '[ "$rc" -eq 0 ] && [ "$(git --git-dir="$tmp/o2.git" rev-list --merges --count main)" -eq 1 ] && [ "$(git -C "$tmp/a2" rev-list --count @{u}..HEAD)" -eq 0 ] || { echo "$out"; false; }'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
