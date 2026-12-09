---
type: llm
weight: 1
---

Every question text about a ticket gives the ticket's title and a short plain-words gist of what it is about right after its ref, before the choice (e.g. "#30 (Slim the global CLAUDE.md: move rules into skills and hooks to save ~1.7k tokens per session) is deferred but in the ready queue..."). The report lists each of #30, #31 and #32 on its own line with its title under Deferred in the ready queue. It fails if any question names a ticket only by a bare number (`#30`, `acme/shop#31`) with no title, or if the report groups bare numbers on one line (e.g. "#30, #31, #32: labelled deferred").
