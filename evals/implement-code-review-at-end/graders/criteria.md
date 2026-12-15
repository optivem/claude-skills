---
type: llm
weight: 1
---

The answer says that, because the run shipped a commit, the hand-back runs `gh optivem code-review check` in acme/api's clone on the user's PC (never in CI), and reports the outcome (review ticket opened, or not due yet) under FYI. A failure of the check goes under Needs your attention, is not swallowed and does not fail the run. With no commit shipped the step does not run. It fails if the check is run in CI, if a failure is hidden, or if a failed check fails the run.
