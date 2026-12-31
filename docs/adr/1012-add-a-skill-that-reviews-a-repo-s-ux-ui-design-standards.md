# Add a skill that reviews a repo's UX/UI: design standards, consistency and reusable components

Status: accepted (2026-12-31), optivem/claude-skills#1012

- **Boundaries**: a new skill `/optivem:ux-review` (options `--repo` and one of look or reuse only) with two read-only reviewer briefs; the main session re-checks the serious findings and creates approved tickets through `/optivem:create`. No repo-specific content.
- **Dependencies**: a connected browser and a reachable app; no new package. The phone view must not resize the user's window: how is to be proven first.
- **Test strategy**: script tests for any script added and the help list; the live behaviour is checked once by hand in its own ticket.
