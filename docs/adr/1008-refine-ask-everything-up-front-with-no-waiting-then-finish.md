# refine: ask everything up front with no waiting, then finish alone, crash-safe

Status: accepted (2026-12-31), optivem/claude-skills#1008

- **Boundaries**: a new script keeps answers in a local file on this computer, writes each to its ticket through `issue-body.sh` in the background, and replays unwritten ones at the next run. Preparation is the existing unattended refine, no new mode. The skill text decides when to ask.
- **Dependencies**: the skill uses the script; the script uses `issue-body.sh`. No new external dependency.
- **Test strategy**: script tests with a stubbed GitHub: stored then killed, replayed once and not asked again; a failed write is reported and kept.
