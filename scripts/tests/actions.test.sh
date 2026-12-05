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
  repos/o/r) f="$STUB_DIR/repo.json" ;;
  repos/o/r/actions/runs*) f="$STUB_DIR/runs.json" ;;
  search/issues*) f="$STUB_DIR/search.json" ;;
  *) echo "gh stub: unexpected path $path" >&2; exit 1 ;;
esac
if [ -n "$filter" ]; then jq -r "$filter" "$f"; else cat "$f"; fi
SH
chmod +x "$tmp/bin/gh"
echo '{"default_branch":"main"}' >"$STUB_DIR/repo.json"
# Newest first: two runs of "Acceptance Stage" (the older one is ignored), one of "Cleanup".
cat >"$STUB_DIR/runs.json" <<'JSON'
{"workflow_runs":[
 {"name":"Acceptance Stage","path":".github/workflows/acceptance-stage.yml","conclusion":"failure","head_sha":"aaaaaaa1111","id":111,"html_url":"u1"},
 {"name":"Cleanup","path":".github/workflows/cleanup.yml","conclusion":"failure","head_sha":"bbbbbbb2222","id":222,"html_url":"u2"},
 {"name":"Acceptance Stage","path":".github/workflows/acceptance-stage.yml","conclusion":"failure","head_sha":"ccccccc3333","id":100,"html_url":"u3"}]}
JSON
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
check "one line per failing workflow (the older run of the same workflow is not a second failure)" \
  '[ "$(grep -c "fail${tab}Acceptance Stage" <<<"$out")" = 1 ]'

# Body-only mention: reported with the body tier.
echo '{"items":[{"number":7,"title":"Fix the cleanup workflow","body":"Also seen after the Acceptance Stage run."}]}' >"$STUB_DIR/search.json"
out="$(bash "$scripts/actions.sh" --repo o/r 2>&1)"
check "a body-only mention is the body tier" 'grep -qF "111${tab}u1${tab}tracked${tab}#7${tab}body" <<<"$out"'

echo '{"items":[]}' >"$STUB_DIR/search.json"
out="$(bash "$scripts/actions.sh" --repo o/r 2>&1)"
check "no hit is untracked" 'grep -qF "111${tab}u1${tab}untracked" <<<"$out"'

echo "actions.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
