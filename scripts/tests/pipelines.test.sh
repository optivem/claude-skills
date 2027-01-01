#!/usr/bin/env bash
# Tests for scripts/pipelines.sh (optivem/claude-skills#901) with `gh` stubbed on PATH: the runs of a clone and of a repo by
# name (always by name: GraphQL may be blocked), and every failure of gh-optivem as unreadable, never as an empty list. Run: bash scripts/tests/pipelines.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; if command -v cygpath >/dev/null 2>&1; then tmp="$(cygpath -m "$tmp")"; fi  # one C:/ path for bash and the native jq
trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf 'exit %s\n%s\n%s\n' "$rc" "$out" "$err" | sed 's/^/  | /'; fi; }
mkdir -p "$tmp/bin"; export STUB="$tmp/stub"; mkdir -p "$STUB"
# gh stub: `optivem --version`, `optivem actions status` (STUB_JSON, exit STUB_RC, STUB_ERR on stderr), `api .../permissions`.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$1 ${2:-}" in
  "optivem --version") [ "${STUB_VERSION:-}" != none ] || { echo 'unknown command "optivem" for "gh"' >&2; exit 1; }; echo "gh-optivem ${STUB_VERSION:-v1.19.0}" ;;
  "optivem actions")
    [ -z "${STUB_STALL:-}" ] || exec sleep 60
    [ -z "${STUB_LIMIT:-}" ] || [ -e "$STUB/limited" ] || { : >"$STUB/limited"; echo "HTTP 403: You have exceeded a secondary rate limit" >&2; exit 1; }
    { echo "$*"; pwd -W 2>/dev/null || pwd; echo "${GH_OPTIVEM_WORKSPACE:-}"; [ -z "${GH_OPTIVEM_WORKSPACE:-}" ] || ls "$GH_OPTIVEM_WORKSPACE"; } >"$STUB/call"
    [ -z "${STUB_ERR:-}" ] || echo "$STUB_ERR" >&2
    printf '%s' "${STUB_JSON:-}"; exit "${STUB_RC:-0}" ;;
  "repo view"|"api graphql") echo "$*" >>"$STUB/graphql"; echo "HTTP 403: GraphQL is not available" >&2; exit 1 ;;
  "api -H") case "$*" in */actions/permissions) ;;
      */workflows/*/runs*) echo "$4" >>"$STUB/runs"; f="$STUB/$(sed -E 's#.*/workflows/([^/]+)/runs.*#\1#' <<<"$4").json"; [ -f "$f" ] || { echo "HTTP 500: oops" >&2; exit 1; }; cat "$f"; exit ;;
      *) exit 9 ;; esac
    [ -z "${STUB_ERR:-}" ] || { echo "$STUB_ERR" >&2; exit 1; }
    printf '%s' "$STUB_JSON" ;;
  *) exit 9 ;;
esac
SH
chmod +x "$tmp/bin/gh"
export PATH="$(if command -v cygpath >/dev/null 2>&1; then cygpath -u "$tmp/bin"; else echo "$tmp/bin"; fi):$PATH"
mkdir "$tmp/clone"
run() { rm -f "$STUB/call"; out="$(bash "$scripts/pipelines.sh" "$@" 2>"$tmp/err")"; rc=$?; err="$(cat "$tmp/err")"; }
wf() { printf '{"role":"pipeline","file":"%s","name":"%s","enabled":true,"state":"%s","conclusion":null,"url":"u","at":%s,"waiting":null}' "$1" "$1" "$2" "$3"; }
json() { printf '{"repos":[{"repo":"%s","errors":[%s],"workflows":[%s]}]}' "$1" "$2" "$3"; }

export STUB_JSON; STUB_JSON="$(json O/r "" "$(wf ci fail '"t"'),$(wf rel waiting '"t"'),$(wf new waiting null)")"
run o/r "$tmp/clone"
check "a clone: read by name, exit 0, the runs printed, with gh repo view and GraphQL failing" '[ "$rc" -eq 0 ] && [ "$(sed -n 1p "$STUB/call")" = "optivem actions status --json --repo o/r" ] && [ ! -e "$STUB/graphql" ] && [ "$(jq -r ".runs | length" <<<"$out" | tr -d "\r")" = 3 ]'
check "a waiting pipeline has the state of its last completed run" '[ "$(jq -r "[.runs[].state] | join(\",\")" <<<"$out" | tr -d "\r")" = fail,pass,none ]'
run o/r
check "by name: --repo, in a workspace that has no such repo" '[ "$rc" -eq 0 ] && [ "$(sed -n 1p "$STUB/call")" = "optivem actions status --json --repo o/r" ] && grep -qx "none.code-workspace" "$STUB/call"'

STUB_JSON="$(json o/r '"could not read the last run of ci: HTTP 500"' "$(wf rel pass '"t"')")" STUB_RC=1 run o/r
check "a failed read: exit 3, the object with its errors still printed" '[ "$rc" -eq 3 ] && [ "$(jq -r ".errors[0]" <<<"$out" | tr -d "\r")" = "could not read the last run of ci: HTTP 500" ] && [ "$(jq ".runs | length" <<<"$out" | tr -d "\r")" = 1 ]'

bad() { check "$1: exit 1, the cause on stderr, nothing on stdout" '[ "$rc" -eq 1 ] && [ -z "$out" ] && grep -qF -- "'"$2"'" <<<"$err"'; }
STUB_VERSION=none run o/r; bad "gh-optivem missing" "gh extension install optivem/gh-optivem"; check "missing: the read is not tried" '[ ! -e "$STUB/call" ]'
STUB_VERSION=v1.18.1 run o/r; bad "gh-optivem too old" "gh extension upgrade optivem"
STUB_JSON="" STUB_RC=2 STUB_ERR="panic: boom" run o/r; bad "the command fails" "exit 2: panic: boom"
STUB_JSON="all fine" run o/r; bad "an answer that is no JSON" "no answer that can be read"
STUB_JSON='{"repos":[]}' run o/r; bad "an answer with no repo" "no answer that can be read"
STUB_JSON="$(json o/r "" "$(wf ci someday null)")" run o/r; bad "an unknown state" "no answer that can be read"
STUB_RC=1 STUB_ERR="ERROR: odd" run o/r; bad "a failure that names no read error" "failed (exit 1: ERROR: odd)"
run o/r "$tmp/nowhere"; bad "a missing clone" "no clone at"
t0=$SECONDS; STUB_STALL=1 OPTIVEM_GH_TIMEOUT=2 run o/r; bad "a stalled command" "timed out after 10s"; check "stalled: stopped at the limit" '[ $((SECONDS - t0)) -lt 40 ]'

# By name gh-optivem can't see the triggers; the clone's workflow files correct its answer.
g="$tmp/clone/.github/workflows"; mkdir -p "$g"
printf 'on: push\n' >"$g/ci.yml"; printf 'on:\r\n  workflow_call:\r\n  workflow_dispatch:\r\n' >"$g/called.yml"
printf 'on:\n  workflow_dispatch:\n  push:\n    tags: [v*]\n' | tee "$g/rel.yml" "$g/same.yaml" "$g/broken.yml" >"$g/prs.yml"; printf 'jobs: {}\n' >"$g/odd.yml"
r() { printf '{"event":"%s","conclusion":"%s","html_url":"%s","updated_at":"t2"}' "$1" "$2" "$3"; }
printf '{"workflow_runs":[%s,%s]}' "$(r pull_request success pr)" "$(r push failure tagrun)" >"$STUB/rel.yml.json"; printf '{"workflow_runs":[{"event":"push","conclusion":null,"html_url":"u","updated_at":"t"}]}' >"$STUB/same.yaml.json"
jq -nc '{workflow_runs: [range(30) | {event: "pull_request", conclusion: "success", html_url: "pr", updated_at: "t2"}]}' >"$STUB/prs.yml.json"
state() { jq -r --arg f "$1" '[.runs[] | select(.file == $f) | .state + " " + .url][0] // "none"' <<<"$out" | tr -d '\r'; }
STUB_JSON="$(json o/r '"could not read the last run of called: HTTP 500"' "$(wf ci pass '"t"'),$(wf called fail '"t"'),$(wf gone fail '"t"')")" STUB_RC=1 run o/r "$tmp/clone"
check "a workflow only others call is left out, its failed read too; one without a file stays" '[ "$rc" -eq 0 ] && [ "$(state called)" = none ] && [ "$(state gone)" = "fail u" ] && [ "$(jq -c .errors <<<"$out" | tr -d "\r")" = "[]" ]'
STUB_JSON="$(json o/r "" "$(wf ci pass '"t"'),$(wf rel pass '"t"'),$(wf same fail '"t"')")" run o/r "$tmp/clone"
check "a tag pipeline green on main and red on its tag is red; an unchanged run stays; a plain one is not read again" '[ "$rc" -eq 0 ] && [ "$(state rel)" = "fail tagrun" ] && [ "$(state same)" = "fail u" ] && [ "$(state ci)" = "pass u" ] && [ "$(grep -c . "$STUB/runs")" = 2 ]'
STUB_JSON="$(json o/r "" "$(wf broken pass '"t"'),$(wf prs pass '"t"'),$(wf odd pass '"t"')")" run o/r "$tmp/clone"
check "a tag run that can not be read, or triggers that can not: errors, exit 3, never a pass" '[ "$rc" -eq 3 ] && [ "$(jq -c .runs <<<"$out" | tr -d "\r")" = "[]" ] && [ "$(jq -r ".errors | sort | .[]" <<<"$out" | tr -d "\r")" = "$(printf "could not read the last run of broken: HTTP 500: oops\ncould not read the last run of prs: its last 30 runs are all pull request runs\ncould not read the triggers of odd")" ]'
STUB_JSON="$(json o/r '"could not list the runs waiting for approval: HTTP 403","could not read the environment run 7 waits for: HTTP 500"' "$(wf ci pass '"t"')")" STUB_RC=1 run o/r
check "only the waiting runs unread: waitingErrors, exit 0" '[ "$rc" -eq 0 ] && [ "$(jq -c "[(.errors | length), (.waitingErrors | length)]" <<<"$out" | tr -d "\r")" = "[0,2]" ]'

STUB_JSON='{"enabled":false}' run o/r --enabled; check "--enabled: false" '[ "$rc" -eq 0 ] && [ "$out" = false ]'
STUB_JSON='{"message":"x"}' run o/r --enabled; check "--enabled: neither true nor false is exit 3" '[ "$rc" -eq 3 ] && [ -z "$out" ] && grep -q "neither true nor false" <<<"$err"'
STUB_ERR="HTTP 403: Must have admin rights" run o/r --enabled; check "--enabled: unreadable is exit 3 with the cause" '[ "$rc" -eq 3 ] && [ -z "$out" ] && grep -q "HTTP 403" <<<"$err"'
run nope; check "not an owner/repo: exit 2" '[ "$rc" -eq 2 ]'

# A rate limit is waited out and the read repeated (optivem/claude-skills#1106).
rm -f "$STUB/limited"; STUB_LIMIT=1 OPTIVEM_GH_SLEEP=true OPTIVEM_GH_WAIT_LOG="$tmp/waits.log" run o/r
check "actions status at a rate limit: waits, repeats, exit 0" '[ "$rc" -eq 0 ] && grep -q "rate limit (short): waiting" "$tmp/waits.log" && [ "$(jq -r ".runs | length" <<<"$out" | tr -d "\r")" = 3 ]'

echo "pipelines.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
