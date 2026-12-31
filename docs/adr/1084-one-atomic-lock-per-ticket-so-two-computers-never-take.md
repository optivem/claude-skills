# One atomic lock per ticket, so two computers never take the same one

Status: accepted (2026-12-31), optivem/claude-skills#1084

- **Boundaries**: a new script owns the locks (take, renew, release, read, take over); `issue.sh claim` calls it, so the skills keep one claim command. Locks are git references in the ticket's own repo, outside the branches, so they start no pipeline.
- **Dependencies**: GitHub's reference API or an equally atomic git push; to be proven first that a reference outside the branches works and that a takeover is atomic. No new external dependency.
- **Test strategy**: script tests with a local git server for the race, the takeover and the failures; one real race against GitHub.
