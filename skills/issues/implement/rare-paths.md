# implement: rare paths

Read only when a setting is non-default (see SKILL.md). Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"`, then call `bash "$S/<name>.sh"`.

## PR strategy (Work)

With `branchingStrategy` `scaled-trunk-based` or `feature-branching` (a **PR strategy**), each issue gets its own branch from current `main`: `issue-<N>-<slug>` or `feature/<N>-<slug>` (slug: a few words of the title, lowercase, hyphens). All tickets in one repo form one lane: a clone has one checked-out branch. Before each issue, the clone must be on its default branch (`git -C <clone> switch <main>`) and up to date (`bash "$S/gh-optivem.sh" sync <clone>`); the worker (or you, inline) creates the branch, and the commit command pushes it. Then open a PR with REST (works in cloud sessions, unlike `gh pr create`): write its body to a file (`<what changed, the gate evidence>. Part of <owner/repo>#<N>.`, no `Fixes`/`Closes`), then `bash "$S/repo.sh" pr-create <owner/repo> <branch> <main> "<summary> (<owner/repo>#<N>)" <body-file>` (prints `<P> <url>`), and switch the clone back to `<main>`. An issue blocked by another issue's unmerged PR waits for that merge (below). Propose closing only once merged.

## Waiting states (Hand back, step 3)

Only when the repo has a board; each is skipped when its setting is null.

- **Code review** (a PR strategy): when the issue's work is done (with a PR strategy: its PR is open), move it to **inReview** and say what the reviewer should look at (the PR link). When the review passes, continue below.
- **Merge** (PR strategy only): list the open PRs with their links and ask *"Merge PR #P for <owner/repo>#N? (yes / not yet)"*. Never merge without that yes. On yes: `bash "$S/repo.sh" pr-merge <owner/repo> <P> <method>`, where the method is `squash` for `scaled-trunk-based` (or `rebase` if the repo only allows that; never `merge`) and `merge` for `feature-branching`. If GitHub refuses (failing checks, required reviews, a conflict), pass its message on and leave the issue where it is. After the merge, sync the clone's `main` (`gh-optivem.sh sync <clone>`). The pushed commits below are the merged PR.
- **Acceptance and QA**: native statuses have no acceptance or QA status (optivem/claude-skills#259), so an ATDD repo's ticket follows the same rule as any other and closes at the push and goes to Done, in every repo ([auto-close.md](auto-close.md)). `atdd: true` changes nothing here (optivem/claude-skills#643): implement never hands it to gh-optivem's engine.

## Finish an orphaned run (`--finish <run ref>`)

A run whose leading session is gone (a `/clear`, a lost or ended session; optivem/claude-skills#719): its workers' commits are pushed, but nothing ticked, verified or closed its tickets, released its clone claims or closed its run ticket. The session-start hook (`run-ticket.sh orphans --hook`) names such a run of this computer and offers this. Only the end-of-run runs, never the work (decided on optivem/claude-skills#719):

1. **Its tickets**: `bash "$S/run-ticket.sh" -C <clone dir> dead --apply --run <run ref> --finish` (add `--lineage` only when the session-start message said this session was cleared from that run, `--finish <run ref> --lineage`). Exit 4 (`live <run> <last write>`): the run still writes and is not this session's: stop, nothing changed, say so under **Needs your attention**. A `return` ticket (in progress, nothing shipped) goes back to ready or backlog; a `shipped` one is left for the next step; a `left` one is listed under FYI.
2. **Verify the shipped ones**: for each `shipped <run> <ticket> <sha>` line, check its Done when against the pushed code and close it through `close.sh` ([auto-close.md](auto-close.md)), as an already-done ticket; one whose Done when isn't met goes back to ready with a comment of what remains.
3. **Release the claims**: in each clone of the run's repos, `bash "$S/claimed.sh" --release "implement run <run ref>" -C <clone>`; a version bump or other change left uncommitted in a clone is named under **Needs your attention**, never committed here.
4. **Hand back** as [end-of-run.md](end-of-run.md) → **Hand back**, short: the tickets closed, returned and left. `dead --apply` already closed the run ticket as not completed; when it failed (a `failed` line), close it with `run-ticket.sh close <run ref> --summary "<the hand-back>"`.

## Abandon a run (`--abandon <run ref>`)

Drop a run instead of finishing it (optivem/claude-skills#825): nothing is verified or closed, and every ticket the run held becomes available again.

1. **Its tickets**: `bash "$S/run-ticket.sh" -C <clone dir> dead --apply --run <run ref> --abandon` (add `--lineage` as for `--finish`). Exit 4 (`live <run> <last write>`): the run still writes and is not this session's: stop, nothing changed, say so under **Needs your attention**. Every in-progress ticket is unassigned, moved back to ready (backlog when it has no Done when) and commented; a `return <run> <ticket> <status> <sha>` line is a ticket that already had a commit pushed: list it under **Needs your attention** so its next worker checks that commit first. A `left` one (closed, or not in progress, so already available) is listed under FYI. The run ticket is closed as not completed with an *abandoned* note.
2. **Release the claims**: as **Finish an orphaned run** step 3.
3. **Hand back**, short: the tickets returned (with any commit) and left. A `failed` line leaves the run ticket open: name it under **Needs your attention** with the same `--abandon` command to re-run (a ticket already returned is then `left`, so a re-run is safe).
