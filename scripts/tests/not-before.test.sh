#!/usr/bin/env bash
# Tests for not-before.sh (optivem/claude-skills#209) with `gh` stubbed: the `Not before: <version>` marker read
# from a body on stdin; the released version from the latest release, else the highest semver tag, else the
# clone's version file; semver order (pre-release below its release, 1.10 above 1.9); another repo's version
# (`Not before: x/y 1.7.0` or two arguments, optivem/claude-skills#595); --wait (optivem/claude-skills#829): released
# at once, released on a later read, a failed release-stage run and no RC after acceptance stop it, never a workflow
# started. No network.
# Run: bash scripts/tests/not-before.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export PATH="$tmp/bin:$PATH"; mkdir -p "$tmp/bin" "$tmp/clone"
git -C "$tmp/clone" init -q && git -C "$tmp/clone" remote add origin https://github.com/o/r.git

# gh stub: $STUB_RELEASE is the latest release's tag (empty: 404), $STUB_TAGS the tags (one per line),
# $STUB_UNATTACHED=1 answers like a cloud session the repo isn't attached to; $STUB_RELEASES the releases list and
# $STUB_RUNS the workflow runs (JSON arrays); a file $STUB_DIR/released makes x/y's latest release its content. Every
# call is logged to $STUB_DIR/calls. A path holding $STUB_FAIL answers with the stderr line $STUB_ERR and exit code
# $STUB_CODE (default 1; 124: a timed-out call), only the first $STUB_TIMES calls when that is set.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/calls"
[ ! -f "$STUB_DIR/released" ] || STUB_OTHER_RELEASE="$(cat "$STUB_DIR/released")"
if [ "${STUB_UNATTACHED:-}" = 1 ]; then echo "access to this repository is not enabled for this session" >&2; exit 1; fi
filter=""; path=""
while [ $# -gt 0 ]; do case "$1" in --jq) filter="$2"; shift 2 ;; repos/*) path="$1"; shift ;; *) shift ;; esac; done
if [ -n "${STUB_FAIL:-}" ] && [[ "$path" == *"$STUB_FAIL"* ]]; then
  echo x >> "$STUB_DIR/failed"
  if [ -z "${STUB_TIMES:-}" ] || [ "$(grep -c x "$STUB_DIR/failed")" -le "$STUB_TIMES" ]; then
    echo "${STUB_ERR:-}" >&2; exit "${STUB_CODE:-1}"
  fi
fi
case "$path" in
  repos/o/r/releases/latest)
    [ -n "${STUB_RELEASE:-}" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    jq -nr --arg t "$STUB_RELEASE" '{tag_name: $t}' | jq -r "$filter" ;;
  repos/x/y/releases/latest)
    [ -n "${STUB_OTHER_RELEASE:-}" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    jq -nr --arg t "$STUB_OTHER_RELEASE" '{tag_name: $t}' | jq -r "$filter" ;;
  "repos/x/y/tags?per_page=100") echo "" | jq -r 'empty' ;;
  "repos/x/y/releases?per_page=50") printf '%s' "${STUB_RELEASES:-[]}" | jq -r "$filter" ;;
  "repos/x/y/actions/runs?per_page=50") printf '{"workflow_runs":%s}' "${STUB_RUNS:-[]}" | jq -r "$filter" ;;
  "repos/o/r/tags?per_page=100")
    printf '%s\n' "${STUB_TAGS:-}" | jq -R 'select(length > 0) | {name: .}' | jq -s . | jq -r "$filter" ;;
  *) echo "gh stub: unexpected path: $path" >&2; exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR"

ok() {  # $1 description, $2 condition result
  if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; fi
}
run() { out="$(bash "$scripts/not-before.sh" -C "$tmp/clone" "$@" 2>"$tmp/err")"; rc=$?; }
body() { out="$(printf '%s\n' "$1" | bash "$scripts/not-before.sh" -C "$tmp/clone" 2>"$tmp/err")"; rc=$?; }

export STUB_RELEASE=v2.1.1 STUB_TAGS=""
body $'## Why\nNo marker here.'
ok "no marker: exit 0, no output (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ -z "$out" ]; echo $?)"
body $'## Why\nAfter the next major.\n\nNot before: 3.0.0'
ok "marker above the release: waiting, exit 1 (got $rc: $out)" "$([ "$rc" -eq 1 ] && [ "$out" = 'waiting on release 3.0.0 (latest 2.1.1)' ]; echo $?)"
body $'- **Not before:** `v2.1.0`'
ok "bold, list and v prefix; already released: exit 0 (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$out" = 'released 2.1.0 (latest 2.1.1)' ]; echo $?)"
run 2.1.1
ok "argument equal to the release: released (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$out" = 'released 2.1.1 (latest 2.1.1)' ]; echo $?)"
run nonsense
ok "bad version: exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"

export STUB_RELEASE="" STUB_TAGS=$'v1.9.0\nv1.10.0\nnightly\nv1.10.0-rc1'
run 1.10.0
ok "no release: highest semver tag, 1.10 above 1.9 (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$out" = 'released 1.10.0 (latest 1.10.0)' ]; echo $?)"
export STUB_TAGS=$'v2.0.0-rc1'
run 2.0.0
ok "a pre-release is below its release (got $rc: $out)" "$([ "$rc" -eq 1 ] && [ "$out" = 'waiting on release 2.0.0 (latest 2.0.0-rc1)' ]; echo $?)"

export STUB_TAGS=""
mkdir -p "$tmp/clone/.claude-plugin" && echo '{"name":"x","version":"2.1.1"}' > "$tmp/clone/.claude-plugin/plugin.json"
run 2.2.0
ok "no release or tag: the version file (got $rc: $out)" "$([ "$rc" -eq 1 ] && [ "$out" = 'waiting on release 2.2.0 (latest 2.1.1)' ]; echo $?)"
rm -rf "$tmp/clone/.claude-plugin"
run 0.1.0
ok "no version anywhere: waiting, latest none (got $rc: $out)" "$([ "$rc" -eq 1 ] && [ "$out" = 'waiting on release 0.1.0 (latest none)' ]; echo $?)"

# Another repo's version (optivem/claude-skills#595): its releases, never the clone's, and never the clone's version file.
export STUB_RELEASE=multitier-dotnet-v1.0.244 STUB_OTHER_RELEASE=v1.7.2
body $'## Why\nNeeds the new CLI.\n\nNot before: x/y 1.7.0'
ok "repo form in the body: that repo's release (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$out" = 'released 1.7.0 (latest 1.7.2)' ]; echo $?)"
body $'- **Not before:** `x/y v1.8.0`'
ok "repo form, bold and backticks: waiting on that repo (got $rc: $out)" "$([ "$rc" -eq 1 ] && [ "$out" = 'waiting on release 1.8.0 (latest 1.7.2)' ]; echo $?)"
run x/y 1.7.2
ok "repo argument: that repo's release (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$out" = 'released 1.7.2 (latest 1.7.2)' ]; echo $?)"
mkdir -p "$tmp/clone/.claude-plugin" && echo '{"name":"x","version":"9.0.0"}' > "$tmp/clone/.claude-plugin/plugin.json"
STUB_OTHER_RELEASE="" run x/y 1.0.0
ok "another repo without a release: the clone's version file is not read (got $rc: $out)" "$([ "$rc" -eq 1 ] && [ "$out" = 'waiting on release 1.0.0 (latest none)' ]; echo $?)"
rm -rf "$tmp/clone/.claude-plugin"
run notarepo 1.0.0
ok "bad repo argument: exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"
export STUB_RELEASE=v2.1.1 STUB_OTHER_RELEASE=""

# A prefixed release tag (meta-v1.0.233) is compared by its version; a tag with none fails, never "waiting"
# (optivem/claude-skills#908).
export STUB_OTHER_RELEASE=meta-v1.0.233
run x/y 1.0.233
ok "prefixed release tag: released (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$out" = 'released 1.0.233 (latest 1.0.233)' ]; echo $?)"
body 'Not before: x/y 1.0.234'
ok "prefixed release tag below the wanted version: waiting (got $rc: $out)" "$([ "$rc" -eq 1 ] && [ "$out" = 'waiting on release 1.0.234 (latest 1.0.233)' ]; echo $?)"
STUB_OTHER_RELEASE=multitier-dotnet-v1.0.244-rc.2 run x/y 1.0.244
ok "prefixed pre-release is below its release (got $rc: $out)" "$([ "$rc" -eq 1 ] && [ "$out" = 'waiting on release 1.0.244 (latest 1.0.244-rc.2)' ]; echo $?)"
STUB_OTHER_RELEASE=nightly-build run x/y 1.0.0
ok "unreadable release tag: exit 4 naming the tag, no waiting (got $rc: $out)" "$([ "$rc" -eq 4 ] && [ -z "$out" ] && grep -q "'nightly-build'" "$tmp/err"; echo $?)"
STUB_OTHER_RELEASE=nightly-build run --wait --timeout 0 --interval 1 x/y 1.0.0
ok "wait, unreadable release tag: exit 4 at once (got $rc: $out)" "$([ "$rc" -eq 4 ] && [ -z "$out" ]; echo $?)"
export STUB_OTHER_RELEASE=""

# No GitHub release, only prefixed tags (optivem/claude-skills#932): one component is compared, several are named.
STUB_RELEASE="" STUB_TAGS=$'meta-v1.0.9\nmeta-v1.0.10\nmeta-v1.0.11-rc.1\nnightly-2' run 1.0.10
ok "no release, one prefix: its highest version (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$out" = 'released 1.0.10 (latest 1.0.11-rc.1)' ]; echo $?)"
STUB_RELEASE="" STUB_TAGS=$'meta-v1.0.9\nmeta-1.0.10' run 1.0.11
ok "no release, one prefix with and without v: waiting on it (got $rc: $out)" "$([ "$rc" -eq 1 ] && [ "$out" = 'waiting on release 1.0.11 (latest 1.0.10)' ]; echo $?)"
STUB_RELEASE="" STUB_TAGS=$'api-v1.2.0\nweb-v3.0.0\napi-v1.3.0' run 2.0.0
ok "no release, several prefixes: exit 4 naming each one's highest tag (got $rc: $out)" "$([ "$rc" -eq 4 ] && [ -z "$out" ] && grep -q "'api-v1.3.0'" "$tmp/err" && grep -q "'web-v3.0.0'" "$tmp/err" && ! grep -q "api-v1.2.0" "$tmp/err"; echo $?)"
STUB_RELEASE="" STUB_TAGS=$'v2.0.0\nweb-v3.0.0' run 2.0.0
ok "no release, an unprefixed tag wins as before (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$out" = 'released 2.0.0 (latest 2.0.0)' ]; echo $?)"

STUB_UNATTACHED=1 run 1.0.0
ok "repo not attached: exit 5 with the attach hint (got $rc)" "$([ "$rc" -eq 5 ] && grep -q "attach it to the session" "$tmp/err"; echo $?)"

# --wait (optivem/claude-skills#829). The sleep stand-in publishes the release (when $STUB_DIR/publish holds a tag).
cat > "$tmp/bin/fake-sleep" <<'SH'
#!/usr/bin/env bash
echo "sleep $1" >> "$STUB_DIR/calls"
[ ! -f "$STUB_DIR/publish" ] || cp "$STUB_DIR/publish" "$STUB_DIR/released"
SH
chmod +x "$tmp/bin/fake-sleep"
export OPTIVEM_SLEEP="$tmp/bin/fake-sleep" STUB_OTHER_RELEASE=v1.11.0
rm -f "$STUB_DIR/calls"
run --wait x/y 1.11.0
ok "wait, already released: at once, no sleep (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$out" = 'released 1.11.0 (latest 1.11.0)' ] && ! grep -q '^sleep' "$STUB_DIR/calls"; echo $?)"
export STUB_OTHER_RELEASE=v1.10.0 STUB_RELEASES='[{"tag_name":"v1.11.0-rc.1","prerelease":true,"created_at":"2026-12-16T10:00:00Z"}]'
export STUB_RUNS='[{"name":"gh-acceptance-stage","status":"in_progress","conclusion":null,"created_at":"2026-12-16T09:00:00Z","updated_at":"2026-12-16T09:00:00Z","html_url":"u1"}]'
echo v1.11.0 > "$STUB_DIR/publish"; rm -f "$STUB_DIR/calls"
printf 'Not before: x/y 1.11.0\n' | bash "$scripts/not-before.sh" -C "$tmp/clone" --wait --interval 5 > "$tmp/out" 2>"$tmp/err"; rc=$?; out="$(cat "$tmp/out")"
ok "wait from a body: released on the next read (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$out" = 'released 1.11.0 (latest 1.11.0)' ] && grep -q '^sleep 5$' "$STUB_DIR/calls"; echo $?)"
ok "wait: never starts a workflow" "$(! grep -qE 'workflow run|dispatches|rerun|-X POST|--method POST' "$STUB_DIR/calls"; echo $?)"
rm -f "$STUB_DIR/publish" "$STUB_DIR/released"
export STUB_RUNS='[{"name":"gh-release-stage","status":"completed","conclusion":"failure","created_at":"2026-12-16T11:00:00Z","updated_at":"2026-12-16T11:05:00Z","html_url":"https://github.com/x/y/actions/runs/9"},{"name":"gh-post-release-stage","status":"completed","conclusion":"success","created_at":"2026-12-16T12:00:00Z","updated_at":"2026-12-16T12:00:00Z","html_url":"u3"}]'
run --wait x/y 1.11.0
ok "wait: a failed release-stage run after the RC stops it, naming the run (got $rc)" "$([ "$rc" -eq 3 ] && grep -q 'release-stage run for 1.11.0 failed: https://github.com/x/y/actions/runs/9' "$tmp/err"; echo $?)"
export STUB_RELEASES='[]' STUB_RUNS='[{"name":"gh-acceptance-stage","status":"completed","conclusion":"failure","created_at":"2099-01-01T00:00:00Z","updated_at":"2099-01-01T00:00:00Z","html_url":"u4"}]'
run --wait x/y 1.11.0
ok "wait: no RC once acceptance finished stops it (got $rc)" "$([ "$rc" -eq 3 ] && grep -q 'no RC for 1.11.0' "$tmp/err"; echo $?)"
export STUB_RUNS='[{"name":"gh-acceptance-stage","status":"queued","conclusion":null,"created_at":"2099-01-01T00:00:00Z","updated_at":"2099-01-01T00:00:00Z","html_url":"u5"}]'
run --wait --interval 10 --timeout 25 x/y 1.11.0
ok "wait: no RC while acceptance runs keeps waiting, then times out (got $rc: $out)" "$([ "$rc" -eq 1 ] && [ "$out" = 'waiting on release 1.11.0 (latest 1.10.0)' ] && [ "$(grep -c '^sleep' "$STUB_DIR/calls")" -ge 1 ]; echo $?)"
export STUB_OTHER_RELEASE="" STUB_RELEASES="" STUB_RUNS=""

# A date-style marker is compared with the current time (optivem/claude-skills#851).
export NOT_BEFORE_NOW="$(date -u -d '2026-12-18 09:00 UTC' +%s)"
body $'Not before: 2026-12-17 16:00 UTC'
ok "a past date-time: released, exit 0 (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$out" = 'released 2026-12-17 16:00 UTC (now 2026-12-18T09:00:00Z)' ]; echo $?)"
body $'- **Not before:** 2026-12-18'
ok "a date that is today (midnight UTC, passed): released (got $rc: $out)" "$([ "$rc" -eq 0 ] && [[ "$out" == released\ 2026-12-18* ]]; echo $?)"
body $'Not before: 2026-12-19T10:00:00Z'
ok "a future date-time: waiting, exit 1 (got $rc: $out)" "$([ "$rc" -eq 1 ] && [ "$out" = 'waiting until 2026-12-19T10:00:00Z (now 2026-12-18T09:00:00Z)' ]; echo $?)"
body $'Not before: 2026-12-19'
ok "a future date: waiting (got $rc: $out)" "$([ "$rc" -eq 1 ] && [[ "$out" == waiting\ until\ 2026-12-19* ]]; echo $?)"
run 2026-12-17
ok "a date as an argument: released (got $rc: $out)" "$([ "$rc" -eq 0 ] && [[ "$out" == released* ]]; echo $?)"
body $'Not before: 3.0.0'
ok "a version is still compared with the release (got $rc: $out)" "$([ "$rc" -eq 1 ] && [ "$out" = 'waiting on release 3.0.0 (latest 2.1.1)' ]; echo $?)"
unset NOT_BEFORE_NOW

# prework reads the marker through lib.sh's nb_jq: a date or date-time goes through whole, not as the version "2026".
nbv() { (. "$scripts/lib.sh"; jq -r "$nb_jq"'.body | not_before // empty' <<<"$(jq -Rn --arg b "$1" '{body: $b}')") 2>/dev/null; }
ok "nb_jq: a date-time with a zone goes through whole (got $(nbv 'Not before: 2026-12-17 16:00 UTC'))" "$([ "$(nbv 'Not before: 2026-12-17 16:00 UTC')" = '2026-12-17 16:00 UTC' ]; echo $?)"
ok "nb_jq: a date alone" "$([ "$(nbv '- **Not before:** 2026-12-17')" = '2026-12-17' ]; echo $?)"
ok "nb_jq: a version as before" "$([ "$(nbv 'Not before: v2.1.0')" = '2.1.0' ]; echo $?)"
export NOT_BEFORE_NOW="$(date -u -d '2026-12-17 14:30 UTC' +%s)"
body $'Not before: 2026-12-17 16:00 +02:00'
ok "an offset is applied: 16:00+02:00 is 14:00 UTC, passed (got $rc: $out)" "$([ "$rc" -eq 0 ]; echo $?)"
body $'Not before: 2026-12-17 16:00 -02:00'
ok "an offset is applied: 16:00-02:00 is 18:00 UTC, waiting (got $rc: $out)" "$([ "$rc" -eq 1 ]; echo $?)"
body $'Not before: 2026-12-17 16:00 CET'
ok "a zone name it cannot read fails loudly: exit 2 naming it (got $rc: $out $(cat "$tmp/err"))" "$([ "$rc" -eq 2 ] && grep -q "zone 'CET'" "$tmp/err"; echo $?)"
body $'Not before: 2026-12-17 16:00 UTC+1'
ok "an offset after UTC is refused, never dropped: exit 2 naming it (got $rc: $out $(cat "$tmp/err"))" "$([ "$rc" -eq 2 ] && grep -q "zone 'UTC+1'" "$tmp/err"; echo $?)"
unset NOT_BEFORE_NOW

# wait: a prefixed RC (meta-v1.11.0-rc.1) is the version's RC, so a finished acceptance run does not stop the wait.
export STUB_OTHER_RELEASE=meta-v1.10.0 STUB_RELEASES='[{"tag_name":"meta-v1.11.0-rc.1","prerelease":true,"created_at":"2026-12-16T10:00:00Z"}]'
export STUB_RUNS='[{"name":"gh-acceptance-stage","status":"completed","conclusion":"success","created_at":"2026-12-16T09:00:00Z","updated_at":"2999-01-01T00:00:00Z","html_url":"u1"}]'
rm -f "$STUB_DIR/publish" "$STUB_DIR/released"
run --wait --interval 1 --timeout 0 x/y 1.11.0
ok "wait, prefixed RC: still waiting, not stopped (got $rc: $out)" "$([ "$rc" -eq 1 ] && [ "$out" = 'waiting on release 1.11.0 (latest 1.10.0)' ]; echo $?)"

# A lookup that fails is "could not check" (exit 6), never an answer; only a 404 for the latest release goes on to the
# tags and the version file (optivem/claude-skills#1096).
export STUB_RELEASE="" STUB_TAGS="" STUB_OTHER_RELEASE="" OPTIVEM_GH_WAIT=0 OPTIVEM_GH_WAIT_LOG="$tmp/waits.log"
mkdir -p "$tmp/clone/.claude-plugin" && echo '{"name":"x","version":"2.1.1"}' > "$tmp/clone/.claude-plugin/plugin.json"
failed() {  # $1 description, $2 the words the message must hold
  ok "$1: exit 6, no answer, a message naming o/r (got $rc: $out $(cat "$tmp/err"))" \
    "$([ "$rc" -eq 6 ] && [ -z "$out" ] && grep -q 'could not check' "$tmp/err" && grep -q 'o/r' "$tmp/err" && grep -q -- "$2" "$tmp/err"; echo $?)"
}
STUB_FAIL=releases/latest STUB_ERR="gh: Not Found (HTTP 404)" run 2.0.0
ok "a 404 for the latest release goes on to the tags and the version file (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$out" = 'released 2.0.0 (latest 2.1.1)' ]; echo $?)"
rm -f "$STUB_DIR/calls"
STUB_FAIL=releases/latest STUB_ERR="gh: Bad Gateway (HTTP 502)" run 2.0.0
failed "a 5xx on the latest release" 'HTTP 502'
ok "a 5xx: the tags are not read" "$(! grep -q '/tags' "$STUB_DIR/calls"; echo $?)"
STUB_FAIL=releases/latest STUB_CODE=124 OPTIVEM_GH_TIMEOUT=7 run 2.0.0
failed "a timeout" 'timed out after 7s'
STUB_FAIL=releases/latest STUB_ERR="gh: Forbidden (HTTP 403)" run 2.0.0
failed "a 403" 'may read'
STUB_FAIL=releases/latest STUB_ERR="gh: API rate limit exceeded (HTTP 403)" run 2.0.0
failed "a rate limit" 'rate limit to reset'
STUB_FAIL=/tags STUB_ERR="gh: Bad Gateway (HTTP 502)" run 2.0.0
failed "a 5xx on the tags" 'the tags'
STUB_FAIL=/tags STUB_ERR="gh: Not Found (HTTP 404)" run 2.0.0
failed "a 404 on the tags (no such repo, or no access)" 'HTTP 404'
STUB_FAIL=releases/latest STUB_CODE=0 run 2.0.0
failed "an empty answer" 'empty'
echo '{broken' > "$tmp/clone/.claude-plugin/plugin.json"
run 2.0.0
failed "an unreadable version file" 'plugin.json'
rm -rf "$tmp/clone/.claude-plugin"

# --wait: a failed read is repeated at the next interval, and three in a row end the wait.
export STUB_OTHER_RELEASE=v1.11.0
rm -f "$STUB_DIR/calls" "$STUB_DIR/failed"
STUB_FAIL=releases/latest STUB_ERR="gh: Forbidden (HTTP 403)" run --wait --interval 3 --timeout 9 x/y 1.11.0
ok "wait, a lasting 403: exit 6 after three reads (got $rc: $out)" "$([ "$rc" -eq 6 ] && [ -z "$out" ] && [ "$(grep -c '^sleep 3$' "$STUB_DIR/calls")" -eq 2 ] && [ "$(grep -c releases/latest "$STUB_DIR/calls")" -eq 3 ]; echo $?)"
rm -f "$STUB_DIR/calls" "$STUB_DIR/failed"
STUB_TIMES=2 STUB_FAIL=releases/latest STUB_ERR="gh: Bad Gateway (HTTP 502)" run --wait --interval 3 --timeout 9 x/y 1.11.0
ok "wait, two failed reads then an answer: released (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$out" = 'released 1.11.0 (latest 1.11.0)' ]; echo $?)"
rm -f "$STUB_DIR/calls" "$STUB_DIR/failed"
STUB_FAIL=actions/runs STUB_ERR="gh: Forbidden (HTTP 403)" run --wait --interval 3 --timeout 9 x/y 1.12.0
ok "wait, the runs can't be read: exit 6, never waiting on (got $rc: $out)" "$([ "$rc" -eq 6 ] && [ -z "$out" ] && grep -q 'workflow runs' "$tmp/err"; echo $?)"
export STUB_OTHER_RELEASE=""

echo "not-before: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
