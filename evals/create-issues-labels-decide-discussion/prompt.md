---
max_turns: 6
allowed_tools: [Read, Glob, Grep, Skill]
---

Use the optivem create-issues skill on this scenario. Do not run any command that writes to GitHub or the network; draft the issue and state its fields in your answer only.

Scenario: the user says: "File a ticket in acme/api: Decide: should we move the job queue from Redis to SQS?" The repo has the labels bug, enhancement, discussion, P0, P1, P2, P3.

Give the draft issue: title, labels, priority and body sections.
