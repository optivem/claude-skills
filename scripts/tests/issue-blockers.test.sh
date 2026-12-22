#!/usr/bin/env bash
# Tests for `issue.sh blockers` (optivem/claude-skills#393, #777) with `gh` stubbed: the blockers of many issues in one
# GraphQL call per 80 issues; a failing call is an error, never no blockers. No network.
# Run: bash scripts/tests/issue-blockers.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export PATH="$tmp/bin:$PATH"; mkdir -p "$tmp/bin"
# gh stub: each GraphQL call is logged and answers $STUB_GQL; STUB_FAIL=1 makes it fail.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
args="$*"
if [ "${1:-}" = api ] && [ "${2:-}" = graphql ]; then
  echo "$args" >>"$LOG"; [ "${STUB_FAIL:-}" != 1 ] || { echo "gh: boom" >&2; exit 1; }
  cat "$STUB_GQL"; exit 0
fi
echo "unexpected: $args" >>"$LOG"; exit 1
SH
chmod +x "$tmp/bin/gh"
export LOG="$tmp/log"
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; fi; }
run() { : >"$LOG"; out="$(bash "$scripts/issue.sh" "$@" 2>&1)"; rc=$?; }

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

echo "issue-blockers: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
