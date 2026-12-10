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

# gh stub: o/r#1 is open (status In progress), o/r#2 closed (Done), o/r#3 closed (In progress); every call is logged.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_DIR/calls"
case "$*" in
  "api repos/o/r/issues/1 --jq .state") echo open ;;
  "api repos/o/r/issues/2 --jq .state") echo closed ;;
  "api repos/o/r/issues/3 --jq .state") echo closed ;;
  "api -H X-GitHub-Api-Version: 2026-03-10 repos/o/r/issues/1 --jq .status.name // \"\"") [ -z "${STUB_GET_FAIL:-}" ] || exit 1; echo "In progress" ;;
  "api -H X-GitHub-Api-Version: 2026-03-10 repos/o/r/issues/2 --jq .status.name // \"\"") echo Done ;;
  "api -H X-GitHub-Api-Version: 2026-03-10 repos/o/r/issues/3 --jq .status.name // \"\"") echo "In progress" ;;
  "api -H X-GitHub-Api-Version: 2026-03-10 -X PATCH repos/o/r/issues/"[13]" -f status=Done") echo "{}" ;;
  "api repos/o/r/issues/1/comments -F body=@"*) echo https://x ;;
  "api -X PATCH repos/o/r/issues/1 "*) echo closed ;;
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
ok "prints closed" "$([ "$(head -1 <<<"$out")" = 'closed o/r#1' ]; echo $?)"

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

case="the closed ticket's status is set to Done (optivem/claude-skills#355, #259)"
run o/r#1 "$tmp/c.md"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "closed first, then the status set" "$(grep -n PATCH "$STUB_DIR/calls" | head -1 | grep -q 'state=closed'; echo $?)"
ok "status set to Done" "$(grep -qF 'PATCH repos/o/r/issues/1 -f status=Done' "$STUB_DIR/calls"; echo $?)"
ok "says moved" "$(grep -q "moved o/r#1 to Done" <<<"$out"; echo $?)"

case="already closed and Done: no write"
run o/r#2 "$tmp/c.md"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "no comment or PATCH" "$(! grep -qE 'comments|PATCH' "$STUB_DIR/calls"; echo $?)"

case="already closed with a stale status: a retry sets Done"
run o/r#3 "$tmp/c.md"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "no comment, only the status PATCH" "$(! grep -q comments "$STUB_DIR/calls" && grep -qF 'PATCH repos/o/r/issues/3 -f status=Done' "$STUB_DIR/calls"; echo $?)"

case="status unreadable: fails loud after the close"
STUB_GET_FAIL=1 run o/r#1 "$tmp/c.md"
ok "exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
ok "closed anyway" "$(grep -q 'state=closed' "$STUB_DIR/calls"; echo $?)"
ok "message names the problem" "$(grep -q 'could not read its status' "$tmp/err"; echo $?)"

echo "close: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
