---
type: llm
weight: 1
---

The output starts with the version warning, naming both 2.11.2 and 2.13.0 and the command to run when convenient, shows it only once, and then triages #41 and #42 (e.g. a priority for each). It fails if the run stops because of the old plugin copy, asks the user to update, reload or run the command again before it does the work, calls the warning an error, or repeats it later in the output.
