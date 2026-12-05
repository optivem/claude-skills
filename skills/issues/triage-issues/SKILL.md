---
name: triage-issues
description: Triage the intake status of a repo's board. Classifies each issue as done, obsolete, duplicate/merge or still-valid against the current repo state, then, after the user approves, moves each one to the queue or closes it with evidence. Read-only until the user approves the report.
argument-hint: "[<owner>/<repo>] [issue numbers | date range] [--all] [--workspace] [--defer-questions]"
---

Triage the **backlog** status of a repo's board: classify each issue as done, obsolete, duplicate/merge, or still-valid by comparing against current repo state, then, after the user approves, move each one to the **ready** status or close it with evidence. Read-only until the user approves the report.

## Input

`$ARGUMENTS` is the repo (e.g. `my-org/api`) and optionally a subset of issue numbers or a date range. If no repo is given, use the current repo. `--all` triages every open issue instead of only intake (classification only, no board moves, no board needed).

## Workspace mode (`--workspace`)

Triage the intake of every repo in the workspace in one run: one report, one approval. Not combinable with `--all` or a repo argument (say so and stop). Without `--workspace`, nothing changes.

1. List the repos: `bash "${CLAUDE_SKILL_DIR}/../../../scripts/workspace.sh" --code-workspace` (the repos in the workspace's `.code-workspace`; `<owner/repo> <path>` per line). Order them by the `repoPriority` setting of the current repo (bare repo names; listed first in that order, then the rest alphabetically).
2. For each repo, run `board.sh -C <path> list backlog`. Exit 3, 4 or 5: skip the repo with one line in the report (`repoBoard: none` / no open board / board unreachable from this session). An empty intake gets no section.
3. Run the Process below per repo, then print one report grouped by repo (`### <owner/repo>`, same sections per repo). Ask the single Apply question once for all repos, then apply per repo in the same order.

With `--defer-questions` (or when called from `/optivem:manage`), return the report and questions to the caller instead of asking; apply only on the caller's go-ahead.

## Repo board

Load the target repo's plugin settings (see the plugin README → Settings): `CFG=$(bash "${CLAUDE_SKILL_DIR}/../../../scripts/config.sh" "<target clone dir>")`, then read values with `jq -r '.<key> // empty' <<<"$CFG"`. The Status names come from `statuses.*` by role: **backlog** (where new issues land, e.g. Inbox), **selected** (optional: issues chosen to do soon, not yet refined) and **ready** (refined, can start). The **queue** this skill fills is `statuses.selected` when it is set, otherwise `statuses.ready`: the user's ordered work list, at most `queueLimit` issues (`null`, the default: no limit), top = next to do, in board order. Done is `statuses.done`.

The board is the repo's first open linked project. All board steps go through `bash "${CLAUDE_SKILL_DIR}/../../../scripts/board.sh" -C <target clone dir> <command>` (written `bash "$BOARD"` below; the script's header documents the commands).

- Exit code **3** means the repo opted out of the board workflow (`repoBoard: none`): never read or move board items; say so once and stop (unless `--all` was given), suggesting `--all`. Exit code **4** means it has no open board: switch to `--all` in the same run, without asking, and say once that a board (`/optivem:setup`) would let triage fill a queue. Exit code **5** means this session can't reach boards (GraphQL blocked, e.g. a phone or web session): switch to `--all` the same way, never read or move board items, and say so once.
- **intake == queue** (e.g. GitHub's basic board, with both set to `Todo`): there is no separate queue to fill. Triage only closes, merges and marks done; it moves nothing to another status. It may still reorder items within that one status if the user asks.

Read the triage set and the current queue, in board order (each line is `<item-id> <ref> <title>`, open issues only):

```bash
bash "$BOARD" -C <target clone dir> list backlog                      # the triage set
bash "$BOARD" -C <target clone dir> list selected   # or list ready     # the queue's current order
```

## Process

1. **List issues** — `gh api "repos/<repo>/issues?state=open&per_page=100&page=1" --jq '.[] | select(.pull_request|not) | {number,title,body,labels:[.labels[].name],created_at,updated_at}'` (then `page=2`, … while a page returns 100), then keep only the triage set. If there are more than ~60 issues, note the total.

2. **For each issue**, read the title and body. Extract the claim being made (what the issue wants done). Be careful: titles are often shorthand — the body usually has the real scope.

3. **Compare against current repo state.** Evidence comes from local clones under the workspace root (`bash "${CLAUDE_SKILL_DIR}/../../../scripts/workspace.sh"` lists them, one `<owner/repo> <path>` line each). Start with the target repo's own clone, then scan the other repos under the workspace root that are relevant to the issue: repos the issue text names or links (`owner/repo#N`, repo names, paths), and repos the target repo depends on (e.g. workflow `uses:`, package manifests, submodules).

   Use Glob/Grep/Read on the local copies. Do **not** use `gh api` to read files from external repos.

4. **Classify each issue** into exactly one bucket:
   - **done** — the change described has been made. Cite the file path + evidence.
   - **obsolete** — the premise no longer applies (feature removed, approach abandoned, superseded by different decision). Explain why.
   - **duplicate/merge** — overlaps with another issue. Name the other issue number and what to merge into what.
   - **still-valid** — work remains. One-line reason.
   - **unclear** — body is too vague to judge, or you'd need to ask the user. List the question.

5. **Be conservative with "done" and "obsolete".** A missing keyword is not proof of absence — check multiple spellings, synonyms, and related paths before concluding. If in doubt, mark **unclear**, not done.

6. **Leftover plans.** In the target repo's clone, list `plans/<N>-*.md` files (skip names that don't start with a number, e.g. meta-plans) whose issue #N is not in the open-issue list from step 1 (so it is closed; no extra `gh` call). Plans of issues closed in this run count too.

7. **Duplicate detection.** After classifying individually, do one pass looking for overlaps across the full list — especially issues filed months apart that describe the same thing (e.g. #61 and #71 both about the same feature).

8. **Priority** (labels `P0` drop everything, `P1`, `P2`, `P3` someday; none counts as `P2`). The board's rank sets the order; the label is shown and informs it. `PRI="${CLAUDE_SKILL_DIR}/../../../scripts/priority.sh"`.
   - Propose a priority for every issue you keep (still-valid or unclear), keeping its current label unless it is clearly wrong. If `bash "$PRI" -C <target clone dir> missing` lists labels, creating them (`bash "$PRI" -C <target clone dir> create`) joins the Apply question.
   - **Drift**: a queue item ranked above one of higher priority (e.g. a `P3` above `P1`s). Ask about each once in the Apply question: *"#97 is ranked first but labelled P3. Raise it to P1? (yes, recommended / keep P3)"*.
   - **Guards**: warn when more than 2 `P0`s are open. For each `P3` untouched for 90 days (`updated_at`), propose closing it (not planned) or re-prioritising it.

## Output

A single markdown report with these sections:

```
## Summary
- Total open: N
- Done: N   Obsolete: N   Duplicate: N   Still-valid: N   Unclear: N

## Done (safe to close)
- #NN — <title> — <evidence: file:line or brief explanation>

## Obsolete (safe to close)
- #NN — <title> — <why no longer relevant>

## Duplicate / Merge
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

## Queue (proposed order)
1. #NN — <title> (already queued | from intake)
- Not now (stays in intake, or close as not planned): #NN, #MM
```

Keep each bullet to one line. Do not pad.

**Queue proposal** (skip it when intake == queue). Show the current queue in board order, then the still-valid intake issues you recommend adding, marked **recommended** with one sentence of why, keeping the queue within `queueLimit` (with the default `null`, recommend every still-valid issue). Place each one right after the last queue item of equal or higher priority, so the default rank follows priority. Which issues go in, and their order, is the user's call: ask for it. Don't rank silently. Still-valid issues that don't fit stay in intake, or are closed as "not planned" if the user says they are not for now. There is no separate parked state.

## Apply (only after the user approves)

Ask once, batched: *"Apply? Close: #… (done), #… (not planned); delete plans: plans/<N>-….md (issue closed or closed now); priorities: #… P1, #… P3 (and create the P0–P3 labels); queue in this order: #…, #…; leave in intake: #…"* (no queue when intake == queue), plus each drift question. On yes:

Close = comment first (`gh api repos/<repo>/issues/<N>/comments -f body="<comment>"`), then `gh api -X PATCH repos/<repo>/issues/<N> -f state=closed -f state_reason=<reason>`:

- **Done**: reason `completed`, comment `Done: <evidence>`.
- **Obsolete, or not for now**: reason `not_planned`, comment `<why>`.
- **Duplicate**: reason `not_planned`, comment `Duplicate of <owner/repo>#M`, after merging any missing detail into #M (propose the merged text first).
- **Priority**: create the missing labels if approved (`bash "$PRI" -C <target clone dir> create`), then for each issue whose label changes, `bash "$PRI" -C <target clone dir> set <repo>#<N> P<n>` (it removes the old priority label).
- **To the queue**: `bash "$BOARD" -C <target clone dir> move <item-id> selected` (or `ready` when `statuses.selected` is not set). If the script fails because the status is missing on the board, stop and pass its message on (it names the setting key to fix); never fall back to another status.
- **Delete plan**: for each approved plan (a leftover, or `plans/<N>-*.md` of an issue closed here), delete the file (and `plans/` if then empty) in the target clone and commit the deletions with explicit paths (via the `commitCommand` setting, or `scripts/commit.sh` when it is null) as `Remove plans of closed issues (<repo>#N, …)`.
- **Order inside the queue**: the approved order (by default, each new item right after the last queue item of equal or higher priority): place the items top-down: `bash "$BOARD" -C <target clone dir> position <item-id> [<previous item-id>]` (no previous item = top). If that fails, list the order and ask the user to drag the items.

Closed issues move to the done status through the board's "Item closed" workflow. Done when the triaged intake is empty, apart from issues the user chose to leave there (with intake == queue: when every closable issue is closed).

## Rules

- Read-only until the user approves the Apply step. Then run only the approved closes (with their closing comment), plan deletions, priority labels and Status moves. Never add other comments, edit bodies or change other labels.
- Never use `gh api` to read external repo file contents. Use local clones under the workspace root.
- Do not create plan files or intermediate docs. Return the report inline.

## GitHub rate-limit discipline (strict)

The authenticated REST limit is 5000 req/hr shared across all parallel agents. Respect it:

- **One batched call** (per 100 issues) for all issue bodies — the list call in Process step 1. Never read issues one by one.
- **Zero `gh` calls** in the per-issue loop. All evidence comes from local files (Glob/Grep/Read on repos under the workspace root).
- If you genuinely need extra `gh` calls (e.g. checking if a referenced repo is archived), batch related queries and cap the total at ~5 per triage run. State the count in your report footer. The board queries above and `priority.sh missing` count toward this cap.
- The Apply step is the only exception: two calls per approved close (comment and close), up to three per priority change, plus about two per Status move or reorder (`board.sh` looks up the board each run).
- Never call `gh api` for file contents. If you need a file from a repo that is not cloned locally, stop and ask the user to clone it.
