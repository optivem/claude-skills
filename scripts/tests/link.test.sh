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
if [ "${1:-}" = api ] && [ "${2:-}" = graphql ]; then   # blockers: one call, canned answer
  echo "$args" >>"$LOG"; [ "${STUB_FAIL:-}" != 1 ] || { echo "gh: boom" >&2; exit 1; }
  cat "$STUB_GQL"; exit 0
fi
f="${@: -1}"
case "$args" in   # parent / sub-issues reads (optivem/claude-skills#708)
  "api repos/o/r/issues/5/parent "*) echo '{"number":4,"state":"open","repository_url":"https://api.github.com/repos/o/r"}' | jq -r "$f"; exit 0 ;;
  "api repos/o/r/issues/6/parent "*) echo 'gh: Not Found (HTTP 404)' >&2; exit 1 ;;
  "api repos/o/r/issues/7/parent "*) echo 'gh: Server Error (HTTP 500)' >&2; exit 1 ;;
  "api --paginate repos/o/r/issues/4/sub_issues"*) echo '[{"number":5,"title":"a","state":"open","state_reason":null,"repository_url":"https://api.github.com/repos/o/r"},{"number":3,"title":"b","state":"closed","state_reason":"not_planned","repository_url":"https://api.github.com/repos/o/x"}]' | jq -r "$f"; exit 0 ;;
esac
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
run parent o/r#5
ok "parent: ref and state" "$([ $rc -eq 0 ] && [ "$(tr -d '\r' <<<"$out")" = $'o/r#4\topen' ]; echo $?)"
run parent o/r#6
ok "parent: none (404) prints nothing, exit 0" "$([ $rc -eq 0 ] && [ -z "$out" ]; echo $?)"
run parent o/r#7
ok "parent: another failure is an error" "$([ $rc -eq 1 ] && [[ "$out" == *"could not read the parent"* ]]; echo $?)"
run sub-issues o/r#4
ok "sub-issues: one line each with state and reason" "$([ $rc -eq 0 ] && [ "$(tr -d '\r' <<<"$out")" = $'o/r#5\topen\t-\ta\no/x#3\tclosed\tnot_planned\tb' ]; echo $?)"
run unblock o/r#5
ok "missing argument exits 2" "$([ $rc -eq 2 ]; echo $?)"

# blockers: several refs, ONE graphql call; a closed blocker with its reason, an open one, an issue with none.
export STUB_GQL="$tmp/gql.json"
cat > "$STUB_GQL" <<'J'
{"data":{"i0":{"issue":{"number":5,"repository":{"nameWithOwner":"o/r"},"blockedBy":{"nodes":[
  {"number":7,"state":"CLOSED","stateReason":"NOT_PLANNED","repository":{"nameWithOwner":"o/b"}},
  {"number":8,"state":"OPEN","stateReason":null,"repository":{"nameWithOwner":"o/r"}}]}}},
 "i1":{"issue":{"number":6,"repository":{"nameWithOwner":"o/r"},"blockedBy":{"nodes":[]}}},
 "i2":{"issue":{"number":9,"repository":{"nameWithOwner":"o/c"},"blockedBy":{"nodes":[
  {"number":2,"state":"CLOSED","stateReason":"COMPLETED","repository":{"nameWithOwner":"o/c"}}]}}}}}
J
run blockers o/r#5 o/r#6 o/c#9
t1=$'	'
ok "blockers: one graphql call for three refs" "$([ $rc -eq 0 ] && [ "$(grep -c graphql "$LOG")" -eq 1 ] && [ "$(wc -l <"$LOG")" -eq 1 ] && grep -q 'name: "c"' "$LOG" && grep -q 'issue(number: 6)' "$LOG"; echo $?)"
ok "blockers: one line per link, with state and reason" "$([ "$out" = "o/r#5${t1}o/b#7${t1}closed${t1}not_planned
o/r#5${t1}o/r#8${t1}open${t1}-
o/c#9${t1}o/c#2${t1}closed${t1}completed" ]; echo $?)"
# 200 refs: batched (80 per call), no single oversized argument (optivem/claude-skills#777).
echo '{"data":{}}' > "$tmp/empty.json"; : > "$LOG"
big=(); for n in $(seq 1 200); do big+=("o/r#$n"); done
STUB_GQL="$tmp/empty.json" run blockers "${big[@]}"
ok "blockers: 200 refs succeed in 3 graphql calls" "$([ $rc -eq 0 ] && [ "$(grep -c graphql "$LOG")" -eq 3 ]; echo $?)"
STUB_FAIL=1 run blockers o/r#5 o/r#6
ok "blockers: a failing call exits 1 with the reason" "$([ $rc -eq 1 ] && [[ "$out" == *"could not read the blockers"* ]]; echo $?)"
run blockers
ok "blockers without refs exits 2" "$([ $rc -eq 2 ]; echo $?)"

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
