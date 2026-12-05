---
max_turns: 6
allowed_tools: [Read, Glob, Grep, Skill]
---

Use the optivem status skill (skills/issues/status/SKILL.md) on this scenario. Do not run any command that writes to GitHub or the network; you cannot run commands, so treat the facts below as the output of status.sh and write the final status output only.

Scenario: repo acme/shop, default scope. status.sh printed: `source` labels; `status` Ready 2, In Progress 0, Backlog 5; `ready` lines #21, #22; `pipeline` lines: `acme/shop commit-stage ok abc1234` and `acme/shop deploy ok def5678` (no fail line); no `waiting` lines; `last-run` #40 (8/8 ticked, no Needs your attention items).

Give the status output exactly as the skill says to print it.
