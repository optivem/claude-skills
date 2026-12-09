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

# --check-gate (optivem/claude-skills#516): the commands the gate file names exist, nothing is run.
gd="$tmp/gate"; mkdir -p "$gd/scripts" "$gd/app"; git init -q "$gd"
printf 'Run `bash scripts/t.sh --all`, `nosuchtoolxyz build`, `./gradlew build` and `go test ./...`.\nAlso `bash scripts/gone.sh test` and `x.sh --check`.\n' > "$gd/CLAUDE.md"
: > "$gd/scripts/t.sh"; : > "$gd/app/gradlew"; git -C "$gd" add -A 2>/dev/null
out="$(bash "$scripts/repo-rules.sh" --check-gate "$gd")"; rc=$?
gc() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n%s\n' "$1" "$out"; fi; }
gc "check-gate: exit 0" '[ "$rc" -eq 0 ]'
gc "check-gate: a missing script is a warn line" 'grep -qx "warn gate CLAUDE.md: \`bash scripts/gone.sh test\`: scripts/gone.sh not found" <<<"$out"'
gc "check-gate: existing scripts and a subfolder's ./gradlew are not flagged" '! grep -q "t.sh\|gradlew" <<<"$out"'
gc "check-gate: an unknown bare word is not a tool" '! grep -q nosuchtoolxyz <<<"$out"'
gc "check-gate: a bare file name is skipped" '! grep -q "x.sh" <<<"$out"'
out="$(bash "$scripts/repo-rules.sh" --check-gate "$tmp/c")"
gc "check-gate: a ci source has no gate file" '[ "$out" = "ok gate: no gate file to check" ]'

printf '%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
