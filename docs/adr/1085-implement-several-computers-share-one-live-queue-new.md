# implement: several computers share one live queue, new tickets included

Status: accepted (2026-12-31), optivem/claude-skills#1085

- **Boundaries**: before each all-day round a script takes the short choosing lock, reads the live Ready queue, picks the next tickets that do not clash with other computers' work, locks them and releases the choosing lock. Implement then works only those.
- **Dependencies**: the ticket lock (#1084), the overlap rule of `run-clash.sh` (shared, not copied) and the existing lanes and worker cap. New settings: tickets per all-day round, and the paths that never count as overlap. No new external dependency.
- **Test strategy**: script tests with a stubbed GitHub for two computers: no overlap, a shared file, a blocker, a missing `Touches:` line, an ignored path, a ticket added between two rounds.
