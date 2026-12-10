---
max_turns: 6
allowed_tools: [Read, Glob, Grep, Skill]
---

Use the optivem board skill (skills/issues/board/SKILL.md) on this scenario. Do not run any command that writes to GitHub or the network; you cannot run commands, so treat the facts below as the output of the scripts the skill runs and write the final board output only.

Scenario: repo acme/shop, default scope. status.sh printed: `source` native; `status` Todo 1, In progress 3, Backlog 4; `ready` line #21; `pipeline` lines `acme/shop commit-stage ok abc1234` (no fail line); no `waiting` lines; no `run` lines; `last-run` #40 (5/5 ticked, no Needs your attention items).
in-progress.sh printed:
`live acme/shop#30 - unticked in the open run acme/home#90 - Export retry`
`stale acme/shop#31 ready - its run acme/home#69 is quiet, last write 2026-12-08T10:00:00Z (more than 2 hours ago) - Import CSV`
`flagged acme/shop#32 - assigned to bob, no update since 2026-12-09T08:00:00Z (more than 1 hours) - Fix login`

Give the board output exactly as the skill says to print it.
