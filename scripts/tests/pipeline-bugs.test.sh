#!/usr/bin/env bash
# Tests for scripts/pipeline-bugs.sh with `gh` stubbed on PATH (no network). Run: bash scripts/tests/pipeline-bugs.test.sh
# Covers: skills/issues/implement/pipelines.md
# One list call per repo, only "Pipeline red: " titles, a failed read fails loudly (optivem/claude-skills#525).
# The monitor's latest run: passed, failed and unreadable (optivem/claude-skills#618).
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }

mkdir -p "$tmp/bin"
# gh api <path> --jq <filter>: logs the path, runs the filter over a canned page; repo o/broken fails.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
path=""; jqf=""
while [ $# -gt 0 ]; do case "$1" in api|--paginate) shift ;; --jq) jqf="$2"; shift 2 ;; *) path="$1"; shift ;; esac; done
echo "$path" >> "$STUB_DIR/calls.log"
case "$path" in repos/o/broken/*) echo "HTTP 404: Not Found" >&2; exit 1 ;; esac
# The monitor's runs (optivem/claude-skills#618): o/red's last run failed, o/gone has no readable runs, o/new none yet.
case "$path" in repos/o/gone/actions/*) echo "HTTP 404: Not Found" >&2; exit 1 ;; esac
case "$path" in */actions/workflows/pipeline-bug.yml/runs*)
  case "$path" in
    repos/o/red/*) echo '{"workflow_runs":[{"conclusion":"failure","html_url":"https://github.com/o/red/actions/runs/9"}]}' ;;
    repos/o/new/*) echo '{"workflow_runs":[]}' ;;
    *) echo '{"workflow_runs":[{"conclusion":"success","html_url":"https://github.com/x/actions/runs/1"}]}' ;;
  esac | jq -r "$jqf"; exit ;;
esac
# The default-branch runs for --red (optivem/claude-skills#784): commit-stage red (tracked by #3), qa-stage red
# (untracked, older green run too), lint green after an older red, the watcher red (left out); o/runsbroken can't be read.
case "$path" in repos/o/runsbroken/actions/runs*) echo "HTTP 500" >&2; exit 1 ;; esac
case "$path" in */actions/runs\?*)
  jq -r "$jqf" <<'JSON'
{"workflow_runs":[
 {"workflow_id":1,"name":"commit-stage","path":".github/workflows/commit-stage.yml","conclusion":"failure","created_at":"2026-12-10T00:00:00Z","html_url":"u1"},
 {"workflow_id":2,"name":"QA Stage","path":".github/workflows/qa-stage.yml","conclusion":"failure","created_at":"2026-12-10T00:00:00Z","html_url":"u2"},
 {"workflow_id":2,"name":"QA Stage","path":".github/workflows/qa-stage.yml","conclusion":"success","created_at":"2026-12-01T00:00:00Z","html_url":"u2old"},
 {"workflow_id":3,"name":"lint","path":".github/workflows/lint.yml","conclusion":"success","created_at":"2026-12-10T00:00:00Z","html_url":"u3"},
 {"workflow_id":3,"name":"lint","path":".github/workflows/lint.yml","conclusion":"failure","created_at":"2026-12-01T00:00:00Z","html_url":"u3old"},
 {"workflow_id":4,"name":"Pipeline bug","path":".github/workflows/pipeline-bug.yml","conclusion":"failure","created_at":"2026-12-10T00:00:00Z","html_url":"u4"}]}
JSON
  exit ;;
esac
case "$path" in repos/o/clean/issues*) echo '[]' | jq -r "$jqf"; exit ;; esac
jq -r "$jqf" <<'JSON'
[{"number":3,"title":"Pipeline red: commit-stage"},
 {"number":4,"title":"Flaky login test"},
 {"number":5,"title":"Pipeline red: acceptance-stage","pull_request":{}},
 {"number":7,"title":"Pipeline red: release"}]
JSON
SH
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" STUB_DIR="$tmp"

repo="$tmp/repo"; mkdir -p "$repo"; git -C "$repo" init -q; git -C "$repo" remote add origin https://github.com/o/r.git

out="$(bash "$src/scripts/pipeline-bugs.sh" -C "$repo" 2>&1)"; rc=$?
check "lists only open pipeline Bugs, PRs left out" '[ $rc -eq 0 ] && [ "$out" = "$(printf "o/r#3 Pipeline red: commit-stage\no/r#7 Pipeline red: release")" ]'
check "one list call and one monitor call per repo, P0 open issues" '[ "$(wc -l < "$tmp/calls.log")" -eq 2 ] && grep -q "^repos/o/r/issues?state=open&labels=P0" "$tmp/calls.log" && grep -q "^repos/o/r/actions/workflows/pipeline-bug.yml/runs?branch=main&status=completed" "$tmp/calls.log"'
check "a passing monitor prints no monitor line" '! grep -q "^monitor" <<<"$out"'

: > "$tmp/calls.log"
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/a --repo o/broken --repo o/b 2>&1)"; rc=$?
check "a repo that can't be read fails loudly, the others still list" '[ $rc -eq 1 ] && grep -q "could not list the open issues of o/broken: HTTP 404" <<<"$out" && grep -q "^o/a#3 " <<<"$out" && grep -q "^o/b#7 " <<<"$out"'
check "no scan: only issue list and monitor-run calls, no log download" '! grep -v "/issues?" "$tmp/calls.log" | grep -qv "/actions/workflows/pipeline-bug.yml/runs?"'

# The pipeline-bug monitor (optivem/claude-skills#618): failed and unreadable runs are reported, never green.
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/red 2>&1)"; rc=$?
check "failed monitor: a monitor failed line with the run link, Bugs still listed" '[ $rc -eq 0 ] && grep -qx "monitor o/red failed failure https://github.com/o/red/actions/runs/9" <<<"$out" && grep -q "^o/red#3 " <<<"$out"'
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/gone 2>&1)"; rc=$?
check "unreadable monitor runs: a monitor unreadable line, exit 1" '[ $rc -eq 1 ] && grep -q "^monitor o/gone unreadable could not read the pipeline-bug.yml runs: HTTP 404" <<<"$out"'
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/new 2>&1)"; rc=$?
check "no completed monitor run yet: a monitor unreadable line" 'grep -qx "monitor o/new unreadable no completed pipeline-bug.yml run on main yet" <<<"$out"'

# --red: red default-branch pipelines no open Bug names (the red trunk gate, optivem/claude-skills#784).
: > "$tmp/calls.log"
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/r --red 2>&1)"; rc=$?
check "--red: only the untracked red pipeline, latest run per workflow, watcher left out" '[ $rc -eq 0 ] && [ "$(grep "^red " <<<"$out")" = "$(printf "red o/r untracked QA Stage\tu2")" ] && grep -q "^o/r#3 " <<<"$out"'
check "--red: one runs call per repo on the default branch" '[ "$(grep -c "^repos/o/r/actions/runs?branch=main&status=completed" "$tmp/calls.log")" -eq 1 ]'
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/r 2>&1)"
check "without --red: no runs call, no red line" '! grep -q "^red " <<<"$out"'
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/clean --red --empty-note 2>&1)"; rc=$?
check "--red --empty-note: an untracked red pipeline is something to fix" '[ $rc -eq 0 ] && grep -q "^red o/clean untracked commit-stage" <<<"$out" && ! grep -q "^nothing to fix" <<<"$out"'
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/runsbroken --red 2>&1)"; rc=$?
check "--red: unreadable runs fail loudly, never green" '[ $rc -eq 1 ] && grep -q "could not read the default-branch runs of o/runsbroken: HTTP 500" <<<"$out"'

# implement --pipelines --repo <name> (optivem/claude-skills#695): the Bugs oldest first, or one "nothing to fix" line.
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/r --empty-note 2>&1)"; rc=$?
check "--empty-note with Bugs: only the Bugs, oldest first" '[ $rc -eq 0 ] && [ "$out" = "$(printf "o/r#3 Pipeline red: commit-stage\no/r#7 Pipeline red: release")" ]'
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/clean --empty-note 2>&1)"; rc=$?
check "--empty-note with none: one nothing-to-fix line, exit 0" '[ $rc -eq 0 ] && [ "$out" = "nothing to fix: no open pipeline Bug in o/clean" ]'
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/clean 2>&1)"; rc=$?
check "without --empty-note none prints nothing" '[ $rc -eq 0 ] && [ -z "$out" ]'
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/broken --empty-note 2>&1)"; rc=$?
check "--empty-note never says nothing to fix when a repo was not read" '[ $rc -eq 1 ] && ! grep -q "nothing to fix" <<<"$out"'

out="$(bash "$src/scripts/pipeline-bugs.sh" --bogus 2>&1)"; rc=$?; export rc
check "bad argument exits 2" '[ $rc -eq 2 ]'

echo "pipeline-bugs.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
