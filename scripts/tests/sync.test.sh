#!/usr/bin/env bash
# Tests for scripts/sync.sh: a branch without an upstream is pushed with upstream set (trunk-based); a release never
# pushes a stuck or not-accepted ticket's commit, and --release --no-push lifts the hold alone (optivem/claude-skills#772).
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
# The pull runs only when origin has something new (optivem/claude-skills#813), so origin moves first.
upstream() { ( cd "$tmp/other" && git pull -q --rebase && git commit -q --allow-empty -m "$1" && git push -q origin main ); }
upstream up-1; git commit -q --allow-empty -m retry-1
echo 1 > "$tmp/pullfails"
out="$(PATH="$tmp/gbin:$PATH" OPTIVEM_SYNC_RETRY_WAIT=0 bash "$scripts/sync.sh" "$tmp/w" 2>&1)"; rc=$?
check "transient multiple-branches failure: retried, exit 0" '[ "$rc" -eq 0 ] && [[ "$out" == "w: pushed 1 commit(s)"* ]]'
check "transient failure: the retry used the failure" '[ "$(cat "$tmp/pullfails")" -eq 0 ]'
upstream up-2; git commit -q --allow-empty -m retry-2
echo 2 > "$tmp/pullfails"
out="$(PATH="$tmp/gbin:$PATH" OPTIVEM_SYNC_RETRY_WAIT=0 bash "$scripts/sync.sh" "$tmp/w" 2>&1)"; rc=$?
check "failing twice: the pull fails (exit 1)" '[ "$rc" -eq 1 ] && [[ "$out" == *"git pull --rebase failed"* ]]'
rm -f "$tmp/pullfails"

# A stuck or not-accepted ticket's commit is never pushed by a release (optivem/claude-skills#772).
git switch -q main; git pull -q --rebase 2>/dev/null; git push -q 2>/dev/null
bash "$scripts/sync.sh" --hold "implement run R" "$tmp/w" >/dev/null 2>&1
git commit -q --allow-empty -m "Good work (o/r#1)"
git commit -q --allow-empty -m "Stuck work (o/r#2)"
out="$(bash "$scripts/sync.sh" --stuck "o/r#2" --who "implement run X" "$tmp/w" 2>&1)"; rc=$?
check "--stuck: another holder is refused (exit 3)" '[ "$rc" -eq 3 ] || { echo "$out"; false; }'
out="$(bash "$scripts/sync.sh" --stuck "o/r#2" --who "implement run R" "$tmp/w" 2>&1)"; rc=$?
check "--stuck: recorded in the hold" '[ "$rc" -eq 0 ] && grep -qx "stuck o/r#2" .git/optivem-push-hold || { echo "$out"; false; }'
bash "$scripts/sync.sh" --hold "implement run R" "$tmp/w" >/dev/null 2>&1
check "--hold again by the same run keeps the stuck line" 'grep -qx "stuck o/r#2" .git/optivem-push-hold'
out="$(bash "$scripts/sync.sh" --release --who "implement run R" "$tmp/w" 2>&1)"; rc=$?
check "release: a stuck ticket's commit refuses (exit 4), names it, nothing pushed, hold kept" '[ "$rc" -eq 4 ] && [[ "$out" == *"Stuck work (o/r#2)"* ]] && [[ "$out" != *"Good work"* ]] && [ "$(git rev-list --count @{u}..HEAD)" -eq 2 ] && [ -e .git/optivem-push-hold ] || { echo "$out"; false; }'
git reset -q --hard HEAD~1
git commit -q --allow-empty -m "Unreviewed work (o/r#3)"
git commit -q --allow-empty -m "More (o/r#10)"
out="$(bash "$scripts/sync.sh" --release --who "implement run R" --accepted "o/r#1 o/r#1" "$tmp/w" 2>&1)"; rc=$?
check "release --accepted: a commit naming no accepted ref refuses (exit 4), #10 is not #1" '[ "$rc" -eq 4 ] && [[ "$out" == *"Unreviewed work (o/r#3)"* ]] && [[ "$out" == *"More (o/r#10)"* ]] && [ "$(git rev-list --count @{u}..HEAD)" -eq 3 ] || { echo "$out"; false; }'
out="$(bash "$scripts/sync.sh" --release --who "implement run R" --no-push "$tmp/w" 2>&1)"; rc=$?
check "release --no-push: hold lifted, nothing pushed" '[ "$rc" -eq 0 ] && [ ! -e .git/optivem-push-hold ] && [ "$(git rev-list --count @{u}..HEAD)" -eq 3 ] && [[ "$out" == *"3 unpushed commit(s) stay local"* ]] || { echo "$out"; false; }'
git reset -q --hard HEAD~2
# --accepted takes commas as well as spaces, and an entry that is not owner/repo#N is a usage error (optivem/claude-skills#875).
git commit -q --allow-empty -m "Second (o/r#4)"
bash "$scripts/sync.sh" --hold "implement run R" "$tmp/w" >/dev/null 2>&1
out="$(bash "$scripts/sync.sh" --release --who "implement run R" --accepted "o/r#1, junk" "$tmp/w" 2>&1)"; rc=$?
check "release --accepted with a malformed entry: usage error (exit 2) naming the format, nothing pushed" '[ "$rc" -eq 2 ] && [[ "$out" == *"owner/repo#N"* ]] && [ "$(git rev-list --count @{u}..HEAD)" -eq 2 ] || { echo "$out"; false; }'
out="$(bash "$scripts/sync.sh" --release --who "implement run R" --accepted "o/r#1,o/r#4" "$tmp/w" 2>&1)"; rc=$?
check "release --accepted comma-separated: both accepted commits push" '[ "$rc" -eq 0 ] && [ "$(git rev-list --count @{u}..HEAD)" -eq 0 ] || { echo "$out"; false; }'
git commit -q --allow-empty -m "Good work again (o/r#1)"
bash "$scripts/sync.sh" --hold "implement run R" "$tmp/w" >/dev/null 2>&1
out="$(bash "$scripts/sync.sh" --release --who "implement run R" --accepted "o/r#1" "$tmp/w" 2>&1)"; rc=$?
check "release --accepted: only accepted commits push" '[ "$rc" -eq 0 ] && [ "$(git rev-list --count @{u}..HEAD)" -eq 0 ] && [ ! -e .git/optivem-push-hold ] || { echo "$out"; false; }'
out="$(bash "$scripts/sync.sh" --no-push "$tmp/w" 2>&1)"; rc=$?
check "--no-push without --release is a usage error" '[ "$rc" -eq 2 ]'

echo "sync: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
