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

# optivem/claude-skills#509: a Bug's regression test fails before the fix, and the Gate checks the evidence.
has "implementer: red before green for a Bug" "**Red before green**" "$src/agents/implementer.md"
has "implementer result carries the red evidence" "Red: <a Bug:" "$src/agents/implementer.md"
has "Gate checks the red evidence on a Bug" "A Bug also needs its **red before green** evidence" "$impl/SKILL.md"

# optivem/claude-skills#510: the Gate checks protectedPaths; the worker brief and the implementer carry them.
has "Gate runs protected-paths.sh" 'bash "$S/protected-paths.sh"' "$impl/SKILL.md"
has "worker brief names the protected paths" "its globs as \`Protected paths:\`" "$impl/SKILL.md"
has "implementer leaves protected paths alone" "**Protected paths**" "$src/agents/implementer.md"

# optivem/claude-skills#513: park comments and plugin-gap drafts name the failing layer.
has "park comment names the layer" "Layer: skill text | context | script | loop | setting" "$impl/SKILL.md"
has "plugin-gap draft names the layer" "Layer: skill text | context | script | loop | setting" "$impl/improvements.md"

# optivem/claude-skills#405: a background run keeps its progress in the tracking issue body; it pushes only on a park
# or a stop, never per ticket or per cycle.
has "background run: progress in the tracking issue body" "routine progress lives in the **tracking issue body** only" "$impl/SKILL.md"
has "background run: no per-cycle print or push" "Nothing is printed or pushed per ticket or per cycle" "$impl/SKILL.md"
has "background run: push only on a park or a stop" "only when **a ticket is parked** (at that ticket's end" "$impl/SKILL.md"

echo "implement-rules: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
