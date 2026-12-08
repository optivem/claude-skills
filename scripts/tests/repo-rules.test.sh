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

mkdir -p "$tmp/a" "$tmp/b" "$tmp/c/.github/workflows" "$tmp/d" "$tmp/e/.github/workflows" "$tmp/f/.github/workflows" "$tmp/g/.github/workflows"
: > "$tmp/a/CLAUDE.md"; : > "$tmp/a/CONTRIBUTING.md"
printf 'Run `make test` before a PR.
' > "$tmp/b/CONTRIBUTING.md"; : > "$tmp/b/CLAUDE.md.bak"
: > "$tmp/c/.github/workflows/ci.yml"; : > "$tmp/c/.github/workflows/release.yml"
printf 'Please test your changes and be kind.
' > "$tmp/e/CONTRIBUTING.md"; : > "$tmp/e/.github/workflows/ci.yml"
printf 'Please be kind.
' > "$tmp/f/CONTRIBUTING.md"
printf 'Please be kind.
' > "$tmp/g/CONTRIBUTING.md"; printf 'Setup:

    npm run lint
' > "$tmp/g/CONTRIBUTING.md"; : > "$tmp/g/.github/workflows/ci.yml"

check "CLAUDE.md wins over CONTRIBUTING.md" "source CLAUDE.md" 0 "$tmp/a"
check "no CLAUDE.md: CONTRIBUTING.md" "source CONTRIBUTING.md" 0 "$tmp/b"
check "CONTRIBUTING.md without a gate falls through to the CI workflows" "source ci .github/workflows/ci.yml" 0 "$tmp/e"
check "CONTRIBUTING.md without a gate and no CI: still CONTRIBUTING.md" "source CONTRIBUTING.md" 0 "$tmp/f"
check "indented command line counts as a gate" "source CONTRIBUTING.md" 0 "$tmp/g"
check "neither: the CI workflows" "source ci .github/workflows/ci.yml .github/workflows/release.yml" 0 "$tmp/c"
check "nothing at all" "source none" 0 "$tmp/d"
check "missing directory" "" 2 "$tmp/nope"

printf '%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
