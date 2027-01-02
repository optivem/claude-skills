# A program picks, checks and locks the ticket before Claude starts

Status: accepted (2027-01-01), optivem/claude-skills#1143

- **Boundaries**: `scripts/pick.sh` stays the one command that picks and locks, and gets a mode for one ticket (the next Ready one, or a named one) that also prints the brief. The checks that need no judgment stay in `prework.sh`, `run-clash.sh` and `ticket-lock.sh`, and `pick.sh` calls them: no rule is written twice. The skill text keeps only the checks that need judgment and names the rule file to read at each step.
- **Dependencies**: `skills/issues/implement` uses `pick.sh`; `pick.sh` uses the check scripts, never the other way round. Ticket data is read from GitHub once per run and handed on. No new external dependency.
- **Output**: the brief (ticket, Done when, decisions, files, open judgment checks), then each skipped ticket with its reason. A failed read is an error exit, never an empty queue.
- **Test strategy**: script tests with a stubbed `gh` for picking, each skip reason, the lock, two runs at the same moment and a failed read; a rule test that every check of today has its place.
