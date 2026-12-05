---
name: triage-issues
description: Triage every open issue of a repo, board or not. Classifies each as done, obsolete, duplicate/merge or still-valid against the current repo state, closes the done, obsolete and duplicate ones with evidence, and queues the rest from intake as the user orders.
argument-hint: "[<owner>/<repo>] [issue numbers | date range] [--workspace] [--defer-questions]"
---

Triage **every open issue** of a repo, whether or not it has a board: classify each as done, obsolete, duplicate/merge, or still-valid by comparing against current repo state, then close the done, obsolete and duplicate ones with an evidence comment (a default, `solve-issues` rule). With a reachable board, also propose the queue from the still-valid intake issues and move them as the user approves. Read-only until the report's one question is answered.

`$S` is `${CLAUDE_SKILL_DIR}/../../../scripts`. Settings (README → Settings): `CFG=$(bash "$S/config.sh" <target clone dir>)`, read with `jq -r '.<key> // empty' <<<"$CFG"`. Questions show a recommended answer, defaults are not asked, and plugin gaps are filed as improvement tickets without asking (`solve-issues` rules).

## Input

`$ARGUMENTS` is the repo (e.g. `my-org/api`) and optionally a subset of issue numbers or a date range. If no repo is given, use the current repo. `--all` is accepted and does nothing (every open issue is always triaged); say so once.

## Workspace mode (`--workspace`)

Triage every repo in the workspace in one run: one report, one approval. Not combinable with a repo argument (say so and stop). Without `--workspace`, nothing changes.

1. List the repos: `bash "$S/workspace.sh" --code-workspace` (the repos in the workspace's `.code-workspace`; `<owner/repo> <path>` per line). Order them by the `repoPriority` setting of the current repo (bare repo names; listed first in that order, then the rest alphabetically).
2. For each repo, read its board as below; exit 3, 4 or 5 only drops that repo's queue proposal, with one line in the report. A repo with no open issues gets no section.
3. Run the Process below per repo, then print one report grouped by repo (`### <owner/repo>`, same sections per repo). Ask the single Apply question once for all repos, then apply per repo in the same order.

With `--defer-questions` (or when called from `/optivem:manage`), return the report and questions to the caller instead of asking; apply only on the caller's go-ahead.

## Repo board

The Status names come from `statuses.*` by role: **backlog** (where new issues land, e.g. Inbox), **selected** (optional: issues chosen to do soon, not yet refined) and **ready** (refined, can start). The **queue** this skill fills is `statuses.selected` when it is set, otherwise `statuses.ready`: the user's ordered work list, at most `queueLimit` issues (`null`, the default: no limit), top = next to do, in board order. Done is `statuses.done`.

The board is the repo's first open linked project. All board steps go through `bash "$S/board.sh" -C <target clone dir> <command>` (written `bash "$BOARD"` below; the script's header documents the commands).

The board is used only for the queue proposal and the moves. Exit **3** (opted out), **4** (no open board) or **5** (boards unreachable from this session): skip both and say so once (for 4: a board, `/optivem:setup`, would let triage fill a queue); classification, closes and priorities run as usual.
- **intake == queue** (e.g. GitHub's basic board, with both set to `Todo`): there is no separate queue to fill. Triage only closes, merges and marks done; it moves nothing to another status. It may still reorder items within that one status if the user asks.

Read the intake and the current queue, in board order (each line is `<item-id> <ref> <title>`, open issues only):

```bash
bash "$BOARD" -C <target clone dir> list backlog                      # the queue candidates
bash "$BOARD" -C <target clone dir> list selected   # or list ready     # the queue's current order
```

Issues already in the queue (or in a later status) are classified too, but never moved; one found done, obsolete or a duplicate is closed like any other.

## Process

1. **List issues** — `gh api "repos/<repo>/issues?state=open&per_page=100&page=1" --jq '.[] | select(.pull_request|not) | {number,title,body,labels:[.labels[].name],created_at,updated_at}'` (then `page=2`, … while a page returns 100): the triage set is every open issue (or the given subset). If there are more than ~60 issues, note the total.

2. **For each issue**, read the title and body. Extract the claim being made (what the issue wants done). Be careful: titles are often shorthand — the body usually has the real scope.

3. **Compare against current repo state.** Evidence comes from local clones under the workspace root (`bash "$S/workspace.sh"` lists them, one `<owner/repo> <path>` line each). Start with the target repo's own clone, then scan the other repos under the workspace root that are relevant to the issue: repos the issue text names or links (`owner/repo#N`, repo names, paths), and repos the target repo depends on (e.g. workflow `uses:`, package manifests, submodules).

   Use Glob/Grep/Read on the local copies. Do **not** use `gh api` to read files from external repos.

4. **Classify each issue** into exactly one bucket:
   - **done** — the change described has been made. Cite the file path + evidence.
   - **obsolete** — the premise no longer applies (feature removed, approach abandoned, superseded by different decision). Explain why.
   - **duplicate/merge** — overlaps with another issue. Name the other issue number and what to merge into what.
   - **still-valid** — work remains. One-line reason.
   - **unclear** — body is too vague to judge, or you'd need to ask the user. List the question.

5. **Be conservative with "done" and "obsolete".** A missing keyword is not proof of absence — check multiple spellings, synonyms, and related paths before concluding. If in doubt, mark **unclear**, not done.

6. **Leftover plans.** In the target repo's clone, list `plans/<N>-*.md` files (skip names that don't start with a number) whose issue #N is not in the open-issue list from step 1 (so it is closed; no extra `gh` call). Plans of issues closed in this run count too.

7. **Duplicate detection.** After classifying individually, do one pass looking for overlaps across the full list — especially issues filed months apart that describe the same thing (e.g. #61 and #71 both about the same feature).

8. **Priority** (labels `P0` drop everything, `P1`, `P2`, `P3` someday; none counts as `P2`). The board's rank sets the order; the label is shown and informs it. `PRI="$S/priority.sh"`.
   - Propose a priority for every issue you keep (still-valid or unclear), keeping its current label unless it is clearly wrong. If `bash "$PRI" -C <target clone dir> missing` lists labels, creating them (`bash "$PRI" -C <target clone dir> create`) joins the Apply question.
   - **Drift**: a queue item ranked above one of higher priority (e.g. a `P3` above `P1`s). Ask about each once in the Apply question: *"#97 is ranked first but labelled P3. Raise it to P1? (yes, recommended / keep P3)"*.
   - **Guards**: warn when more than 2 `P0`s are open. For each `P3` untouched for 90 days (`updated_at`), propose closing it (not planned) or re-prioritising it.

## Output

A single markdown report with these sections:

```
## Summary
- Total open: N
- Done: N   Obsolete: N   Duplicate: N   Still-valid: N   Unclear: N

## Done (closed by default)
- #NN — <title> — <evidence: file:line or brief explanation>

## Obsolete (closed by default)
- #NN — <title> — <why no longer relevant>

## Duplicate / Merge (closed by default)
- #NN → merge into #MM — <what overlaps>

## Still-valid (keep open)
- #NN — <title> — P<n> (proposed | kept) — <one-line reason>

## Unclear (need user input)
- #NN — <title> — <question>

## Leftover plans (issue closed, safe to delete)
- plans/NN-<slug>.md — #NN closed

## Priority
- Drift: #NN (P3) ranked above #MM (P1) — raise #NN to P1?
- Guards: N open P0s (more than 2) | #NN P3, untouched since <date> — close or re-prioritise?

## From users (only when the repo is the `improvementRepo` setting: `bash "$S/improve.sh" -C <target clone dir> count`)
- from-users: N in the last 7 days, M open (<skill> N, …)

## Queue (proposed order)
1. #NN — <title> (already queued | from intake)
- Not now (stays in intake, or close as not planned): #NN, #MM
```

Keep each bullet to one line. Do not pad.

**Queue proposal** (skip it when intake == queue or without a reachable board). An open issue not on the board counts as intake. Show the current queue in board order, then the still-valid intake issues you recommend adding, marked **recommended** with one sentence of why, keeping the queue within `queueLimit` (with the default `null`, recommend every still-valid issue). Place each one right after the last queue item of equal or higher priority, so the default rank follows priority. Which issues go in, and their order, is the user's call: ask for it. Don't rank silently. Still-valid issues that don't fit stay in intake, or are closed as "not planned" if the user says they are not for now. There is no separate parked state.

## Apply

**Defaults** (not asked, listed in the report as closed): the done, obsolete and duplicate closes, and merging a duplicate's missing detail into the issue it duplicates. A discussion ticket (label `discussion` or a `Decide:` title; `solve-issues` rule) is never closed by default: one found done, obsolete or a duplicate is proposed for closing in the Apply question instead.

Ask once, batched, about the rest: *"Apply? Close as not planned: #…; delete plans: plans/<N>-….md (issue closed or closed now); priorities: #… P1, #… P3 (and create the P0–P3 labels); queue in this order: #…, #…; leave in intake: #…"* (no queue when intake == queue or without a board), plus each drift question. Then apply the defaults and the approved rest (with no question, the defaults straight away):

Close = comment first (`gh api repos/<repo>/issues/<N>/comments -f body="<comment>"`), then `gh api -X PATCH repos/<repo>/issues/<N> -f state=closed -f state_reason=<reason>`:

- **Done**: reason `completed`, comment `Done: <evidence>`.
- **Obsolete, or not for now**: reason `not_planned`, comment `<why>`.
- **Duplicate**: reason `not_planned`, comment `Duplicate of <owner/repo>#M`, after merging any missing detail into #M.
- **Priority**: create the missing labels if approved (`bash "$PRI" -C <target clone dir> create`), then for each issue whose label changes, `bash "$PRI" -C <target clone dir> set <repo>#<N> P<n>` (it removes the old priority label).
- **To the queue**: `bash "$BOARD" -C <target clone dir> move <item-id> selected` (or `ready` when `statuses.selected` is not set). If the script fails because the status is missing on the board, stop and pass its message on (it names the setting key to fix); never fall back to another status.
- **Delete plan**: for each approved plan (a leftover, or `plans/<N>-*.md` of an issue closed here), delete the file (and `plans/` if then empty) in the target clone and commit the deletions with explicit paths (via the `commitCommand` setting, or `scripts/commit.sh` when it is null) as `Remove plans of closed issues (<repo>#N, …)`.
- **Order inside the queue**: the approved order (by default, each new item right after the last queue item of equal or higher priority): place the items top-down: `bash "$BOARD" -C <target clone dir> position <item-id> [<previous item-id>]` (no previous item = top). If that fails, list the order and ask the user to drag the items.

Closed issues move to the done status through the board's "Item closed" workflow. Done when every open issue is classified and the intake is empty, apart from issues the user chose to leave there (without a board, or with intake == queue: when every closable issue is closed).

## Rules

- Read-only until the Apply question is answered (or, with none, the report is printed). Then run only the default and approved closes (with their closing comment), duplicate merges, plan deletions, priority labels and Status moves. Never add other comments, edit other bodies or change other labels.
- Never use `gh api` to read external repo file contents. Use local clones under the workspace root.
- Do not create plan files or intermediate docs. Return the report inline.

## GitHub rate-limit discipline (strict)

- **Read:** one batched list call per 100 issues (Process step 1), zero `gh` calls per issue (evidence comes from local clones), and at most ~5 extra `gh` calls per run, board queries, `priority.sh missing` and `improve.sh count` included; state the count in the report footer. Never read issues one by one or file contents via `gh api`; if a repo isn't cloned, ask the user to clone it.
- **Apply** is the only exception: two calls per close, up to three per priority change, about two per Status move or reorder.
