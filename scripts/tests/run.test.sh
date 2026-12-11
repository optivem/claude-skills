#!/usr/bin/env bash
# Tests for scripts/tests/run.sh (optivem/claude-skills#445): in a throwaway repo with fake test files it picks the
# tests for a changed script (by name, by mention, by a `# Covers:` header), runs new untracked tests with
# --changed, runs files side by side, prints each failing file's output and exits 1 on a failure.
# No network. Run: bash scripts/tests/run.test.sh
set -uo pipefail
src="$(cd "$(dirname "$0")" && pwd)/run.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }

r="$tmp/r"; mkdir -p "$r/scripts/tests" "$r/skills/x/foo"; cp "$src" "$r/scripts/tests/run.sh"
printf 'echo a\n' >"$r/scripts/a.sh"; printf 'echo b\n' >"$r/scripts/b.sh"; printf 'x\n' >"$r/skills/x/foo/SKILL.md"
# Each fake test marks that it started, then waits (up to 30s) until all three have started: run one after another
# they time out and fail, so passing proves they ran side by side.
export MEET="$tmp/meet" MEET_SH="$tmp/meet.sh"; mkdir -p "$MEET"
cat >"$MEET_SH" <<'SH'
touch "$MEET/$$"
for _ in $(seq 1 300); do [ "$(ls "$MEET" | wc -l)" -ge 3 ] && exit 0; sleep 0.1; done
exit 1
SH
printf '#!/usr/bin/env bash\n# uses a.sh\n. "$MEET_SH"\n' >"$r/scripts/tests/a.test.sh"
printf '#!/usr/bin/env bash\n. "$MEET_SH"\n' >"$r/scripts/tests/b.test.sh"
printf '#!/usr/bin/env bash\n# Covers: skills/\n. "$MEET_SH"\n' >"$r/scripts/tests/scan.test.sh"
git -C "$r" init -q -b main && git -C "$r" config core.autocrlf false && git -C "$r" add -A && git -C "$r" commit -q -m init
run="$r/scripts/tests/run.sh"

out="$(bash "$run" --list --for scripts/a.sh)"
check "a.sh: its own test only" '[ "$out" = scripts/tests/a.test.sh ]'
out="$(bash "$run" --list --for scripts/b.sh)"
check "b.sh: its test by name" '[ "$out" = scripts/tests/b.test.sh ]'
out="$(bash "$run" --list --for skills/x/foo/SKILL.md)"
check "a skill: the test that covers skills/" '[ "$out" = scripts/tests/scan.test.sh ]'
out="$(bash "$run" --list --for README.md)"
check "nothing selected" '[ "$out" = "no tests for the changed files" ]'

out="$(bash "$run" --list --changed)"
check "clean tree: nothing" '[ "$out" = "no tests for the changed files" ]'
echo 'echo b2' >>"$r/scripts/b.sh"; printf '#!/usr/bin/env bash\nexit 0\n' >"$r/scripts/tests/new.test.sh"
out="$(bash "$run" --list --changed)"
check "--changed: the changed script's test and the new test" '[ "$out" = "$(printf "scripts/tests/b.test.sh\nscripts/tests/new.test.sh")" ]'

out="$(bash "$run" --jobs 4)"; rc=$?
check "side by side: all pass (the three waiting tests met), with a summary" '[ "$rc" -eq 0 ] && grep -q "^4 of 4 test files passed, 0 failed" <<<"$out"'
rm -f "$MEET"/*

printf '#!/usr/bin/env bash\necho broken here\nexit 3\n' >"$r/scripts/tests/bad.test.sh"
out="$(bash "$run" --jobs 5)"; rc=$?
check "a failure: exit 1, its output shown" '[ "$rc" -eq 1 ] && grep -q "^FAIL .*bad.test.sh" <<<"$out" && grep -q "^broken here" <<<"$out" && grep -q "1 failed" <<<"$out"'
out="$(bash "$run" --jobs 0 2>&1)"; rc=$?
check "--jobs 0 refused" '[ "$rc" -eq 2 ]'

rm -f "$r/scripts/tests/bad.test.sh"
# A test that waits on stdin or hangs is stopped with a message, never waits forever (optivem/claude-skills#719).
printf '#!/usr/bin/env bash\nread -r x || echo "stdin is closed"\nexit 0\n' >"$r/scripts/tests/stdin.test.sh"
out="$(bash "$run" --for scripts/tests/stdin.test.sh)"; rc=$?
check "a test reads no stdin" '[ "$rc" -eq 0 ]'
printf '#!/usr/bin/env bash\nsleep 30\n' >"$r/scripts/tests/hang.test.sh"
out="$(RUN_TEST_TIMEOUT=2 bash "$run" --for scripts/tests/hang.test.sh)"; rc=$?
check "a hung test: stopped after RUN_TEST_TIMEOUT, named" '[ "$rc" -eq 1 ] && grep -q "hang.test.sh timed out after 2s" <<<"$out"'
out="$(RUN_TEST_TIMEOUT=x bash "$run" --list 2>&1)"; rc=$?
check "a bad RUN_TEST_TIMEOUT refused" '[ "$rc" -eq 2 ]'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
