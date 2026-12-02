---
name: issue-triager
description: Triage the intake status of a repo's board. Classifies each issue as done, obsolete, duplicate/merge or still-valid against the current repo state, then, after the user approves, moves each one to the queue or closes it with evidence. Read-only until the user approves the report.
argument-hint: "[<owner>/<repo>] [issue numbers | date range] [--all]"
---

Triage the **backlog** status of a repo's board: classify each issue as done, obsolete, duplicate/merge, or still-valid by comparing against current repo state, then, after the user approves, move each one to the **ready** status or close it with evidence. Read-only until the user approves the report.

## Input

`$ARGUMENTS` is the repo (e.g. `my-org/api`) and optionally a subset of issue numbers or a date range. If no repo is given, use the current repo. `--all` triages every open issue instead of only intake (classification only, no board moves, no board needed).

## Repo board

Load the target repo's plugin settings (see the plugin README → Settings): `CFG=$(bash "${CLAUDE_SKILL_DIR}/../../scripts/config.sh" "<target clone dir>")`, then read values with `jq -r '.<key> // empty' <<<"$CFG"`. The Status names come from `statuses.*` by role: **backlog** (where new issues land, e.g. Inbox) and **ready** (the user's ordered work list, e.g. Next: at most ~5, top = next to do, in board order). Done is `statuses.done`.

- If `repoBoard` is `none`, the repo opted out of the board workflow: never read or move board items. Say so once and stop (unless `--all` was given); suggest `--all`, or listing open issues by label (`gh issue list -R <repo> --label <label>`).
- Otherwise the board is the repo's first open linked project. No open board → say so once and stop the same way.
- **`triageLabel` set** (e.g. `needs-triage`): the triage set is the open issues carrying that label, whatever their status, and the label works without a board. For each kept issue, the outcome is one of: remove the label and leave it in intake (accepted, not next), remove the label and move it to the queue, or close it. With no board or opted out, only the label and the closes apply, so don't stop.
- **intake == queue** (GitHub's default board: both `Todo`): there is no separate queue to fill. Triage only closes, merges and marks done; it moves nothing to another status. It may still reorder items within that one status if the user asks.

Read the board's items once, in board order (works for org- and user-owned projects):

```bash
read OWNER REPO < <(gh repo view <owner/repo> --json owner,name -q '"\(.owner.login) \(.name)"')
read BOARD_ID BOARD < <(gh api graphql -f query="query{repository(owner:\"$OWNER\",name:\"$REPO\"){projectsV2(first:5){nodes{id number closed}}}}" \
  --jq '[.data.repository.projectsV2.nodes[] | select(.closed|not)][0] | "\(.id) \(.number)"')
gh api graphql -f query="query{node(id:\"$BOARD_ID\"){... on ProjectV2{items(first:100, orderBy:{field:POSITION, direction:ASC}){nodes{id fieldValueByName(name:\"Status\"){... on ProjectV2ItemFieldSingleSelectValue{name}} content{... on Issue{number title state}}}}}}}"
```

Keep the open issues whose Status is the intake status (the triage set; with `triageLabel` set, use `gh issue list -R <repo> --label <triageLabel> --state open` instead) and those in the queue status (the current order, needed for the queue decision; the same set when intake == queue). Use `pageInfo`/`after` if the board has more than 100 items.

## Process

1. **List issues** — `gh issue list --repo <repo> --state open --limit 200 --json number,title,body,labels,createdAt,updatedAt`, then keep only the triage set. If there are more than ~60 issues, fetch in pages and note the total.

2. **For each issue**, read the title and body. Extract the claim being made (what the issue wants done). Be careful: titles are often shorthand — the body usually has the real scope.

3. **Compare against current repo state.** Evidence comes from local clones under the workspace root (the `workspaceRoot` setting; when null, the parent folder of the current repo, `"$(cd "$(git rev-parse --show-toplevel)/.." && pwd)"`). Start with the target repo's own clone, then scan the other repos under the workspace root that are relevant to the issue: repos the issue text names or links (`owner/repo#N`, repo names, paths), and repos the target repo depends on (e.g. workflow `uses:`, package manifests, submodules).

   Use Glob/Grep/Read on the local copies. Do **not** use `gh api` to read files from external repos.

4. **Classify each issue** into exactly one bucket:
   - **done** — the change described has been made. Cite the file path + evidence.
   - **obsolete** — the premise no longer applies (feature removed, approach abandoned, superseded by different decision). Explain why.
   - **duplicate/merge** — overlaps with another issue. Name the other issue number and what to merge into what.
   - **still-valid** — work remains. One-line reason.
   - **unclear** — body is too vague to judge, or you'd need to ask the user. List the question.

5. **Be conservative with "done" and "obsolete".** A missing keyword is not proof of absence — check multiple spellings, synonyms, and related paths before concluding. If in doubt, mark **unclear**, not done.

6. **Duplicate detection.** After classifying individually, do one pass looking for overlaps across the full list — especially issues filed months apart that describe the same thing (e.g. #61 and #71 both about the same feature).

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
- #NN — <title> — <one-line reason>

## Unclear (need user input)
- #NN — <title> — <question>

## Queue (proposed order)
1. #NN — <title> (already queued | from intake)
- Not now (stays in intake, or close as not planned): #NN, #MM
```

Keep each bullet to one line. Do not pad.

**Queue proposal** (skip it when intake == queue). Show the current queue in board order, then the still-valid intake issues you recommend adding, marked **recommended** with one sentence of why, keeping the queue at **at most ~5**. Which issues go in, and their order, is the user's call: ask for it. Don't rank silently. Still-valid issues that don't fit stay in intake, or are closed as "not planned" if the user says they are not for now. There is no separate parked state.

## Apply (only after the user approves)

Ask once, batched: *"Apply? Close: #… (done), #… (not planned); queue in this order: #…, #…; leave in intake: #…"* (only the closes when intake == queue). On yes:

- **Done**: `gh issue close <N> -R <repo> --reason completed --comment "Done: <evidence>"`.
- **Obsolete, or not for now**: `gh issue close <N> -R <repo> --reason "not planned" --comment "<why>"`.
- **Duplicate**: `gh issue close <N> -R <repo> --reason "not planned" --comment "Duplicate of <owner/repo>#M"`, after merging any missing detail into #M (propose the merged text first).
- **To the queue**: set Status to `statuses.ready`. Look up the Status field id and the option id by name once with `gh project field-list "$BOARD" --owner "$OWNER" --format json`; if the board has no option with that name, stop and say so loudly, naming the missing status and the setting key to fix (`statuses.ready`), never falling back to another status. Then run `gh project item-edit --id <item-id> --project-id "$BOARD_ID" --field-id <status-field-id> --single-select-option-id <queue-option-id>`.
- **Order inside the queue**: if the user gave an order, apply it with the `updateProjectV2ItemPosition` GraphQL mutation (`projectId`, `itemId`, `afterId`, where an omitted `afterId` means top), placing items top-down. If that fails, list the order and ask the user to drag the items.

Closed issues move to the done status through the board's "Item closed" workflow. Done when the triaged intake is empty, apart from issues the user chose to leave there (with intake == queue: when every closable issue is closed).

## Rules

- Read-only until the user approves the Apply step. Then run only the approved closes (with their closing comment) and Status moves. Never add other comments, edit bodies or relabel.
- Never use `gh api` to read external repo file contents. Use local clones under the workspace root.
- Do not create plan files or intermediate docs. Return the report inline.

## GitHub rate-limit discipline (strict)

The authenticated REST limit is 5000 req/hr shared across all parallel agents. Respect it:

- **One batched call** for all issue bodies — `gh issue list --repo <repo> --state open --limit 200 --json number,title,body,labels,createdAt,updatedAt`. Never `gh issue view` per issue.
- **Zero `gh` calls** in the per-issue loop. All evidence comes from local files (Glob/Grep/Read on repos under the workspace root).
- If you genuinely need extra `gh` calls (e.g. checking if a referenced repo is archived), batch related queries and cap the total at ~5 per triage run. State the count in your report footer. The board queries above count toward this cap.
- The Apply step is the only exception: one call per approved close or Status move, plus one `field-list` per board.
- Never call `gh api` for file contents. If you need a file from a repo that is not cloned locally, stop and ask the user to clone it.
