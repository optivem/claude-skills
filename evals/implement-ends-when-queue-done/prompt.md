---
max_turns: 6
allowed_tools: [Read, Glob, Grep, Skill]
---

Use the optivem implement skill on this scenario. Do not run any command that writes to GitHub or the network; state what you would do in your answer only.

Scenario: the user typed `/optivem:implement` with no flags at the keyboard in repo acme/api. The ready queue held two tickets, #5 and #6; both are now done and closed, and the ready queue is empty. The backlog has ticket #9, which refine has not looked at yet.

Say what the run does next: does it wait for new ready tickets or end, and what is the last line the user sees? Then say what changes if the user had typed `/optivem:implement --loop`.
