# implement: triage (step 2)

Triage **every open issue** of a repo, whether or not it has a board: classify each as done, obsolete, duplicate/merge, or still-valid by comparing against current repo state, then close the done, obsolete and duplicate ones with an evidence comment, set priorities and, with a reachable board, fill the queue from the still-valid intake issues (all defaults, optivem/claude-skills#110). Run in step 2's read-only subagent: it returns the report and its questions and changes nothing; /optivem:implement asks them in its step 4 batch and applies them at step 5 (**Apply** below).

`$S` is the plugin's `scripts` folder (`${CLAUDE_SKILL_DIR}/../../../scripts`). Settings: `bash "$S/config.sh" --get <key> <target clone dir>` (empty for null; dots for nested keys).

## Workspace mode (`--workspace`)

Triage every repo in the workspace in one report:

1. List the repos: `bash "$S/workspace.sh" --code-workspace` (`<owner/repo> <path>` per line). Order them by the `repoPriority` setting of the current repo (bare repo names; listed first in that order, then the rest alphabetically).
2. For each repo, read its board as below; exit 3, 4 or 5 only drops that repo's queue proposal, with one line in the report. A repo with no open issues gets no section.
3. Run the Process below per repo, then print one report grouped by repo (`### <owner/repo>`, same sections per repo). Its questions are asked once for all repos; apply per repo in the same order.

## Repo board

The Status names come from `statuses.*` by role: **backlog** (where new issues land, e.g. Inbox), **selected** (optional: issues chosen to do soon, not yet refined) and **ready** (refined, can start). The **queue** triage fills is `statuses.selected` when it is set, otherwise `statuses.ready`: the user's ordered work list, at most `queueLimit` issues (`null`, the default: no limit), top = next to do, in board order. Done is `statuses.done`.

All board steps go through `bash "$S/board.sh" -C <target clone dir> <command>` (written `bash "$BOARD"` below). The board is used only for the queue proposal and the moves. In label mode (`statusSource`) it works on `status: <role>` labels over REST (an open issue with no `status:` label counts as backlog, so `list backlog` includes it), so `position` is a no-op and the queue is ordered by priority label, then oldest. Exit **3** (opted out), **4** (no open board) or **5** (boards unreachable from this session): skip both and say so once (for 4: a board, `/optivem:setup`, would let triage fill a queue); classification, closes and priorities run as usual.
- **intake == queue** (e.g. GitHub's basic board, with both set to `Todo`): there is no separate queue to fill. Triage only closes, merges and marks done; it moves nothing to another status. It may still reorder items within that one status if the user asks.

Read the intake and the current queue, in board order (each line is `<item-id> <ref> <title>`, open issues only):

```bash
bash "$BOARD" -C <target clone dir> list backlog                      # the queue candidates
bash "$BOARD" -C <target clone dir> list selected   # or list ready     # the queue's current order
```

Issues already in the queue (or in a later status) are classified too, but never moved; one found done, obsolete or a duplicate is closed like any other.

## Process

1. **List issues**: `gh api "repos/<repo>/issues?state=open&per_page=100&page=1" --jq '.[] | select(.pull_request|not) | {number,title,body,labels:[.labels[].name],created_at,updated_at}'` (then `page=2`, … while a page returns 100). If there are more than ~60 issues, note the total.
   **Triage set** (optivem/claude-skills#116): find the previous run's tracking issue, one call: `gh api "repos/<tracking repo>/issues?state=all&per_page=30" --jq '[.[] | select(.title | test("^(Implement|Manage) run"))][0].created_at'` (the tracking repo from step 0's `tracking` line). If it is less than 7 days old, the triage set is the open issues with `updated_at` after it, plus those a commit since then names (`git -C <clone> log --since=<date> --format=%B | grep -oE '#[0-9]+'`); the rest are counted as *unchanged since <date>* and not re-read. Otherwise (no previous run, or older than 7 days: a weekly full triage), every open issue. Leftover plans (step 6) and duplicate detection (step 7) still use the full list.
2. **For each issue in the triage set**, read the title and body. Extract the claim being made (what the issue wants done). Titles are often shorthand; the body usually has the real scope.
3. **Compare against current repo state.** Evidence comes from local clones under the workspace root (`bash "$S/workspace.sh"`). Start with the target repo's own clone, then scan the other repos that are relevant to the issue: repos the issue text names or links (`owner/repo#N`, repo names, paths), and repos the target repo depends on (e.g. workflow `uses:`, package manifests, submodules). Use Glob/Grep/Read on the local copies. Do **not** use `gh api` to read files from external repos.
4. **Classify each issue** into exactly one bucket:
   - **done**: the change described has been made and every Done-when item is met. Cite the file path + evidence. A parent whose only open sub-issues are `human` live-check tickets counts as done (see Auto-close in SKILL.md).
   - **code done, live check left** (optivem/claude-skills#149): the code shipped (cite the evidence), but a Done-when item is still a live check only a person can do (a check by eye, a run in their account, a real device). Not done. The live check is split into its own `human` ticket (a default, Apply) so the code ticket can close.
   - **obsolete**: the premise no longer applies (feature removed, approach abandoned, superseded by a different decision). Explain why.
   - **duplicate/merge**: overlaps with another issue. Name the other issue number and what to merge into what.
   - **still-valid**: work remains. One-line reason.
   - **unclear**: body is too vague to judge, or you'd need to ask the user. List the question.
5. **Be conservative with "done" and "obsolete".** A missing keyword is not proof of absence: check multiple spellings, synonyms, and related paths before concluding. If in doubt, mark **unclear**, not done.
6. **Leftover plans.** In the target repo's clone, list `plans/<N>-*.md` files (skip names that don't start with a number) whose issue #N is not in the open-issue list from step 1 (so it is closed; no extra `gh` call). Plans of issues closed in this run count too.
7. **Duplicate detection.** After classifying individually, do one pass looking for overlaps across the full list, especially issues filed months apart that describe the same thing.
8. **Priority** (labels `P0` drop everything, `P1`, `P2`, `P3` someday; none counts as `P2`). The board's rank sets the order; the label is shown and informs it. `PRI="$S/priority.sh"`.
   - Set a priority for every issue you keep (still-valid or unclear), keeping its current label unless it is clearly wrong (a default). If `bash "$PRI" -C <target clone dir> missing` lists labels, they are created at Apply (`bash "$PRI" -C <target clone dir> create`, a default).
   - **Drift**: a queue item ranked above one of higher priority (e.g. a `P3` above `P1`s). The user's rank wins: raise the item's label to match its rank (a default, listed with the old label), never move the item.
   - **Guards**: warn when more than 2 `P0`s are open. For each `P3` untouched for 90 days (`updated_at`), propose closing it (not planned) or re-prioritising it.
9. **Discussion label** (a default): every open issue without the `discussion` label whose title starts with `Decide:`, or whose body asks for a decision, research or an evaluation rather than a change (the `create` test), gets it, so the label alone marks discussion tickets. If the repo lacks the label (`priority.sh missing`), it is created at Apply with the others (a default).
10. **Human label** (a default): every open issue without `human` that only a person can do (a secret, an account, a purchase, a setting in a web UI, a check by eye; no code or repo change) gets it, so auto-close leaves it to the user and `status --walk` walks them through it. A missing label is created with the others.

## Output

A single markdown report with these sections:

```
## Summary
- Total open: N
- Done: N   Code done, live check left: N   Obsolete: N   Duplicate: N   Still-valid: N   Unclear: N

## Done (closed by default)
- #NN — <title> — <evidence: file:line or brief explanation>

## Code done, live check left (split by default: the live check becomes a `human` sub-issue, the code ticket closes)
- #NN — <title> — <code evidence> — live check: <the person's check>

## Obsolete (closed by default)
- #NN — <title> — <why no longer relevant>

## Duplicate / Merge (closed by default)
- #NN → merge into #MM — <what overlaps>

## Still-valid (keep open)
- #NN — <title> — P<n> (proposed | kept) — <one-line reason>

## Labelled discussion (default)
- #NN — <title> — <Decide: title | asks for research / a decision>

## Labelled human (default)
- #NN — <title> — <the action only a person can do>

## Unclear (need user input)
- #NN — <title> — <question>

## Leftover plans (issue closed, deleted by default)
- plans/NN-<slug>.md — #NN closed

## Priority
- Drift: #NN ranked above #MM (P1) — label raised P3 → P1 (default)
- Guards: N open P0s (more than 2) | #NN P3, untouched since <date> — close or re-prioritise?

## From users (only when the repo is the `improvementRepo` setting: `bash "$S/improve.sh" -C <target clone dir> count`)
- from-users: N in the last 7 days, M open (<skill> N, …)

## Queue (default; the user's existing rank is kept)
1. #NN — <title> (already queued | added from intake)
- Over queueLimit (stays in intake): #NN, #MM
- Unchanged since <date> (not re-triaged): N
```

Keep each bullet to one line. Do not pad.

**Queue** (a default, optivem/claude-skills#110; skip it when intake == queue or without a reachable board). An open issue not on the board counts as intake. Keep the current queue in its board order: items the user ranked are never moved. Add the still-valid intake issues, up to `queueLimit` (with the default `null`, every still-valid issue), each right after the last queue item of equal or higher priority, so the new items' rank follows priority. Still-valid issues over `queueLimit` stay in intake. A queue addition with no equal-or-higher-priority item in the queue (e.g. a `P1` into a queue of only `P2`s, or an empty queue) goes to the top (`position` with no previous item). Issues labelled `human`, `discussion` or `parked`, and issues whose body has a `Not before: <version>` line for a version not yet released (`bash "$S/not-before.sh" -C <target clone dir>` with the body on stdin exits 1; they enter once it is released, optivem/claude-skills#209), never enter the queue: they stay where they are, still classified (done, obsolete, duplicate) and listed in the report like any other. There is no separate parked state: `parked` is only that label.

**Questions** (returned for the step 4 batch, each asked as its own question there), only what is the user's judgment: close #… as not planned (a `P3` untouched for 90 days, an issue you think is not worth doing: each with a recommendation), and each **unclear** issue's question. Priorities, drift labels, the queue, leftover plan deletions and label creation are defaults, listed in the report, not asked (optivem/claude-skills#110). Likewise a reversible choice about something only the plugin's own skills or scripts consume (e.g. an internal script's output format) is a default under FYI, not a question (optivem/claude-skills#171); each question is written effect-first in plain user terms (see **Ask one by one** in SKILL.md).

## Apply (step 5)

**Defaults** (not asked, listed in the report): the done, obsolete and duplicate closes, the live-check splits, merging a duplicate's missing detail into the issue it duplicates, the `discussion` and `human` labels, creating missing plugin labels, priority labels (drift included), the queue additions and their positions, and deleting leftover plans (/optivem:implement lists them under FYI). A discussion ticket (label `discussion` or a `Decide:` title) is never closed, commented or moved by triage: one found done, obsolete or a duplicate gets that finding in the report, for `/optivem:discuss`.

Apply the defaults and the approved rest:

Close = write the comment to a file, then `bash "$S/close.sh" <repo>#<N> <comment-file> --reason <reason>` (comments, then closes; one call an allow rule covers). A denied close leaves the issue open: list it under **Needs your attention** with the ready-to-run command (absolute script path, the comment text beside it):

- **Done**: reason `completed`, comment `Done: <evidence>`.
- **Obsolete, or not for now**: reason `not_planned`, comment `<why>`.
- **Duplicate**: reason `not_planned`, comment `Duplicate of <owner/repo>#M`, after merging any missing detail into #M.
- **Code done, live check left**: create the live check as its own ticket, `gh api repos/<repo>/issues -f title="Check live: <what>" -F body=@<file> -f 'labels[]=human'` (body: the check's steps and its Done when, `Split from <repo>#<N>`), link it, `bash "$S/link.sh" sub-issue <repo>#<N> <repo>#<child>`, then close the code ticket as **Done** with the comment `Code done: <evidence>. The live check continues in <repo>#<child>.` The child stays open and linked until the user confirms it (`/optivem:status --walk`).
- **Discussion** and **human**: `gh api -X POST repos/<repo>/issues/<N>/labels -f 'labels[]=<discussion|human>'` for each issue in the report's Labelled discussion and Labelled human sections.
- **Priority**: create the missing labels (`bash "$PRI" -C <target clone dir> create`), then for each issue whose label changes, `bash "$PRI" -C <target clone dir> set <repo>#<N> P<n>` (it removes the old priority label).
- **To the queue**: `bash "$BOARD" -C <target clone dir> move <item-id> selected` (or `ready` when `statuses.selected` is not set). If the script fails because the status is missing on the board, stop and pass its message on (it names the setting key to fix); never fall back to another status.
- **Delete plan**: for each leftover plan (of an issue closed before, or `plans/<N>-*.md` of an issue closed here), delete the file (and `plans/` if then empty) in the target clone and commit the deletions with explicit paths (via the `commitCommand` setting, or `scripts/commit.sh` when it is null) as `Remove plans of closed issues (<repo>#N, …)`.
- **Order inside the queue**: place each added item right after the last queue item of equal or higher priority, top-down: `bash "$BOARD" -C <target clone dir> position <item-id> [<previous item-id>]` (no previous item = top). If that fails, list the order and ask the user to drag the items (under **Needs your attention**).

Closed issues move to the done status through the board's "Item closed" workflow.

## Rules

- Read-only until step 5. Then run only the default and approved closes (with their closing comment), duplicate merges, live-check splits (the `human` child and its sub-issue link), plan deletions, label creation, `discussion`, `human` and priority labels and Status moves. Never add other comments, edit other bodies or change other labels.
- Never use `gh api` to read external repo file contents. Use local clones under the workspace root.
- Do not create plan files or intermediate docs. Return the report inline.

## GitHub rate-limit discipline (strict)

- **Read:** one batched list call per 100 issues (Process step 1), zero `gh` calls per issue (evidence comes from local clones), and at most ~6 extra `gh` calls per run, the previous tracking issue, board queries, `priority.sh missing` and `improve.sh count` included; state the count in the report footer. Never read issues one by one or file contents via `gh api`; if a repo isn't cloned, say so in the report (a question for the user).
- **Apply** is the only exception: two calls per close, three per live-check split plus its close, up to three per priority change, about two per Status move or reorder.
