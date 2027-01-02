#!/usr/bin/env bash
# Tests for scripts/waiting-limit.sh with a stubbed `gh` (optivem/claude-skills#1112). No network. Run: bash scripts/tests/waiting-limit.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0

export HOME="$tmp/home"; mkdir -p "$HOME"   # no user settings
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH"
export OPTIVEM_GH_SLEEP=true OPTIVEM_GH_WAIT_LOG="$tmp/waits.log" OPTIVEM_GH_TRIES=1
unset OPTIVEM_GH_PACE
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/calls.log"
filter=""
while [ $# -gt 0 ]; do case "$1" in --jq) filter="$2"; shift 2 ;; *) shift ;; esac; done
[ -f "$STUB_DIR/issues.json" ] || { echo "gh: HTTP 502 bad gateway" >&2; exit 1; }
jq -c "$filter" "$STUB_DIR/issues.json"
SH
# sleep stub for --wait: the user deploys while the run waits.
cat > "$tmp/bin/deploy.sh" <<'SH'
#!/usr/bin/env bash
echo "$1" >> "$STUB_DIR/sleeps.log"
echo '[]' > "$STUB_DIR/issues.json"
SH
chmod +x "$tmp/bin/gh" "$tmp/bin/deploy.sh"

repo="$tmp/repo"; mkdir -p "$repo/.claude"
git -C "$repo" init -q
git -C "$repo" remote add origin https://github.com/o/r.git
limit() { printf '{"implement": {"waitingLimit": %s}}\n' "$1" > "$repo/.claude/optivem.json"; }

# Waiting: #1 In review (also with a question: once), #2 In review, #3 an unanswered question. Not waiting: #4 answered
# under Decisions, #5 ticked, #6 deferred, #7 an outside account's, #8 a PR, #9 a run ticket, #10 no question, #11 a box
# in a code block (optivem/claude-skills#1130).
issues() {
  cat > "$STUB_DIR/issues.json" <<'JSON'
[
 {"number": 1, "status": {"name": "In review"}, "author_association": "OWNER", "labels": [], "body": "## Open questions\n- [ ] Which one?"},
 {"number": 2, "status": {"name": "in review"}, "author_association": "OWNER", "labels": [], "body": null},
 {"number": 3, "status": {"name": "Backlog"}, "author_association": "OWNER", "labels": [], "body": "## Open questions\r\n- [ ] Which queue? - Recommended: A\r\n"},
 {"number": 4, "status": {"name": "Todo"}, "author_association": "OWNER", "labels": [], "body": "## Open questions\n- [ ] Which store?\n## Decisions\n- Which store?: disk"},
 {"number": 5, "author_association": "OWNER", "labels": [], "body": "## Open questions\n- [x] Which?"},
 {"number": 6, "author_association": "OWNER", "labels": [{"name": "deferred"}], "body": "## Open questions\n- [ ] Later?"},
 {"number": 7, "author_association": "NONE", "labels": [], "body": "## Open questions\n- [ ] Spam?"},
 {"number": 8, "pull_request": {}, "status": {"name": "In review"}, "author_association": "OWNER", "labels": [], "body": ""},
 {"number": 9, "status": {"name": "In review"}, "author_association": "OWNER", "labels": [{"name": "run"}], "body": ""},
 {"number": 10, "status": {"name": "Todo"}, "author_association": "OWNER", "labels": [], "body": "text"},
 {"number": 11, "author_association": "OWNER", "labels": [], "body": "## Open questions\n```\n- [ ] Example?\n```"}
]
JSON
}

run() { : > "$STUB_DIR/calls.log"; rc=0; out="$(bash "$scripts/waiting-limit.sh" -C "$repo" "$@" 2>&1)" || rc=$?; }
check() { # <name> <condition>
  if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (rc=$rc, out=$out)"; fi
}

issues
limit 4; run
check "below the limit: go on" '[ $rc -eq 0 ] && [[ "$out" == ok*"3 waiting"* ]]'
limit 3; run
check "at the limit: go on" '[ $rc -eq 0 ] && [[ "$out" == ok*"3 waiting"* ]]'
limit 2; run
check "above the limit: no new ticket" '[ $rc -eq 1 ] && [[ "$out" == over*"3 tickets wait"* ]]'
check "above: each ticket once, and what frees it" '[[ "$out" == *"in review 2 (#1, #2), unanswered questions 1 (#3)"*"To free it"* ]]'
limit null; run
check "no number: no output, no GitHub call" '[ $rc -eq 0 ] && [ -z "$out" ] && [ ! -s "$STUB_DIR/calls.log" ]'
rm "$repo/.claude/optivem.json"; run
check "nothing set (the default): no GitHub call" '[ $rc -eq 0 ] && [ -z "$out" ] && [ ! -s "$STUB_DIR/calls.log" ]'
rm "$STUB_DIR/issues.json"; limit 0; run
check "unreadable count: said with the reason, never zero" '[ $rc -eq 3 ] && [[ "$out" == unread*"could not be counted: "?* ]] && [[ "$out" != *"0 waiting"* ]]'
limit '"many"'; run
check "a bad setting is an error" '[ $rc -eq 2 ] && [[ "$out" == *"not a whole number"* ]]'
issues; limit 2; export OPTIVEM_WAITING_SLEEP="$tmp/bin/deploy.sh"; run --wait 900
check "--wait goes on when the count drops" '[ $rc -eq 0 ] && [[ "$out" == ok*"0 waiting"* ]] && [ "$(grep -c . "$STUB_DIR/sleeps.log")" -eq 1 ]'
issues; export OPTIVEM_WAITING_SLEEP=true; run --wait 600
check "--wait gives up still over" '[ $rc -eq 1 ] && [[ "$out" == over* ]]'

echo "waiting-limit tests: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
