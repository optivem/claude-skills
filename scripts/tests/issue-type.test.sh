#!/usr/bin/env bash
# Tests for scripts/issue-type.sh with `gh` stubbed (optivem/claude-skills#718): the type is set with REST
# (PATCH repos/<owner>/<repo>/issues/<N> with type=<name>), never GraphQL; a 422 is exit 3; reading prints the name.
# No network. Run: bash scripts/tests/issue-type.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp" </dev/null' EXIT
pass=0; fail=0
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH"
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }

# gh stub: records its arguments; a PATCH of o/r#1 answers the type, o/user#1 answers 422, o/r#9 fails otherwise.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_DIR/calls"
case "$*" in
  *graphql*) echo "gh stub: GraphQL refused" >&2; exit 1 ;;
  *"-X PATCH repos/o/r/issues/1 "*) typ="$(sed -n 's/.*-f type=\([^ ]*\).*/\1/p' <<<"$*")"; echo "$typ" ;;
  *"-X PATCH repos/o/user/issues/1 "*) echo 'gh: Validation Failed (HTTP 422)' >&2; exit 1 ;;
  *"-X PATCH repos/o/r/issues/9 "*) echo 'gh: Not Found (HTTP 404)' >&2; exit 1 ;;
  *"repos/o/r/issues/1 --jq"*) echo "Task" ;;
  *) echo "gh stub: unexpected $*" >&2; exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"

out="$(bash "$scripts/issue-type.sh" o/r#1 bug 2>&1)"; rc=$?
check "set: exit 0, names the type" '[ "$rc" = 0 ] && grep -qx "o/r#1 type: Bug" <<<"$out"'
check "set: REST PATCH with type=Bug" 'grep -q "api -X PATCH repos/o/r/issues/1 -f type=Bug" "$STUB_DIR/calls"'
check "set: no GraphQL call" '! grep -q graphql "$STUB_DIR/calls"'

out="$(bash "$scripts/issue-type.sh" o/user#1 Task 2>&1)"; rc=$?
check "422: exit 3 and the issue keeps no type" '[ "$rc" = 3 ] && grep -q "no issue type .Task." <<<"$out"'

out="$(bash "$scripts/issue-type.sh" o/r#9 Task 2>&1)"; rc=$?
check "other failure: exit 1 with the message" '[ "$rc" = 1 ] && grep -q "could not set the type of o/r#9" <<<"$out"'

out="$(bash "$scripts/issue-type.sh" o/r#1 2>&1)"; rc=$?
check "read: prints the type name" '[ "$rc" = 0 ] && [ "$out" = "Task" ]'

out="$(bash "$scripts/issue-type.sh" 2>&1)"; rc=$?
check "no arguments: exit 2" '[ "$rc" = 2 ]'

echo "issue-type.test.sh: $pass passed, $fail failed"
[ "$fail" = 0 ]
