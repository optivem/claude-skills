#!/usr/bin/env bash
# Tests for the ignoreLabels setting (optivem/claude-skills#846) with `gh` stubbed: board.sh list and priority.sh open-list
# leave out an open issue carrying an ignored label (any case) and keep one without; no setting keeps everything; an
# unreadable setting fails loud; prework.sh reports `ignored` for a named ref. No network. Run: bash scripts/tests/ignore-labels.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
jq() { command jq "$@" | tr -d '\r'; }
export HOME="$tmp/home"; mkdir -p "$HOME" "$tmp/bin" "$tmp/clone/.claude"
export PATH="$tmp/bin:$PATH"
git -C "$tmp/clone" init -q && git -C "$tmp/clone" remote add origin https://github.com/o/r.git

cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
filter="" path=""
while [ $# -gt 0 ]; do case "$1" in --jq) filter="$2"; shift 2 ;; repos/*) path="$1"; shift ;; *) shift ;; esac; done
path="${path%%\?*}"
case "$path" in
  repos/o/r/issues) ;;
  repos/o/r/issues/3/*) echo '[]' | jq -r "${filter:-.}"; exit 0 ;;
  repos/o/r/issues/3) echo '{"number":3,"title":"homework","state":"open","assignees":[],"labels":[{"name":"Student"}],"body":"x","author_association":"MEMBER"}' | jq -r "${filter:-.}"; exit 0 ;;
  *) echo "gh stub: unexpected path: $path" >&2; exit 1 ;;
esac
cat <<'JSON' | jq -r "$filter"
[
 {"number":1,"title":"work","author_association":"MEMBER","status":{"name":"Todo"},"labels":[],"assignees":[],"created_at":"2026-01-01T00:00:00Z","updated_at":"2026-11-01T00:00:00Z"},
 {"number":2,"title":"other label","author_association":"MEMBER","status":{"name":"Todo"},"labels":[{"name":"P1"}],"assignees":[],"created_at":"2026-01-02T00:00:00Z","updated_at":"2026-11-01T00:00:00Z"},
 {"number":3,"title":"homework","author_association":"MEMBER","status":{"name":"Todo"},"labels":[{"name":"Student"}],"assignees":[],"created_at":"2026-01-03T00:00:00Z","updated_at":"2026-11-01T00:00:00Z"}
]
JSON
SH
chmod +x "$tmp/bin/gh"
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; fi; }
nums() { jq -r '.number' | tr '\n' ' '; }

out="$(bash "$scripts/board.sh" -C "$tmp/clone" list ready --json 2>&1 | nums)"
ok "no setting: all kept (got: $out)" "$([ "$out" = '2 1 3 ' ]; echo $?)"

echo '{"ignoreLabels":["student"]}' > "$tmp/clone/.claude/optivem.json"
out="$(bash "$scripts/board.sh" -C "$tmp/clone" list ready --json 2>&1 | nums)"
ok "board list: ignored label left out, others kept (got: $out)" "$([ "$out" = '2 1 ' ]; echo $?)"
out="$(bash "$scripts/priority.sh" -C "$tmp/clone" open-list 2>&1 | nums)"
ok "priority open-list: ignored label left out, others kept (got: $out)" "$([ "$out" = '2 1 ' ]; echo $?)"

out="$(bash "$scripts/prework.sh" -C "$tmp/clone" o/r#3 2>&1 | jq -r '.ignored // "none"')"
ok "prework: named ref reports its ignored label (got: $out)" "$([ "$out" = Student ]; echo $?)"

echo '{"ignoreLabels":[]}' > "$tmp/clone/.claude/optivem.json"
out="$(bash "$scripts/prework.sh" -C "$tmp/clone" o/r#3 2>&1 | jq -r '.ignored // "none"')"
ok "prework: no ignore labels: ignored is null (got: $out)" "$([ "$out" = none ]; echo $?)"

echo '{"ignoreLabels":"student"}' > "$tmp/clone/.claude/optivem.json"
bash "$scripts/board.sh" -C "$tmp/clone" list ready --json >"$tmp/o" 2>"$tmp/e"; rc=$?
ok "bad setting: fails loud, not an empty list (rc $rc)" "$([ "$rc" -ne 0 ] && grep -q ignoreLabels "$tmp/e"; echo $?)"
bash "$scripts/config.sh" --validate "$tmp/clone/.claude/optivem.json" >/dev/null 2>&1
ok "schema rejects a non-array ignoreLabels" "$([ $? -ne 0 ]; echo $?)"

echo "ignore-labels: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
