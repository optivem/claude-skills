---
name: progress
description: Show how far the live implement run is, read-only, from any session - what is the progress, how far is the run, status of the run. One line per ticket, what runs now, pace, what needs you.
argument-hint: "[--repo <owner/repo|path>]"
---

The progress of the implement run that is going now, from any session (the run's own, a planning one, or a fresh one on another computer), with no memory of who started it (optivem/claude-skills#428). It is read-only: no claims, moves, comments, labels or edits. `/optivem:board` stays the whole-backlog view; this skill is only the run. Plugin gaps are proposed as improvement tickets and filed on the user's yes (shared rules, **Plugin gaps**).

Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"`, then call `bash "$S/<name>.sh"`. The clone: `--repo` (a path, or `<owner/repo>` resolved by `bash "$S/workspace.sh" --repo <x>`), else the current directory.

## 1. Find the source

One source, the first that applies; the report's `Source:` line names it and how long ago it was updated.

- **This session runs implement**: its progress state file in the scratchpad (implement's **Progress table**). Render it with no `gh` call: `bash "$S/progress.sh" <state file> --source "this session (live)" --tracking <tracking issue ref> --budget <per-ticket budget, when the run has one>`.
- **Another session or computer**: `bash "$S/run-ticket.sh" -C <clone dir> runs` (one query) lists the open run tickets. The live run is the newest `run` line of kind `implement` whose `<ticked>/<total>` has unticked items (a run with every item ticked is finished, not live). Read its body once, `bash "$S/issue.sh" view <run ref>`: implement rewrites the same `progress.sh` report below the checklist each time a ticket finishes, so show that report as written, with its `Source:` line replaced by `Source: tracking issue <run ref> · updated <age>h ago` (the age from the `run` line). A run line flagged `stale` (no update for longer than `runStaleHours`) is stalled: Verdict `running, ..., stalled` whatever the body says.
- **No live run**: `Progress · Verdict: no run in progress`, then the last run in one line from `bash "$S/status.sh" -C <clone dir>` (its `last-run` line: date from the title, ref, `<ticked>/<boxes>` closed; the items of its summary comment that need the user, one read through `bash "$S/comments.sh" <run ref>`), then *"Next: `/optivem:implement`"* with the ready count from the `status` lines (none ready: *"Next: `/optivem:triage`"*). Stop.

`run-ticket.sh` exit 3 (`homeRepo` is `none`: no run tickets): only the first source applies; without it, say there is no run to read.

## 2. Report

The [Report format](../shared-rules.md), stage prefix `Progress ·`, copied verbatim into the message text (shared rules, *Script output for the user goes in the message text*), never left in the collapsed Bash result:

1. The Verdict line: `Progress · Verdict: running, N of M done (x%), ~T left, <on pace | slower than estimated | stalled>`.
2. The `Source:` line.
3. **Needs your attention**: each blocked or stuck ticket, with a recommended answer to its question (from the run's state or its tracking issue), and when the run is stalled (no update for longer than twice the largest estimate among the running tickets) one item recommending `/optivem:implement`, which returns stale in-progress tickets to ready, and *"Next: `/optivem:implement`"* at the end.
4. **Now**: only the running tickets, `<ref> <title> (lane: <lane>, <model>), running 12m of ~30m`.
5. The table, `Lane | Ticket | Title | Status | Elapsed | Tokens | Commit`, every row; above 15 tickets a finished lane is one row (`docs: 3 done`).
6. **FYI**: tokens so far and per ticket against the budget, and the tracking issue ref.

## Rules

- Read-only, always. To act on what it shows, run `/optivem:implement`.
- **Cheap**: one `run-ticket.sh runs` query and one body read from another session, none in the run's own session; never read logs, CI runs or comments beyond the one summary comment of the no-run case. A few thousand tokens at most.
