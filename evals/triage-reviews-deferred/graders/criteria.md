---
type: llm
weight: 1
---

The deferred tickets #41 and #42 are asked about last, after the classification question about #40, in the same sitting. Since `--include-deferred` was not given, the first deferred question is one yes/no question ("Go through the 2 deferred tickets now?") and only on yes does it ask one question per ticket. Each per-ticket question names the ticket with its title and a short gist, says how long it has been deferred, and offers Keep deferred, Un-defer (back to the backlog with a priority) and Close as not planned, with a recommended answer and one sentence of why (e.g. close #42 as not planned, since the parser it would replace is gone). It fails if the deferred tickets are never asked about, if their questions come before #40's, if a per-ticket question lacks a recommended answer, or if the plan closes or un-defers either without the user's answer.
