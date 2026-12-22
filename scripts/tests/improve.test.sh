#!/usr/bin/env bash
# Tests for `improve.sh file [--type <T>]` (optivem/claude-skills#159) with `gh` stubbed:
# the type goes into the create call; an owner that refuses it gets the issue filed without it; a bad type is usage.
# No network. Run: bash scripts/tests/improve.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0

export HOME="$tmp/home"; mkdir -p "$HOME"   # no user settings: improvementRepo is the default
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH"

# gh stub: an issue create is logged to $STUB_DIR/create (one line of args per call); with STUB_REFUSE_TYPE=1 a
# create that carries type= fails. `optivem tickets move` is logged to $STUB_DIR/move and fails with STUB_REFUSE_MOVE=1.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  "api -X POST repos/optivem/claude-skills/issues "*)
    printf '%s\n' "$*" >> "$STUB_DIR/create"
    if [ "${STUB_REFUSE_PRIO:-}" = 1 ] && [[ "$*" == *"labels[]=P"* ]]; then echo "HTTP 422" >&2; exit 1; fi
    if [ "${STUB_REFUSE_TYPE:-}" = 1 ] && [[ "$*" == *"type="* ]]; then echo "HTTP 422" >&2; exit 1; fi
    echo "https://github.com/optivem/claude-skills/issues/9" ;;
  "optivem --version") echo "gh-optivem v1.15.2" ;;
  "optivem tickets move "*)
    if [ "${STUB_REFUSE_MOVE:-}" = 1 ]; then echo "ERROR: HTTP 403" >&2; exit 1; fi
    printf '%s\n' "$*" >> "$STUB_DIR/move"; echo "$4 Backlog" ;;
  *) echo "gh stub: unexpected: $*" >&2; exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"
printf 'body\n' > "$tmp/body.md"

ok() {  # $1 description, $2 condition result
  if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi
}
run() {
  rm -f "$STUB_DIR/create" "$STUB_DIR/move"
  out="$(cd "$tmp" && bash "$scripts/improve.sh" "$@" 2>"$tmp/err")"; rc=$?
}

case="with --type"
run file --type Bug "x: y" "$tmp/body.md"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "prints the URL" "$([ "$out" = https://github.com/optivem/claude-skills/issues/9 ]; echo $?)"
ok "one create, with type=Bug and from-users" "$([ "$(wc -l <"$STUB_DIR/create")" -eq 1 ] && grep -q 'type=Bug' "$STUB_DIR/create" && grep -q 'labels\[\]=from-users' "$STUB_DIR/create"; echo $?)"

ok "then moved to Backlog in the improvement repo" "$([ "$(cat "$STUB_DIR/move")" = 'optivem tickets move https://github.com/optivem/claude-skills/issues/9 backlog --repo optivem/claude-skills' ] && grep -q 'set to Backlog on optivem/claude-skills (Backlog)' "$tmp/err"; echo $?)"
STUB_REFUSE_MOVE=1 run file --type Bug "x: y" "$tmp/body.md"
ok "a refused move: still filed (got $rc), and says it is not in Backlog" "$([ "$rc" -eq 0 ] && grep -q 'not set to Backlog on optivem/claude-skills (ERROR: HTTP 403)' "$tmp/err"; echo $?)"

case="type refused"
STUB_REFUSE_TYPE=1 run file --type Bug "x: y" "$tmp/body.md"
ok "exit 0 (got $rc)" "$rc"
ok "retried without the type" "$([ "$(wc -l <"$STUB_DIR/create")" -eq 2 ] && ! sed -n 2p "$STUB_DIR/create" | grep -q 'type='; echo $?)"
ok "says it" "$(grep -q 'without the issue type Bug' "$tmp/err"; echo $?)"

case="without --type"
run file "x: y" "$tmp/body.md"
ok "exit 0 (got $rc)" "$rc"
ok "no type in the create" "$(! grep -q 'type=' "$STUB_DIR/create"; echo $?)"

case="bad type"
run file --type Epic "x: y" "$tmp/body.md"
ok "usage exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"
ok "nothing filed" "$([ ! -f "$STUB_DIR/create" ]; echo $?)"

case="priority label"
run file "x: y" "$tmp/body.md"
ok "P2 by default" "$(grep -q 'labels\[\]=P2' "$STUB_DIR/create"; echo $?)"
run file --priority P1 "x: y" "$tmp/body.md"
ok "P1 when asked" "$(grep -q 'labels\[\]=P1' "$STUB_DIR/create"; echo $?)"
STUB_REFUSE_PRIO=1 run file --type Bug "x: y" "$tmp/body.md"
ok "exit 0 (got $rc)" "$rc"
ok "retried without the label, type kept" "$(! tail -1 "$STUB_DIR/create" | grep -q 'labels\[\]=P' && tail -1 "$STUB_DIR/create" | grep -q 'type=Bug'; echo $?)"
ok "says it" "$(grep -q 'without the priority label P2' "$tmp/err"; echo $?)"
run file --priority P9 "x: y" "$tmp/body.md"
ok "bad priority is usage (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"

echo "improve: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
