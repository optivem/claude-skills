# create: a ticket in a public repo can name a private repo

Status: accepted (2026-12-26), optivem/claude-skills#973

- **Boundaries**: one visibility check shared by every script that writes an issue body or comment to GitHub (create, edit, comment, close). A new setting lists private repos that may be named; `homeRepo` is always allowed.
- **Dependencies**: the writing scripts depend on the check; it depends on `gh` for repo visibility. No new external dependency. A visibility it can't read refuses the write.
- **Test strategy**: script tests with a stubbed `gh`: private name refused with its line, allowed name passes, private target repo not checked, lookup failure refuses.


