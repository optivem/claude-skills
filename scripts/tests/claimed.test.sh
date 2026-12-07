#!/usr/bin/env bash
# Tests for scripts/claimed.sh (optivem/claude-skills#253) in throwaway git repos: a diff that names the ticket, a
# plan's Picked-up marker, a dirty clone that does not name it (fyi), a clean clone, and a longer number
# (#2530) that must not match #253. No network.
# Run: bash scripts/tests/claimed.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }
g() { git -C "$tmp/r" -c user.email=t@t -c user.name=t "$@"; }
mkdir "$tmp/r"; g init -q; g config core.autocrlf false; echo base >"$tmp/r/a.txt"; g add a.txt; g commit -qm base
run() { bash "$scripts/claimed.sh" "$1" -C "$tmp/r" 2>&1; }

out="$(run o/r#253)"
check "clean clone is free" '[ "$out" = free ]'

echo "other work" >>"$tmp/r/a.txt"
out="$(run o/r#253)"
check "dirty clone without the ref is an FYI, not a claim" '[[ "$out" == fyi* ]]'

echo "fix for #253" >>"$tmp/r/a.txt"
out="$(run o/r#253)"
check "a tracked diff naming #253 is taken, with the file's age" '[[ "$out" == taken*a.txt*min\ ago* ]]'
out="$(run o/r#25)"
check "#25 does not match #253" '[[ "$out" == fyi* ]]'
out="$(run o/r#2530)"
check "#2530 does not match #253" '[[ "$out" == fyi* ]]'

g checkout -q -- a.txt; echo "see o/r#7 for context" >"$tmp/r/new.txt"
out="$(run o/r#7)"
check "an untracked file naming the full ref is taken" '[[ "$out" == taken*new.txt* ]]'

rm "$tmp/r/new.txt"; mkdir "$tmp/r/plans"
printf '# Plan\n> Picked up by agent — host at 2026-12-07T10:00:00Z\n' >"$tmp/r/plans/9-thing.md"
out="$(run o/r#9)"
check "a plan's Picked-up marker is taken" '[[ "$out" == taken*plans/9-thing.md* ]]'
out="$(run o/r#8)"
check "a plan for another ticket is not a claim (only an untracked dir: free, no FYI)" '[ "$out" = free ]'
echo "crash dump" >"$tmp/r/bash.exe.stackdump"
out="$(run o/r#8)"
check "an untracked file that does not name the ticket: free, no FYI (optivem/claude-skills#359)" '[ "$out" = free ]'
echo "other work" >>"$tmp/r/a.txt"
out="$(run o/r#8)"
check "a tracked change next to the untracked file: still an FYI" '[[ "$out" == fyi* ]]'
g checkout -q -- a.txt

echo "claimed.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
