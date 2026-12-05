#!/usr/bin/env bash
# Tests for scripts/sync.sh: a branch without an upstream is pushed with upstream set (trunk-based).
# Local bare repo as origin, no network. Run: bash scripts/tests/sync.test.sh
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
git switch -q -c feature-x && git commit -q --allow-empty -m work

out="$(bash "$scripts/sync.sh" "$tmp/w" 2>&1)"; rc=$?
check "exit 0" '[ "$rc" -eq 0 ]'
check "branch exists on origin" 'git --git-dir="$tmp/origin.git" rev-parse -q --verify refs/heads/feature-x >/dev/null'
check "upstream set" '[ "$(git rev-parse --abbrev-ref @{u})" = origin/feature-x ]'
check "no skipped message" '[[ "$out" != *skipped* ]]'

echo "sync: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
