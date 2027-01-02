#!/usr/bin/env bash
# Tests for scripts/tests/run.sh (optivem/claude-skills#445): in a throwaway repo with fake test files it picks the
# tests for a changed script (by name, by mention, by a `# Covers:` header), runs new untracked tests with
# --changed, runs files side by side, prints each failing file's output and exits 1 on a failure.
# No network. Run: bash scripts/tests/run.test.sh
set -uo pipefail
src="$(cd "$(dirname "$0")" && pwd)/run.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
unset CI GITHUB_ACTIONS  # the cases below say when they run as CI
unset OPTIVEM_TEST_SLOT  # so the runs below take slots, from a folder of their own
export OPTIVEM_LOAD_DIR="$tmp/load" CLAUDE_CODE_SESSION_ID=me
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
# A path with a folder in its pattern (a SKILL.md) prints no grep warning (optivem/claude-skills#942).
printf '#!/usr/bin/env bash\n# reads skills/x/foo/SKILL.md\n' >"$r/scripts/tests/named.test.sh"
out="$(bash "$run" --list --for ./skills/x/foo/SKILL.md 2>&1)"
check "a skill named by a test: both selected, no warning" '[ "$out" = "$(printf "scripts/tests/named.test.sh\nscripts/tests/scan.test.sh")" ]'
rm -f "$r/scripts/tests/named.test.sh"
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

# The suite leaves this clone's origin unchanged (optivem/claude-skills#818): a test that pushes to the origin of the
# clone run.sh runs in fails, and origin keeps its refs; a throwaway repo still pushes to its own remote.
rm -f "$r/scripts/tests/stdin.test.sh" "$r/scripts/tests/hang.test.sh"
git init -q --bare -b main "$tmp/origin.git" && git -C "$r" remote add origin "$tmp/origin.git" && git -C "$r" push -q origin main 2>/dev/null
before="$(git --git-dir="$tmp/origin.git" for-each-ref)"
cat >"$r/scripts/tests/leak.test.sh" <<SH
#!/usr/bin/env bash
git -C "$r" push -q origin main:refs/heads/leak 2>/dev/null && echo "pushed to the clone's origin"
git init -q --bare "$tmp/own.git" && git -C "$r" push -q "$tmp/own.git" main 2>/dev/null || echo "could not push to its own remote"
exit 0
SH
out="$(bash "$run" --for scripts/tests/leak.test.sh)"; rc=$?
check "a test's push to the clone's origin fails, origin unchanged" '[ "$rc" -eq 0 ] && [ "$(git --git-dir="$tmp/origin.git" for-each-ref)" = "$before" ] && ! grep -q "pushed to the clone" <<<"$out"'
check "a test still pushes to its own remote" '! grep -q "could not push to its own remote" <<<"$out" && git --git-dir="$tmp/own.git" rev-parse -q --verify refs/heads/main >/dev/null'

# A test file that says it skipped is never shown as passed (optivem/claude-skills#1012).
rm -f "$r/scripts/tests/leak.test.sh"
printf '#!/usr/bin/env bash\necho "gone: SKIP (no browser): nothing checked"\nexit 0\n' >"$r/scripts/tests/gone.test.sh"
out="$(bash "$run" --for scripts/tests/gone.test.sh)"; rc=$?
check "a skipped file: shown as skipped with its line, counted apart" '[ "$rc" -eq 0 ] && grep -q "^skip .*gone.test.sh: gone: SKIP (no browser)" <<<"$out" && ! grep -q "^pass" <<<"$out" && grep -q "^0 of 1 test files passed, 0 failed, 1 skipped" <<<"$out"'
out="$(CI=true bash "$run" --for scripts/tests/gone.test.sh)"; rc=$?
check "a skipped file in CI: failed" '[ "$rc" -eq 1 ] && grep -q "^FAIL .*gone.test.sh" <<<"$out" && grep -q "gone: SKIP (no browser)" <<<"$out" && grep -q "1 failed" <<<"$out"'
printf '#!/usr/bin/env bash\necho "SKIP: one case here"\necho "x-SKIP skipped SKIP_ALL"\nexit 0\n' >"$r/scripts/tests/gone.test.sh"
out="$(CI=true bash "$run" --for scripts/tests/gone.test.sh)"; rc=$?
check "one skipped case or the word in other output: still passed" '[ "$rc" -eq 0 ] && grep -q "^pass .*gone.test.sh" <<<"$out" && ! grep -q "skipped" <<<"$(tail -n 1 <<<"$out")"'

# The computer's test slots (optivem/claude-skills#1139): a fake 2-CPU computer; each test notes how many run with it.
rm -f "$r"/scripts/tests/*.test.sh; mkdir -p "$tmp/cpu2" "$tmp/now"
printf '#!/usr/bin/env bash\necho 2\n' >"$tmp/cpu2/nproc"; chmod +x "$tmp/cpu2/nproc"
export NOW="$tmp/now" SEEN="$tmp/seen"
for t in one two three; do cat >"$r/scripts/tests/$t.test.sh" <<'SH'
#!/usr/bin/env bash
touch "$NOW/$$"; ls "$NOW" | wc -l >>"$SEEN"; sleep 1; ls "$NOW" | wc -l >>"$SEEN"; rm "$NOW/$$"
SH
done
most() { sort -rn "$SEEN" | head -1 | tr -d ' '; }
both() {  # two run.sh started at the same moment
  : >"$SEEN"
  PATH="$tmp/cpu2:$PATH" bash "$run" --jobs 3 >"$tmp/first" 2>&1 & local a=$!
  PATH="$tmp/cpu2:$PATH" bash "$run" --jobs 3 >"$tmp/second" 2>&1; rc=$?
  wait "$a" || rc=1; out="$(cat "$tmp/first" "$tmp/second")"
}
both
check "two runs at once: never more test jobs than processors, all pass ($(most))" '[ "$rc" -eq 0 ] && [ "$(most)" -le 2 ] && [ "$(grep -c "^3 of 3 test files passed" <<<"$out")" -eq 2 ] && [ -z "$(ls "$tmp/load/slots")" ]'
( exit 0 ) & gone=$!; wait "$gone"
printf '%s\tx\n' "$gone" >"$tmp/load/slots/0"; printf '%s\tx\n' "$gone" >"$tmp/load/slots/1"
out="$(PATH="$tmp/cpu2:$PATH" RUN_TEST_TIMEOUT=30 bash "$run" 2>&1)"; rc=$?
check "the slots of a dead process are taken over" '[ "$rc" -eq 0 ] && [ -z "$(ls "$tmp/load/slots")" ]'
mkdir -p "$tmp/load/runs"; printf 'x\t1\t1\t-\t1\tlowered\n' >"$tmp/load/runs/me"; : >"$SEEN"
out="$(PATH="$tmp/cpu2:$PATH" bash "$run" --jobs 2 2>&1)"
check "the load check's lower job number wins" '[ "$(most)" -eq 1 ] && grep -q "^run.sh: 1 jobs instead of 2" <<<"$out" && grep -q " 1 jobs$" <<<"$out"'
printf 'x\t1\t1\t-\t1\t-\n' >"$tmp/load/runs/me"
out="$(PATH="$tmp/cpu2:$PATH" bash "$run" --jobs 2 2>&1)"
check "a fine computer's job number never lowers --jobs" 'grep -q " 2 jobs$" <<<"$out" && ! grep -q "jobs instead of" <<<"$out"'
rm -f "$tmp/load/runs/me"
printf '%s\tx\n' $$ >"$tmp/load/slots/0"; cp "$tmp/load/slots/0" "$tmp/load/slots/1"; touch -d '3 hours ago' "$tmp/load/slots/"[01]
out="$(PATH="$tmp/cpu2:$PATH" timeout 60 bash "$run" 2>&1)"; rc=$?
check "an old slot is taken over although its process id is in use again" '[ "$rc" -eq 0 ] && [ -z "$(ls "$tmp/load/slots")" ]'
printf '#!/usr/bin/env bash\necho 16\n' >"$tmp/cpu2/nproc"
out="$(PATH="$tmp/cpu2:$PATH" bash "$run" 2>&1)"
check "a user's computer: 4 jobs by default" 'grep -q " 4 jobs$" <<<"$out"'
out="$(PATH="$tmp/cpu2:$PATH" CI=true bash "$run" 2>&1)"
check "CI: one job per processor" 'grep -q " 16 jobs$" <<<"$out"'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
