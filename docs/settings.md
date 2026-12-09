# Settings

Every setting has a default, and you override only what you need, in two JSON files:

1. `~/.claude/optivem.json`: your own defaults, for every repo.
2. `<repo>/.claude/optivem.json`: overrides for that one repo.

Later wins, key by key: plugin defaults ([`config/defaults.json`](../config/defaults.json)), then your file, then the repo's file. Nested objects such as `statuses` merge per key, so a repo can override one status and keep the rest. The schema is in [`config/schema.json`](../config/schema.json); add `"$schema"` pointing at it for editor completion. Skills read the effective settings with [`scripts/config.sh`](../scripts/config.sh), which you can run yourself to check them:

```bash
bash <plugin-dir>/scripts/config.sh [repo-dir]
```

Example `~/.claude/optivem.json` for an Inbox / Next / Now / In Review / Done board and a custom commit tool:

```json
{
  "statuses": { "backlog": "Inbox", "ready": "Next", "inProgress": "Now", "inReview": "In Review" },
  "commitCommand": "gh my-tool commit",
  "syncCommand": "gh my-tool sync",
  "actionsStatusCommand": "gh my-tool actions status",
  "strategyRepo": "my-org/strategy",
  "dependencyBoard": 29,
  "repoPriority": ["shop", "gh-optivem", "courses"]
}
```

**Which repos a run covers** is not a setting: with no flag, the repos of the home repo's `scope.json`, else the current repo; `--repo a,b` (or `--repo a --repo b`) names them; `--workspace` takes every repo of the workspace, and `--repo` wins when both are given. To keep a repo out of runs (e.g. a review queue that `/optivem:implement` must never work), leave it out of `scope.json`; see [Scope flags](../skills/issues/shared-rules.md#scope-flags).

`/optivem:setup` writes these files for you. When the repo has no linked board, it offers to create one: you keep or drop each proposed status (Backlog, Ready, In Progress and Done, plus the optional In Review, In Acceptance and In QA; it recommends what your other repos' boards use). It then creates the project, sets its Status options, links it to the repo, puts the open issues in Backlog (and on the `dependencyBoard`, if set) and writes any statuses that differ from your own file into the repo's file. Switch on the project's "Item closed" → Done workflow yourself, at `<project url>/workflows`: GitHub has no API for it. The other choices are [status labels](how-it-works.md#status-labels) (no board and no token: it creates the `status:` labels), no statuses: triage still classifies and proposes closes (it closes only on your yes), and issues are solved straight from the open list (`repoBoard: "none"` with `statusSource: "board"`), or skip for now.

Example `<repo>/.claude/optivem.json` for a repo whose board is a review queue that the skills must not touch:

```json
{ "repoBoard": "none" }
```

| Key | Default | Meaning |
|---|---|---|
| `workspaceRoot` | `null`: the parent folder of the current repo | Folder whose subfolders are the git repos that `--workspace`, `--all` and cross-repo work cover |
| `repoBoard` | `"auto"` | `"auto"`: use the repo's first open linked project, skipping board steps if there is none. `"none"`: this repo opts out, and skills never read or move items on a board |
| `statusSource` | `"auto"` | Where statuses live. `"auto"`: the repo board when one exists and is reachable, otherwise `status: <role>` labels. `"board"`: the board only (board steps are skipped without one). `"labels"`: always labels (see [Status labels](how-it-works.md#status-labels)) |
| `statuses` | `{ "backlog": "Backlog", "ready": "Ready", "inProgress": "In Progress", "inReview": null, "inAcceptance": null, "inQa": null, "done": "Done" }` | Status names on the repo board, by role (see [The board workflow](how-it-works.md#the-board-workflow)). A name missing from the board is an error, never skipped silently |
| `branchingStrategy` | `"trunk-based"` | How work reaches `main`; see the table below |
| `allowedBranches` | `[]`: only the default branch | Trunk-based repos only: branch-name globs (e.g. `["rehearsal/*"]`) that may be created and pushed. [`scripts/ruleset.sh`](../scripts/ruleset.sh) writes them into the branch ruleset's exclude list (as `refs/heads/<glob>`, next to the default branch) and the `guard-branch.sh` hook lets a matching branch through. `*` also matches `/` in the hook, while GitHub's ruleset `*` stops at `/` (use `**` there); prefer a single-level glob such as `rehearsal/*`. |
| `commitCommand` | `null`: [`scripts/commit.sh`](../scripts/commit.sh) (stage the given paths, commit, then pull and push per `branchingStrategy`) | Custom commit + pull + push command. It must accept `--repo <name>`, `--paths "<paths>"`, `--yes`, `--all` and a message |
| `syncCommand` | `null`: [`scripts/sync.sh`](../scripts/sync.sh) (pull, then push, per `branchingStrategy`) | Custom command used to sync a repo; `/optivem:triage`, `/optivem:refine` and `/optivem:implement` run it inside each clone with no argument (`cd <clone> && <command>`), so it must sync only the repo it runs in |
| `actionsStatusCommand` | `null`: [`scripts/actions.sh`](../scripts/actions.sh) (REST: per repo the latest run of each workflow on the default branch, and the open issues tracking each failure) | Custom command used to report CI status across the workspace, for `/optivem:board`'s read-only view (`implement` no longer scans pipelines: it picks up the Bugs the pipeline-bug caller files, optivem/claude-skills#525). It runs through [`scripts/actions-status.sh`](../scripts/actions-status.sh): in single-repo mode as `<command> --repo <repo>` (so the command must accept `--repo`; `preflight.sh` warns when its `--help` does not list it), with a 60 s limit, falling back to `actions.sh` on a timeout or a failure |
| `strategyRepo` | `null`: no strategy routing; the tracking issue goes to the run's repo | Private `owner/repo` that receives strategy, product, roadmap and client issues (never a public repo) and the `/optivem:implement` tracking issue. With `null`, the tracking issue goes to the current repo, or for `--workspace` to the first repo by `repoPriority` (else alphabetical). `"none"`: no strategy routing and no tracking issue |
| `dependencyBoard` | `null`: step skipped | Number of an owner-level project that holds every open issue, to show dependencies across repos |
| `repoPriority` | `null`: alphabetical | Bare repo names (no owner), highest priority first. Tie-break for cross-repo ordering (also the repo order of `/optivem:implement --workspace`) when blocked-by links and board priority do not decide. Repos not listed come after listed ones, in alphabetical order. The default scope from `scope.json` in the home repo keeps that file's order instead (see [how-it-works.md](how-it-works.md)) |
| `pluginAutoUpdate` | `true` | `true`: a stale plugin updates itself at session start, on your computer and in cloud sessions, and prints one line with the old, new and latest versions; the session follows the new copy's skill files. It also installs or upgrades gh-optivem (`gh optivem`), at most once an hour at session start. `false`: pins the installed version and leaves gh-optivem alone; the session-start check only warns (skills always only warn) (update by hand with `/optivem:update`, which also upgrades gh-optivem) |
| `improvementRepo` | `"optivem/claude-skills"` | Where plugin gaps a run hit are filed as `from-users` improvement issues (see [Continuous improvement](how-it-works.md#continuous-improvement)). `null` turns it off |
| `improvementFiling` | `"auto"` | How skills file the improvement tickets they find themselves: plugin gaps, and plugin script errors the `PostToolUseFailure` hook logged to `~/.claude/optivem-errors.log`. `"auto"`: filed without asking. `"ask"` (opt out of auto filing; `/optivem:setup` offers it): each is proposed, in the run's one sitting of questions (one hand-back line for the logged errors, and for gaps found after the last question), and filed only on your yes. `"off"`: nothing is proposed, filed or logged. A ticket that needs your decision is always asked |
| `queueLimit` | `null`: no limit | Most issues one `/optivem:implement` run takes from the ready queue or the open list. Set a number to work in smaller batches; `--top <N>` overrides it for one run. With `null` a run takes every ready ticket and never picks a smaller batch itself |
| `refineLimit` | `null`: no limit | Most backlog tickets one `/optivem:refine` run without refs refines, highest priority first. `--top <N>` overrides it for one run |
| `readyTarget` | `5` | How many tickets `/optivem:refine --unattended` keeps in the ready queue, like a sprint refined just in time: it refines backlog tickets, highest priority first, only while the ready queue holds fewer than this (`scripts/next-refine.sh --to-target` cuts its list to the room left), and exits without reading any ticket when the queue is full. Interactive `/optivem:refine` ignores it |
| `directBelow` | `5` | Fewer tickets than this: `/optivem:triage` (its triage set) and `/optivem:refine` (its candidates) work directly in your session, with no helper subagent, because the subagent's start-up costs ~30k tokens (a 5-ticket triage cost ~68k that way). At or above it a read-only subagent keeps the evidence reads out of your session. `0`: always a subagent |
| `maxCycles` | `5` | Most `/optivem:implement` cycles one `scripts/morning.sh` run starts, each in a fresh session; it stops earlier when a cycle ends with `optivem-cycle: done` or `no-progress` |
| `atdd` | `false` | `true`: an ATDD repo. `/optivem:implement` works each Feature or Bug ticket acceptance test first: a commit with the new acceptance test, shown failing (red), then the implementation in a second commit (green) that may not change any file under `acceptanceTestPaths`. You review the test, not the code. `/optivem:implement` also stops at the push in such a repo, with no move to In Acceptance and no close: gh-optivem's pipeline moves and closes the ticket. `/optivem:setup` proposes it when it finds an acceptance suite |
| `acceptanceTestPaths` | `[]` | Globs of the acceptance test files (e.g. `"tests/acceptance/**"`), detected by `/optivem:setup`. With `atdd: true`, the green commit may not touch them |
| `protectedPaths` | `[]` | Globs of human-owned files the agent may not change (e.g. `".github/workflows/**"`, `"CLAUDE.md"`, lint config, existing tests). At the gate `/optivem:implement` checks each ticket's commits against them (`scripts/protected-paths.sh`): a changed file they match sends the worker back (a retry), unless the ticket's Done when names that path. Works in any repo; separate from `acceptanceTestPaths`, which only guards an ATDD green commit |
| `localStackGate` | `"ci"` | Whether an unattended `/optivem:implement` run may start a local system-test stack (Docker, `--sample` runs) as part of a ticket's gate. `ci`: never; workers skip local stack runs, CI acceptance is the check and the ticket goes to `inAcceptance` when set. `run`: workers run them. `/optivem:refine` asks once when a repo's gate includes such runs |
| `reviewGate` | `"code"` | After a ticket's gate passes and before it is pushed (workers commit with `commit.sh --no-push` and go on with their lane; the run pushes once the commits pass review), `/optivem:implement` has a read-only subagent review the ticket's diff: `"code"` (code review), `"code+security"` (plus a security review), `"none"` (no review; e.g. a docs-only repo such as this plugin's). An important finding is fixed (counts toward the ticket's 2 retries) or defers the ticket |
| `loopMinutes` | `{ "triage": 1440, "refine": 60, "implement": 15 }` | Minutes between the wake-ups of the scheduled loops that `/optivem:setup --loops` registers (`scripts/loop-jobs.sh`): below 60 a number that divides 60, a multiple of 60 up to 23 hours, or a multiple of 1440 (daily at 06:00). Takes effect when the jobs are installed again |
| `triage` | `{ "fullPassDays": 7, "staleP3Days": 90, "maxP0": 2, "staleInProgressHours": 12 }` | Limits of `/optivem:triage`: a full pass instead of an incremental one when the last full pass is over `fullPassDays` old (`scripts/triage-set.sh`); an untouched `P3` is proposed for closing after `staleP3Days`; more than `maxP0` open `P0`s is warned about; a ticket marked in progress with no commit or claim for `staleInProgressHours` is stale (`scripts/in-progress.sh`) |
| `implement` | `{ "maxRetries": 2, "maxTickets": 30 }` | Limits of `/optivem:implement`: `maxRetries`, how many times a confirmed important review finding goes back as a fix (a retry) before the ticket is deferred; `maxTickets`, the most tickets one session's run finishes (closed or deferred) before it hands off at the next clean boundary (a fresh session continues: the bare `/clear` line, or `optivem-cycle: continue` in a script-started run) |
| `largeContextTokens` | `120000` | An interactive `/optivem:refine` or `/optivem:implement` run prints the "context is large: /clear" line once the session's context passes this many tokens |
| `tokenBudgets` | `{ "triage": 1000, "refine": 2000, "implement": 100000, "subagent": 30000 }` | Expected tokens per triage ticket, refine candidate and implement ticket, plus the start-up cost of a helper subagent: the yardstick of `scripts/token-budget.sh` (over 2x is a plugin gap). Calibrate the implement figure to your repos |
| `largeChange` | `{ "lines": 300, "files": 10 }` | When a ticket's change is **large** (more changed lines, added plus deleted, or more files than these) or touches a hard-to-undo area (a public interface or behaviour, deleting or migrating data, spending money, security), `/optivem:implement` has a fresh read-only agent review it against the ticket's Done when before it is pushed, even with `reviewGate: "none"`, and fixes each finding or records on the ticket why not. Smaller changes are committed without that review. `null`: only the hard-to-undo areas |
| `sonar` | `{ "enabled": false, "minSeverity": "INFO" }` | SonarCloud findings as a source of work. `enabled: true` (per repo): `/optivem:implement` step 1 also checks the repo's SonarCloud project(s) (`SONAR_TOKEN` for a private one) and files the findings no open ticket tracks yet, at or above `minSeverity` (`BLOCKER` > `CRITICAL` > `MAJOR` > `MINOR` > `INFO`; `INFO`: all), as one `P3` ticket that triage ranks like any other (unlike a red pipeline, it doesn't go first). Each finding is fixed the proper way, at its root cause (never suppressed or accepted as "won't fix" by default); one is deferred with a question only when the proper fix is unclear, too costly or a real trade-off (optivem/claude-skills#549). `false`: no SonarCloud calls |

`branchingStrategy` decides how `main` gets into your work (pull) and how your work gets into `main` (merge):

| Value | Work on | Pull / integrate | Push | Into `main` |
|---|---|---|---|---|
| `"trunk-based"` (default) | `main` | `pull --rebase`; on conflict `rebase --abort` | `push`, never force | directly |
| `"scaled-trunk-based"` | short-lived `issue-<N>-<slug>` (hours) | `rebase origin/main` | `--force-with-lease`, own branch only | PR, squash or rebase merge (never a merge commit) |
| `"feature-branching"` | `feature/<N>-<slug>` (can live for days) | merge `origin/main` in; on conflict `merge --abort` | `push`, never force | PR, merge commit allowed |

For all three: `main` is never force-pushed, conflicts are never resolved automatically, and a PR is never merged without your approval. With a PR strategy, `/optivem:implement` works each issue on its own branch, opens a PR and moves the issue to `inReview` (if set); once you approve, it merges the PR and moves the issue to `inAcceptance` (if set). `/optivem:setup` recommends `"scaled-trunk-based"` when `main` is protected to require PRs, otherwise `"trunk-based"`.

**No stray branches (trunk-based).** Two protections keep a `trunk-based` repo on its default branch (optivem/claude-skills#277): the `guard-branch.sh` hook (see What the hooks block) denies `git checkout -b`, `git switch -c`, `git branch <name>` and a push to another branch, and `/optivem:setup` adds a GitHub branch ruleset (`scripts/ruleset.sh`, idempotent) that targets every branch except the default one with **Restrict creations** on and an empty bypass list, so nobody, in any session, can open one. **Free-plan limit:** on the GitHub free plan, rulesets work on public repos only, so a private repo is skipped with one FYI line and has the hook alone. `preflight.sh` reports any branch already on the remote (`warn stray-branch`), and `/optivem:implement` lists each one under Needs your attention, with the delete command ready for the ones with no unique commits (it never makes the delete call itself: auto mode refuses it as destructive).

The owner (organisation or user) is always derived at runtime from the clone's `origin` remote (`gh repo view` as a fallback).
