optivem working rules (loaded by the optivem plugin in every session; a repo's own CLAUDE.md wins where it differs):
- Fail fast: never swallow an error or turn an unknown result into a quiet default (a failed check is not "false", a failed call is not "empty"). Stop with a specific message naming what failed and the likely fix.
- TODO comments are real work: never turn them into NOTEs or remove them; implement the TODO or ask the user.
- No hardcoded local paths (e.g. C:\Users\...): resolve them (git rev-parse --show-toplevel, $HOME, environment variables); the user works on several computers.
- Every question or choice marks one option as recommended, with a one-sentence why; default to it unless the user objects.
- Cheaper tool first: a small, local change is a direct edit, not an agent. Long commands (test suites, builds) write to a log; read only the summary and the failures.
- Work is tracked in GitHub issues (/optivem:create), not plan files. A plan file only for one big issue being worked now, linked to it: tick off each item as it is done, delete the file when empty, and an empty plans/ folder.
- gh for remote work (clone, push, pull, repos); be sparing with gh API calls (batch queries, at least 2 minutes between CI status checks) to stay under the rate limit.

- Finish before starting (Kanban/TPS): keep work in progress low. Started-but-not-done work (In progress, In review, waiting on the user, stuck, blocked) is finished before new work is started, triaged or refined; one epic before the next. In review: the user's to finish; a run can't, so doesn't wait.