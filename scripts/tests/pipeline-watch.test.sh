#!/usr/bin/env bash
# Tests for scripts/pipeline-watch.sh (optivem/claude-skills#694) with `gh` stubbed on PATH (no network): a healthy repo,
# broken watchers (missing, disabled, failed, stale, sonar on but no caller) and an open pipeline Bug; no agent call.
# Run: bash scripts/tests/pipeline-watch.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
ok() { if [ "$1" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $2"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }
has() { grep -qF -- "$1" <<<"$out"; ok $? "has: $1"; }
lacks() { ! grep -qF -- "$1" <<<"$out"; ok $? "lacks: $1"; }
tab=$'\t'

export HOME="$tmp/home"; mkdir -p "$HOME"
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH"
recent="$(date -u -d '1 day ago' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-1d +%Y-%m-%dT%H:%M:%SZ)"
old="$(date -u -d '30 days ago' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-30d +%Y-%m-%dT%H:%M:%SZ)"
export RECENT="$recent" OLD="$old"

# gh api <path> --jq <filter>. o/home: healthy; o/a: sonar on, no sonar-findings.yml; o/b: pipeline-bug disabled;
# o/c: last run failed; o/d: last run 30 days ago; o/e: a green pull request run newer than a red push run; o/f: only
# pull request runs (optivem/claude-skills#918). Issues: only o/home has any (STUB_BUGS=1).
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
path=""; jqf=""
while [ $# -gt 0 ]; do case "$1" in api|--paginate) shift ;; -H) shift 2 ;; --jq) jqf="$2"; shift 2 ;; *) path="$1"; shift ;; esac; done
echo "$path" >> "$STUB_DIR/calls.log"
run() { printf '{"workflow_runs":[{"conclusion":"%s","created_at":"%s","html_url":"https://github.com/%s/actions/runs/1"}]}' "$1" "$2" "$3"; }
pr() { printf '{"event":"%s","conclusion":"success","created_at":"%s","html_url":"https://github.com/o/e/actions/runs/2"}' "$1" "$RECENT"; }
case "$path" in
  repos/o/e/actions/workflows/*/runs*) j="{\"workflow_runs\":[$(pr pull_request),$(pr pull_request_target),{\"event\":\"push\",\"conclusion\":\"failure\",\"created_at\":\"$RECENT\",\"html_url\":\"https://github.com/o/e/actions/runs/1\"}]}" ;;
  repos/o/f/actions/workflows/*/runs*) j="{\"workflow_runs\":[$(pr pull_request),$(pr pull_request_target)]}" ;;
  repos/o/a/actions/workflows/sonar-findings.yml) echo '{"message":"Not Found"}'; echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  repos/o/b/actions/workflows/pipeline-bug.yml) j='{"state":"disabled_manually"}' ;;
  repos/*/actions/workflows/*/runs*)
    r="${path#repos/}"; r="${r%%/actions/*}"
    case "$r" in o/c) j="$(run failure "$RECENT" "$r")" ;; o/d) j="$(run success "$OLD" "$r")" ;; *) j="$(run success "$RECENT" "$r")" ;; esac ;;
  repos/*/actions/workflows/*) j='{"state":"active"}' ;;
  repos/o/home/issues\?*)
    if [ -n "${STUB_BUGS:-}" ]; then j='[{"number":3,"title":"Pipeline red: commit-stage","status":null},
      {"number":4,"title":"Pipeline red: acceptance","status":{"name":"In progress"}},
      {"number":5,"title":"Not a pipeline bug","status":null},{"number":6,"title":"Pipeline red: pr","pull_request":{}}]'
    else j='[]'; fi ;;
  repos/*/issues\?*) j='[]' ;;
  *) echo "gh stub: unexpected path $path" >&2; exit 1 ;;
esac
jq -r "$jqf" <<<"$j"
SH
printf '#!/usr/bin/env bash\necho "claude $*" >> "$STUB_DIR/claude.log"\n' > "$tmp/bin/claude"
chmod +x "$tmp/bin/gh" "$tmp/bin/claude"

# A workspace: o/home holds scope.json; o/a has sonar.enabled on.
ws="$tmp/ws"; mkdir -p "$ws"
for r in home a b c d e f; do git -C "$ws" init -q "$r"; git -C "$ws/$r" remote add origin "https://github.com/o/$r.git"; done
mkdir -p "$ws/a/.claude"; printf '{"sonar": {"enabled": true}}\n' > "$ws/a/.claude/optivem.json"
printf '{"repos": ["home"]}\n' > "$ws/home/scope.json"

# A healthy repo, no Bug: nothing to do.
out="$(bash "$scripts/pipeline-watch.sh" -C "$ws/home" 2>&1)"; rc=$?
ok "$([ "$rc" -eq 1 ]; echo $?)" "healthy: exit 1 nothing to do (got $rc)"
has "ok${tab}o/home${tab}pipeline-bug.yml"; lacks "sonar-findings.yml"
has "verdict${tab}nothing${tab}0${tab}0"

# An open pipeline Bug no run works on: work; one in progress, a non-Bug title and a PR are left out.
out="$(STUB_BUGS=1 bash "$scripts/pipeline-watch.sh" -C "$ws/home" 2>&1)"; rc=$?
ok "$rc" "an unworked Bug: exit 0 work (got $rc)"
has "bug${tab}o/home#3${tab}Pipeline red: commit-stage"
lacks "o/home#4"; lacks "o/home#5"; lacks "o/home#6"
has "verdict${tab}work${tab}0${tab}1"

# Broken watchers: each a failure naming the repo and the fix, never "nothing to do"; the Bug is still listed.
printf '{"repos": ["home", "a", "b", "c", "d"]}\n' > "$ws/home/scope.json"
out="$(STUB_BUGS=1 bash "$scripts/pipeline-watch.sh" -C "$ws/home" 2>&1)"; rc=$?
ok "$([ "$rc" -eq 3 ]; echo $?)" "broken watchers: exit 3 (got $rc)"
has "ok${tab}o/a${tab}pipeline-bug.yml"
has "fail${tab}o/a${tab}sonar-findings.yml${tab}missing: no .github/workflows/sonar-findings.yml on the default branch; fix: /optivem:setup sonar-caller adds it"
has "fail${tab}o/b${tab}pipeline-bug.yml${tab}not enabled (disabled_manually); fix: gh workflow enable pipeline-bug.yml -R o/b"
has "fail${tab}o/c${tab}pipeline-bug.yml${tab}last run failure (https://github.com/o/c/actions/runs/1); fix:"
has "fail${tab}o/d${tab}pipeline-bug.yml${tab}stale: last run $old, over 7 days ago"
has "bug${tab}o/home#3"
has "verdict${tab}failure${tab}4${tab}1"
lacks "nothing"
# --max-age-days widens the window: o/d is no longer stale.
out="$(bash "$scripts/pipeline-watch.sh" -C "$ws/home" --max-age-days 60 2>&1)"
has "ok${tab}o/d${tab}pipeline-bug.yml"

# A pull request run says nothing about the trunk (optivem/claude-skills#918): a green one newer than a red push run
# does not hide it, and only pull request runs is unknown, never green.
printf '{"repos": ["home", "e", "f"]}\n' > "$ws/home/scope.json"
out="$(bash "$scripts/pipeline-watch.sh" -C "$ws/home" 2>&1)"; rc=$?
ok "$([ "$rc" -eq 3 ]; echo $?)" "pull request runs: exit 3 (got $rc)"
has "fail${tab}o/e${tab}pipeline-bug.yml${tab}last run failure (https://github.com/o/e/actions/runs/1); fix:"
has "fail${tab}o/f${tab}pipeline-bug.yml${tab}state unknown: its last 2 completed runs are all pull request runs"
lacks "ok${tab}o/e"; lacks "ok${tab}o/f"

# A scope.json repo with no clone is a failure, never left out silently.
printf '{"repos": ["home", "gone"]}\n' > "$ws/home/scope.json"
out="$(bash "$scripts/pipeline-watch.sh" -C "$ws/home" 2>&1)"; rc=$?
ok "$([ "$rc" -eq 3 ]; echo $?)" "a scope.json repo with no clone: exit 3 (got $rc)"
has "fail${tab}gone${tab}-${tab}listed in scope.json but not cloned"
# A scope that can't be resolved is a failure too.
out="$(bash "$scripts/pipeline-watch.sh" -C "$ws/home" --repo nope 2>&1)"; rc=$?
ok "$([ "$rc" -eq 3 ]; echo $?)" "unknown repo: exit 3 (got $rc)"; has "verdict${tab}failure"

# No agent call, ever.
ok "$([ ! -e "$STUB_DIR/claude.log" ]; echo $?)" "no claude call"
bash "$scripts/pipeline-watch.sh" --bogus 2>/dev/null; ok "$([ $? -eq 2 ]; echo $?)" "bad argument exits 2"

echo "pipeline-watch.test.sh: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
