#!/usr/bin/env bash
# Tests for scripts/run-report.sh with a stubbed `gh` (on PATH): a running run's header (link, commit and its ticket
# refs, start, last activity, elapsed) and its job table grouped by status, the tokens of the implement run behind
# the commit, a green run, and a red run that shows only its failed jobs. No network.
# Run: bash scripts/tests/run-report.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; mkdir -p "$HOME"
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n%s\n' "$1" "$out"; fi; }

cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
path="" filter=""
while [ $# -gt 0 ]; do
  case "$1" in
    --jq) filter="$2"; shift 2 ;;
    -X|-f|-F|-H) shift 2 ;;
    api|--paginate) shift ;;
    *) [ -n "$path" ] || path="$1"; shift ;;
  esac
done
case "$path" in
  repos/*/actions/runs/*/jobs*) f="$STUB_DIR/jobs.json" ;;
  repos/*/actions/runs/*/logs) exit 1 ;;
  repos/*/actions/runs/*) f="$STUB_DIR/run.json" ;;
  search/issues) f="$STUB_DIR/search.json" ;;
  *) echo "gh stub: unexpected $path" >&2; exit 1 ;;
esac
[ -f "$f" ] || exit 1
if [ -n "$filter" ]; then jq -r "$filter" "$f"; else cat "$f"; fi
SH
chmod +x "$tmp/bin/gh"

cat > "$STUB_DIR/run.json" <<'JSON'
{"id": 48, "html_url": "https://github.com/o/r/actions/runs/48", "status": "in_progress", "conclusion": null,
 "head_sha": "9a99830aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "head_commit": {"message": "Grant packages: read (o/r#92, other/x#5)"},
 "run_started_at": "2026-12-09T14:23:00Z", "created_at": "2026-12-09T14:22:00Z", "updated_at": "2026-12-09T15:00:00Z"}
JSON
cat > "$STUB_DIR/jobs.json" <<'JSON'
{"jobs": [
 {"name": "check", "status": "completed", "conclusion": "success", "started_at": "2026-12-09T14:23:10Z", "completed_at": "2026-12-09T14:30:00Z"},
 {"name": "commit: backend", "status": "completed", "conclusion": "success", "started_at": "2026-12-09T14:30:00Z", "completed_at": "2026-12-09T14:40:00Z"},
 {"name": "commit: monolith", "status": "in_progress", "conclusion": null, "started_at": "2026-12-09T14:44:00Z", "completed_at": null},
 {"name": "local: all", "status": "in_progress", "conclusion": null, "started_at": "2026-12-09T15:48:00Z", "completed_at": null},
 {"name": "release", "status": "queued", "conclusion": null, "started_at": null, "completed_at": null}
]}
JSON
cat > "$STUB_DIR/search.json" <<'JSON'
{"items": [{"number": 40, "body": "3 of 3 (100%) done\n\n| lane | ref | title | model | est | status | elapsed | tokens | sha |\n|---|---|---|---|---|---|---|---|---|\n| a | o/r#92 | Fix | sonnet | 10m | done | 12m | 51234 | 9a99830 |\n"}]}
JSON

out="$(bash "$scripts/run-report.sh" o/r 48 --tracking o/hq)"; rc=$?
check "running: exit 0" '[ "$rc" -eq 0 ]'
check "running: link and state" '[[ "$out" == *"Run 48 (https://github.com/o/r/actions/runs/48): 🟡 in progress."* ]]'
check "running: commit and refs" '[[ "$out" == *"It tests commit 9a99830 (o/r#92, other/x#5)."* ]]'
check "running: times and elapsed" '[[ "$out" == *"Started 14:23Z, last activity 15:48Z, 1h25m elapsed"* ]]'
check "running: tokens from the tracking issue" '[[ "$out" == *"; 51234 tokens of Claude work (o/hq#40)."* ]]'
check "running: success group" 'grep -qxF "| check, commit: backend | 🟢 passed |" <<<"$out"'
check "running: in-progress group with its start window" 'grep -qxF "| commit: monolith, local: all | 🟡 in progress (started 14:44Z–15:48Z) |" <<<"$out"'
check "running: queued group" 'grep -qxF "| release | ⚪ queued |" <<<"$out"'

# Green, no implement run behind it: no token figure.
jq '.status = "completed" | .conclusion = "success" | .updated_at = "2026-12-09T16:00:00Z"' "$STUB_DIR/run.json" > "$STUB_DIR/r" && mv "$STUB_DIR/r" "$STUB_DIR/run.json"
jq '.jobs |= map(.status = "completed" | .conclusion = "success" | .started_at //= "2026-12-09T15:50:00Z" | .completed_at = "2026-12-09T15:59:00Z")' "$STUB_DIR/jobs.json" > "$STUB_DIR/j" && mv "$STUB_DIR/j" "$STUB_DIR/jobs.json"
echo '{"items": []}' > "$STUB_DIR/search.json"
out="$(bash "$scripts/run-report.sh" o/r 48 --tracking o/hq)"
check "green: finished" '[[ "$out" == *"): 🟢 passed."* ]] && [[ "$out" == *"ended 16:00Z, 1h37m elapsed."* ]]'
check "green: no tokens" '[[ "$out" != *tokens* ]]'
check "green: one success row" '[ "$(grep -c "🟢 passed |" <<<"$out")" -eq 1 ] && [[ "$out" == *"… (5 jobs)"* ]]'

# Red: only the failed jobs, no table.
jq '.conclusion = "failure"' "$STUB_DIR/run.json" > "$STUB_DIR/r" && mv "$STUB_DIR/r" "$STUB_DIR/run.json"
jq '.jobs[2].conclusion = "failure"' "$STUB_DIR/jobs.json" > "$STUB_DIR/j" && mv "$STUB_DIR/j" "$STUB_DIR/jobs.json"
out="$(bash "$scripts/run-report.sh" o/r 48 --no-tokens)"
check "red: failed job line" 'grep -qxF "🔴 failed: commit: monolith" <<<"$out"'
check "red: no table" '[[ "$out" != *"| Job |"* ]]'

# The other states a job or run can be in: same words, and an unrecognised one is unknown.
jq '.status = "completed" | .conclusion = "cancelled"' "$STUB_DIR/run.json" > "$STUB_DIR/r" && mv "$STUB_DIR/r" "$STUB_DIR/run.json"
jq '.jobs[1].conclusion = "skipped" | .jobs[3].status = "waiting" | .jobs[3].conclusion = null | .jobs[4].conclusion = "odd"' "$STUB_DIR/jobs.json" > "$STUB_DIR/j" && mv "$STUB_DIR/j" "$STUB_DIR/jobs.json"
out="$(bash "$scripts/run-report.sh" o/r 48 --no-tokens)"
check "cancelled: header" '[[ "$out" == *"): ⚫ cancelled."* ]]'
check "cancelled: skipped job" 'grep -qxF "| commit: backend | ⚫ cancelled (skipped) |" <<<"$out"'
check "cancelled: pending job" 'grep -qxF "| local: all | ⚪ pending |" <<<"$out"'
check "cancelled: unknown job" 'grep -qxF "| release | ❓ unknown (unrecognised conclusion odd) |" <<<"$out"'

jq '.conclusion = "startup_failure"' "$STUB_DIR/run.json" > "$STUB_DIR/r" && mv "$STUB_DIR/r" "$STUB_DIR/run.json"
echo '{"jobs": []}' > "$STUB_DIR/jobs.json"
out="$(bash "$scripts/run-report.sh" o/r 48 --no-tokens)"
check "startup failure with no job still says failed" '[[ "$out" == *"🔴 failed (startup failure): no failed job"* ]]'

bash "$scripts/run-report.sh" o/r >/dev/null 2>&1; rc=$?
check "bad arguments: exit 2" '[ "$rc" -eq 2 ]'
rm -f "$STUB_DIR/run.json"
bash "$scripts/run-report.sh" o/r 48 >/dev/null 2>&1; rc=$?
check "unreadable run: exit 1" '[ "$rc" -eq 1 ]'

echo "run-report: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
