#!/usr/bin/env bash
# Tests for scripts/wrap-up-check.sh on throwaway git repos (no network, no gh). Run: bash scripts/tests/wrap-up-check.test.sh
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; mkdir -p "$HOME"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }
run() { out="$(bash "$src/scripts/wrap-up-check.sh" "$@" 2>&1)"; rc=$?; }
g() { git -C "$1" "${@:2}" >/dev/null 2>&1; }

# A clone with a pushed commit.
git init -q --bare -b main "$tmp/origin.git"
git clone -q "$tmp/origin.git" "$tmp/a" 2>/dev/null
echo one > "$tmp/a/f.txt"; g "$tmp/a" add f.txt; g "$tmp/a" commit -m one; g "$tmp/a" push -u origin main
a="$tmp/a"

run "$a"
check "clean clone: one ok line, exit 0" '[ $rc -eq 0 ] && [ "$(wc -l <<<"$out")" -eq 1 ] && grep -q "^ok .*nothing blocks a wrap-up" <<<"$out"'

echo more >> "$a/f.txt"
run "$a"
check "another session's uncommitted file does not block" '[ $rc -eq 0 ] && grep -q "^ok " <<<"$out"'

# In-progress operations.
mkdir -p "$a/.git/rebase-merge"; run "$a"
check "rebase in progress: block with the fix" '[ $rc -eq 1 ] && grep -q "^block .*: a rebase is in progress; fix: finish it (git rebase --continue) or abort it" <<<"$out"'
rmdir "$a/.git/rebase-merge"
echo x > "$a/.git/MERGE_HEAD"; run "$a"
check "merge in progress: block" '[ $rc -eq 1 ] && grep -q "a merge is in progress" <<<"$out"'
rm "$a/.git/MERGE_HEAD"
echo x > "$a/.git/CHERRY_PICK_HEAD"; run "$a"
check "cherry-pick in progress: block" '[ $rc -eq 1 ] && grep -q "a cherry-pick is in progress" <<<"$out"'
rm "$a/.git/CHERRY_PICK_HEAD"

# The clone lock: a live pid blocks, a dead one does not; a blank pid file (gh-optivem on Windows) is judged by its go.<pid>
# marker, and an unknown holder blocks.
mkdir -p "$a/.git/optivem.lock"; echo "$$" > "$a/.git/optivem.lock/pid"; run "$a"
check "lock held by a live process: block naming the pid" '[ $rc -eq 1 ] && grep -q "holds the clone.s lock (pid $$)" <<<"$out"'
echo 999999 > "$a/.git/optivem.lock/pid"; run "$a"
check "stale lock (process gone): no block" '[ $rc -eq 0 ]'
echo > "$a/.git/optivem.lock/pid"; run "$a"
check "blank pid file, no marker: the holder is unknown, block" '[ $rc -eq 1 ] && grep -q "holds the clone.s lock (holder unknown)" <<<"$out"'
mkdir -p "$tmp/psbin"; printf '#!/usr/bin/env bash\nprintf "PID PPID PGID WINPID\\n1 1 1 4242\\n"\n' > "$tmp/psbin/ps"; chmod +x "$tmp/psbin/ps"
touch "$a/.git/optivem.lock/go.4242.1"; PATH="$tmp/psbin:$PATH" run "$a"
check "blank pid file, a live Windows process: block naming it" '[ $rc -eq 1 ] && grep -q "(Windows pid 4242)" <<<"$out"'
mv "$a/.git/optivem.lock/go.4242.1" "$a/.git/optivem.lock/go.4243.1"; PATH="$tmp/psbin:$PATH" run "$a"
check "blank pid file, its Windows process gone: no block" '[ $rc -eq 0 ]'
rm -rf "$a/.git/optivem.lock"

# Unpushed commits.
g "$a" checkout -- f.txt
echo two > "$a/g.txt"; g "$a" add g.txt; g "$a" commit -m two
run "$a"
check "ahead only: the push works, no block" '[ $rc -eq 0 ]'
# The upstream moves on a different file: rebase is clean.
git clone -q "$tmp/origin.git" "$tmp/b" 2>/dev/null
echo b > "$tmp/b/h.txt"; g "$tmp/b" add h.txt; g "$tmp/b" commit -m b; g "$tmp/b" push origin main
g "$a" fetch origin
run "$a"
check "diverged, no conflict: no block" '[ $rc -eq 0 ]'
# The upstream changes the same line as an unpushed commit.
git -C "$tmp/b" pull -q --rebase origin main 2>/dev/null
echo theirs > "$tmp/b/f.txt"; g "$tmp/b" commit -am theirs; g "$tmp/b" push origin main
echo ours > "$a/f.txt"; g "$a" commit -am ours
g "$a" fetch origin
run "$a"
check "diverged with a conflict: block, push would fail" '[ $rc -eq 1 ] && grep -q "unpushed commit(s) conflict with origin/main (2 new there), so the push would fail" <<<"$out"'

# Gate.
g "$a" reset -q --hard origin/main; echo dirty >> "$a/f.txt"
run --gate "true" "$a"
check "green gate on a dirty clone: no block" '[ $rc -eq 0 ]'
run --gate "exit 3" "$a"
check "red gate on a dirty clone: block naming the gate" '[ $rc -eq 1 ] && grep -q "the gate is red (exit 3)" <<<"$out"'
g "$a" checkout -- f.txt
run --gate "exit 3" "$a"
check "nothing to commit: the gate is not run" '[ $rc -eq 0 ]'

# Read-only: the same state afterwards.
before="$(git -C "$a" status --porcelain; git -C "$a" rev-parse HEAD)"; run "$a"
check "changes nothing" '[ "$(git -C "$a" status --porcelain; git -C "$a" rev-parse HEAD)" = "$before" ]'

# Several clones: one line each, exit 1 if any blocks; a path that is no clone blocks.
mkdir -p "$a/.git/rebase-merge"
run "$tmp/b" "$a"
check "two clones: one ok, one block, exit 1" '[ $rc -eq 1 ] && [ "$(grep -c "^ok " <<<"$out")" -eq 1 ] && [ "$(grep -c "^block " <<<"$out")" -eq 1 ]'
rmdir "$a/.git/rebase-merge"
run "$tmp/nope"
check "not a clone: block" '[ $rc -eq 1 ] && grep -q "^block .*not a git clone" <<<"$out"'

echo "wrap-up-check: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
