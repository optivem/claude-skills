#!/usr/bin/env bash
# Tests for scripts/monitor.sh with `gh`, scope.sh and pipeline-bugs.sh stubbed (no network, no sleeps: the interval is 0).
# Run: bash scripts/tests/monitor.test.sh
# The table, the events, the state file and the exit codes (optivem/claude-skills#971).
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0; out=""; rc=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (exit $rc)"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }

mkdir -p "$tmp/bin" "$tmp/d"
# gh api [-H h] <path>: answers from $D/<repo name>.runs.json, run-<id>.json, jobs-<id>.json; $D/<name>.broken fails.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
# gh run list (pipeline-status.sh --current): cur-branch.json with --branch, else cur-any.json; runlist.broken fails.
if [ "$1" = run ]; then
  echo "$*" >> "$D/calls.log"
  [ ! -f "$D/runlist.broken" ] || { echo "HTTP 503: Unavailable" >&2; exit 1; }
  f="$D/cur-any.json"; case " $* " in *" --branch "*) f="$D/cur-branch.json" ;; esac
  cat "$f" 2>/dev/null || echo '[]'; exit 0
fi
case "$*" in "api rate_limit"*) echo "${LEFT:-5000} 0"; exit 0 ;; esac
path=""; jqf=""
while [ $# -gt 0 ]; do case "$1" in api) shift ;; -H) shift 2 ;; --jq) jqf="$2"; shift 2 ;; *) path="$1"; shift ;; esac; done
echo "$path" >> "$D/calls.log"
name="$(sed -nE 's#^repos/o/([^/?]+).*#\1#p' <<<"$path")"
[ ! -f "$D/$name.broken" ] || { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
case "$path" in
  */actions/runs\?*) cat "$D/$name.runs.json" ;;
  */jobs\?*) id="${path%/jobs*}"; cat "$D/jobs-${id##*/}.json" 2>/dev/null || echo '{"jobs":[]}' ;;
  */actions/runs/*) cat "$D/run-${path##*/}.json" ;;
  *) [ ! -f "$D/$name.nobranch" ] || { echo "HTTP 500: no branch" >&2; exit 1; }; echo main ;;
esac
SH
chmod +x "$tmp/bin/gh"
cat > "$tmp/bin/scope.sh" <<'SH'
printf 'scope scope.json 2 x\no/a /x\n'
echo "missing o/b /y"
SH
cat > "$tmp/bin/bugs.sh" <<'SH'
echo "$*" >> "$D/bugs.log"
cat "$D/bugs.out" 2>/dev/null
exit "$(cat "$D/bugs.rc" 2>/dev/null || echo 0)"
SH
export PATH="$tmp/bin:$PATH" D="$tmp/d" OPTIVEM_SCOPE_SH="$tmp/bin/scope.sh" OPTIVEM_PIPELINE_BUGS_SH="$tmp/bin/bugs.sh"
export OPTIVEM_MONITOR_INTERVAL=0
unset CI GITHUB_ACTIONS OPTIVEM_RUN OPTIVEM_GH_PACE
export OPTIVEM_GH_SLEEP=true OPTIVEM_GH_WAIT_LOG="$tmp/waits.log"

run_json() { # <id> <status> [<conclusion>] [<attempt>] [<name>] [<event>]
  local c=null; [ -z "${3:-}" ] || c="\"$3\""
  printf '{"id":%s,"run_attempt":%s,"status":"%s","conclusion":%s,"event":"%s","name":"%s","html_url":"https://github.com/o/a/actions/runs/%s","run_started_at":"%s"}' \
    "$1" "${4:-1}" "$2" "$c" "${6:-push}" "${5:-CI}" "$1" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
runs() { local IFS=,; printf '{"workflow_runs":[%s]}' "${*:2}" > "$D/$1.runs.json"; }
reset() { rm -f "$D"/* "$tmp/s"; }
m() { out="$(bash "$src/scripts/monitor.sh" "$@" 2>&1)"; rc=$?; }
# --max only stops a watch that should have reported: far above what the checks take, so a busy computer never reaches
# it before the third check (optivem/claude-skills#1132). A watch that reports exits at once, so it costs nothing.
far=120
w() { m watch --repo o/a --state "$tmp/s" --max "$far" "$@"; }

# list
reset
runs a "$(run_json 1 in_progress)" "$(run_json 2 queued "" 1 Deploy)" "$(run_json 3 completed success)" "$(run_json 4 in_progress "" 1 PR pull_request)"
m list --repo o/a
check "list: exit 0, running and queued with links and elapsed" '[ $rc -eq 0 ] && grep -qE "^\| o/a \| CI \| https://github.com/o/a/actions/runs/1 \| 🟡 in progress \| [0-9]+m [0-9]+s \|$" <<<"$out" && grep -q "runs/2 | ⚪ queued | - |" <<<"$out"'
check "list: completed and pull request runs left out, no Next without red" '! grep -qE "runs/3|runs/4|Next:" <<<"$out"'
reset; runs a
m list --repo o/a
check "list: nothing running or red is one line" '[ $rc -eq 0 ] && [ "$out" = "Nothing is running and no pipeline is red in o/a." ]'
printf 'red o/a untracked QA Stage\thttps://github.com/o/a/actions/runs/9\nmonitor o/a failed disabled u\n' > "$D/bugs.out"
m list --repo o/a
check "list: a red pipeline gives its row, the monitor line and Next" 'grep -q "| o/a | QA Stage | https://github.com/o/a/actions/runs/9 | 🔴 failed (no Bug) |" <<<"$out" && grep -q "^monitor o/a failed" <<<"$out" && [ "$(tail -n1 <<<"$out")" = "Next: /optivem:fix-pipelines" ]'
reset; : > "$D/a.broken"; echo 1 > "$D/bugs.rc"
m list --repo o/a
check "list: an unreadable repo is named, exit 1, never green" '[ $rc -eq 1 ] && grep -q "^unreadable o/a: HTTP 502" <<<"$out" && grep -q "not a green result" <<<"$out" && ! grep -q "Nothing is running" <<<"$out"'
reset; runs a; runs b "$(run_json 5 waiting)"
m list --scope-default --repo o/a
check "list: --scope-default adds the scope.json repos, a missing clone too" 'grep -q "| o/b |" <<<"$out" && grep -q -- "--scope-default" "$D/bugs.log"'
reset; runs a; runs b; rm -f "$tmp/waits.log"
LEFT=100 m list --repo o/a --repo o/b
check "list: several repos with a low allowance are paced, once" '[ $rc -eq 0 ] && [ "$(grep -c "allowance low (100 calls left)" "$tmp/waits.log")" = 1 ]'

# watch: job failed once, then finished
reset; runs a "$(run_json 1 in_progress)"
echo '{"jobs":[{"name":"test","conclusion":"failure"},{"name":"lint","conclusion":"success"}]}' > "$D/jobs-1.json"
w
check "watch: a failed job is reported while the run goes on, exit 0" '[ $rc -eq 0 ] && grep -q "^job failed: o/a CI: test (the run goes on)" <<<"$out" && grep -q "Next: /optivem:fix-pipelines" <<<"$out"'
: > "$D/calls.log"
w --max 1
runs a "$(run_json 1 completed failure)"
check "watch: the failed job is not reported again, no jobs call" '! grep -q "job failed" <<<"$out" && ! grep -q "/jobs" "$D/calls.log"'
w
check "watch: resumed from the state file, the finished run is reported, exit 3" '[ $rc -eq 3 ] && grep -q "^finished: o/a CI: 🔴 failed https" <<<"$out" && ! grep -q "job failed" <<<"$out"'
w
check "watch: nothing running stops, nothing repeated" '[ $rc -eq 3 ] && ! grep -q "^finished" <<<"$out" && grep -q "Nothing is running" <<<"$out"'
runs a "$(run_json 1 completed success 2)" "$(run_json 7 completed success 1 New)"
w
check "watch: a rerun and a new run that finished between two calls are reported" 'grep -q "o/a CI: 🟢 passed" <<<"$out" && grep -q "o/a New: 🟢 passed" <<<"$out"'

# watch: a run seeded by list, gone from the list, finished
reset; runs a "$(run_json 1 in_progress)"
m list --repo o/a --state "$tmp/s"
runs a; echo "$(run_json 1 completed success)" > "$D/run-1.json"
w
check "watch: a listed run that finished and left the list is read by id and reported" '[ $rc -eq 3 ] && grep -q "^finished: o/a CI: 🟢 passed" <<<"$out"'

# watch: failed reads
reset; runs a "$(run_json 1 in_progress)"
w --max 1
check "watch: --max reached is exit 4" '[ $rc -eq 4 ]'
: > "$D/a.broken"; : > "$D/calls.log"
w
check "watch: 3 failed checks stop with the repo and why, never finished" '[ $rc -eq 5 ] && grep -q "Could not read o/a 3 checks in a row: HTTP 502" <<<"$out" && ! grep -qE "finished|Nothing is running" <<<"$out" && [ "$(wc -l <"$D/calls.log")" -eq 3 ]'
# one failed read, then fine: not an event
reset; runs a "$(run_json 1 completed success)"; : > "$D/a.broken"
cat > "$tmp/bin/sleep" <<'SH'
#!/usr/bin/env bash
rm -f "$D/a.broken"
SH
chmod +x "$tmp/bin/sleep"
# An interval the clock cannot use up between two checks, so the stubbed sleep (which repairs the repo) always runs.
OPTIVEM_MONITOR_INTERVAL=1000 m watch --repo o/a --state "$tmp/s"
check "watch: a single failed read is not an event and not finished" '[ $rc -eq 3 ] && ! grep -qE "Could not|^finished" <<<"$out" && [ "$(wc -l <"$D/calls.log")" -eq 2 ]'
rm -f "$tmp/bin/sleep"

# --run
reset; run_json 1 in_progress > "$D/run-1.json"
m watch --run https://github.com/o/a/actions/runs/1 --state "$tmp/s" --max 1
run_json 1 completed success > "$D/run-1.json"
m watch --run https://github.com/o/a/actions/runs/1 --state "$tmp/s" --max "$far"
check "--run: only that run is read and reported" '[ $rc -eq 3 ] && grep -q "^finished: o/a CI: 🟢 passed" <<<"$out" && ! grep -q "runs?" "$D/calls.log"'
m list --repo o/a --run 1
check "--run <id>: list shows just that run" '[ $rc -eq 0 ] && grep -q "runs/1 | 🟢 passed" <<<"$out" && [ ! -f "$D/bugs.log" ]'

# list: a red Bug row never shows a status read across branches, and a failed read is never green
green='[{"status":"completed","conclusion":"success","url":"u-feature","event":"push","createdAt":"2026-01-01T00:00:00Z","startedAt":"2026-01-01T00:00:00Z"}]'
reset; runs a; echo "o/a#3 Pipeline red: CI" > "$D/bugs.out"; echo "$green" > "$D/cur-any.json"; : > "$D/a.nobranch"
m list --repo o/a
check "list: a failed default-branch read is unknown, noted, exit 1" '[ $rc -eq 1 ] && grep -q "| CI | - | ❓ unknown (could not read the default branch) (Bug o/a#3)" <<<"$out" && grep -q "^unreadable o/a: could not read the default branch: HTTP 500" <<<"$out" && ! grep -q passed <<<"$out" && ! grep -q "^run list" "$D/calls.log"'
rm "$D/a.nobranch"
m list --repo o/a
check "list: no run on the default branch: the other run is labelled as any ref, never as the status" '[ $rc -eq 0 ] && grep -q "| u-feature | ❓ unknown (no run on main; latest on any ref: 🟢 passed) (Bug o/a#3)" <<<"$out"'
: > "$D/runlist.broken"
m list --repo o/a
check "list: unreadable runs of a Bug row: note and exit 1" '[ $rc -eq 1 ] && grep -q "^unreadable o/a: CI: could not read the runs: HTTP 503" <<<"$out" && grep -q "not a green result" <<<"$out"'

# watch: jobs of a started run that is waiting or queued again
reset; runs a "$(run_json 1 waiting)" "$(run_json 2 queued)"
echo '{"jobs":[{"name":"test","conclusion":"failure"}]}' > "$D/jobs-1.json"
w --max 1
check "watch: a failed job of a waiting run is reported" '[ $rc -eq 0 ] && grep -q "^job failed: o/a CI: test" <<<"$out"'
check "watch: no jobs call for a queued run that has not started" '! grep -q "runs/2/jobs" "$D/calls.log"'
reset; runs a "$(run_json 1 in_progress)"
w --max 1
runs a "$(run_json 1 queued)"; echo '{"jobs":[{"name":"test","conclusion":"failure"}]}' > "$D/jobs-1.json"
w --max 1
check "watch: a run that ran and is queued again has its jobs read" '[ $rc -eq 0 ] && grep -q "^job failed: o/a CI: test" <<<"$out"'

# watch: one unreadable repo is given up alone
reset; runs a "$(run_json 1 in_progress)"; : > "$D/b.broken"
m watch --repo o/a --repo o/b --state "$tmp/s" --max "$far"
check "watch: an unreadable repo is reported as given up while the others go on" '[ $rc -eq 0 ] && grep -q "^Could not read o/b 3 checks in a row: HTTP 502" <<<"$out" && grep -q "not a green result" <<<"$out"'
: > "$D/calls.log"
m watch --repo o/a --repo o/b --state "$tmp/s" --max 1
check "watch: a restart neither repeats it nor reads it again" '[ $rc -eq 4 ] && ! grep -q "o/b" <<<"$out" && ! grep -q "repos/o/b" "$D/calls.log"'
runs a "$(run_json 1 completed success)"
m watch --repo o/a --repo o/b --state "$tmp/s" --max "$far"
check "watch: the others finished: never reported as all green" '[ $rc -eq 5 ] && grep -q "^finished: o/a CI: 🟢 passed" <<<"$out" && grep -q "not a green result.*o/b" <<<"$out"'

# arguments
m watch --repo o/a --state "$tmp/s" --interval 60
check "the test override lets a lower interval through" '[ $rc -ne 2 ]'
OPTIVEM_MONITOR_INTERVAL="" m watch --repo o/a --state "$tmp/s" --interval 60
check "below 120 seconds is refused" '[ $rc -eq 2 ] && grep -q "minimum of 120" <<<"$out"'
m watch --repo o/a
check "watch without --state: exit 2" '[ $rc -eq 2 ]'
OPTIVEM_RUN=script m list --repo o/a
check "a script-started run is refused" '[ $rc -eq 1 ] && grep -q "only on your PC" <<<"$out"'

echo "monitor: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
