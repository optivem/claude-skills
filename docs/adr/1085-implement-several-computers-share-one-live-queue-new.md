# implement: several computers share one live queue, new tickets included

Status: accepted (2026-12-31), optivem/claude-skills#1085

- **Boundaries**: before each all-day round a script takes the short choosing lock, reads the live Ready queue, picks the next tickets that do not clash with other computers' work, locks them and releases the choosing lock. Implement then works only those.
- **Dependencies**: the ticket lock (#1084), the overlap rule of `run-clash.sh` (shared, not copied) and the existing lanes and worker cap. New settings: tickets per all-day round, and the paths that never count as overlap. No new external dependency.
- **Test strategy**: script tests with a stubbed GitHub for two computers: no overlap, a shared file, a blocker, a missing `Touches:` line, an ignored path, a ticket added between two rounds.

## Since the note

- **Overlap in an all-day round**: any shared code file, or the same `file::part`, is an overlap, both with another computer's ticket and between the round's own tickets (`run-clash.sh --any-file`). The paths of `implement.overlapIgnorePaths` and the shared docs (`docs/`, README, CONTRIBUTING, LAYOUT, CHANGELOG, LICENSE, CLAUDE.md) don't count, and two different named parts of one file don't overlap. Other runs keep the lane rule (at least half of the files).
- **A run started by hand** takes the whole queue without picking or locking it up front, since that would leave other computers nothing, and a claim is made as each lane starts (optivem/claude-skills#544).
- **A ticket pre-work leaves in Ready** is not picked again on that computer until it changes, for 4 hours at most: often the reason lies outside the ticket (a missing tool, another session's claim, a spike that closes later), and a memory with no end would hide it for good. Partly done and not started tickets are only released, so the next round takes them.
