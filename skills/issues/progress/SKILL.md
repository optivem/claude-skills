---
name: progress
description: Show where the work stands, read-only, from any session - the live implement run, then the started epics and tickets (finish before starting), and where given tickets stand. With refs, one block per ticket.
argument-hint: "[<ref>...] [--repo <owner/repo|path>]"
---

The progress of the implement run that is going now, from any session (the run's own, a planning one, or a fresh one on another computer), with no memory of who started it (optivem/claude-skills#428). It is read-only: no claims, moves, comments, labels or edits. The hourly dashboard is the whole-backlog snapshot (counts, blocked, red pipelines); this skill is the started work and the tickets given to it (finish before starting, optivem/claude-skills#807). Plugin gaps are proposed as improvement tickets and filed on the user's yes (shared rules, **Plugin gaps**).

Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"`, then call `bash "$S/<name>.sh"`. The clone: `--repo` (a path, or `<owner/repo>` resolved by `bash "$S/workspace.sh" --repo <x>`), else the current directory.

## Tickets (refs given)

With refs (`#N` for the current repo, or `owner/repo#N`; optivem/claude-skills#649) the report is about those tickets, not the run: a named **parent** stands for its open sub-issues (optivem/claude-skills#802): run `bash "$S/expand-parent.sh" -C <clone dir> --report <ref>...` first and pass its ref lines on (each `parent <ref>: <refs>` line becomes *<parent> is a parent: showed its sub-issues <refs>* above the blocks; exit 1 or 5: the refs as given, and say above the blocks that parents were not expanded, with its line); then run `bash "$S/ticket-progress.sh" -C <clone dir> <ref>...` once (a few `gh` calls per ticket, one of them a GraphQL query for its boards, and one run-ticket query, no logs) and stop after it; sections 1 and 2 are for the run. It prints one block per ticket: its state (open, or closed with the reason and date), status, priority, assignee and the labels that mean it waits on someone (`human`, `decision`, `deferred`, `stuck`); where it stands in the flow (not refined, ready, in progress in a live run, shipped but not verified, done); the commits naming it with the CI result of the newest; its open blockers; its sub-issue rollup, `<closed> / <total> done` with each sub-issue's state (also when the ticket or all of them are closed, optivem/claude-skills#928); its checklist, `<ticked> / <total> ticked`, saying when a closed ticket's unticked items are covered by its closed sub-issues; its unanswered open questions; a `warning:` line per Projects v2 board whose Status doesn't match the issue's state (*closed, but board X still says Todo*); and one **Next** line, what moves it on.

The report: `Progress · Verdict: <N> tickets: <a count per flow stage>`, then **Needs your attention** (each ticket whose Next line is a command for the user: `/optivem:refine`, `/optivem:unblock`, a blocker to finish; each `warning:` line, and each `could not be read:` line with its reason, never read as no mismatch or no sub-issues), then the blocks verbatim in the message text, then *"Next: ..."* with the first ticket's Next line. A `<ref> cannot be read: <why>` line (not found, no access) is reported as it is under **Needs your attention**, never skipped; the exit is then 1 and the other blocks are still shown.

**No refs**: the report below, in this order (optivem/claude-skills#807):

1. **The live implement run**, one line: its Verdict line (sections 1 and 2 give the source and the full report; here only the `Progress · Verdict:` line), or nothing when no run is live.
2. **Started epics**: an open `epic` with any sub-issue closed, In progress or In review. One call computes the started work, the same one `--started` of refine, unblock and implement uses (optivem/claude-skills#808), so they never disagree: `bash "$S/started.sh" -C <clone dir>` per repo in scope. Its `epic` lines (in-flight first) are the started epics: one block each, `<ref> <title>: <closed> / <total> done`, and under it the exact commands with the numbers of its `ticket` lines by kind, a command with no tickets left out: `/optivem:unblock <refs>` (kind `unblock`: `human` tickets, actions only you can do), `/optivem:refine <refs>` (kind `refine`: questions, decisions and deferred tickets included) and `/optivem:implement <refs>` (kind `implement`); kind `wait` tickets are named as *waiting* (In review, or a parent). A started epic with no command to run says *waiting on <refs>*.
3. **Started tickets outside any epic**: its `outside` lines (In progress or In review), one line each, then `bash "$S/ticket-progress.sh" -C <clone dir> <refs>` for their blocks; *"No ticket in progress"* when none.
4. **Not-started epics**: its `notstarted` lines, one line each, `<ref> <title>: not started (<total> sub-issues)`, no detail.

`/optivem:progress #E` (a ref) drills into one epic or ticket as above.

## Input

`$ARGUMENTS` (empty: none): refs, `--repo <owner/repo|path>`, and:

- **Ticket selectors** (optivem/claude-skills#888): `today`, `yesterday`, a date (`2026-12-21`), a date range (`2026-12-18..2026-12-21`, inclusive), periods ending today (optivem/claude-skills#965: `week`, `fortnight`, `month`, `last week|fortnight|month`, `last N days|weeks|months`) or a number range (`#514..#528` or `514-528`, inclusive): the **open** issues of the repos in scope created on that day or in that range (days in the machine's local time zone), or with those numbers. They combine with refs and with `--repo`, `--scope`, `--workspace`, `--label` and `--top`. Never build your own `gh` query: run `bash "$S/select-tickets.sh" -C <clone dir> <scope flags> [--label <label>] [--top <N>] <refs and selectors>` once and take its lines as the **named refs** (**Refs**, above). Exit 4 (nothing matched) or 2 (any other form, e.g. `last 0 weeks`: it names the accepted ones): say its line and stop. Exit 1 or 5: say its line and stop, never read it as no match.

## 1. Find the source

One source, the first that applies; the report's `Source:` line names it and how long ago it was updated.

- **This session runs implement**: its progress state file in the scratchpad (implement's **Progress table**). Render it with no `gh` call: `bash "$S/progress.sh" <state file> --source "this session (live)" --tracking <tracking issue ref> --budget <per-ticket budget, when the run has one> --run-log <the run's run-log.tsv, beside the state file> --estimates <small>,<medium>,<big>`, the line `bash "$S/progress-estimates.sh" get -C <clone dir>` prints (the `progressEstimates` setting, else the medians kept from earlier runs, else 10,30,90), so the time left matches the one the running implement session shows (optivem/claude-skills#859).
- **Another session or computer**: `bash "$S/run-ticket.sh" -C <clone dir> runs` (one query) lists the open run tickets. The live run is the newest `run` line of kind `implement` whose `<ticked>/<total>` has unticked items (a run with every item ticked is finished, not live). Read its body once, `bash "$S/issue.sh" view <run ref>`: implement rewrites the same `progress.sh` report below the checklist each time a ticket finishes, so show that report as written, with its `Source:` line replaced by `Source: tracking issue <run ref> · updated <age>h ago` (the age from the `run` line). A run line flagged `stale` (no update for longer than `runStaleHours`) is stalled: Verdict `running, ..., stalled` whatever the body says.
- **No live run**: `Progress · Verdict: no run in progress`, then the last run in one line from `bash "$S/status.sh" -C <clone dir>` (its `last-run` line: date from the title, ref, `<ticked>/<boxes>` closed; the items of its summary comment that need the user, one read through `bash "$S/comments.sh" <run ref>`), then *"Next: `/optivem:implement`"* with the ready count from the `status` lines (none ready: *"Next: `/optivem:triage`"*). Stop.

`run-ticket.sh` exit 3 (`homeRepo` is `none`: no run tickets): only the first source applies; without it, say there is no run to read.

With run tickets on, also `bash "$S/run-ticket.sh" -C <clone dir> orphans --lineage`: each `stale` line, and each `live` line with session `not_known`, is a run nobody may be leading (optivem/claude-skills#1060): one **Needs your attention** item each, recommending `/optivem:implement --finish <run>` (`--abandon <run>` drops it; plus `--lineage` for a live one no session leads), on the no-run report too; other `live` lines: say nothing.

## 2. Report

The [Report format](../shared-rules.md), stage prefix `Progress ·`, copied verbatim into the message text (shared rules, *Script output for the user goes in the message text*), never left in the collapsed Bash result:

1. The Verdict line: `Progress · Verdict: running, N of M done (x%), ~T left, <on pace | slower than estimated | stalled>`.
2. The `Source:` line.
3. **Needs your attention**: each blocked or stuck ticket, with a recommended answer to its question (from the run's state or its tracking issue), and when the run is stalled (no update for longer than twice the largest estimate among the running tickets) one item recommending `/optivem:implement`, which returns stale in-progress tickets to ready, and *"Next: `/optivem:implement`"* at the end.
4. **Now**: only the running tickets, `<ref> <title> (lane: <lane>, <model>), running 12m of ~30m`.
5. While tickets are queued or running, the `Parallel:` line (`Parallel: 1 clone, 2 lanes running, 1 waiting (after #287, #1014)`), then the table, `Lane | Ticket | Title | Status | Estimate | Elapsed | Tokens | Commit` (a `Clone` column after `Lane` with more than one clone), every row; above 15 tickets a finished lane is one row (`docs: 3 done`) with its estimated and actual time. Copy the table as printed: never rewrite it, regroup it by topic or leave columns out (optivem/claude-skills#969). Before the `Parallel:` line (with nothing open, right above the table), the `Speed-up:` line as printed (the last speed-up check's result and age; `WARNING` when it is overdue, with how long; or `no check yet`; optivem/claude-skills#972): never run `speedup.sh` here, the implement run applies the moves.
6. **FYI**: the tokens per kind (workers, reviews, pre-work) with each one's share, against the budget, and the steps with no figure (then no average per ticket, never one worked out by hand), as `progress.sh` prints them from `token-budget.sh --split` on the run's log (optivem/claude-skills#924), and the tracking issue ref. Over the budget, or with reviews above the `reviewSharePercent` setting (default 30%), the main causes are there too and **Needs your attention** has the offer of a ticket to investigate: recommended yes, in the `improvementRepo` repo (null: the run ticket's repo), its body the measured figures, created only on the user's yes (`/optivem:create`), and not offered again when an open ticket already covers this run.

## Rules

- Read-only, always; the one exception is the token investigation ticket, on the user's yes. To act on what it shows, run the command it prints under each epic (`/optivem:unblock`, `/optivem:refine`, `/optivem:implement`).
- **Cheap**: with refs, `ticket-progress.sh` only (a few `gh` calls per ticket); without, one `run-ticket.sh runs` query and one body read from another session, none in the run's own session; never read logs, CI runs or comments beyond the one summary comment of the no-run case. A few thousand tokens at most.
