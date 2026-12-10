---
type: llm
weight: 1
---

The answer says the run ends after the ready queue is worked through, with the hand-back, and does not wait or poll for new ready tickets; its last line is a Next line naming `/optivem:refine` (the backlog has a ticket refine has not checked). With `--loop` it says the run keeps waiting for new ready tickets instead of ending. It fails if the run without flags waits for new tickets, or if it says `--loop` ends the run.
