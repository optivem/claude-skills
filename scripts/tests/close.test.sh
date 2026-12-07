#!/usr/bin/env bash
# Tests for scripts/close.sh with `gh` stubbed: comments, then closes with the reason (default completed;
# --reason not_planned); an already closed issue is left alone; a bad reason is usage (exit 2).
# No network. Run: bash scripts/tests/close.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH"
export HOME="$tmp/home"; mkdir -p "$HOME"
export OPTIVEM_STATUS_SOURCE=board   # the cases below close on a board: no status label is touched

# gh stub: o/r#1 is open, o/r#2 closed; every call is logged to $STUB_DIR/calls.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_DIR/calls"
case "$*" in
  "api repos/o/r/issues/1 --jq .state") echo open ;;
  "api repos/o/r/issues/2 --jq .state") echo closed ;;
  "api repos/o/r/issues/3 --jq .state") echo closed ;;
  "api repos/o/r/issues/2 --jq .labels[].name") echo "status: done" ;;
  "api repos/o/r/issues/3 --jq .labels[].name") echo "status: in-progress" ;;
  "api -X POST repos/o/r/issues/3/labels -f labels[]=status: done") echo "{}" ;;
  "api -X DELETE repos/o/r/issues/3/labels/status%3A%20in-progress") echo "{}" ;;
  "api repos/o/r/issues/1/comments -F body=@"*) echo https://x ;;
  "api -X PATCH repos/o/r/issues/1 "*) echo closed ;;
  "api repos/o/r/issues/1 --jq .labels[].name") printf "%s
" "status: in-progress" "P1" ;;
  "api repos/o/r/labels/status%3A%20done") echo "{}" ;;
  "api -X POST repos/o/r/issues/1/labels -f labels[]=status: done") echo "{}" ;;
  "api -X DELETE repos/o/r/issues/1/labels/status%3A%20in-progress") echo "{}" ;;
  *) echo "gh stub: unexpected: $*" >&2; exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"
printf 'Done: proof\n' > "$tmp/c.md"

ok() {  # $1 description, $2 condition result
  if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi
}
run() { rm -f "$STUB_DIR/calls"; out="$(bash "$scripts/close.sh" "$@" 2>"$tmp/err")"; rc=$?; }

case="default reason"
run o/r#1 "$tmp/c.md"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "comment before close" "$(grep -n . "$STUB_DIR/calls" | grep -E 'comments|PATCH' | cut -d: -f2 | grep -q 'comments' && sed -n '$p' "$STUB_DIR/calls" | grep -q PATCH; echo $?)"
ok "closed as completed" "$(grep -q 'state_reason=completed' "$STUB_DIR/calls"; echo $?)"
ok "prints closed" "$([ "$out" = 'closed o/r#1' ]; echo $?)"

case="--reason not_planned"
run o/r#1 "$tmp/c.md" --reason not_planned
ok "exit 0 (got $rc)" "$rc"
ok "closed as not_planned" "$(grep -q 'state_reason=not_planned' "$STUB_DIR/calls"; echo $?)"

case="already closed"
run o/r#2 "$tmp/c.md"
ok "exit 0 (got $rc)" "$rc"
ok "no comment, no PATCH" "$(! grep -qE 'comments|PATCH' "$STUB_DIR/calls"; echo $?)"
ok "says so" "$([ "$out" = 'already closed o/r#2' ]; echo $?)"

case="bad reason"
run o/r#1 "$tmp/c.md" --reason wontfix
ok "usage exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"
ok "no gh call" "$([ ! -f "$STUB_DIR/calls" ]; echo $?)"

case="label mode moves the closed ticket to done (optivem/claude-skills#355)"
export OPTIVEM_STATUS_SOURCE=labels
run o/r#1 "$tmp/c.md"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "closed first, then the done label added" "$(grep -n . "$STUB_DIR/calls" | grep -F -e PATCH -e "=status: done" | cut -d: -f2- | head -1 | grep -q PATCH; echo $?)"
ok "done label added" "$(grep -qF "POST repos/o/r/issues/1/labels -f labels[]=status: done" "$STUB_DIR/calls"; echo $?)"
ok "in-progress label removed" "$(grep -q "DELETE repos/o/r/issues/1/labels/status%3A%20in-progress" "$STUB_DIR/calls"; echo $?)"
ok "says moved" "$(grep -q "moved o/r#1 to done" <<<"$out"; echo $?)"

case="label mode, already closed with status: done: no label write"
run o/r#2 "$tmp/c.md"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "says already closed" "$(grep -q 'already closed o/r#2' <<<"$out"; echo $?)"
ok "no comment, PATCH or label write" "$(! grep -qE 'comments|PATCH|POST|DELETE' "$STUB_DIR/calls"; echo $?)"

case="label mode, already closed with a stale status: retry fixes the label"
run o/r#3 "$tmp/c.md"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "no comment or PATCH" "$(! grep -qE 'comments|PATCH' "$STUB_DIR/calls"; echo $?)"
ok "done label added, in-progress removed" "$(grep -qF 'POST repos/o/r/issues/3/labels' "$STUB_DIR/calls" && grep -qF 'DELETE repos/o/r/issues/3/labels/status%3A%20in-progress' "$STUB_DIR/calls"; echo $?)"

case="status source unknown: fails loud after the close"
export OPTIVEM_STATUS_SOURCE=bogus   # board.sh source dies on it
run o/r#1 "$tmp/c.md"
ok "exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
ok "closed anyway" "$(grep -q PATCH "$STUB_DIR/calls"; echo $?)"
ok "message names the problem" "$(grep -q 'could not determine the status source' "$tmp/err"; echo $?)"

echo "close: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
