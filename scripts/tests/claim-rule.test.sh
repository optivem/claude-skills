#!/usr/bin/env bash
# Tests for scripts/claim-rule.sh (optivem/claude-skills#1055) through its readers, `gh` and `run-ticket.sh` stubbed:
# priority.sh open-list, gh-optivem.sh tickets list --json and prework.sh. Own assignment with no claim, with a live
# claim, with a closed run's claim, somebody else's, both, In progress; a failed read is an error. No network.
# Run: bash scripts/tests/claim-rule.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export LOCK_GIT="$tmp/locks.git" LOCK_STUB="$(cd "$(dirname "$0")" && pwd)/ticket-lock-stub.sh"
pass=0; fail=0
export STUB_DIR="$tmp/stub" PATH="$tmp/bin:$PATH" HOME="$tmp/home" OPTIVEM_RUN_TICKET_SH="$tmp/run-ticket.sh"
mkdir -p "$STUB_DIR" "$tmp/bin" "$HOME" "$tmp/clone"
git -C "$tmp/clone" init -q && git -C "$tmp/clone" remote add origin https://github.com/o/r.git
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; fi; }

cat > "$OPTIVEM_RUN_TICKET_SH" <<'SH'
cat >/dev/null  # a reader of stdin must not eat the rule's candidate or claim lines
case "${!#}" in o/home#1) echo "live o/home#1 x" ;; o/home#2) echo "closed o/home#2" ;; *) exit 1 ;; esac
SH

# #1 own, no claim; #2 own, live claim; #3 own, closed run's claim; #4 another's; #5 both; #6 own, In progress;
# #7 own, no claim, labelled human; #8 nobody's; #9 own, no claim, a stale `decision` label (its body, longer than a Windows command line, says so).
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
issue() { jq -nc --argjson n "$1" --argjson a "$2" --arg s "${3:-Todo}" --arg l "${4:-}" '{number: $n, title: "t\($n)", state: "open",
  author_association: "OWNER", user: {login: "me"}, body: "## Done when\n- ok\n", comments: 0, status: {name: $s},
  assignees: ($a | map({login: .})), labels: ([$l | select(. != "") | {name: .}]), created_at: "2026-01-0\($n)T00:00:00Z",
  updated_at: "2026-01-09T00:00:00Z"}'; }
{ issue 1 '["me"]'; issue 2 '["Me"]'; issue 3 '["me"]'; issue 4 '["other"]'; issue 5 '["me","other"]'
  issue 6 '["me"]' 'In progress'; issue 7 '["me"]' Todo human; issue 8 '[]'
  issue 9 '["me"]' Todo decision | jq -c '.body = ("x" * 40000) + "\n## Decisions\n- No longer a decision\n"'; } | jq -s . > "$STUB_DIR/issues.json"
claim() { echo '[{"id":1,"body":"optivem-claim: run '"$2"'","created_at":"'"$now"'","user":{"login":"me"},"author_association":"OWNER"}]' > "$STUB_DIR/comments.$1"; }
claim 2 o/home#1; claim 3 o/home#2
# #2: a losing rival of another account took itself off after the claim, which says nothing about the claim.
echo '[{"event":"unassigned","assignee":{"login":"other"},"created_at":"2099-01-01T00:00:00Z"}]' > "$STUB_DIR/events.2"
# #1: a claim written by an account that can't write to the repo is no claim.
echo '[{"id":1,"body":"optivem-claim: run o/home#1","created_at":"'"$now"'","user":{"login":"x"},"author_association":"CONTRIBUTOR"}]' > "$STUB_DIR/comments.1"
# gh optivem's own list: an assigned ticket is never workable there.
jq -c '.[] | {ref: "o/r#\(.number)", number, title, priority: "P2", labels: [.labels[].name], assignees: [.assignees[].login],
  status: .status.name, parent: false, outside: false, workable: ((.assignees | length) == 0)}' "$STUB_DIR/issues.json" > "$STUB_DIR/list.jsonl"

cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in *"/git/"*) exec bash "$LOCK_STUB" "$@" ;; esac   # ticket locks (#1084)
if [ "$1" = optivem ]; then
  [ "$2" != --version ] || { echo "gh-optivem v99.0.0"; exit 0; }
  cat "$STUB_DIR/list.jsonl"; exit 0
fi
filter="" path=""
while [ $# -gt 0 ]; do case "$1" in --jq) filter="$2"; shift 2 ;; -H) shift 2 ;; -X) shift 2 ;; api|--paginate) shift ;; *) path="$1"; shift ;; esac; done
echo "$path" >> "$STUB_DIR/calls"
out() { if [ -n "$filter" ]; then jq -r "$filter"; else cat; fi; }
case "$path" in
  repos/o/r) echo '{"visibility":"private"}' | out ;;
  user) [ -z "${STUB_NO_USER:-}" ] || { echo "gh: HTTP 502" >&2; exit 1; }; echo '{"login":"me"}' | out ;;
  "repos/o/r/issues?state=open&per_page=100") out < "$STUB_DIR/issues.json" ;;
  repos/o/r/issues/[0-9]) jq --argjson n "${path##*/}" '.[] | select(.number == $n)' "$STUB_DIR/issues.json" | out ;;
  repos/o/r/issues/*/comments*) n="${path#repos/o/r/issues/}"; n="${n%%/*}"
    [ "$n" != "${STUB_NO_COMMENTS:-}" ] || { echo "gh: HTTP 502" >&2; exit 1; }
    cat "$STUB_DIR/comments.$n" 2>/dev/null | { [ -s "$STUB_DIR/comments.$n" ] && cat || echo '[]'; } | out ;;
  repos/o/r/issues/*/events*) n="${path#repos/o/r/issues/}"; n="${n%%/*}"
    { cat "$STUB_DIR/events.$n" 2>/dev/null || echo '[]'; } | out ;;
  repos/o/r/issues/*/dependencies/*) echo '[]' | out ;;
  *) echo "gh stub: unexpected path $path" >&2; exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"

pick() { jq -r "$1" <<<"$out" | tr -d '\r' | sort -n | tr '\n' ' '; }
free='1 3 '; work='1 3 8 9 '

: > "$STUB_DIR/calls"
out="$(bash "$scripts/priority.sh" -C "$tmp/clone" open-list 2>"$tmp/err")"; rc=$?
ok "open-list: exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "open-list: own_free only for own with no claim or a closed run's (got $(pick 'select(.own_free) | .number'))" "$([ "$(pick 'select(.own_free) | .number')" = '1 3 7 9 ' ]; echo $?)"
ok "open-list: workable is own_free without a holding label, and unassigned (got $(pick 'select(.workable) | .number'))" "$([ "$(pick 'select(.workable) | .number')" = "$work" ]; echo $?)"
ok "the login is read once" "$([ "$(grep -cx user "$STUB_DIR/calls")" = 1 ]; echo $?)"
ok "claims read only for this account's tickets not in progress" "$([ "$(grep -o 'issues/[0-9]*/comments' "$STUB_DIR/calls" | sort -u | tr -dc '0-9\n' | tr '\n' ' ')" = '1 2 3 7 9 ' ]; echo $?)"

out="$(bash "$scripts/gh-optivem.sh" tickets -C "$tmp/clone" list ready --json 2>"$tmp/err")"; rc=$?
ok "tickets list: exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "tickets list: same workable set (got $(pick 'select(.workable) | .number'))" "$([ "$(pick 'select(.workable) | .number')" = "$work" ]; echo $?)"

out="$(bash "$scripts/gh-optivem.sh" tickets -C "$tmp/clone" list intake --json 2>"$tmp/err")"; rc=$?
ok "tickets list intake (refine): same workable set (got $rc: $(pick 'select(.workable) | .number'))" "$([ "$rc" = 0 ] && [ "$(pick 'select(.workable) | .number')" = "$work" ]; echo $?)"

out="$(bash "$scripts/prework.sh" -C "$tmp/clone" o/r#1 o/r#2 o/r#3 o/r#4 o/r#5 o/r#6 2>"$tmp/err")"; rc=$?
ok "prework: exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "prework: own_free on the same two (got $(pick 'select(.own_free) | .ref | sub(".*#"; "")'))" "$([ "$(pick 'select(.own_free) | .ref | sub(".*#"; "")')" = "$free" ]; echo $?)"

out="$(STUB_NO_USER=1 bash "$scripts/priority.sh" -C "$tmp/clone" open-list 2>"$tmp/err")"; rc=$?
ok "login unreadable: an error, no list (got $rc)" "$([ "$rc" != 0 ] && [ -z "$out" ] && grep -q 'could not read the current account' "$tmp/err"; echo $?)"
out="$(STUB_NO_COMMENTS=1 bash "$scripts/gh-optivem.sh" tickets -C "$tmp/clone" list ready --json 2>"$tmp/err")"; rc=$?
ok "comments unreadable: an error, no list (got $rc)" "$([ "$rc" != 0 ] && [ -z "$out" ] && grep -q 'could not read the comments of o/r#1' "$tmp/err"; echo $?)"

# Translated Decisions heading (optivem/claude-skills#1071): "No longer a decision" under it frees the ticket too.
jq 'map(if .number == 9 then .body = "## Odluke\n- No longer a decision\n" else . end)' "$STUB_DIR/issues.json" > "$STUB_DIR/issues.tr" && mv "$STUB_DIR/issues.tr" "$STUB_DIR/issues.json"
mkdir -p "$tmp/clone/.claude"; echo '{"headings":{"decisions":["Odluke"]}}' > "$tmp/clone/.claude/optivem.json"
out="$(bash "$scripts/priority.sh" -C "$tmp/clone" open-list 2>"$tmp/err")"
ok "open-list, translated Decisions: same workable set (got $(pick 'select(.workable) | .number'): $(cat "$tmp/err"))" "$([ "$(pick 'select(.workable) | .number')" = "$work" ]; echo $?)"
out="$(bash "$scripts/gh-optivem.sh" tickets -C "$tmp/clone" list ready --json 2>"$tmp/err")"
ok "tickets list, translated Decisions: same workable set (got $(pick 'select(.workable) | .number'): $(cat "$tmp/err"))" "$([ "$(pick 'select(.workable) | .number')" = "$work" ]; echo $?)"
rm "$tmp/clone/.claude/optivem.json"

# A ticket's lock holds an own assignment like a claim comment (optivem/claude-skills#1084); a closed run's does not.
lock() { bash "$scripts/ticket-lock.sh" "$@" >/dev/null || exit 1; }
own_free() { out="$(bash "$scripts/priority.sh" -C "$tmp/clone" open-list 2>"$tmp/err")"; pick 'select(.own_free) | .number'; }
lock take o/r#1 --run o/home#1 --login me
got="$(own_free)"; ok "a live run's lock holds the ticket (got $got: $(cat "$tmp/err"))" "$([ "$got" = '3 7 9 ' ]; echo $?)"
lock release o/r#1 --any; lock take o/r#1 --run o/home#2 --login me
got="$(own_free)"; ok "a closed run's lock does not (got $got: $(cat "$tmp/err"))" "$([ "$got" = '1 3 7 9 ' ]; echo $?)"

printf 'claim-rule: %d passed, %d failed\n' "$pass" "$fail"; [ "$fail" -eq 0 ]
