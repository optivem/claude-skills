#!/usr/bin/env bash
# Tests for scripts/pipeline-bugs.sh with `gh` stubbed on PATH (no network). Run: bash scripts/tests/pipeline-bugs.test.sh
# Covers: skills/issues/implement/pipelines.md
# One list call per repo, only "Pipeline red: " titles, a failed read fails loudly (optivem/claude-skills#525).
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
check "one call per repo, P0 open issues" '[ "$(wc -l < "$tmp/calls.log")" -eq 1 ] && grep -q "^repos/o/r/issues?state=open&labels=P0" "$tmp/calls.log"'

: > "$tmp/calls.log"
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/a --repo o/broken --repo o/b 2>&1)"; rc=$?
check "a repo that can't be read fails loudly, the others still list" '[ $rc -eq 1 ] && grep -q "could not list the open issues of o/broken: HTTP 404" <<<"$out" && grep -q "^o/a#3 " <<<"$out" && grep -q "^o/b#7 " <<<"$out"'
check "no scan: only issue list calls" '! grep -qv "/issues?" "$tmp/calls.log"'

out="$(bash "$src/scripts/pipeline-bugs.sh" --bogus 2>&1)"; rc=$?; export rc
check "bad argument exits 2" '[ $rc -eq 2 ]'

echo "pipeline-bugs.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
