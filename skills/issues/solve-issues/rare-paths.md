# solve-issues: rare paths

Read only when a setting is non-default or an issue has or needs a plan (see SKILL.md). `$S` is `${CLAUDE_SKILL_DIR}/../../../scripts`.

## Plan issues (Phase 2)

For **Needs a plan**, write the plan with `/optivem:create-plan <owner/repo>#<N>` in its called-from-solve-issues mode (no questions of its own: its open questions were in the up-front batch). Then work it, new or existing, with `/optivem:execute-plan <plan>` in its called-from-solve-issues mode (Autonomous, no questions, no hand-back of its own; it returns per-item results). The plan is created, kept current and deleted by the skills; never ask the user to run or track it. create-plan commits the new plan; each item's commit carries its plan edit. A plan issue forms its own group. On hand-back, a plan's remaining items go on the issue (comment or unticked checkboxes); `/optivem:solve-issues <owner/repo>#<N>` continues the plan next time.

## PR strategy (Phase 2)

With `branchingStrategy` `scaled-trunk-based` or `feature-branching` (a **PR strategy**), each issue gets its own branch from current `main`: `issue-<N>-<slug>` or `feature/<N>-<slug>` (slug: a few words of the title, lowercase, hyphens). All issues in one repo form one group: a clone has one checked-out branch. Before each issue, the clone must be on its default branch (`git -C <clone> switch <main>`) and up to date (`bash "$S/sync.sh" <clone>`); the worker (or you, inline) creates the branch, and the commit command pushes it. Then open a PR with REST (works in cloud sessions, unlike `gh pr create`): `gh api repos/<owner/repo>/pulls -f title="<summary> (<owner/repo>#<N>)" -f head=<branch> -f base=<main> -f body="<what changed, the gate evidence>. Part of <owner/repo>#<N>." --jq '.number, .html_url'` (no `Fixes`/`Closes`), and switch the clone back to `<main>`. An issue blocked by another issue's unmerged PR waits for that merge (below). Propose closing only once merged.

## Waiting states (Phase 3, step 3)

Only when the repo has a board; each is skipped when its setting is null.

- **Code review** (`statuses.inReview`): when the issue's work is done (with a PR strategy: its PR is open), move it to **inReview** and say what the reviewer should look at (the PR link). When the review passes, continue below.
- **Merge** (PR strategy only): list the open PRs with their links and ask *"Merge PR #P for <owner/repo>#N? (yes / not yet)"*. Never merge without that yes. On yes: `gh api -X PUT repos/<owner/repo>/pulls/<P>/merge -f merge_method=<method>`, where the method is `squash` for `scaled-trunk-based` (or `rebase` if the repo only allows that; never `merge`) and `merge` for `feature-branching`. If GitHub refuses (failing checks, required reviews, a conflict), pass its message on and leave the issue where it is. After the merge, sync the clone's `main` (`sync.sh <clone>`). The pushed commits below are the merged PR.
- **Acceptance** (`statuses.inAcceptance`): once the commits are on `main` (pushed, or the PR merged; and review, if any, has passed), move it to **inAcceptance** and **stop there**: the pipeline runs the acceptance tests, and the `acceptance-result` workflow (`/optivem:setup` installs it) or a person moves it on: pass → next status, fail → back to inProgress with an **Acceptance failed** comment. Say so in the hand-back, and don't propose closing it.
- **QA** (`statuses.inQa`, when `inAcceptance` is not set): once the commits are on `main`, move it to **inQa** and stop there: a person tests it and sets Done.
