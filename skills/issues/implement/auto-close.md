# Auto-close

<!-- Part of implement: read only at the step that needs it (the first close of the run: an already-done ticket, a shipped one, or a finished one); SKILL.md points here (optivem/claude-skills#554). -->

A ticket is **finished** when every commit is pushed, its gate passed and every Done-when item is verified (a version bump line is met by the run's bump commit). **CI and SonarCloud items are met at the push** (optivem/claude-skills#628): a Done-when item that only CI or the next SonarCloud analysis can check (*CI passes*, *the pipeline is green*, *the next SonarCloud analysis no longer reports X*) never keeps a ticket open or in progress; implement doesn't wait for it (**No CI wait after a push**). A red result comes back on its own: the pipeline-bug caller files a `Pipeline red` Bug and the sonar-findings caller files new findings. The close comment names each such item as *checked by CI, not awaited* with the pushed SHA, so a later Bug can point back to it. Close each finished ticket without asking, once the run's version bump (if any) is pushed: write the comment to a file, then one call comments and closes (an allow rule covers it; a raw `gh api ... state=closed` has been denied in auto mode):

```bash
printf '%s\n' "Done in <sha(s)>, released in v<version>." > <scratchpad>/close-<N>.md   # no versioning: "Done in <sha(s)>."
# a CI or Sonar Done-when item, one line each: "<item>: checked by CI, not awaited (<sha>)."
bash "$S/close.sh" <owner/repo>#<N> <scratchpad>/close-<N>.md
```

**Watch tickets** ([shared rules](../shared-rules.md) → **No watch tickets**, optivem/claude-skills#629): a ticket in scope found open only to watch for a recurrence (a shipped one or a ready one alike) is closed as a default, reason `not_planned`, with the comment `Closed: no watch tickets (optivem/claude-skills#629). Refile as a new Bug if it recurs, with its fresh evidence.` (`bash "$S/close.sh" <owner/repo>#<N> <file> --reason not_planned`), listed under FYI; never a `deferred`, `human` or decision ticket. Implement never leaves a ticket open, `stuck` or in progress to watch for a recurrence.

**Close denied** (a permission refusal, or a denial-log line for it): the ticket stays open; list it under **Needs your attention** with the ready-to-run command (`bash "<absolute path of $S>/close.sh" <owner/repo>#<N> <file>`, the comment text beside it) and the fix (docs/how-it-works.md → Allow the commit, sync and close scripts). Never defer a finished ticket for it.

If the board has an "Item closed" workflow it moves the item to the done status; if it still shows it active, set it to `statuses.done` yourself. In label mode `close.sh` swaps the `status:` label to `statuses.done` itself, so no closed ticket keeps `status: in-progress` (no board and no labels: skip). List each close under FYI.

**Not closed**, listed under **Needs your attention** instead: a ticket with a Done-when item the local gate could not verify and CI or SonarCloud does not check (state the gap). A check outside the gate and CI is never a reason to keep a code ticket open (refine and create file it up front as its own ticket): a person's check whose code is done is split into a `human` sub-issue as triage does, an unattended one an agent can run (a measured run, a re-audit) into a `spike` sub-issue, then the ticket closes; a `human` ticket (an action only the user can do: it closes when the user confirms with proof); a decision or `Decide:` ticket; a split parent with open sub-issues, unless its only open sub-issues are `human` live-check tickets: then it closes (the comment names them) and they stay open and linked (the user's rule); a ticket left in a waiting status (inReview, inAcceptance, inQa: rare-paths.md), or in a repo with `atdd: true`: implement stops at the push, with no move to inAcceptance and no close, and the hand-back says gh-optivem moves and closes it from there (optivem/gh-optivem#194).

The **tracking issue** (the run ticket) closes with `bash "$S/run-ticket.sh" -C <clone dir> close <run ref> --summary "<N> closed, <M> under Needs your attention.<Retrospective>"` (it comments `Run finished: <summary>`, then closes it) once every ticket in it is ticked with its outcome and each is closed or listed under Needs your attention; a failed or cut-off run uses `close <run ref> --failed "<what>"` instead and stays open ([tracking.md](tracking.md)). Below that line the closing comment carries a short **Retrospective** (optivem/claude-skills#515), every finding sourced from the run's own evidence (the progress table, the tickets' deferral, blocker and restart comments with their `Layer:` lines, the review findings, the token figures) and naming its ticket refs, never a claim without one:

- **Recurring**: each failure, deferral or block reason that hit two or more of the run's tickets, with its refs (e.g. *gate timeout in a skill test: o/r#3, o/r#7*).
- **Retries and tokens**: the fix retries and restarts per ticket (refs), and the run's tokens per ticket against the budget (`bash "$S/token-budget.sh" implement <tokens> <tickets>`; no figure: say so).
- **Proposed**: an improvement ticket for each recurring reason, filed (or proposed) per [improvements.md](improvements.md), its ref here.

Nothing recurring: one line, *Retrospective: nothing recurred (<N> tickets, <tokens per ticket or no figure>, <within | over> budget).*
