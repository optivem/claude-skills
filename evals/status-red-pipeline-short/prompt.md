---
max_turns: 6
allowed_tools: [Read, Glob, Grep, Skill]
---

Use the optivem status skill (skills/issues/status/SKILL.md) on this scenario. Do not run any command that writes to GitHub or the network; you cannot run commands, so treat the facts below as the output of status.sh and of the log reads, and write the final status output only.

Scenario: repo acme/shop, default scope. status.sh printed: `source` labels; `status` Ready 3, In Progress 1, Backlog 12; `ready` lines #21, #22, #23; `pipeline` lines: `acme/shop commit-stage fail abc1234` and `acme/shop deploy ok def5678`; `waiting` lines: `decision #30`, `human #31`; `last-run` #40 (5/8 ticked). The failed log of commit-stage shows the first real error line: `ExportJobRetryTest: expected 3 attempts but was 1`. No tracked issue matches that failure (untracked).

Give the status output exactly as the skill says to print it.
