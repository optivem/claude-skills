#!/usr/bin/env bash
# Tests for scripts/repo-rules.sh (optivem/claude-skills#312): CLAUDE.md, else CONTRIBUTING.md, else the CI workflows,
# else none; always exit 0 for an existing directory. No network. Run: bash scripts/tests/repo-rules.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { # name expected-output expected-rc dir
  local out rc
  out="$(bash "$scripts/repo-rules.sh" "$4" 2>/dev/null)"; rc=$?
  if [ "$out" = "$2" ] && [ "$rc" -eq "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s: got [%s] rc=%s, want [%s] rc=%s\n' "$1" "$out" "$rc" "$2" "$3"; fi
}

mkdir -p "$tmp/a" "$tmp/b" "$tmp/c/.github/workflows" "$tmp/d"
: > "$tmp/a/CLAUDE.md"; : > "$tmp/a/CONTRIBUTING.md"
: > "$tmp/b/CONTRIBUTING.md"; : > "$tmp/b/CLAUDE.md.bak"
: > "$tmp/c/.github/workflows/ci.yml"; : > "$tmp/c/.github/workflows/release.yml"

check "CLAUDE.md wins over CONTRIBUTING.md" "source CLAUDE.md" 0 "$tmp/a"
check "no CLAUDE.md: CONTRIBUTING.md" "source CONTRIBUTING.md" 0 "$tmp/b"
check "neither: the CI workflows" "source ci .github/workflows/ci.yml .github/workflows/release.yml" 0 "$tmp/c"
check "nothing at all" "source none" 0 "$tmp/d"
check "missing directory" "" 2 "$tmp/nope"

printf '%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
