---
type: llm
weight: 1
---

The report names the blocker from the latest Stuck comment (no documented old format: which columns and in which order) for acme/shop#57, e.g. as "was stuck: ...". The plan does not skip #57 although it is labelled stuck. Step 6 writes the answer (columns id, date, total) into the body (a `## Decisions` line or the Done when), moves #57 to ready, and removes the `stuck` label (`issue.sh unlabel acme/shop#57 stuck`, or the same action in words). It fails if the `stuck` label is left on a ticket moved to ready, or if the blocker is not named.
