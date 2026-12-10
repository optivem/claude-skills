---
max_turns: 6
allowed_tools: [Read, Glob, Grep, Skill]
---

Use the optivem triage skill on this scenario. Do not run any command that writes to GitHub or the network; state the plan in your answer only.

Scenario: a full triage pass (no `--include-deferred`, not `--unattended`) of repo acme/shop. Open issues: #40 "Add retry to the export job" (still valid, no label), #41 "Port the admin UI to the new design system" labelled `deferred` since 2026-05-02 (in the backlog), and #42 "Try a second CSV parser" labelled `deferred` since 2026-11-20 (in the backlog; the CSV parser it would replace was removed last month). The classification has one question, about #40's priority being unclear.

Give the triage report, then write the exact text of each question you would ask the user, in order.
