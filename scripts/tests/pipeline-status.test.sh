#!/usr/bin/env bash
# Tests for scripts/pipeline-status.sh: every status and conclusion to its marker and word, and --current (the newest
# attempt or run of a workflow, with its link) with a stubbed `gh` on PATH. No network.
# Run: bash scripts/tests/pipeline-status.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH"
pass=0; fail=0; out=""
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n%s\n' "$1" "$out"; fi; }
st() { out="$(bash "$scripts/pipeline-status.sh" "$1" "${2:-}")"; check "${1:-empty} ${2:-}" "[ \"\$out\" = \"$3\" ]"; }

st completed success "🟢 passed"
st completed neutral "🟢 passed (neutral)"
st completed failure "🔴 failed"
st completed timed_out "🔴 failed (timed out)"
st completed startup_failure "🔴 failed (startup failure)"
st completed action_required "🔴 failed (action required)"
st completed cancelled "⚫ cancelled"
st completed skipped "⚫ cancelled (skipped)"
st completed stale "⚫ cancelled (stale)"
st in_progress "" "🟡 in progress"
st queued "" "⚪ queued"
st requested "" "⚪ queued"
st waiting "" "⚪ pending"
st pending "" "⚪ pending"
st completed "" "❓ unknown (completed without a conclusion)"
st completed odd "❓ unknown (unrecognised conclusion odd)"
st odd "" "❓ unknown (unrecognised status odd)"
st "" "" "❓ unknown (no status given)"

cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "$*" >>"$STUB_DIR/calls"
[ -f "$STUB_DIR/runs.json" ] || { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
cat "$STUB_DIR/runs.json"
SH
chmod +x "$tmp/bin/gh"
cur() { out="$(bash "$scripts/pipeline-status.sh" --current o/r "commit stage" "$@")"; rc=$?; }

# Run 2 was created last, but run 1 was re-run after it: the re-run is the current one. The pull request run is left out.
cat > "$STUB_DIR/runs.json" <<'JSON'
[{"status":"completed","conclusion":"failure","url":"u/2","event":"push","createdAt":"2026-12-09T11:00:00Z","startedAt":"2026-12-09T11:00:00Z"},
 {"status":"in_progress","conclusion":"","url":"u/1","event":"push","createdAt":"2026-12-09T10:00:00Z","startedAt":"2026-12-09T12:00:00Z"},
 {"status":"completed","conclusion":"success","url":"u/3","event":"pull_request","createdAt":"2026-12-09T13:00:00Z","startedAt":"2026-12-09T13:00:00Z"}]
JSON
cur --branch main
check "current: the newest attempt with its link" '[ "$rc" -eq 0 ] && [ "$out" = "$(printf "🟡 in progress\tu/1")" ]'
check "current: asks for the workflow and branch" 'grep -q -- "--workflow commit stage --branch main" "$STUB_DIR/calls"'
: >"$STUB_DIR/calls"; cur
check "current: no --branch without it" '! grep -q -- "--branch" "$STUB_DIR/calls"'
echo '[]' >"$STUB_DIR/runs.json"; cur
check "current: no run" '[ "$out" = "$(printf "❓ unknown (no run found)\t-")" ]'
echo 'garbage' >"$STUB_DIR/runs.json"; cur
check "current: unparsable" '[ "$out" = "$(printf "❓ unknown (could not parse the runs)\t-")" ]'
rm -f "$STUB_DIR/runs.json"; cur
check "current: unreadable says why" '[ "$rc" -eq 0 ] && [ "$out" = "$(printf "❓ unknown (could not read the runs: HTTP 502: Bad Gateway)\t-")" ]'

bash "$scripts/pipeline-status.sh" --current o/r >/dev/null 2>&1; rc=$?
check "bad arguments: exit 2" '[ "$rc" -eq 2 ]'

echo "pipeline-status: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
