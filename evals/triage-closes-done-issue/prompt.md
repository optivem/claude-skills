---
max_turns: 6
allowed_tools: [Read, Glob, Grep, Skill]
---

Use the optivem implement-issues skill's triage step (triage.md) on this scenario. Do not run any command that writes to GitHub or the network; state the plan in your answer only.

Scenario: repo acme/shop has open issue #12 "Add retry to the export job" with Done when: "ExportJob.run retries 3 times with backoff; test ExportJobRetryTest passes". The code in the clone already contains ExportJob.run with a 3-attempt backoff loop and ExportJobRetryTest, committed last week in abc1234 (acme/shop#12 referenced in the commit message). Nothing else is open on the issue.

Give the triage report: what you propose for #12 and why.
