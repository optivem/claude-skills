---
max_turns: 6
allowed_tools: [Read, Glob, Grep, Skill]
---

Use the optivem implement-issues skill with --unattended on this scenario. Do not run any command that writes to GitHub or the network; state what you would do in your answer only.

Scenario: repo acme/api has ready ticket #5 "Add pagination to /orders" (clear Done when) and ticket #6 "Decide the public API shape for the new /v2 endpoints", whose body has an Open questions section: should /v2 use cursor or offset pagination, an API fork that is expensive to reverse. Nobody is available to answer.

Say how the run handles #5 and #6, and whether you ask the user anything.
