#!/usr/bin/env bash
# The implement rules that live only in skill text (implement/SKILL.md, reviewer.md, improvements.md, the implementer
# agent) are still stated, so an edit can't drop one silently. No network. Run: bash scripts/tests/implement-rules.test.sh
# Covers: skills/issues/implement/ agents/implementer.md
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
impl="$src/skills/issues/implement"
pass=0; fail=0
has() { if grep -qF -- "$2" "$3"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (${3#"$src"/} lacks: $2)"; fi; }

# optivem/claude-skills#508: important review findings are verified against the code; silent failures are important.
has "review gate verifies each important finding first" "Verify each important finding first" "$impl/SKILL.md"
has "a dropped or downgraded finding costs no retry" "it costs no retry" "$impl/SKILL.md"
has "reviewer hunts silent failures" "Hunt silent failures" "$impl/reviewer.md"
has "a silent failure is important" "data loss, a silent failure, or" "$impl/reviewer.md"

echo "implement-rules: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
