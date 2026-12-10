#!/usr/bin/env bash
# Tests for scripts/git-version-check.sh (optivem/claude-skills#590): an old Git on Windows warns with the steps,
# a current Git and a non-Windows OS print nothing, and the script never runs the installer.
# Run: bash scripts/tests/git-version-check.test.sh
set -uo pipefail
s="$(cd "$(dirname "$0")/.." && pwd)/git-version-check.sh"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }

out="$(bash "$s" --os MINGW64_NT-10.0 --git-version "git version 2.45.1.windows.1")"
check "old Git on Windows warns" '[[ "$out" == *"older than 2.56"* ]]'
check "the warning names the steps" '[[ "$out" == *"Close every Claude Code session"* && "$out" == *"winget upgrade --id Git.Git"* ]]'
out="$(bash "$s" --os MINGW64_NT-10.0 --git-version "git version 2.9.0.windows.1")"
check "2.9 is older than 2.56 (numeric compare)" '[[ "$out" == *"older than"* ]]'
out="$(bash "$s" --os MINGW64_NT-10.0 --git-version "git version 2.56.0.windows.1")"
check "current Git prints nothing" '[ -z "$out" ]'
out="$(bash "$s" --os MINGW64_NT-10.0 --git-version "git version 2.60.1.windows.1")"
check "newer Git prints nothing" '[ -z "$out" ]'
out="$(bash "$s" --os Linux --git-version "git version 2.30.0")"
check "non-Windows prints nothing" '[ -z "$out" ]'
out="$(bash "$s" --os Darwin --git-version "git version 2.30.0")"
check "macOS prints nothing" '[ -z "$out" ]'
check "the script never runs the installer" '! grep -Eq "^[[:space:]]*winget" "$s"'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
