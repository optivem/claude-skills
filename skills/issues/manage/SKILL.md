---
name: manage
description: Run the whole workspace from one session - keep every pipeline green, turn a transcript into tickets, triage and solve the queues of every repo in priority order, with phone notifications and a tracking issue. Asks everything once up front.
argument-hint: "[transcript | path to transcript]"
---

Chain existing skills over the whole workspace in one run. This skill adds no logic of its own: each step is the named skill, called the way it documents. Questions are asked **once, up front**; after the answers the run creates, triages, solves and commits on its own.

Follow the `solve-issues` rules for questions (always show a recommended answer) and for closing (never close without approval).

## Phases

1. **Pipelines**: `/optivem:check-actions --defer-questions`. Red pipelines come first ("keep pipelines green"): file each untracked one straight away as a Bug with `/optivem:create-issue --defer-questions` (its Failures section; no approval needed), put those tickets at the head of the solve order, and propose solving them in the up-front batch. `/optivem:solve-issues` root-causes each before fixing it.
2. **Tickets from the transcript** (only when `$ARGUMENTS` has one; a path is read as a file): `/optivem:create-issue --defer-questions` in batch mode. It returns the proposed tickets and their open questions; it creates nothing yet.
3. **Triage**: `/optivem:triage-issues --workspace --defer-questions`. It returns the report and its questions; it changes nothing yet.
4. **Pre-flight**: for the queued issues, `/optivem:solve-issues --defer-questions`. It runs Phase 1 (workable? already done? open decisions? Done when? big?) and returns the in-scope list and its questions; it changes nothing yet.
5. **One batch of questions**: everything from steps 1-4 in a single `AskUserQuestion` round: tickets to create, triage approvals, open decisions per ticket, and the tracking issue. Send a notification (see below) that input is needed. After the answers the user is assumed to be away.
6. **Apply**: create the approved tickets, apply the approved triage, then create the tracking issue.
7. **Solve** in the order below, with `/optivem:solve-issues` (its inline-or-workers rule, one version bump per repo per run). Tick the tracking checklist as each ticket finishes. Ask again only before closing tickets, or for the same mid-run reasons `solve-issues` lists (expensive to reverse, unexpected).
8. **Final summary**: per ticket done / blocked / skipped with commit SHAs and gate evidence, as in `solve-issues` Phase 3, plus the closing proposal. Close the tracking issue only on approval.

## Solve order

Never reorder by your own judgment; apply these keys in this order:

1. **Native blocked-by links**: a blocker is solved before what it blocks. Read them with `gh api repos/<owner>/<repo>/issues/<N>/dependencies/blocked_by --jq ".[] | select(.state==\"open\") | .number"`; an issue blocked by an open issue outside this run is skipped with the reason.
2. **Board position**: within each repo, its ready queue in board order (`bash "${CLAUDE_SKILL_DIR}/../../../scripts/board.sh" -C <clone dir> list ready`, as in `solve-issues`; no board or board unreachable, exit 3, 4 or 5: its open list, oldest first). Across repos, the order on the dependency board (`dependencyBoard` setting) when it is set.
3. **`repoPriority`** setting (bare repo names, unlisted repos after listed ones, alphabetically) breaks the remaining ties between repos.

Repo list: `bash "${CLAUDE_SKILL_DIR}/../../../scripts/workspace.sh" --code-workspace`; settings per repo: `scripts/config.sh`.

## Notifications

Use the `PushNotification` tool at these milestones: **needs input** (before the batch), **ticket done**, **failure** (a blocked ticket or a red pipeline), **all done**. Keep each to one line with the issue ref. If the tool is not available in the session, skip silently; the tracking issue carries the progress.

## Tracking issue

One issue per run in the `strategyRepo` setting, titled `Manage run <YYYY-MM-DD>`: the body is a checklist of the tickets in solve order (`- [ ] owner/repo#N title`), ticked with `gh api -X PATCH repos/<owner/repo>/issues/<N> -F body=@<file>` (checkbox only) as each ticket finishes. Its creation is covered by the up-front approval. With `strategyRepo` null, skip it and say so.

## Rules

- **Only chain existing skills.** Anything they don't cover becomes a proposed new issue, not new behaviour here.
- **Nothing is created, moved or closed before the up-front answers**, except read-only checks.
- **Cross-repo references are always `owner/repo#N`.**
