#!/usr/bin/env bash
# Tests for scripts/actions.sh with a stubbed `gh` (on PATH) (optivem/claude-skills#190): a failing workflow is
# matched to open issues by run id, then by file name or display name in the title, then by a body mention; only
# the best non-empty tier is reported, so a Bug about another workflow that mentions this one in its body does
# not win over the ticket titled by this workflow, and two runs of one workflow get the same ticket. No network.
# Run: bash scripts/tests/actions.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; mkdir -p "$HOME"
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }

cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = run ]; then f="$STUB_DIR/log-$3.txt"; [ ! -f "$f" ] || cat "$f"; exit 0; fi  # gh run view <id> -R <repo> --log-failed
path="" filter="" q=""
while [ $# -gt 0 ]; do
  case "$1" in
    --jq) filter="$2"; shift 2 ;;
    -f) case "$2" in q=*) q="${2#q=}" ;; esac; shift 2 ;;
    -X|-f|-F|-H) shift 2 ;;
    api|--paginate) shift ;;
    *) [ -n "$path" ] || path="$1"; shift ;;
  esac
done
case "$path" in
  repos/o/r) f="$STUB_DIR/repo.json" ;;
  repos/o/r/actions/workflows/*/runs*per_page=20) id="${path#repos/o/r/actions/workflows/}"; f="$STUB_DIR/any-${id%%/*}.json"
    [ -f "$f" ] || { echo '{"workflow_runs":[]}' >"$f"; } ;;
  repos/o/r/actions/runs/*/pending_deployments) id="${path#repos/o/r/actions/runs/}"; f="$STUB_DIR/pending-${id%%/*}.json" ;;
  repos/o/r/actions/workflows/*/runs*per_page=1) id="${path#repos/o/r/actions/workflows/}"; f="$STUB_DIR/runs-${id%%/*}.json" ;;
  repos/o/r/actions/workflows*) f="$STUB_DIR/workflows.json" ;;
  repos/o/r/issues/*/comments*) id="${path#repos/o/r/issues/}"; f="$STUB_DIR/comments-${id%%/*}.json" ;;
  search/issues*) case "$q" in *repo:*) [ -z "${STUB_LOCAL_FAIL:-}" ] || exit 1; f="$STUB_DIR/search.json" ;; *) [ -z "${STUB_WS_FAIL:-}" ] || exit 1; echo "$q" >"$STUB_DIR/ws-query.txt"; f="$STUB_DIR/search-ws.json" ;; esac ;;
  *) echo "gh stub: unexpected path $path" >&2; exit 1 ;;
esac
if [ -n "$filter" ]; then jq -r "$filter" "$f"; else cat "$f"; fi
SH
chmod +x "$tmp/bin/gh"
echo '{"default_branch":"main"}' >"$STUB_DIR/repo.json"
echo '{"items":[]}' >"$STUB_DIR/search-ws.json"
# Active workflows: Acceptance Stage (1), Cleanup (2) and a scheduled meta workflow (3) whose latest run is red but
# is older than 25 newer runs of the other workflows (outside any "newest 20" window); 4 is disabled and 5 never ran.
cat >"$STUB_DIR/workflows.json" <<'JSON'
{"workflows":[{"id":1,"state":"active"},{"id":2,"state":"active"},{"id":3,"state":"active"},{"id":4,"state":"disabled_manually"},{"id":5,"state":"active"}]}
JSON
recent="$(date -u -d "-2 days" +%Y-%m-%dT%H:%M:%SZ)"
echo '{"workflow_runs":[{"name":"Acceptance Stage","path":".github/workflows/acceptance-stage.yml","status":"completed","conclusion":"failure","created_at":"RECENT","head_sha":"aaaaaaa1111","id":111,"html_url":"u1","event":"push"}]}' | sed "s/RECENT/$recent/" >"$STUB_DIR/runs-1.json"
echo '{"workflow_runs":[{"name":"Cleanup","path":".github/workflows/cleanup.yml","status":"completed","conclusion":"failure","created_at":"RECENT","head_sha":"bbbbbbb2222","id":222,"html_url":"u2","event":"push"}]}' | sed "s/RECENT/$recent/" >"$STUB_DIR/runs-2.json"
echo '{"workflow_runs":[{"name":"Meta Verification","path":".github/workflows/meta.yml","status":"completed","conclusion":"failure","created_at":"RECENT","head_sha":"ddddddd4444","id":333,"html_url":"u3","event":"push"}]}' | sed "s/RECENT/$recent/" >"$STUB_DIR/runs-3.json"
echo '{"workflow_runs":[]}' >"$STUB_DIR/runs-5.json"
# #7 (about cleanup) mentions the acceptance display name in its body; #3 is titled by the file name.
cat >"$STUB_DIR/search.json" <<'JSON'
{"items":[
 {"number":7,"title":"Fix the cleanup workflow","body":"Also seen after the Acceptance Stage run."},
 {"number":3,"title":"Get acceptance-stage.yml green","body":"long-standing"},
 {"number":9,"title":"Unrelated","body":"the run 222 of cleanup failed"}]}
JSON

out="$(bash "$scripts/actions.sh" --repo o/r 2>&1)"
tab=$'\t'
check "acceptance failure is tracked by the ticket titled by its file name (title tier)" \
  'grep -qF "o/r${tab}fail${tab}Acceptance Stage${tab}aaaaaaa${tab}111${tab}u1${tab}tracked${tab}#3${tab}title" <<<"$out"'
check "cleanup failure is tracked by the run id (run tier), not by the body mention" \
  'grep -qF "o/r${tab}fail${tab}Cleanup${tab}bbbbbbb${tab}222${tab}u2${tab}tracked${tab}#9${tab}run" <<<"$out"'
check "one line per failing workflow, disabled and never-run workflows ignored" \
  '[ "$(grep -c "${tab}fail${tab}" <<<"$out")" = 3 ]'
check "a red scheduled workflow outside the newest 20 runs is reported" \
  'grep -qF "o/r${tab}fail${tab}Meta Verification${tab}ddddddd${tab}333${tab}u3${tab}" <<<"$out"'

# Body-only mention: reported with the body tier.
echo '{"items":[{"number":7,"title":"Fix the cleanup workflow","body":"Also seen after the Acceptance Stage run."}]}' >"$STUB_DIR/search.json"
out="$(bash "$scripts/actions.sh" --repo o/r 2>&1)"
check "a body-only mention is the weak body tier" 'grep -qF "111${tab}u1${tab}tracked${tab}#7${tab}body-weak" <<<"$out"'

echo '{"items":[]}' >"$STUB_DIR/search.json"
out="$(bash "$scripts/actions.sh" --repo o/r 2>&1)"
check "no hit is untracked" 'grep -qF "111${tab}u1${tab}untracked" <<<"$out"'

# An orchestrator (run 111) dispatched inner run 9999; an open issue cites the inner run only in a comment, or
# (another case) only the failing test's error line in its body (optivem/claude-skills#264).
printf '2026-12-07T10:00:00.0000000Z Dispatched
2026-12-07T10:05:00.0000000Z run 9999) completed with conclusion: failure
2026-12-07T10:05:01.0000000Z FAIL: TestCheckoutRetries timed out waiting for the order
' >"$STUB_DIR/log-111.txt"
echo '{"items":[{"number":20,"title":"Acceptance is red","body":"see below","comments":1}]}' >"$STUB_DIR/search.json"
echo '{"items":[]}' >"$STUB_DIR/search-empty.json"
echo '[{"author_association":"OWNER","body":"Failing in https://x/actions/runs/9999"}]' >"$STUB_DIR/comments-20.json"
out="$(bash "$scripts/actions.sh" --repo o/r 2>&1)"
check "an inner run id cited in a comment is the run tier" 'grep -qF "111${tab}u1${tab}tracked${tab}#20${tab}run" <<<"$out"'
echo '[{"author_association":"NONE","body":"Failing in https://x/actions/runs/9999"}]' >"$STUB_DIR/comments-20.json"
out="$(bash "$scripts/actions.sh" --repo o/r 2>&1)"
check "a comment from an outside account does not count" 'grep -qF "111${tab}u1${tab}untracked" <<<"$out"'
echo '{"items":[{"number":21,"title":"Checkout flaky","body":"FAIL: TestCheckoutRetries timed out waiting for the order","comments":0}]}' >"$STUB_DIR/search.json"
out="$(bash "$scripts/actions.sh" --repo o/r 2>&1)"
check "a failing test's error line in the body is the error tier" 'grep -qF "111${tab}u1${tab}tracked${tab}#21${tab}error" <<<"$out"'
rm "$STUB_DIR/log-111.txt"


# optivem/claude-skills#309 / #337: a workflow whose newest run (on a tag) waits for approval is `waiting`, with
# the environment and the hours waited, not `fail` from an older run; the pending run behind it is not listed.
old="$(date -u -d "-30 days" +%Y-%m-%dT%H:%M:%SZ)"; wsince="$(date -u -d "-50 hours" +%Y-%m-%dT%H:%M:%SZ)"; newer="$(date -u -d "-3 hours" +%Y-%m-%dT%H:%M:%SZ)"
echo '{"items":[]}' >"$STUB_DIR/search.json"
echo '{"workflow_runs":[]}' >"$STUB_DIR/runs-2.json"; echo '{"workflow_runs":[]}' >"$STUB_DIR/runs-3.json"
echo '{"workflow_runs":[{"name":"Acceptance Stage","path":".github/workflows/acceptance-stage.yml","status":"completed","conclusion":"failure","created_at":"'"$old"'","head_sha":"aaaaaaa1111","id":111,"html_url":"u1","event":"push"}]}' >"$STUB_DIR/runs-1.json"
echo '{"workflow_runs":[
 {"name":"Acceptance Stage","path":".github/workflows/acceptance-stage.yml","status":"pending","conclusion":null,"created_at":"'"$newer"'","head_sha":"ccccccc3333","id":131,"html_url":"u31","event":"push"},
 {"name":"Acceptance Stage","path":".github/workflows/acceptance-stage.yml","status":"waiting","conclusion":null,"created_at":"'"$wsince"'","head_sha":"ccccccc3333","id":130,"html_url":"u30","event":"push"},
 {"name":"Acceptance Stage","path":".github/workflows/acceptance-stage.yml","status":"completed","conclusion":"failure","created_at":"'"$old"'","head_sha":"aaaaaaa1111","id":111,"html_url":"u1","event":"push"}]}' >"$STUB_DIR/any-1.json"
echo '[{"environment":{"name":"production-release"}}]' >"$STUB_DIR/pending-130.json"
out="$(bash "$scripts/actions.sh" --repo o/r 2>&1)"
check "a newest run waiting for approval is a waiting line with environment, hours and overdue"   'grep -qF "o/r${tab}waiting${tab}Acceptance Stage${tab}ccccccc${tab}130${tab}u30${tab}production-release${tab}50h${tab}overdue" <<<"$out"'
check "the older failure is not reported as fail, nor the pending run listed" '! grep -qF "${tab}fail${tab}" <<<"$out" && ! grep -qF "131" <<<"$out"'
check "a repo with only a waiting run is pass" 'grep -qF "o/r${tab}pass" <<<"$out"'
wsince="$(date -u -d "-5 hours" +%Y-%m-%dT%H:%M:%SZ)"
sed -i "s/\"created_at\":\"[^\"]*\",\"head_sha\":\"ccccccc3333\",\"id\":130/\"created_at\":\"$wsince\",\"head_sha\":\"ccccccc3333\",\"id\":130/" "$STUB_DIR/any-1.json"
out="$(bash "$scripts/actions.sh" --repo o/r 2>&1)"
check "a run waiting under a day is ok, not overdue" 'grep -qF "130${tab}u30${tab}production-release${tab}5h${tab}ok" <<<"$out"'

# A stale default-branch failure (30 days) while the newest completed run on a tag succeeded: judged by that run.
echo '{"workflow_runs":[{"name":"Acceptance Stage","path":".github/workflows/acceptance-stage.yml","status":"completed","conclusion":"success","created_at":"'"$newer"'","head_sha":"eeeeeee5555","id":150,"html_url":"u50","event":"push"},
 {"name":"Acceptance Stage","path":".github/workflows/acceptance-stage.yml","status":"completed","conclusion":"failure","created_at":"'"$old"'","head_sha":"aaaaaaa1111","id":111,"html_url":"u1","event":"push"}]}' >"$STUB_DIR/any-1.json"
out="$(bash "$scripts/actions.sh" --repo o/r 2>&1)"
check "a stale default-branch failure is judged by the newer tag run (pass)" 'grep -qF "o/r${tab}pass" <<<"$out" && ! grep -qF "${tab}fail${tab}" <<<"$out"'
# With no newer run anywhere the old failure is still reported, flagged stale.
echo '{"workflow_runs":[]}' >"$STUB_DIR/any-1.json"
out="$(bash "$scripts/actions.sh" --repo o/r 2>&1)"
check "an old failing run is flagged stale with its age" 'grep -qF "111${tab}u1${tab}untracked${tab}stale${tab}30d" <<<"$out"'

# optivem/claude-skills#364: the failure is tracked in another repo of the workspace (the failing run id cited there):
# one search without `repo:`, a hit from the repo's own people is the run tier as owner/repo#N, replacing a weak local match.
echo '{"workflow_runs":[{"name":"Acceptance Stage","path":".github/workflows/acceptance-stage.yml","status":"completed","conclusion":"failure","created_at":"'"$newer"'","head_sha":"aaaaaaa1111","id":111,"html_url":"u1","event":"push"}]}' >"$STUB_DIR/runs-1.json"
echo '{"workflow_runs":[]}' >"$STUB_DIR/any-1.json"
echo '{"items":[{"number":7,"title":"Unrelated","body":"mentions the Acceptance Stage"}]}' >"$STUB_DIR/search.json"
cat >"$STUB_DIR/search-ws.json" <<'JSON'
{"items":[
 {"number":5,"title":"Template build broken","body":"run 111","author_association":"OWNER","repository_url":"https://api.github.com/repos/o/template"},
 {"number":6,"title":"Spam","body":"run 111","author_association":"NONE","repository_url":"https://api.github.com/repos/o/other"},
 {"number":8,"title":"Own repo, already searched","body":"run 111","author_association":"OWNER","repository_url":"https://api.github.com/repos/o/r"}]}
JSON
out="$(bash "$scripts/actions.sh" --repo o/r 2>&1)"
check "a run id cited in another repo's ticket: tracked o/template#5, run tier (not the weak local #7)" \
  'grep -qF "111${tab}u1${tab}tracked${tab}o/template#5${tab}run" <<<"$out"'
check "an outside account's ticket and the failing repo itself are not listed" '! grep -qF "o/other#6" <<<"$out" && ! grep -qF "o/r#8" <<<"$out"'
check "one workspace search: no repo: qualifier, the run id and the owner" \
  '[ "$(wc -l < "$STUB_DIR/ws-query.txt")" -eq 1 ] && grep -qF "\"111\"" "$STUB_DIR/ws-query.txt" && grep -qF "user:o" "$STUB_DIR/ws-query.txt" && ! grep -qF "repo:" "$STUB_DIR/ws-query.txt"'
echo '{"items":[{"number":9,"title":"Local","body":"run 111 failed"}]}' >"$STUB_DIR/search.json"
out="$(bash "$scripts/actions.sh" --repo o/r 2>&1)"
check "the repo's own run-tier ticket wins: no cross-repo hit replaces it" 'grep -qF "111${tab}u1${tab}tracked${tab}#9${tab}run" <<<"$out" && ! grep -qF "o/template#5" <<<"$out"'
echo '{"items":[]}' >"$STUB_DIR/search-ws.json"; echo '{"items":[]}' >"$STUB_DIR/search.json"
out="$(bash "$scripts/actions.sh" --repo o/r 2>&1)"
check "no hit anywhere is still untracked" 'grep -qF "111${tab}u1${tab}untracked" <<<"$out"'
# A failed search is indeterminate, never a plain untracked (the run would file a duplicate Bug).
out="$(STUB_WS_FAIL=1 bash "$scripts/actions.sh" --repo o/r 2>"$tmp/err")"
check "the cross-repo search fails: untracked cross-repo-unchecked, cause on stderr" 'grep -qF "111${tab}u1${tab}untracked${tab}cross-repo-unchecked" <<<"$out" && grep -q "could not search run" "$tmp/err"'
out="$(STUB_LOCAL_FAIL=1 bash "$scripts/actions.sh" --repo o/r 2>"$tmp/err")"
check "the repo's own search fails: untracked search-failed, cause on stderr" 'grep -qF "111${tab}u1${tab}untracked${tab}search-failed" <<<"$out" && grep -q "could not search the open issues" "$tmp/err"'
out="$(bash "$scripts/actions.sh" --repo o/r 2>&1)"
check "both searches fine, no hit: plain untracked" 'grep -qE "111${tab}u1${tab}untracked$" <<<"$out"'
# A busy repo (optivem/claude-skills#845): over 32k characters of issue comments go to jq as a file, never as an argument,
# so Windows' command-line limit never drops the match ("Argument list too long").
pad="$(head -c 3000 /dev/zero | tr '\0' 'x')"
{ printf '{"items":['; for n in $(seq 100 119); do printf '{"number":%s,"title":"busy","body":"b","comments":1},' "$n"; done; printf '{"number":120,"title":"busy","body":"b","comments":1}]}\n'; } >"$STUB_DIR/search.json"
for n in $(seq 100 119); do echo "[{\"author_association\":\"OWNER\",\"body\":\"$pad\"}]" >"$STUB_DIR/comments-$n.json"; done
echo '[{"author_association":"OWNER","body":"Failing in https://x/actions/runs/111"}]' >"$STUB_DIR/comments-120.json"
out="$(bash "$scripts/actions.sh" --repo o/r 2>"$tmp/err")"
check "busy repo: the comments are over 32k characters" '[ "$(cat "$STUB_DIR"/comments-1[01]?.json | wc -c)" -gt 32768 ]'
check "busy repo: the run id in the last comment still matches (run tier), no argument-list error" 'grep -qF "111${tab}u1${tab}tracked${tab}#120${tab}run" <<<"$out" && ! grep -q "Argument list too long" "$tmp/err"'
echo "actions.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
