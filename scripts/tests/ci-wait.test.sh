#!/usr/bin/env bash
# Tests for scripts/ci-wait.sh (optivem/claude-skills#451) with a stub `gh` that serves the runs listed in $RUNS_FILE
# (one JSON array per poll, consumed in order, the last one repeats): pass, fail, timeout, none, bad arguments. No network.
# Run: bash scripts/tests/ci-wait.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
n="$(cat "$RUNS_FILE.n" 2>/dev/null || echo 0)"; total="$(wc -l <"$RUNS_FILE")"
[ "$n" -lt "$total" ] && n=$((n + 1)); echo "$n" >"$RUNS_FILE.n"
sed -n "${n}p" "$RUNS_FILE"
STUB
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" RUNS_FILE="$tmp/runs"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }
run() { rm -f "$RUNS_FILE.n"; printf '%s\n' "$@" >"$RUNS_FILE"; out="$(bash "$scripts/ci-wait.sh" o/r abc123 --interval 1 --grace 2 --timeout 2 2>"$tmp/err")"; rc=$?; }

run '[{"databaseId":1,"status":"completed","conclusion":"success","url":"u1"}]'
check "all green: pass, exit 0" '[ "$out" = pass ] && [ $rc -eq 0 ]'

run '[{"databaseId":1,"status":"queued","conclusion":"","url":"u1"}]' '[{"databaseId":1,"status":"completed","conclusion":"success","url":"u1"}]'
check "waits for a queued run, then pass" '[ "$out" = pass ] && [ $rc -eq 0 ]'

run '[{"databaseId":1,"status":"completed","conclusion":"failure","url":"u1"},{"databaseId":2,"status":"completed","conclusion":"timed_out","url":"u2"},{"databaseId":3,"status":"completed","conclusion":"success","url":"u3"}]'
check "failed runs: fail with their urls, exit 1" '[ "$out" = "fail u1 u2" ] && [ $rc -eq 1 ]'

run '[{"databaseId":1,"status":"completed","conclusion":"skipped","url":"u1"}]'
check "a skipped run is not a failure" '[ "$out" = pass ]'

run '[{"databaseId":1,"status":"in_progress","conclusion":"","url":"u1"}]'
check "a run still open at the timeout: timeout <url>, exit 3" '[ "$out" = "timeout u1" ] && [ $rc -eq 3 ]'

run '[]'
check "no run within the grace: none, exit 4" '[ "$out" = none ] && [ $rc -eq 4 ]'

run '[]' '[{"databaseId":1,"status":"completed","conclusion":"success","url":"u1"}]'
check "a run that appears within the grace is waited for" '[ "$out" = pass ]'

bash "$scripts/ci-wait.sh" o/r >/dev/null 2>&1; rc=$?
check "missing sha: exit 2" '[ $rc -eq 2 ]'
bash "$scripts/ci-wait.sh" o/r abc --timeout 5x >/dev/null 2>&1; rc=$?
check "bad duration: exit 2" '[ $rc -eq 2 ]'

echo "ci-wait.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
