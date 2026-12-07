#!/usr/bin/env bash
# Tests for scripts/diff-check.sh (optivem/claude-skills#356): a clean change passes; a CR inside a line is an error
# (exit 1); a line added twice in a row is a warning (exit 0); a CRLF ending alone is allowed; a repo with no commit
# works. Real git in a temp repo, no network.
# Run: bash scripts/tests/diff-check.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
r="$tmp/repo"; mkdir -p "$r"
git -C "$r" init -q; git -C "$r" config user.email t@t; git -C "$r" config user.name t; git -C "$r" config core.autocrlf false
printf 'one\ntwo\n' > "$r/f.txt"; git -C "$r" add f.txt; git -C "$r" commit -q -m init

ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi; }
run() { out="$(bash "$scripts/diff-check.sh" --repo "$r" "$@" 2>&1)"; rc=$?; }

case="clean change"
printf 'one\ntwo\nthree is new\n' > "$r/f.txt"; run
ok "exit 0 (got $rc: $out)" "$rc"

case="CRLF ending only"
printf 'one\ntwo\r\nthree is new\r\n' > "$r/f.txt"; run
ok "exit 0 (got $rc: $out)" "$rc"

case="CR inside a line"
printf 'one\ntwo\ntr -d '"'"'\r'"'"' <in\n' > "$r/f.txt"; run
ok "exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
ok "names the file and problem" "$(grep -q 'error f.txt: carriage return inside a line' <<<"$out"; echo $?)"

case="line added twice"
printf 'one\ntwo\n# a comment line\n# a comment line\n' > "$r/f.txt"; run
ok "a warning, not an error: exit 0 (got $rc)" "$rc"
ok "names the duplicate as a warn" "$(grep -q 'warn f.txt: line added twice in a row: # a comment line' <<<"$out"; echo $?)"

case="short repeated lines are fine"
printf 'one\ntwo\nfi\nfi\n' > "$r/f.txt"; run
ok "exit 0 (got $rc: $out)" "$rc"

case="--cached sees the staged change only"
printf 'one\ntwo\nba\rd line\n' > "$r/f.txt"; git -C "$r" add f.txt
printf 'one\ntwo\n' > "$r/f.txt"
run --cached
ok "exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"

case="bad option"
run --nope
ok "exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"
case="usage text"
ok "usage names the options and exit codes" "$(grep -q 'Usage: diff-check.sh' <<<"$out" && grep -q 'Exit codes' <<<"$out"; echo $?)"

case="repo with no commit"
n="$tmp/new"; mkdir -p "$n"; git -C "$n" init -q; printf 'a line\nbad\r\rmid\n' > "$n/x.txt"; git -C "$n" add x.txt
out="$(bash "$scripts/diff-check.sh" --repo "$n" --cached 2>&1)"; rc=$?
ok "exit 1 on its CR, not 128 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
ok "names the file" "$(grep -q 'error x.txt' <<<"$out"; echo $?)"


echo "diff-check: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
