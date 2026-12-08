#!/usr/bin/env bash
# Tests for the per-clone lock in scripts/commit.sh and scripts/sync.sh (optivem/claude-skills#187): two
# commit.sh runs started at once in one clone take turns (a stubbed git logs and slows down every commit, pull
# and push, so an overlap would show) and both get pushed; a lock left by a dead process is taken over; a stale
# rebase state holding only an autostash already in HEAD is reported with the fix, not cleaned up.
# Local bare repo as origin, no network. Run: bash scripts/tests/commit-lock.test.sh
# Covers: scripts/lock.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; mkdir -p "$HOME"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }

git init -q --bare -b main "$tmp/origin.git"
git clone -q "$tmp/origin.git" "$tmp/w" 2>/dev/null
cd "$tmp/w" || exit 1
git commit -q --allow-empty -m init && git push -q -u origin main

# Stubbed git: logs start/end of each commit, pull and push and holds it for a moment.
real="$(command -v git)"; log="$tmp/git.log"; mkdir -p "$tmp/bin"
cat >"$tmp/bin/git" <<EOF
#!/usr/bin/env bash
a=("\$@"); i=0
while [ "\$i" -lt \${#a[@]} ]; do
  case "\${a[\$i]}" in -C|-c) i=\$((i + 2)) ;; -*) i=\$((i + 1)) ;; *) break ;; esac
done
case "\${a[\$i]:-}" in
  commit|pull|push) echo "start \$\$" >>"$log"; sleep 0.3; "$real" "\$@"; rc=\$?; echo "end \$\$" >>"$log"; exit \$rc ;;
  *) exec "$real" "\$@" ;;
esac
EOF
chmod +x "$tmp/bin/git"

echo a >a.txt; echo b >b.txt
PATH="$tmp/bin:$PATH" bash "$scripts/commit.sh" --repo "$tmp/w" --include-untracked --paths a.txt "add a" >"$tmp/out1" 2>&1 &
p1=$!
PATH="$tmp/bin:$PATH" bash "$scripts/commit.sh" --repo "$tmp/w" --include-untracked --paths b.txt "add b" >"$tmp/out2" 2>&1 &
p2=$!
wait "$p1"; rc1=$?; wait "$p2"; rc2=$?
check "first commit.sh exits 0" '[ "$rc1" -eq 0 ] || { cat "$tmp/out1"; false; }'
check "second commit.sh exits 0" '[ "$rc2" -eq 0 ] || { cat "$tmp/out2"; false; }'
check "both commits pushed" '[ "$(git --git-dir="$tmp/origin.git" log --format=%s main | sort | paste -sd, -)" = "add a,add b,init" ]'
check "nothing left to push" '[ "$(git rev-list --count @{u}..HEAD)" -eq 0 ]'
check "git commit/pull/push never overlapped" '[ "$(awk "{print \$1}" "$log" | paste -sd" " -)" = "$(awk "NR%2{print \"start\"} !(NR%2){print \"end\"}" "$log" | paste -sd" " -)" ]'
check "lock released" '[ ! -e .git/optivem.lock ]'

# A lock whose process is gone is taken over.
mkdir .git/optivem.lock; sh -c 'echo $$' >.git/optivem.lock/pid
out="$(bash "$scripts/sync.sh" "$tmp/w" 2>&1)"; rc=$?
check "dead lock taken over" '[ "$rc" -eq 0 ] && [[ "$out" == *"taking over the stale lock"* ]]'
check "lock released after takeover" '[ ! -e .git/optivem.lock ]'

# Stale rebase state holding only an autostash whose changes are already in HEAD: reported, not cleaned.
echo more >>a.txt; s="$(git stash create)"; git commit -qam more
mkdir .git/rebase-merge; echo "$s" >.git/rebase-merge/autostash
out="$(cd / && bash "$scripts/sync.sh" "$tmp/w" 2>&1)"; rc=$?
check "stale autostash fails the repo" '[ "$rc" -eq 1 ]'
check "stale autostash reports the fix" '[[ "$out" == *"stale rebase state"*"rebase --quit && git -C"*"stash drop"* ]]'
check "stale autostash left in place" '[ -f .git/rebase-merge/autostash ]'
check "nothing pushed past the stale state" '[ "$(git rev-list --count @{u}..HEAD)" -eq 1 ]'

echo "commit-lock: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
