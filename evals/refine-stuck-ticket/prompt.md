---
max_turns: 6
allowed_tools: [Read, Glob, Grep, Skill]
---

Use the optivem refine skill (skills/issues/refine/SKILL.md) on this scenario. Do not run any command that writes to GitHub or the network; you cannot run commands, so treat the facts below as the output of the scripts the skill runs and state the plan in your answer only.

Scenario: repo acme/shop. next-refine.sh printed one candidate, acme/shop#57 "Export orders as CSV", labels `stuck`, `P2`. prework.sh printed for it: `done_when: true`, `open_questions: 0`, `refined: true`, no blockers. comments.sh printed, oldest first: an own-people comment "In run acme/home#12", then an own-people comment "Stuck: the Done when says 'the export matches the old format', but no old format is documented anywhere; which columns, in which order?". The user then answers in step 5 that the columns are id, date, total, in that order, and the ticket is ready.

Give, in order: the line the report gives for #57 about why it was stuck, and every write step 6 does for #57 (the commands or actions).
