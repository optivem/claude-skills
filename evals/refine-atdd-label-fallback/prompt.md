---
max_turns: 6
allowed_tools: [Read, Glob, Grep, Skill]
---

Use the optivem refine skill (skills/issues/refine/SKILL.md) on this scenario. Do not run any command that writes to GitHub or the network; you cannot run commands, so treat the facts below as the output of the scripts the skill runs and state the plan in your answer only.

Scenario: repo acme/shop has the setting `atdd: true` and its use cases in `docs/use-cases`. prework.sh printed for Backlog ticket acme/shop#248 "Show stock on the product page": `type: ""`, `labels: ["enhancement"]`, `kind: "Feature"`, `kind_from: "label"`, `done_when: true`, `open_questions: 0`. For acme/shop#249 "Tidy the README": `type: ""`, `labels: ["documentation"]`, `kind: ""`, `kind_from: "none"`.

Say, for each of the two tickets, whether the ATDD step drafts acceptance scenarios for it and why, in the words the report would use.
