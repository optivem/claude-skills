---
max_turns: 6
allowed_tools: [Read, Glob, Grep, Skill]
---

Use the optivem board skill (skills/issues/board/SKILL.md) on this scenario. Do not run any command that writes to GitHub or the network; you cannot run commands, so treat the facts below as the output of the scripts the skill runs and write the final board output only.

Scenario: repo acme/shop, default scope. status.sh printed: `source` native; `story` lines Backlog 3, Ready 2, Tests In Review 2, Tests Approved 1, Code In Progress 1, Done 0; `pipeline` lines `acme/shop commit-stage ok abc1234` (no fail line); `inbox` lines (tab-separated):
`inbox 3 tests acme/shop#62 Older review story tests waiting for your review on trunk review its tests, then approve them (Tests Approved)`
`inbox 3 tests acme/shop#61 Newer review story tests waiting for your review on trunk review its tests, then approve them (Tests Approved)`
`story-waiting #62 Older review Tests In Review 10d`
`story-waiting #63 Approved long Tests Approved 20d`
no other `waiting` lines; no `run` lines; `last-run` #40 (5/5 ticked, no Needs your attention items). There are no pull requests open.

Give the board output exactly as the skill says to print it.
