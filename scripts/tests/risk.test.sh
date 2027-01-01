#!/usr/bin/env bash
# Tests for scripts/risk.sh (optivem/claude-skills#1113): the ticket's risk level per kind of change, a missing or unclear
# level, the user's correction, what each level means for the review and the push, and that no second review rule is left
# in the skill text. No network.
# Run: bash scripts/tests/risk.test.sh
# Covers: skills/issues/implement/ skills/issues/refine/SKILL.md agents/ docs/settings.md
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
src="$(cd "$scripts/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  $out"; fi; }
HOME="$tmp/home"; export HOME; mkdir -p "$HOME" "$tmp/clone/.claude"
git -C "$tmp/clone" init -q
cfg() { printf '%s\n' "$1" >"$tmp/clone/.claude/optivem.json"; }
body() { printf '%b' "$1" >"$tmp/body.md"; }
level() { out="$(bash "$scripts/risk.sh" level -C "$tmp/clone" "$@" 2>&1)"; rc=$?; }
run() { out="$(bash "$scripts/risk.sh" check -C "$tmp/clone" --body "$tmp/body.md" --staged "$@" 2>&1)"; rc=$?; }
is() { [ $rc -eq 0 ] && [ "$out" = "$1" ]; }
res() { [ $rc -eq 0 ] && grep -q "^level: $1 " <<<"$out" && grep -qx "review: $2" <<<"$out" && grep -qx "look: $3" <<<"$out"; }

cfg '{}'
level --kind texts; check "texts: low" 'is "Risk: low - texts (auto)"'
level --kind texts --kind looks; check "texts and looks: low" 'is "Risk: low - texts, looks (auto)"'
level --kind code; check "code: normal" 'is "Risk: normal - code (auto)"'
level; check "no kind: normal, never low" 'is "Risk: normal - kind of change unknown (auto)"'
for k in mail deletions permissions migrations public-interface money security; do
  level --kind texts --kind "$k"; check "$k: high" 'is "Risk: high - '"$k"' (auto)"'
done
level --kind texts --files "db/migrations/001.sql"; check "a migration file: high" 'is "Risk: high - migration file db/migrations/001.sql (auto)"'
level --kind texts --files "1 2 3 4 5 6 7 8 9 10 11"; check "more files than largeChange.files: at least normal" 'is "Risk: normal - large: 11 files (auto)"'
level --kind nonsense; check "an unknown kind: exit 2" '[ $rc -eq 2 ]'
body 'Risk: low\n'; level --kind deletions --body "$tmp/body.md"; check "the user's correction wins over the kind" 'is "Risk: low"'
body 'Risk: low - texts (auto)\n'; level --kind deletions --body "$tmp/body.md"; check "the script's own line is worked out again" 'is "Risk: high - deletions (auto)"'

# check: what each level means, with the default reviewGate (code)
body 'Risk: low - texts (auto)\n'; run; check "low: no review, no look" 'res low none no'
body 'Risk: normal - code (auto)\n'; run; check "normal: the review" 'res normal code no'
body 'Risk: high - deletions (auto)\n'; run; check "high: the review and the look" 'res high code yes'
body 'Risk: high - security (auto)\n'; run; check "high security: code+security" 'res high code+security yes'
body '## Why\nx\n'; run; check "no level: normal, never low" 'res normal code no'
body 'Risk: tiny\n'; run; check "an unclear level: normal" 'res normal code no'
body 'Risk: low or normal\n'; run; check "two words: unclear, normal" 'res normal code no'
body 'Risk: low\nRisk: high\n'; run; check "two different lines: the higher, at least normal" 'res high code yes'
body '```\nRisk: low\n```\n'; run; check "a line in a code block is not the level" 'res normal code no'
body '**Risk**: Low\n'; run; check "a bold line counts" 'res low none no'
body 'Risk: high - deletions (auto)\n\n## Decisions\n- Push the high-risk change of this ticket?: approve (2027-01-01, the user)\n'; run
check "the user approved the push: no second look" 'res high code no'
body 'Risk: high - deletions (auto)\n\n## Decisions\n- Push the high-risk change of this ticket?: change the text first (2027-01-01)\n'; run
check "another answer is no approval" 'res high code yes'
body 'Risk: high - deletions (auto)\n\n## Open questions\n- [ ] Push the high-risk change of this ticket? - Recommended: approve\n'; run
check "the open question is no approval" 'res high code yes'

# reviewGate none: high still reviewed, normal only when large, low never
cfg '{"reviewGate":"none"}'
body 'Risk: high - mail (auto)\n'; run; check "none, high: still reviewed, and the look" 'res high code yes'
body 'Risk: normal - code (auto)\n'; run; check "none, normal: no review" 'res normal none no'
body '## Why\n'; run; check "none, no level: normal" 'res normal none no'
run --area deletions; check "a hard-to-undo area is high" 'res high code yes'
body 'Risk: low\n'; run --area deletions; check "the user's low wins over a hard-to-undo area" 'res low none no'

# a large change, from the staged diff and from a range
seq 1 301 >"$tmp/clone/big"; git -C "$tmp/clone" add big
body '## Why\n'; run; check "none, large normal: reviewed" 'res normal code no'
body 'Risk: low - texts (auto)\n'; run; check "a large change is at least normal" 'res normal code no'
body 'Risk: low\n'; run; check "the user's low wins over a large change" 'res low none no'
cfg '{"reviewGate":"none","largeChange":null}'
body '## Why\n'; run; check "largeChange null: never large" 'res normal none no'
cfg '{"reviewGate":"none","largeChange":{"lines":1000,"files":1}}'
run; check "under both limits: not large" 'res normal none no'
git -C "$tmp/clone" -c user.name=t -c user.email=t@t commit -qm one
echo y >"$tmp/clone/a"; echo y >"$tmp/clone/b"; git -C "$tmp/clone" add a b
git -C "$tmp/clone" -c user.name=t -c user.email=t@t commit -qm two
out="$(bash "$scripts/risk.sh" check -C "$tmp/clone" --body "$tmp/body.md" --range HEAD~1..HEAD 2>&1)"; rc=$?
check "a range with more files than the setting is large" 'res normal code no'
out="$(bash "$scripts/risk.sh" check -C "$tmp/clone" --body "$tmp/body.md" --range nope..HEAD 2>&1)"; rc=$?
check "an unreadable range: exit 1" '[ $rc -eq 1 ]'
out="$(bash "$scripts/risk.sh" check -C "$tmp/clone" --body "$tmp/body.md" 2>&1)"; rc=$?
check "neither --staged nor --range: exit 2" '[ $rc -eq 2 ]'

# one rule: the skill text has no second review rule left
out="$(grep -rnE 'Large-change review|Large change:|Large: yes' "$src/skills" "$src/agents" "$src/docs/settings.md" "$src/docs/how-it-works.md")"
check "no separate large-change rule in the skill text" '[ -z "$out" ]'
out=""
check "implement asks risk.sh" 'grep -qF "risk.sh\" check" "$src/skills/issues/implement/work.md"'
check "refine writes the level with risk.sh" 'grep -qF "risk.sh\" level" "$src/skills/issues/refine/SKILL.md"'

echo "risk: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
