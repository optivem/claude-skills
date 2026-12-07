#!/usr/bin/env bash
# Tests for link.sh (optivem/claude-skills#314) with `gh` stubbed: blocked-by and sub-issue add links, unblock and
# remove-sub-issue remove them with the right REST call (method, path, issue id); a failing call is reported.
# No network. Run: bash scripts/tests/link.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export PATH="$tmp/bin:$PATH"; mkdir -p "$tmp/bin"
# gh stub: reading an issue answers {id: 1000+N}; every other call is logged; STUB_FAIL=1 makes writes fail.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
args="$*"
if [ "${1:-}" = api ] && [[ "$args" != *"-X "* ]]; then
  n="${2##*/}"; echo $((1000 + n)); exit 0
fi
echo "$args" >>"$LOG"
[ "${STUB_FAIL:-}" != 1 ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
SH
chmod +x "$tmp/bin/gh"
export LOG="$tmp/log"
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; fi; }
run() { : >"$LOG"; out="$(bash "$scripts/link.sh" "$@" 2>&1)"; rc=$?; }

run blocked-by o/r#5 o/b#7
ok "blocked-by posts the blocker id" "$([ $rc -eq 0 ] && grep -q 'api -X POST repos/o/r/issues/5/dependencies/blocked_by -F issue_id=1007' "$LOG"; echo $?)"
run unblock o/r#5 o/b#7
ok "unblock deletes the link by blocker id" "$([ $rc -eq 0 ] && grep -q 'api -X DELETE repos/o/r/issues/5/dependencies/blocked_by/1007' "$LOG" && [[ "$out" == *"no longer blocked"* ]]; echo $?)"
run sub-issue o/r#5 o/r#6
ok "sub-issue posts the child id" "$([ $rc -eq 0 ] && grep -q 'api -X POST repos/o/r/issues/5/sub_issues -F sub_issue_id=1006' "$LOG"; echo $?)"
run remove-sub-issue o/r#5 o/r#6
ok "remove-sub-issue deletes by child id" "$([ $rc -eq 0 ] && grep -q 'api -X DELETE repos/o/r/issues/5/sub_issue -F sub_issue_id=1006' "$LOG"; echo $?)"
STUB_FAIL=1 run unblock o/r#5 o/b#7
ok "a failing unblock exits 1 with the reason" "$([ $rc -eq 1 ] && [[ "$out" == *"could not remove the link"* ]]; echo $?)"
run unblock o/r#5
ok "missing argument exits 2" "$([ $rc -eq 2 ]; echo $?)"

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
