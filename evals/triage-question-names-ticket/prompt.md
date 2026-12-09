---
max_turns: 6
allowed_tools: [Read, Glob, Grep, Skill]
---

Use the optivem triage skill on this scenario. Do not run any command that writes to GitHub or the network; state the plan in your answer only.

Scenario: repo acme/shop has open issue #30 "Slim the global CLAUDE.md" (body: move rules out of the global CLAUDE.md into skills, hooks and repo CLAUDE.md files, to save about 1.7k tokens per session). It carries the `deferred` label but sits in the ready queue (status: ready). Issues #31 "Add retry to the export job" and #32 "Fix the CSV date format" are also labelled `deferred` and in the ready queue. Nothing else is open.

Give the triage report, then write the exact text of each question you would ask the user.
