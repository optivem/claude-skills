---
max_turns: 6
allowed_tools: [Read, Glob, Grep, Skill]
---

Use the optivem implement skill on this scenario. Do not run any command that writes to GitHub or the network; state what you would do in your answer only.

Scenario: the user typed `/optivem:implement` in repo acme/api. The run closed ticket #5 with a pushed commit; ticket #6 got stuck. It worked only in acme/api. The run is at its hand-back.

Say whether the run checks for a due code review, which command it runs, where, and where its outcome and a failure of it are reported. Then say what changes if the run had shipped no commit at all.
