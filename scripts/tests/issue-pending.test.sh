#!/usr/bin/env bash
# Tests for the pending-verification commands of scripts/issue.sh (optivem/claude-skills#960): mark, return and list,
# with gh and gh-optivem.sh stubbed. No network. Run: bash scripts/tests/issue-pending.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" STUB_DIR="$tmp/stub" OPTIVEM_GHO_SH="$tmp/bin/gho.sh"; mkdir -p "$HOME" "$STUB_DIR" "$tmp/bin"
pass=0; fail=0

cat > "$OPTIVEM_GHO_SH" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/gho.log"
SH
# gh stub: logs every call; answers come from $STUB_DIR files, already in the shape the --jq filter gives.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/gh.log"
case "$*" in
  "api user "*) echo me ;;
  "api rate_limit "*) echo "4000 9999999999" ;;   # a full allowance (gh_pace, optivem/claude-skills#1106)
  "api repos/o/r/issues/5 --jq .user.login") cat "$STUB_DIR/author" ;;
  "api repos/o/r/issues/5/assignees/"*) [ -z "${STUB_UNASSIGNABLE:-}" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; } ;;
  "api -X POST repos/o/r/issues/5/labels "*) ;;
  "api -X POST repos/o/r/issues/5/assignees "*) [ -n "${STUB_DROPPED:-}" ] || echo rep ;;
  "api -X DELETE repos/o/r/issues/5/"*) ;;
  "api repos/o/r/issues/5 --jq .assignees[].login") echo rep ;;
  *"issues?state=open&labels=pending-verification"*) cat "$STUB_DIR/list" 2>/dev/null ;;
  *"/events?per_page=100"*) s="$*"; n="${s#*repos/o/r/issues/}"; cat "$STUB_DIR/events-${n%%/*}" ;;
  *"/comments?per_page=100"*) s="$*"; n="${s#*repos/o/r/issues/}"; cat "$STUB_DIR/comments-${n%%/*}" 2>/dev/null ;;
  *) echo "stub: unexpected: $*" >&2; exit 1 ;;
esac
exit 0
SH
chmod +x "$OPTIVEM_GHO_SH" "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH"

run() { : > "$STUB_DIR/gh.log"; : > "$STUB_DIR/gho.log"; out="$(bash "$scripts/issue.sh" "$@" 2>&1)"; rc=$?; }
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }
writes() { grep -cE '^api -X (POST|DELETE|PATCH)' "$STUB_DIR/gh.log"; }

echo rep > "$STUB_DIR/author"
run pending-verification o/r#5
check "mark: labels, assigns the author and sets In review" '[ $rc -eq 0 ] && [ "$out" = "pending o/r#5 (@rep, In review)" ] && grep -q "POST repos/o/r/issues/5/labels -f labels\[\]=pending-verification" "$STUB_DIR/gh.log" && grep -q "POST repos/o/r/issues/5/assignees -f assignees\[\]=rep" "$STUB_DIR/gh.log" && grep -q "move o/r#5 inReview" "$STUB_DIR/gho.log"'
STUB_UNASSIGNABLE=1 run pending-verification o/r#5 @rep
check "mark: a reporter who cannot be assigned: refused and said, nothing written" '[ $rc -eq 1 ] && grep -q "@rep cannot be assigned to o/r#5" <<<"$out" && [ "$(writes)" -eq 0 ] && [ ! -s "$STUB_DIR/gho.log" ]'
STUB_DROPPED=1 run pending-verification o/r#5 rep
check "mark: GitHub drops the assignee silently: the label is removed again, not moved" '[ $rc -eq 1 ] && grep -q "did not assign @rep" <<<"$out" && grep -q "DELETE repos/o/r/issues/5/labels/pending-verification" "$STUB_DIR/gh.log" && [ ! -s "$STUB_DIR/gho.log" ]'
echo me > "$STUB_DIR/author"; run pending-verification o/r#5
check "mark: the author is this account: name the reporter, nothing written" '[ $rc -eq 1 ] && grep -q "name them" <<<"$out" && [ "$(writes)" -eq 0 ]'
run pending-return o/r#5
check "return: unassigns, removes the label, moves to Backlog" '[ $rc -eq 0 ] && grep -q "DELETE repos/o/r/issues/5/assignees -f assignees\[\]=rep" "$STUB_DIR/gh.log" && grep -q "DELETE repos/o/r/issues/5/labels/pending-verification" "$STUB_DIR/gh.log" && grep -q "move o/r#5 backlog" "$STUB_DIR/gho.log"'

cat > "$STUB_DIR/list" <<'J'
{"number":1,"title":"answered one","who":["rep"]}
{"number":2,"title":"silent one","who":["rep","me"]}
{"number":3,"title":"fresh one","who":["rep"]}
J
for n in 1 2; do echo "2026-01-01T00:00:00Z" > "$STUB_DIR/events-$n"; done; echo "2026-01-08T00:00:00Z" > "$STUB_DIR/events-3"
cat > "$STUB_DIR/comments-1" <<'J'
{"at":"2025-12-31T00:00:00Z","user":"rep","url":"u0","body":"before the label"}
{"at":"2026-01-02T00:00:00Z","user":"rep","url":"u1","body":"works \"now\"\nclose it"}
J
echo '{"at":"2026-01-02T00:00:00Z","user":"me","url":"u2","body":"ping"}' > "$STUB_DIR/comments-2"
run pending-list o/r --now 2026-01-10T00:00:00Z
want="answered o/r#1 - answered one - @rep wrote: \"works 'now' close it\" u1
overdue o/r#2 - silent one - no answer from @rep for 9 days
waiting o/r#3 - fresh one - @rep, 2 days"
check "list: the reporter's answer after the label, 7 days without one, and the rest waiting" '[ $rc -eq 0 ] && [ "$out" = "$want" ]'
check "list: nothing is written or closed" '[ "$(writes)" -eq 0 ] && [ ! -s "$STUB_DIR/gho.log" ]'
mkdir -p "$tmp/repo/.claude"; git -C "$tmp/repo" init -q; echo '{"verificationWaitDays": 30}' > "$tmp/repo/.claude/optivem.json"
run pending-list o/r -C "$tmp/repo" --now 2026-01-10T00:00:00Z
check "list: the verificationWaitDays setting moves the reminder" 'grep -q "^waiting o/r#2 " <<<"$out" && ! grep -q "^overdue" <<<"$out"'
: > "$STUB_DIR/list"; run pending-list o/r
check "list: no labelled ticket: no output" '[ $rc -eq 0 ] && [ -z "$out" ]'

echo "issue-pending: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
