---
name: manage
description: Run a repo (default the current one; --repo <name> for another, --workspace for all repos) from one session - keep its pipeline green, turn a transcript into tickets, triage and solve its queue in priority order, with phone notifications and a tracking issue. Asks everything once up front.
argument-hint: "[--repo <name> | --workspace] [--unattended] [transcript | path to transcript]"
---

Chain existing skills over one repo, or the whole workspace, in one run. This skill adds no logic of its own: each step is the named skill, called the way it documents. Questions are asked **once, up front**; after the answers the run creates, triages, solves and commits on its own.

Arguments: `$ARGUMENTS` (empty: none). `$S` is `${CLAUDE_SKILL_DIR}/../../../scripts`.

## Scope

- **Default: the current repo** (the clone this session runs in). No `.code-workspace` file needed.
- **`--repo <name>`**: another repo in the workspace (bare name or `owner/repo`, resolved with `bash "$S/workspace.sh"`, which prints `<owner/repo> <path>`).
- **`--workspace`**: every repo in `bash "$S/workspace.sh" --code-workspace`.

- **`--unattended`** (from `scripts/morning.sh`; nobody answers): step 5 asks nothing. A `fail` line from step 0 skips that repo; each ticket with an open decision is parked (see **Unattended**) with its recommended answer; other questions take their recommended answer when it is reversible and are left undone otherwise. All of them go under **Needs you**.

The rest of the arguments, minus these flags, is the transcript (a path is read as a file). In single-repo mode `<repo>` below is that repo's `owner/repo`.

Follow the `solve-issues` rules for questions (always show a recommended answer) and for defaults (reversible actions are done and reported, not asked; closing a solved ticket is asked once, at the end).

## Phases

0. **Environment**: `bash "$S/preflight.sh" <clone dir>` (`--workspace`: `bash "$S/preflight.sh" --workspace`). It checks the settings files, gh login and scopes, repo access, board reachability, the commit/sync allow rules and missing clones, one line each. Every `warn` and `fail` line goes into the up-front batch (step 5) with its fix, so it can be fixed before the user leaves; a `fail` line is asked as "fix it now, or run without that repo".
1. **Pipelines**: `/optivem:check-actions --repo <repo> --defer-questions` (`--workspace`: without `--repo`). Red pipelines come first ("keep pipelines green"): file each untracked one straight away as a Bug with `/optivem:create-issue --defer-questions` (its Failures section; no approval needed), put those tickets at the head of the solve order, and propose solving them in the up-front batch. `/optivem:solve-issues` root-causes each before fixing it.
2. **Tickets from the transcript** (only when one was given): `/optivem:create-issue --defer-questions` in batch mode, into `<repo>` (`--workspace`: the repo each ticket belongs to). It returns the tickets to create and their open questions; it creates nothing yet.
3. **Triage** every open issue (board or not), in a read-only subagent (see below): `/optivem:triage-issues <repo> --defer-questions` (`--workspace`: `/optivem:triage-issues --workspace --defer-questions`). It returns the report and its questions; it changes nothing yet.
4. **Pre-flight**, in a read-only subagent: for the queued issues of the repo (or of every repo), `/optivem:solve-issues --defer-questions`. It runs Phase 1 (workable? already done? open decisions? Done when? big?) and returns the in-scope list and its questions; it changes nothing yet.

   **Read-only subagent** (steps 3 and 4): start an `Agent` with `subagent_type: "general-purpose"` and `model: "sonnet"`, whose prompt runs that skill with `--defer-questions`, forbids any write (no issue, label, board, file or git change) and asks it to return only the report and the questions. Its evidence reads stay out of this session. Run directly, both skills are unchanged.
5. **One sitting of questions**, after steps 0-4 have analysed every ticket. Print **one numbered list** of every decision that is not a default, grouped by topic: pre-flight findings (step 0), scope, triage (queue order, priorities), then per-ticket decisions; each with its recommendation and one line of why. Tickets to create, triage closes, sub-issue splits and refined bodies are shown below it, not asked. Send a notification (see below) that input is needed, then **one** `AskUserQuestion` dialog: Q1 *"Accept all recommendations above?"*: **Yes** (Recommended) / **Yes, except the ones I name** (free text, e.g. `7: 150 steps`) / **Let me answer one by one**; Q2-Q4 only for decisions with no clear recommendation or that are expensive to reverse. Only "one by one" falls back to more dialogs, in rounds of up to 4. Write each answer onto its ticket as soon as it is given (a line under a `## Decisions` section of the body, or the ticked checkbox, with `gh api -X PATCH repos/<owner/repo>/issues/<N> -F body=@<file>`), so a `/clear` or a new session loses nothing. After the last answer the user is away: see **Unattended**.
6. **Apply**: create the tickets, apply the triage (its defaults and the approved rest), then create the tracking issue.
7. **Solve** in the order below, with `/optivem:solve-issues` (its inline-or-workers rule, one version bump per repo per run). Tick the tracking checklist as each ticket finishes. No mid-run questions (see **Unattended**).
8. **Final summary**: per ticket done / blocked / parked / skipped with commit SHAs and gate evidence, as in `solve-issues` Phase 3, every decision made on the user's behalf, and every default taken (tickets created, links, splits, refined bodies, triage closes). Then a **Needs you** section, answerable in one batch: parked decisions (each with its recommended answer), discussion tickets with their findings comment and recommendation (`solve-issues` rule: never closed without the user's yes, also when unattended), blocked tickets (with any patch file), one question to close the solved tickets and the tracking issue, and the plugin-improvement drafts from this run and its subagents and workers (`solve-issues` Plugin gaps; one question, filed only after the user's yes). Add a **Usage** line: actual tokens per phase and subagent as their `Agent` results report them (the step 3 and 4 subagents, each worker; inline tickets and this session's own work have no figure), and their sum. This session's total is not visible to the skill: say so and that `/cost` or `/usage`, run by the user, shows it. Post the summary as a comment on the tracking issue too.

## Solve order

Never reorder by your own judgment; apply these keys in this order. In single-repo mode only keys 1 and 2 (the repo's own queue) apply; the cross-repo keys (dependency board, `repoPriority`) are skipped.

1. **Native blocked-by links**: a blocker is solved before what it blocks. Read them with `gh api repos/<owner>/<repo>/issues/<N>/dependencies/blocked_by --jq ".[] | select(.state==\"open\") | .number"`; an issue blocked by an open issue outside this run is skipped with the reason.
2. **Board position**: within each repo, its ready queue in board order (`bash "$S/board.sh" -C <clone dir> list ready`, as in `solve-issues`; board exit 3, 4 or 5: its open list, `bash "$S/priority.sh" -C <clone dir> open-list`). Priority labels never reorder a board queue. Across repos, the order on the dependency board (`dependencyBoard` setting) when it is set.
3. **`repoPriority`** setting (bare repo names, unlisted repos after listed ones, alphabetically) breaks the remaining ties between repos.

Repo list (`--workspace`): `bash "$S/workspace.sh" --code-workspace`; settings per repo: `bash "$S/config.sh" <clone dir>`.

## Unattended

After the up-front answers the run never waits on a question. Decide everything yourself and record each such decision in the final summary and on its ticket (a `## Decisions` line), so it can be reviewed and reversed. Two cases **park** the ticket instead, and the run continues with the next one:

- **A decision expensive to rework** (architecture, schema or settings shape, data loss, a release, spending money).
- **A blocked tool call** (a permission refusal, a refused push, `commit.sh` exit 6 or 7). Save the ticket's uncommitted work as a patch (`git -C <clone> diff -- <files> > <scratchpad>/<repo>-<N>.patch`), then restore those files (`git -C <clone> checkout HEAD -- <files>`). Later tickets that touch the same files are parked too.

**Denial log**: the plugin's `PermissionDenied` hook appends each call auto mode denied to a log (path: `bash "$S/record-denial.sh" --log <clone dir>`; one JSON line: time, tool_name, summary, reason). After each worker or inline ticket, read it; any line means that ticket hit a blocked tool call: park it as above, quote the summary and reason in its comment, its tracking-table status and **Needs you**, then empty the log (`: > <log>`).

To park: unassign yourself, set its board Status back to ready (no board: it stays open), add the `parked` label only if the repo has it (`gh api repos/<owner/repo>/labels/parked`), and comment the question (or the refusal and the patch file) with a recommended answer. List it under **Needs you**.

## Notifications

Use the `PushNotification` tool at these milestones: **needs input** (before the batch), **ticket done**, **failure** (a blocked ticket or a red pipeline), **all done**. Keep each to one line with the issue ref. If the tool is not available in the session, skip silently; the tracking issue carries the progress.

## Tracking issue

One issue per run in the `strategyRepo` setting, titled `Manage run <YYYY-MM-DD>`: the body is a checklist of the tickets in solve order (`- [ ] owner/repo#N title`), ticked with `gh api -X PATCH repos/<owner/repo>/issues/<N> -F body=@<file>` (changing only the checkboxes and the table) as each ticket finishes; below the checklist it holds the current `solve-issues` progress table, rewritten each time it is reprinted, so the run can be followed from a phone. Its creation is a default. With `strategyRepo` null, skip it and say so.

## Rules

- **Only chain existing skills.** Anything they don't cover becomes a proposed new issue, not new behaviour here.
- **Nothing is created, moved or closed before the up-front answers**, except read-only checks.
- **Cross-repo references are always `owner/repo#N`.**
