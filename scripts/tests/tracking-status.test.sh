#!/usr/bin/env bash
# Tests for scripts/tracking-status.sh (optivem/claude-skills#390) with `gh` stubbed: one `<ref> - done | deferred |
# waiting` line per checklist line of the tracking issue. No network. Run: bash scripts/tests/tracking-status.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
mkdir -p "$tmp/bin"; export PATH="$tmp/bin:$PATH"

# gh stub: o/r#40 is the tracking issue; o/r#2 is deferred, o/r#3 has other labels; o/r#99 cannot be read.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
filter="" path=""
while [ $# -gt 0 ]; do
  case "$1" in --jq) filter="$2"; shift 2 ;; api) shift ;; *) path="$1"; shift ;; esac
done
case "$path" in
  repos/o/r/issues/40) data='{"body":"Last audit: never\n- [x] o/r#1 Done one\n- [ ] o/r#2 Deferred two\n  - [ ] o/r#3 Waiting three\n- [X] p/q#4 Done four\nTable | not a line\n- [ ] no ref here"}' ;;
  repos/o/r/issues/41) data='{"body":"- [ ] o/r#99 Unreadable"}' ;;
  repos/o/r/issues/2) data='{"labels":[{"name":"P1"},{"name":"deferred"}]}' ;;
  repos/o/r/issues/3) data='{"labels":[{"name":"P2"}]}' ;;
  *) echo "gh stub: unexpected: $path" >&2; exit 1 ;;
esac
jq -r "$filter" <<<"$data"
SH
chmod +x "$tmp/bin/gh"

ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi; }
run() { out="$(bash "$scripts/tracking-status.sh" "$@" 2>"$tmp/err" | tr -d '\r')"; rc=${PIPESTATUS[0]}; }

case="mixed checklist"
run o/r#40
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "one line per ticket, in order" "$([ "$out" = "$(printf '%s\n' 'o/r#1 - done' 'o/r#2 - deferred' 'o/r#3 - waiting' 'p/q#4 - done')" ]; echo $?)"

case="unreadable ticket"
run o/r#41
ok "exit 1 naming the ticket" "$([ "$rc" = 1 ] && grep -q 'could not read the labels of o/r#99' "$tmp/err"; echo $?)"

case="bad ref"
run nonsense
ok "exit 2" "$([ "$rc" = 2 ]; echo $?)"
run
ok "no argument: exit 2" "$([ "$rc" = 2 ]; echo $?)"

echo "tracking-status: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
