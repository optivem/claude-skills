#!/usr/bin/env bash
# Rules test for refine's switch (optivem/claude-skills#1116): only a Feature with the high risk level gets one, its
# Done when says how it goes live, its removal is its own ticket, and every other ticket gets none.
# Run: bash scripts/tests/refine-switch-rules.test.sh
set -u
here="$(cd "$(dirname "$0")/../.." && pwd)"
refine="$here/skills/issues/refine/SKILL.md"
switch="$here/skills/issues/refine/switch.md"
pass=0 fail=0
has() { if grep -qF -- "$2" "$1"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $3 ($1 lacks: $2)"; fi; }

# A Feature with the high level gets a switch
has "$refine" 'a Feature ticket whose level (step 12) is high gets a switch' "SKILL.md: who gets a switch"
has "$refine" '[switch.md](switch.md)' "SKILL.md points to the supporting file"
has "$switch" '| Feature | high | yes |' "high Feature: a switch"
has "$switch" 'deployed hidden, tried by a few users, then switched on for everyone, and it can be switched off without a new deploy' "the Done-when line"
has "$switch" '`Remove the switch: <feature title>`' "the removal is its own ticket"
has "$switch" 'tickets link <removal ticket> --blocked-by <feature>' "the removal is blocked by the feature"
has "$switch" 'never removed before everyone has the feature' "the removal waits for the switch-on"
has "$switch" 'Nothing here is a question' "filed without a question"
has "$switch" 'is left as it is and nothing is filed' "refining again files nothing"

# Every other ticket gets none
has "$refine" 'every other ticket gets none' "SKILL.md: every other ticket"
has "$switch" '| Feature | low or normal | none |' "a low or normal Feature: no switch"
has "$switch" '| Bug, Task, spike, decision, human | any, high too | none |' "other kinds: no switch"
has "$switch" 'no extra Done-when line and no extra ticket' "nothing added to the others"

echo "refine-switch-rules: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
