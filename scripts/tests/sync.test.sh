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

# Quiet output (optivem/claude-skills#216): trunk-based pull and push print only the summary line.
git switch -q main
git clone -q "$tmp/origin.git" "$tmp/other" 2>/dev/null
( cd "$tmp/other" && git switch -q -c noise-1 && git commit -q --allow-empty -m n1 && git push -q origin noise-1 \
  && git switch -q main && git commit -q --allow-empty -m upstream && git push -q origin main )
git commit -q --allow-empty -m local
out="$(bash "$scripts/sync.sh" "$tmp/w" 2>&1)"; rc=$?
check "quiet: exit 0" '[ "$rc" -eq 0 ]'
check "quiet: only the summary line" '[ "$(wc -l <<<"$out")" -eq 1 ] && [[ "$out" == "w: pushed 1 commit(s)"* ]]'

# Transient `Cannot rebase onto multiple branches` (optivem/claude-skills#473): retried once; a second failure fails.
realgit="$(command -v git)"; mkdir -p "$tmp/gbin"
cat > "$tmp/gbin/git" <<SH
#!/usr/bin/env bash
for a in "\$@"; do
  if [ "\$a" = pull ] && [ -f "$tmp/pullfails" ]; then
    n=\$(cat "$tmp/pullfails"); if [ "\$n" -gt 0 ]; then echo \$((n - 1)) > "$tmp/pullfails"; echo "fatal: Cannot rebase onto multiple branches." >&2; exit 128; fi
  fi
done
exec "$realgit" "\$@"
SH
chmod +x "$tmp/gbin/git"
git commit -q --allow-empty -m retry-1
echo 1 > "$tmp/pullfails"
out="$(PATH="$tmp/gbin:$PATH" OPTIVEM_SYNC_RETRY_WAIT=0 bash "$scripts/sync.sh" "$tmp/w" 2>&1)"; rc=$?
check "transient multiple-branches failure: retried, exit 0" '[ "$rc" -eq 0 ] && [[ "$out" == "w: pushed 1 commit(s)"* ]]'
check "transient failure: the retry used the failure" '[ "$(cat "$tmp/pullfails")" -eq 0 ]'
git commit -q --allow-empty -m retry-2
echo 2 > "$tmp/pullfails"
out="$(PATH="$tmp/gbin:$PATH" OPTIVEM_SYNC_RETRY_WAIT=0 bash "$scripts/sync.sh" "$tmp/w" 2>&1)"; rc=$?
check "failing twice: the pull fails (exit 1)" '[ "$rc" -eq 1 ] && [[ "$out" == *"git pull --rebase failed"* ]]'
rm -f "$tmp/pullfails"

echo "sync: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
