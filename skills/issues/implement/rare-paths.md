# implement: rare paths

Read only when a setting is non-default (see SKILL.md). Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"` (the shell resolves the `..`; shell state does not persist between calls), then call `bash "$S/<name>.sh"`.

## PR strategy (Work)

With `branchingStrategy` `scaled-trunk-based` or `feature-branching` (a **PR strategy**), each issue gets its own branch from current `main`: `issue-<N>-<slug>` or `feature/<N>-<slug>` (slug: a few words of the title, lowercase, hyphens). All tickets in one repo form one lane: a clone has one checked-out branch. Before each issue, the clone must be on its default branch (`git -C <clone> switch <main>`) and up to date (`bash "$S/sync.sh" <clone>`); the worker (or you, inline) creates the branch, and the commit command pushes it. Then open a PR with REST (works in cloud sessions, unlike `gh pr create`): `gh api repos/<owner/repo>/pulls -f title="<summary> (<owner/repo>#<N>)" -f head=<branch> -f base=<main> -f body="<what changed, the gate evidence>. Part of <owner/repo>#<N>." --jq '.number, .html_url'` (no `Fixes`/`Closes`), and switch the clone back to `<main>`. An issue blocked by another issue's unmerged PR waits for that merge (below). Propose closing only once merged.

## Waiting states (Hand back, step 3)

Only when the repo has a board; each is skipped when its setting is null.

- **Code review** (`statuses.inReview`): when the issue's work is done (with a PR strategy: its PR is open), move it to **inReview** and say what the reviewer should look at (the PR link). When the review passes, continue below.
- **Merge** (PR strategy only): list the open PRs with their links and ask *"Merge PR #P for <owner/repo>#N? (yes / not yet)"*. Never merge without that yes. On yes: `gh api -X PUT repos/<owner/repo>/pulls/<P>/merge -f merge_method=<method>`, where the method is `squash` for `scaled-trunk-based` (or `rebase` if the repo only allows that; never `merge`) and `merge` for `feature-branching`. If GitHub refuses (failing checks, required reviews, a conflict), pass its message on and leave the issue where it is. After the merge, sync the clone's `main` (`sync.sh <clone>`). The pushed commits below are the merged PR.
- **Acceptance** (`statuses.inAcceptance`): once the commits are on `main` (pushed, or the PR merged; and review, if any, has passed), move it to **inAcceptance** and **stop there**: the pipeline runs the acceptance tests, and a person moves it on. In a repo that uses gh-optivem (`atdd: true`) implement stops at the push instead, with no move and no close: gh-optivem's pipeline sets In Acceptance, In QA or Done (closing it) on pass and back on fail (optivem/claude-skills#294). Say so in the hand-back; it is not auto-closed.
- **QA** (`statuses.inQa`, when `inAcceptance` is not set): once the commits are on `main`, move it to **inQa** and stop there: a person tests it and sets Done.
