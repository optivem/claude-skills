# Add /optivem:cleanup: find and delete leftover lane clones and branches

Status: accepted (2026-12-30), optivem/claude-skills#991

- **Boundaries**: a new script `scripts/lane-cleanup.sh` lists the leftover clones and branches with their state, and deletes the safe ones. The skill `/optivem:cleanup` only shows its list and asks about the rest. `scripts/lane-clone.sh` keeps the safety checks (uncommitted files, stashes, ignored files, commits not pushed), shared by both scripts. A running `/optivem:implement` updates a heartbeat in its clones' marker. A new setting, `keepBranches`, names branches that are never touched.
- **Dependencies**: the skill and `/optivem:implement` (at its start) call the new script, which uses the checks of `lane-clone.sh`, never the other way round. Ticket and pull request states come from `gh`; if one can't be read, the branch is kept. No new external dependency.
- **Test strategy**: script tests on throwaway clones and a throwaway remote, with `gh` and the session transcript faked. One test per clone case and one per branch rule, plus the failed check that keeps the branch.
