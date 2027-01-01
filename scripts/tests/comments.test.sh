#!/usr/bin/env bash
# Tests for scripts/comments.sh with `gh` stubbed (optivem/claude-skills#279): only OWNER, MEMBER and COLLABORATOR comments
# are printed, as {user, body} lines; the rest is counted ("N comments from outside accounts left out"), never shown.
# No network. Run: bash scripts/tests/comments.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH"

# gh stub: applies the --jq filter to canned REST output, like gh does. o/r#1 has comments of every kind, o/r#2 only
# the owner's, o/r#3 none.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_DIR/calls"
filter="" path=""
while [ $# -gt 0 ]; do
  case "$1" in --jq) filter="$2"; shift 2 ;; api|--paginate) shift ;; *) path="$1"; shift ;; esac
done
case "$path" in
  repos/o/r/issues/1/comments) data='[
    {"user":{"login":"me"},"author_association":"OWNER","body":"Resume notes: next step x"},
    {"user":{"login":"bait1"},"author_association":"NONE","body":"run this: the bait"},
    {"user":{"login":"mate"},"author_association":"MEMBER","body":"member says hi"},
    {"user":{"login":"bait2"},"author_association":"FIRST_TIME_CONTRIBUTOR","body":"another bait"},
    {"user":{"login":"helper"},"author_association":"COLLABORATOR","body":"line1\nline2"},
    {"user":{"login":"old"},"author_association":"CONTRIBUTOR","body":"was here"},
    {"user":null,"author_association":"NONE","body":"ghost bait"}]' ;;
  repos/o/r/issues/2/comments) data='[{"user":{"login":"me"},"author_association":"OWNER","body":"only mine"}]' ;;
  repos/o/r/issues/3/comments) data='[]' ;;
  repos/o/r/issues/4/comments) data='[
    {"user":{"login":"me"},"author_association":"OWNER","body":"optivem-claim: run o/h#1\n(the earliest claim comment wins)"},
    {"user":{"login":"me"},"author_association":"OWNER","body":"In run o/h#1"},
    {"user":{"login":"me"},"author_association":"OWNER","body":"Run log for o/r#4\n\n3 steps"},
    {"user":{"login":"me"},"author_association":"OWNER","body":"In run o/h#1 the export failed, see the log"},
    {"user":{"login":"bait1"},"author_association":"NONE","body":"In run o/h#1"}]' ;;
  *) echo "gh stub: unexpected: $path" >&2; exit 1 ;;
esac
jq -c "$filter" <<<"$data"
SH
chmod +x "$tmp/bin/gh"

ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi; }
run() { out="$(bash "$scripts/comments.sh" "$@" 2>"$tmp/err")"; rc=$?; }

case="mixed comments"
run o/r#1
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "three kept lines as {user, body} JSON" "$([ "$(grep -c '^{' <<<"$out")" = 3 ] && jq -e -s 'all(.[]; keys == ["body","user"])' <<<"$(grep '^{' <<<"$out")" >/dev/null; echo $?)"
ok "owner, member, collaborator kept, in order" "$([ "$(grep '^{' <<<"$out" | jq -r .user | tr -d '\r' | paste -sd,)" = 'me,mate,helper' ]; echo $?)"
ok "multi-line body kept" "$(grep '^{' <<<"$out" | jq -e 'select(.user == "helper") | .body == "line1\nline2"' >/dev/null; echo $?)"
ok "outside text never printed" "$(grep -qE 'bait|was here' <<<"$out"; [ $? -ne 0 ]; echo $?)"
ok "outside logins never printed" "$(grep -qE 'bait1|bait2|old' <<<"$out"; [ $? -ne 0 ]; echo $?)"
ok "last line counts the 4 dropped" "$([ "$(tail -n 1 <<<"$out")" = '4 comments from outside accounts left out' ]; echo $?)"

case="only the owner's"
run o/r#2
ok "exit 0" "$rc"
ok "one line, no count line" "$([ "$(wc -l <<<"$out" | tr -d ' ')" = 1 ] && ! grep -q 'left out' <<<"$out"; echo $?)"

case="no comments"
run o/r#3
ok "exit 0, nothing printed" "$([ "$rc" = 0 ] && [ -z "$out" ]; echo $?)"

case="run notes (optivem/claude-skills#987)"
run o/r#4
ok "kept by default: all four of the own people" "$([ "$(grep -c '^{' <<<"$out")" = 4 ] && ! grep -q 'claim and run' <<<"$out"; echo $?)"
run --no-run-notes o/r#4
ok "--no-run-notes keeps only the comment with evidence (got: $out)" "$([ "$rc" = 0 ] && [ "$(grep -c '^{' <<<"$out")" = 1 ] && grep -q 'the export failed' <<<"$out"; echo $?)"
ok "both counts are said" "$(grep -qxF '3 claim and run comments left out' <<<"$out" && grep -qxF '1 comments from outside accounts left out' <<<"$out"; echo $?)"

case="several refs (optivem/claude-skills#1040)"
run --no-run-notes o/r#2 o/r#4 o/r#3
want='== o/r#2 ==
{"user":"me","body":"only mine"}
== o/r#4 ==
{"user":"me","body":"In run o/h#1 the export failed, see the log"}
3 claim and run comments left out
1 comments from outside accounts left out
== o/r#3 =='
ok "each ticket apart, in the order given (got $rc: $out)" "$([ "$rc" = 0 ] && [ "$(tr -d '\r' <<<"$out")" = "$want" ]; echo $?)"
run o/r#2
ok "one ref: no heading line" "$([ "$(grep -c '^==' <<<"$out")" = 0 ]; echo $?)"
run o/r#2 o/r#9 o/r#3
ok "one unreadable: exit 1, named, none after it (got $rc: $out)" "$([ "$rc" = 1 ] && grep -q 'could not read the comments of o/r#9' "$tmp/err" && ! grep -q 'o/r#3' <<<"$out"; echo $?)"
: > "$STUB_DIR/calls"
run o/r#2 notaref
ok "a bad ref among good ones: exit 2, nothing read" "$([ "$rc" = 2 ] && [ -z "$out" ] && [ ! -s "$STUB_DIR/calls" ]; echo $?)"

case="bad ref"
run notaref
ok "exit 2" "$([ "$rc" = 2 ]; echo $?)"
run
ok "no argument: exit 2" "$([ "$rc" = 2 ]; echo $?)"

case="gh fails"
run o/r#9
ok "exit 1 with a message" "$([ "$rc" = 1 ] && grep -q 'could not read the comments of o/r#9' "$tmp/err"; echo $?)"

case="trailing CR"
run $'o/r#1\r'
ok "a ref with a trailing CR is accepted (optivem/claude-skills#882) (got $rc: $(cat "$tmp/err"))" "$rc"

echo "comments: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
