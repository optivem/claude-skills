#!/usr/bin/env bash
# Tests for scripts/sync.sh, the push hold: a release runs the clone's sync, never pushes a stuck or not-accepted ticket's
# commit, and --release --no-push lifts the hold alone (optivem/claude-skills#772, #896).
# Local bare repo as origin, gh is a stub, no network. Run: bash scripts/tests/sync.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; mkdir -p "$HOME"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
. "$scripts/tests/gh-optivem-stub.sh"; gh_optivem_stub "$tmp/bin"; export PATH="$tmp/bin:$PATH"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }

git init -q --bare -b main "$tmp/origin.git"
git clone -q "$tmp/origin.git" "$tmp/w" 2>/dev/null
cd "$tmp/w" || exit 1
git commit -q --allow-empty -m init && git push -q -u origin main

# The pull and push are gh optivem sync's (optivem/claude-skills#896): without a hold flag this script does nothing.
for args in "" "--all" "--autostash"; do
  # shellcheck disable=SC2086
  out="$(bash "$scripts/sync.sh" $args "$tmp/w" 2>&1)"; rc=$?
  check "sync.sh ${args:-with no flag} is a usage error" '[ "$rc" -eq 2 ]'
done

# A stuck or not-accepted ticket's commit is never pushed by a release (optivem/claude-skills#772).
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
# Stuck-ticket commits and the others are named apart, each with what to do (optivem/claude-skills#1002).
git commit -q --allow-empty -m "Another session's fix"
out="$(bash "$scripts/sync.sh" --release --who "implement run R" --accepted "o/r#1" "$tmp/w" 2>&1)"; rc=$?
stuckline="$(grep "stuck ticket's" <<<"$out")"; otherline="$(grep "another session" <<<"$out")"
check "release: a stuck ticket's commit on its own line, with drop-commit" '[ "$rc" -eq 4 ] && [[ "$stuckline" == *"Stuck work (o/r#2)"* ]] && [[ "$stuckline" != *"Another session"* ]] && [[ "$stuckline" == *"drop-commit"* ]] || { echo "$out"; false; }'
check "release: another session's commit on its own line, never to be dropped" '[[ "$otherline" == *"fix"* ]] && [[ "$otherline" != *"Stuck work"* ]] && [[ "$otherline" == *"never drop"* ]] || { echo "$out"; false; }'
git reset -q --hard HEAD~2
git commit -q --allow-empty -m "Docs rows (o/r#1, o/r#2)"
git commit -q --allow-empty -m "Release notes (o/r#1)" -m "Leaves o/r#2 out"
out="$(bash "$scripts/sync.sh" --release --who "implement run R" --accepted "o/r#1" "$tmp/w" 2>&1)"; rc=$?
stuckline="$(grep "stuck ticket's" <<<"$out")"; multiline="$(grep "together with other tickets" <<<"$out")"
check "release: a commit of several tickets has its own advice, never to be reverted or dropped" '[ "$rc" -eq 4 ] && [[ "$multiline" == *"Docs rows"* ]] && [[ "$multiline" == *"Never revert or drop"* ]] && [[ "$stuckline" != *"Docs rows"* ]] || { echo "$out"; false; }'
check "release: a body-only mention of a stuck ref is not a stuck commit" '[[ "$out" != *"Release notes"* ]] || { echo "$out"; false; }'
git reset -q --hard HEAD~2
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


# Accepted means the subject names accepted refs and no others (optivem/claude-skills#1069).
bash "$scripts/sync.sh" --hold "implement run R" "$tmp/w" >/dev/null 2>&1
git commit -q --allow-empty -m "Other work (o/r#9)" -m "Unblocks o/r#1"
git commit -q --allow-empty -m "Mention only" -m "Unblocks o/r#1"
git commit -q --allow-empty -m "Mixed work (o/r#1, o/r#9)"
git commit -q --allow-empty -m "Bump to 1.2.0 (o/r#1, o/r#4)"
out="$(bash "$scripts/sync.sh" --release --who "implement run R" --accepted "o/r#1 o/r#4" "$tmp/w" 2>&1)"; rc=$?
check "release --accepted: a body-only mention refuses" '[ "$rc" -eq 4 ] && [[ "$out" == *"Other work (o/r#9)"* ]] && [[ "$out" == *"Mention only"* ]] && [ "$(git rev-list --count @{u}..HEAD)" -eq 4 ] || { echo "$out"; false; }'
check "release --accepted: a subject with an accepted and a not-accepted ref refuses" '[[ "$out" == *"Mixed work"* ]] || { echo "$out"; false; }'
check "release --accepted: a bump commit of accepted refs is not named" '[[ "$out" != *"Bump to"* ]] || { echo "$out"; false; }'
git reset -q --hard HEAD~4
git commit -q --allow-empty -m "Bump to 1.2.0 (o/r#1, o/r#4)" -m "Leaves o/r#9 out"
out="$(bash "$scripts/sync.sh" --release --who "implement run R" --accepted "o/r#1 o/r#4" "$tmp/w" 2>&1)"; rc=$?
check "release --accepted: a bump commit of accepted refs pushes" '[ "$rc" -eq 0 ] && [ "$(git rev-list --count @{u}..HEAD)" -eq 0 ] || { echo "$out"; false; }'

# A short ref `#N` is a ticket of the commit's own repo (optivem/claude-skills#1169). The clone's origin is a path, so
# gh names the repo: STUB_REPO, empty for a repo that can't be resolved.
mv "$tmp/bin/gh" "$tmp/bin/gh-gho"
cat > "$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
[ "${1:-} ${2:-}" = "repo view" ] || exec "$(dirname "$0")/gh-gho" "$@"
[ -n "${STUB_REPO-o/r}" ] || exit 1
echo "${STUB_REPO-o/r}"
STUB
chmod +x "$tmp/bin/gh"
release() { bash "$scripts/sync.sh" --release --who "implement run R" "$@" "$tmp/w" 2>&1; }
hold() { bash "$scripts/sync.sh" --hold "implement run R" "$tmp/w" >/dev/null 2>&1; }
hold
git commit -q --allow-empty -m "Two tickets (o/r#1, #4)"
out="$(release --accepted "o/r#1 o/r#4")"; rc=$?
check "release --accepted: a short ref of an accepted ticket pushes" '[ "$rc" -eq 0 ] && [ "$(git rev-list --count @{u}..HEAD)" -eq 0 ] || { echo "$out"; false; }'
git reset -q --hard @{u}; hold
git commit -q --allow-empty -m "Short of another (o/r#1, #9)"
git commit -q --allow-empty -m "Other repo, short name (o/r#1, lib#4)"
git commit -q --allow-empty -m "Other repo, full name (o/r#1, o/x#4)"
git commit -q --allow-empty -m "Short alone #9"
out="$(release --accepted "o/r#1 o/r#4")"; rc=$?
check "release --accepted: any not-accepted ticket in a subject still refuses" '[ "$rc" -eq 4 ] && [[ "$out" == *"Short of another"* ]] && [[ "$out" == *"short name"* ]] && [[ "$out" == *"full name"* ]] && [[ "$out" == *"Short alone"* ]] && [ "$(git rev-list --count @{u}..HEAD)" -eq 4 ] || { echo "$out"; false; }'
git reset -q --hard @{u}
bash "$scripts/sync.sh" --stuck "o/r#2" --who "implement run R" "$tmp/w" >/dev/null 2>&1
git commit -q --allow-empty -m "Mixed with stuck (o/r#1, #2)"
out="$(release)"; rc=$?
check "release: a stuck ticket named in short form refuses" '[ "$rc" -eq 4 ] && [[ "$out" == *"together with other tickets"* ]] && [ "$(git rev-list --count @{u}..HEAD)" -eq 1 ] || { echo "$out"; false; }'
out="$(STUB_REPO='' release)"; rc=$?
check "release: a short ref with an unknown repo fails, hold kept, nothing pushed" '[ "$rc" -eq 1 ] && [[ "$out" == *"short ref #2"* ]] && [ -e .git/optivem-push-hold ] && [ "$(git rev-list --count @{u}..HEAD)" -eq 1 ] || { echo "$out"; false; }'
git reset -q --hard @{u}; rm -f .git/optivem-push-hold

# The release integrates through the clone's sync (optivem/claude-skills#896).
hold() { bash "$scripts/sync.sh" --hold "implement run R" "$tmp/w" >/dev/null 2>&1; }
git commit -q --allow-empty -m "Later (o/r#5)"; hold
out="$(STUB_GHO_VERSION=v1.15.1 bash "$scripts/sync.sh" --release "$tmp/w" 2>&1)"; rc=$?
check "release with a too old gh-optivem: exit 1 with the upgrade command, the hold kept" '[ "$rc" -eq 1 ] && [[ "$out" == *"gh extension upgrade optivem"* ]] && [ -e .git/optivem-push-hold ] && [ "$(git rev-list --count @{u}..HEAD)" -eq 1 ] || { echo "$out"; false; }'
for c in 6 7 1; do
  hold; out="$(STUB_SYNC_RC=$c STUB_SYNC_LINE="Not synced: $c" bash "$scripts/sync.sh" --release "$tmp/w" 2>/dev/null)"; rc=$?
  check "release: the sync's exit $c and line pass through" '[ "$rc" -eq "$c" ] && [ "$out" = "w: Not synced: $c" ] || { echo "$out"; false; }'
done
mkdir -p .claude; echo '{"syncCommand": "touch ../custom-ran; exit 4"}' > .claude/optivem.json; hold
out="$(bash "$scripts/sync.sh" --release "$tmp/w" 2>&1)"; rc=$?
check "release: a set syncCommand wins; its other exit codes are 1, never a refused release's 4" '[ "$rc" -eq 1 ] && [ -e "$tmp/custom-ran" ] || { echo "$rc $out"; false; }'

echo "sync: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
