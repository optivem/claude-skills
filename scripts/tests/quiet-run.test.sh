#!/usr/bin/env bash
# Tests for scripts/quiet-run.sh (optivem/claude-skills#411): full output to the log, only the exit, the log path, the
# first failure with context and the summary printed. No network. Run: bash scripts/tests/quiet-run.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi; }

# A noisy command: 100 lines, a failure at line 50, a later second failure, a summary line at the end.
cat > "$tmp/noisy.sh" <<'SH'
for i in $(seq 1 49); do echo "line $i"; done
echo "FAIL: first broken thing"
for i in $(seq 51 79); do echo "line $i"; done
echo "FAIL: second broken thing"
for i in $(seq 81 99); do echo "line $i"; done
echo "2 failed, 98 passed"
exit "${1:-1}"
SH

case="failing command"
out="$(bash "$scripts/quiet-run.sh" --log "$tmp/a.log" -- bash "$tmp/noisy.sh" 1)"; rc=$?
ok "keeps the command's exit code" "$([ "$rc" -eq 1 ]; echo $?)"
ok "names the exit and the full log" "$(grep -qx "quiet-run: exit 1; full log: $tmp/a.log (100 lines)" <<<"$out"; echo $?)"
ok "the full output is in the log" "$([ "$(wc -l <"$tmp/a.log" | tr -d ' ')" -eq 100 ]; echo $?)"
ok "first failure with its line number and context" "$(grep -qx -- '--- first failure (line 50) ---' <<<"$out" && grep -qx 'line 47' <<<"$out" && grep -qx 'FAIL: first broken thing' <<<"$out" && grep -qx 'line 62' <<<"$out"; echo $?)"
ok "not the second failure, nor the noise around it" "$(! grep -q 'second broken thing' <<<"$out" && ! grep -qx 'line 46' <<<"$out" && ! grep -qx 'line 63' <<<"$out"; echo $?)"
ok "summary: the last 5 lines" "$(grep -qx -- '--- summary ---' <<<"$out" && grep -qx '2 failed, 98 passed' <<<"$out" && grep -qx 'line 96' <<<"$out" && ! grep -qx 'line 95' <<<"$out"; echo $?)"
ok "far less than the full output" "$([ "$(wc -l <<<"$out")" -lt 30 ]; echo $?)"

case="passing command"
out="$(bash "$scripts/quiet-run.sh" --log "$tmp/b.log" --tail 1 -- bash "$tmp/noisy.sh" 0)"; rc=$?
ok "exit 0" "$([ "$rc" -eq 0 ]; echo $?)"
ok "no failure block on a pass" "$(! grep -q 'first failure' <<<"$out"; echo $?)"
ok "summary only" "$([ "$(wc -l <<<"$out")" -eq 3 ] && grep -qx '2 failed, 98 passed' <<<"$out"; echo $?)"

case="default log, --context"
out="$(TMPDIR="$tmp" bash "$scripts/quiet-run.sh" --context 1 -- bash "$tmp/noisy.sh" 3)"; rc=$?
ok "exit 3" "$([ "$rc" -eq 3 ]; echo $?)"
f="$(sed -n 's/^quiet-run: exit 3; full log: \(.*\) (100 lines)$/\1/p' <<<"$out")"
ok "a new log file under TMPDIR" "$([ -f "$f" ] && [ "${f#"$tmp"/quiet-run-}" != "$f" ]; echo $?)"
ok "--context 1: one line before, 4 after" "$(grep -qx 'line 49' <<<"$out" && ! grep -qx 'line 48' <<<"$out" && grep -qx 'line 54' <<<"$out" && ! grep -qx 'line 55' <<<"$out"; echo $?)"

case="bad arguments"
bash "$scripts/quiet-run.sh" >/dev/null 2>&1; ok "no command: exit 2" "$([ $? -eq 2 ]; echo $?)"

echo "quiet-run: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
