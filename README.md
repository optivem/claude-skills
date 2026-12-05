# claude-skills

Generic [Claude Code](https://claude.com/claude-code) skills for issue-driven, trunk-based development, packaged as an installable Claude Code plugin named `optivem`.

## Install

```
/plugin marketplace add optivem/claude-skills
/plugin install optivem@claude-skills
```

Skills then run as `/optivem:<skill>`, e.g. `/optivem:solve-issues`. Run `/optivem:setup` first: it checks prerequisites and creates your settings.

To try a local clone instead: `/plugin marketplace add <path-to-clone>`, then the same install command.

### Update

**On your computer**, run:

```
/optivem:update
/reload-plugins
```

`/optivem:update` shows the installed and the latest version, updates the plugin when they differ, and confirms the new version. `/reload-plugins` then loads it (a skill can't reload itself). If the new version added settings, it suggests running `/optivem:setup` again. You type `/optivem:update` yourself: Claude never runs it on its own, so its description costs no context.

Without the skill, run `/plugin`, open **Installed**, and update `optivem` there. In a terminal:

```
claude plugin update optivem@claude-skills
claude plugin list
```

`claude plugin update` refreshes the marketplace and installs the newer version; `claude plugin list` shows the result. `claude plugin marketplace update claude-skills` on its own only refreshes the marketplace's catalog and leaves the installed version as it was. Start a new session (or `/reload-plugins` in an open one) to load the update.

Don't type `/plugin update optivem@claude-skills` in a session. The `/plugin` slash command has no `update` argument, so it opens the plugin browser on **Discover**. The cursor starts on the top result there, and pressing Enter installs that plugin (for example Superpowers).

**In cloud sessions (the Claude app on a phone, or Claude Code on the web)** there is nothing to run: put the setup script from [Phone and web sessions](#phone-and-web-sessions) in your cloud environment once, and every new session starts on the latest version.

### Check the installed version

In a session, run `/plugin` and open **Installed**. In a terminal, run `claude plugin list`, which prints:

```
❯ optivem@claude-skills
  Version: 0.10.0
```

The latest published version is the `version` in [`.claude-plugin/plugin.json`](.claude-plugin/plugin.json) on `main`.

`/optivem:setup` shows the installed and the latest version, and offers to update when they differ.

## What's inside

Skills are grouped in folders by area under `skills/`; the folder doesn't change the command name (`/optivem:<name>`).

| Folder | Skill | What it does |
|---|---|---|
| `issues/` | `create-issue` | Turn an idea, bug, failure (CI run, log, stack trace) or hand-off into a well-formed GitHub issue of native type Bug, Feature or Task; a failure is filed straight away; batch mode turns a list or transcript into several issues across repos; creates without asking once its open questions are settled |
| | `triage-issues` | Classify every open issue, board or not: close (with evidence, without asking) or merge each done, obsolete or duplicate one, set priority labels, and with a board place the still-valid Backlog issues in Ready by priority (queued issues are checked, not moved); `--workspace` does it for every repo in the workspace in one report |
| | `solve-issues` | Work issues end to end: pre-flight, root-cause a Bug, implement, verify, commit, propose closing. With no arguments it works the whole queue (Ready, then Selected, up to `queueLimit`; no limit by default). A big issue is split into sub-issues by default and worked in the same run; one that needs a plan gets it created and run in the same run. The entry point for all issue work: hand-offs name only `/optivem:solve-issues owner/repo#N` |
| | `stop` | Stop work mid-task: stop background tasks, commit and push everything, leave a **Resume notes** comment and the right board status on every touched issue, update active plans, and end with the resume command and "Safe to /clear" or why not. Only runs when you type `/optivem:stop` |
| | `manage` | Run the current repo from one session (`--repo <name>`: another repo; `--workspace`: every repo): check its pipeline, turn a transcript into tickets, triage and solve its queue (blocked-by links, then board order; `--workspace` adds the dependency board and `repoPriority` across repos), with phone notifications and a tracking issue. First checks the environment (`scripts/preflight.sh`: settings files, gh login and scopes, repo access, board, the commit/sync allow rules, missing clones) and lists what is missing among the up-front questions. Asks every question up front in one dialog (a numbered list of every decision grouped by topic, each with its recommendation, then "Accept all recommendations?" with "yes, except …" and "one by one"; each answer written onto its ticket), then runs **unattended**: it decides the rest itself, parks a ticket (unassigned, back to Ready, a comment with the question and a recommended answer) for a decision that is expensive to rework or a refused commit, and moves on; triage and the solve pre-flight run in a read-only Sonnet subagent that returns only the report and its questions, so their evidence reads stay out of the main session; the final summary lists every decision made for you, the actual tokens each subagent reported, and a **Needs you** section. A progress table (ticket, model, estimate, status, elapsed, tokens, commit) is reprinted as each ticket finishes and kept in the tracking issue |
| `plans/` | `create-plan`, `execute-plan` | Internal building blocks of `solve-issues` for a big issue that can't be split into sub-issues up front (next steps depend on earlier findings, mid-work decisions need a log, or several repos must land together): it creates, runs, keeps current and deletes the plan, and records waiting work on the issue. `execute-plan` runs a plan autonomously only (questions up front, one commit per item, one hand-back). Callable directly for power use; you never need to run or track a plan file |
| `git/` | `commit`, `sync`, `check-actions` | Commit, sync and check CI across one repo or the whole workspace (`commit "message"`, `sync --all`); `check-actions` offers to file an issue per untracked failure |
| `maintenance/` | `setup` | Check prerequisites and create your settings files, working out values from your boards and workspace and confirming each with you. `/optivem:setup "<change>"` (e.g. `"turn off In Review, except shop"`) changes settings across the workspace: your file for the rule, repo files for the exceptions, one diff to confirm, one commit per repo. Only runs when you type `/optivem:setup` |
| | `update` | Update the plugin to the latest version and say whether to run `setup` again. Only runs when you type `/optivem:update` |
| | `audit-tokens` | Review skills, agents and `CLAUDE.md` files (including its own) for token waste and propose behaviour-preserving cuts. Only runs when you type it |
| | `fix-sonar-warnings` | Fix open SonarCloud issues for a project. Only runs when you type it |

Plus one agent, `issue-worker`, that implements a single issue (or a group of issues that share files, one commit each) on behalf of `solve-issues` and `execute-plan` when a run has several issues or a broad change; a single small issue is done in the session itself, which costs fewer tokens.

### Hooks

The plugin ships `PreToolUse` hooks (`hooks/hooks.json`) that enforce three rules at zero token cost. A blocked call fails with a message naming the right tool. They cannot be turned off.

| Blocks | Instead |
|---|---|
| Raw `git commit`, `git push`, `git pull` (Bash and PowerShell tools, also `git -C <dir> ...`) | `/optivem:commit` or `/optivem:sync` |
| `Agent` calls with `isolation: "worktree"` | Run the agent without worktree isolation |
| `gh api` calls on a `/contents/` path | Clone the repo locally and read the files there |

Other git commands (`status`, `log`, `diff`, `fetch`, `add`, `rebase --continue`, ...) and `gh optivem commit` are not affected. To allow raw git, start the command line with `OPTIVEM_ALLOW_RAW_GIT=1` (PowerShell: `$env:OPTIVEM_ALLOW_RAW_GIT=1;`); the single leading prefix allows every git command on that line. The plugin's own plain-git fallbacks use it; otherwise Claude uses it only when you explicitly ask for a single git operation.

A `PermissionDenied` hook (`scripts/record-denial.sh`) records each call that auto mode's classifier denies (not your own denials or deny rules) as one line in `<repo>/.git/optivem-denied.log` (outside a repo: `~/.claude/optivem-denied.log`): time, tool, the command or path, and the reason. It does not ask for a retry, so the denial stands; an unattended `/optivem:manage` run reads the log after each ticket, parks that ticket with the denial in its comment and **Needs you**, and carries on. Claude Code documents this event for hooks in general; plugin hooks use the same schema, but plugin support for it is not stated explicitly.

### Allow the commit and sync scripts

In auto mode Claude Code judges each shell call on its own, and it has refused unattended commits (even through `scripts/commit.sh`) while letting the same command through elsewhere. An explicit allow rule is resolved before that check, so commits stop being refused. `/optivem:setup` offers to add these to the repo's `.claude/settings.json` (committed, so cloud sessions read it; your `~/.claude/settings.json` is the alternative):

```json
{ "permissions": { "allow": ["Bash(bash */scripts/commit.sh*)", "Bash(bash */scripts/sync.sh*)"] } }
```

To check: run `/permissions` in a session and look for both rules under **Allow**. Without them, `/optivem:manage` parks a ticket whose commit is refused and carries on with the others.

### Unattended morning run

`scripts/morning.sh` starts `/optivem:manage --unattended` headless, with stop conditions, and saves its output to `~/.claude/optivem-runs/manage-<time>.log`:

```sh
bash <plugin dir>/scripts/morning.sh -C ~/code/api                 # one repo
bash <plugin dir>/scripts/morning.sh -C ~/code/api --workspace     # every repo in the workspace
```

It runs `claude -p "/optivem:manage --unattended ..." --permission-mode auto --max-turns 300 --max-budget-usd 25`, plus `--permission-prompts none` (Claude Code v2.1.259+; on older versions update Claude Code to get it) so a call that would prompt is denied instead of waiting. Change the limits with `--max-turns N` and `--max-budget-usd X`; the budget is a client-side estimate that includes subagents and can overshoot. `--dry-run` prints the command. `<plugin dir>` is a clone of this repo, or the installed copy under `~/.claude/plugins/cache/claude-skills/optivem/<version>/` (its path changes with each version).

With `--unattended` nobody answers questions: manage parks each ticket with an open decision (with its recommended answer), parks a ticket whose commit is refused, and works the rest (see `manage` above). It posts the final summary, with its **Needs you** list, on the tracking issue, so you can read it from your phone. Add the allow rules above first, and run `bash <plugin dir>/scripts/preflight.sh` once to see what is missing.

To start it every morning, use a local scheduled task, since the session needs your clones and your `gh` login:

- **cron** (Linux, macOS): `crontab -e`, then `0 7 * * 1-5 cd ~/code/api && PATH=/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin bash <plugin dir>/scripts/morning.sh`. Cron has a short `PATH`; include the folders of `claude`, `gh`, `git` and `jq`.
- **Task Scheduler** (Windows): a daily task whose action is `"C:\Program Files\Git\bin\bash.exe"` with arguments `-lc "cd ~/code/api && bash <plugin dir>/scripts/morning.sh"`, set to run only when you are logged on (it needs your Claude and `gh` logins).

## Prerequisites

| Needed by | Prerequisite |
|---|---|
| all skills | `git`, [`jq`](https://jqlang.org/), and the [`gh` CLI](https://cli.github.com/) authenticated (`gh auth login`) with `repo` and `project` scopes (`gh auth refresh -s project`) |
| `create-issue`, `triage-issues`, `solve-issues` (optional) | A repo board: a GitHub project linked to the repo, with a single-select `Status` field. Without one, these skills still work from issue refs and skip the board steps |
| `create-issue`, `solve-issues` (optional) | Native issue types (Bug, Feature, Task) need a repo owned by an organization with issue types enabled (organization settings → Planning → Issue types). Without them, issues get no type, and no labels are used in their place |
| `commit` (whole workspace), `sync --all`, `check-actions` | Your repos are cloned side by side under one **workspace** folder |
| `fix-sonar-warnings` | A SonarCloud project bound to the repo; a `SONAR_TOKEN` for private projects |

### The board workflow

A repo's board is its first open linked GitHub project. Its `Status` field plays these roles, named by the `statuses` setting, in board order:

| Role | Default | What happens there |
|---|---|---|
| `backlog` | Backlog | New issues land here (`/optivem:create-issue`) |
| `selected` (optional) | none | Chosen to do soon, not yet refined, in board order. `/optivem:triage-issues` moves chosen issues here |
| `ready` | Ready | Refined and ready to start, in board order. Without `selected`, `/optivem:triage-issues` moves chosen issues straight here; with it, `/optivem:solve-issues` refines the issues in `selected` (Why / Done when / Steps on the issue) and moves them here |
| `inProgress` | In Progress | `/optivem:solve-issues` with no arguments takes the queue (`ready`, then `selected`) and moves each issue here while working |
| `inReview` (optional) | none | Code review: where `/optivem:solve-issues` moves an issue when its work is done and waits for a person to review the code. On trunk-based repos review usually happens inside In Progress, so leave it off |
| `inAcceptance` (optional) | none | Where `/optivem:solve-issues` moves an issue once its commits are pushed, while the pipeline runs the acceptance tests. `solve-issues` stops there: the `acceptance-result` workflow (below) or a person moves it on |
| `inQa` (optional) | none | Manual testing after acceptance (functional, exploratory, sign-off). Usually reached by a pipeline workflow; a person sets Done |
| `done` | Done | Closed work |

The optional roles are off until you set them, e.g. `"selected": "Selected"`, `"inReview": "In Review"`, `"inAcceptance": "In Acceptance"`, `"inQa": "In QA"`. With none of `inReview`, `inAcceptance` or `inQa` set, `/optivem:solve-issues` proposes closing an issue as soon as its work is verified. When `backlog` and `ready` are the same status (as in GitHub's basic Todo / In Progress / Done board), `triage-issues` only closes, merges or marks issues done; add a separate Ready column to let it move issues forward. A repo with no linked board, or with `repoBoard: "none"`, skips every board step. `/optivem:triage-issues` always classifies every open issue; with no board (`"auto"`) it only skips the queue proposal and moves; `/optivem:solve-issues` with no arguments asks once: set up a board with `/optivem:setup` (recommended), solve from the open list, or set `repoBoard: "none"`; `/optivem:create-issue` creates the issue off-board. The **open list** is open, unassigned, non-`parked` issues, by priority label, then oldest first (after blocked-by links), up to `queueLimit` per run (no limit by default); with `repoBoard: "none"`, `solve-issues` uses it without asking.

### Acceptance results

With `inAcceptance` set, `/optivem:setup` offers to install `templates/workflows/acceptance-result.yml` into `.github/workflows/`. Call it as the last job of your acceptance pipeline with `result: pass|fail` (the header shows the job). It finds the tickets from the `owner/repo#N` references in the commit messages since the pipeline's previous run, then via `scripts/acceptance.sh`:

- **pass**: comments "Acceptance passed: <run link>", removes the `acceptance-failed` label, moves the ticket to `inQa` (or `done`, closing it, when `inQa` is not set).
- **fail**: comments "Acceptance failed: <run link>" with the failing tests, adds the `acceptance-failed` label and moves the ticket back to `inProgress`, assignee unchanged. It is the same ticket, not a new Bug; after Done, problems are new Bugs. `/optivem:solve-issues` reads that comment first when it picks the ticket up again.

It needs the repo secret `OPTIVEM_PROJECT_TOKEN` (a token with project access: classic PAT with `repo` + `project`), and the repo's `.claude/optivem.json` must set `statuses.inAcceptance` (and `inQa`), because the workflow has no user-level settings.

### Rank and priority

As in Jira, rank and priority are separate. **Rank** is the board order: you drag Ready to set it, and sessions on your computer work it top to bottom (native blocked-by links first). **Priority** is a label, `P0` (drop everything), `P1`, `P2` or `P3` (someday); an issue without one counts as `P2`. Labels don't change the order on a readable board; they show on the cards and inform how you rank. `/optivem:create-issue` proposes a priority; `/optivem:triage-issues` proposes one for every issue it keeps, places new Ready items right after the last one of equal or higher priority, asks when a rank contradicts its label (e.g. a `P3` above `P1`s), warns about more than 2 open `P0`s and proposes closing or re-prioritising `P3`s untouched for 90 days. Where the board can't be read (no board, `repoBoard: "none"`, or a phone or web session), skills work the open list by label, so your priorities still count. `/optivem:setup` creates the labels in a repo that lacks them, with your approval.

Switch on the board's built-in workflows (`<project url>/workflows`): **Auto-add to project** (new issues land on the board) and **Item closed** → Done.

### Phone and web sessions

Cloud sessions (the Claude app on a phone, or Claude Code on the web) block GitHub GraphQL. So the skills read and write issues through the REST API (`gh api repos/<owner>/<repo>/issues/...`, never `gh issue ...`), and the board and issue-type scripts exit **5** there: board steps are skipped, and `solve-issues` uses the open list (by priority label) as with no board. Board **moves** still work there when the repo has `.github/workflows/board-move.yml` (`/optivem:setup` offers it from `templates/workflows/board-move.yml`): `board.sh move` then dispatches that workflow over REST and prints `move queued: <url>`; the run moves the item with the repo secret `OPTIVEM_PROJECT_TOKEN` (classic PAT: `repo` + `project`), and the repo's `.claude/optivem.json` must hold the `statuses.*` names. Reads stay unsupported there. For the full board workflow from your phone, drive a session running on your computer with Remote Control.

**Install the plugin in cloud sessions.** A cloud session starts from a fresh container, so the plugin has to be installed by the cloud environment's setup script. Open the environment menu in the session's title bar, choose **Edit**, and set **Setup script** to:

```bash
export PATH=/opt/node22/bin:$PATH
claude plugin marketplace add optivem/claude-skills || true
claude plugin marketplace update claude-skills || true
claude plugin install optivem@claude-skills || true
claude plugin update optivem@claude-skills || true
```

Every new session in that environment then starts on the latest version, so you don't need `/optivem:update` there. The `update` lines matter: without them a session can start on an older cached version. The script runs only when a session's container is built, so an open session keeps the version it started with. The `|| true` keeps a failed step from stopping the session from starting.

## Settings

Every setting has a default, and you override only what you need, in two JSON files:

1. `~/.claude/optivem.json`: your own defaults, for every repo.
2. `<repo>/.claude/optivem.json`: overrides for that one repo.

Later wins, key by key: plugin defaults ([`config/defaults.json`](config/defaults.json)), then your file, then the repo's file. Nested objects such as `statuses` merge per key, so a repo can override one status and keep the rest. The schema is in [`config/schema.json`](config/schema.json); add `"$schema"` pointing at it for editor completion. Skills read the effective settings with [`scripts/config.sh`](scripts/config.sh), which you can run yourself to check them:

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

`/optivem:setup` writes these files for you. When the repo has no linked board, it offers to create one: you keep or drop each proposed status (Backlog, Ready, In Progress and Done, plus the optional Selected, In Review, In Acceptance and In QA; it recommends what your other repos' boards use). It then creates the project, sets its Status options, links it to the repo, puts the open issues in Backlog (and on the `dependencyBoard`, if set) and writes any statuses that differ from your own file into the repo's file. Switch on the project's "Item closed" → Done workflow yourself, at `<project url>/workflows`: GitHub has no API for it. The other choices are no board: triage still classifies and closes, and issues are solved straight from the open list (`repoBoard: "none"`), or skip for now.

Example `<repo>/.claude/optivem.json` for a repo whose board is a review queue that the skills must not touch:

```json
{ "repoBoard": "none" }
```

| Key | Default | Meaning |
|---|---|---|
| `workspaceRoot` | `null`: the parent folder of the current repo | Folder whose subfolders are the git repos that the `*-all` skills and cross-repo work cover |
| `repoBoard` | `"auto"` | `"auto"`: use the repo's first open linked project, skipping board steps if there is none. `"none"`: this repo opts out, and skills never read or move items on a board |
| `statuses` | `{ "backlog": "Backlog", "selected": null, "ready": "Ready", "inProgress": "In Progress", "inReview": null, "inAcceptance": null, "inQa": null, "done": "Done" }` | Status names on the repo board, by role (see above). A name missing from the board is an error, never skipped silently |
| `branchingStrategy` | `"trunk-based"` | How work reaches `main`; see the table below |
| `commitCommand` | `null`: [`scripts/commit.sh`](scripts/commit.sh) (stage the given paths, commit, then pull and push per `branchingStrategy`) | Custom commit + pull + push command. It must accept `--repo <name>`, `--paths "<paths>"`, `--yes`, `--all` and a message |
| `syncCommand` | `null`: [`scripts/sync.sh`](scripts/sync.sh) (pull, then push, per `branchingStrategy`) | Custom command used to sync the workspace |
| `actionsStatusCommand` | `null`: `gh run list` per repo in the workspace | Custom command used to report CI status across the workspace |
| `strategyRepo` | `null`: no special routing | Private `owner/repo` that receives strategy, product, roadmap and client issues, never a public repo |
| `dependencyBoard` | `null`: step skipped | Number of an owner-level project that holds every open issue, to show dependencies across repos |
| `repoPriority` | `null`: alphabetical | Bare repo names (no owner), highest priority first. Tie-break for cross-repo ordering (also the repo order of `/optivem:triage-issues --workspace`) when blocked-by links and board priority do not decide. Repos not listed come after listed ones, in alphabetical order |
| `improvementRepo` | `"optivem/claude-skills"` | Where plugin gaps a run hit are filed as `from-users` improvement issues (see [Continuous improvement](#continuous-improvement)). `null` turns it off |
| `queueLimit` | `null`: no limit | Most issues one `/optivem:solve-issues` run takes from the queue or the open list, and most issues `/optivem:triage-issues` puts in the queue. Set a number to work in smaller batches |

`branchingStrategy` decides how `main` gets into your work (pull) and how your work gets into `main` (merge):

| Value | Work on | Pull / integrate | Push | Into `main` |
|---|---|---|---|---|
| `"trunk-based"` (default) | `main` | `pull --rebase`; on conflict `rebase --abort` | `push`, never force | directly |
| `"scaled-trunk-based"` | short-lived `issue-<N>-<slug>` (hours) | `rebase origin/main` | `--force-with-lease`, own branch only | PR, squash or rebase merge (never a merge commit) |
| `"feature-branching"` | `feature/<N>-<slug>` (can live for days) | merge `origin/main` in; on conflict `merge --abort` | `push`, never force | PR, merge commit allowed |

For all three: `main` is never force-pushed, conflicts are never resolved automatically, and a PR is never merged without your approval. With a PR strategy, `/optivem:solve-issues` works each issue on its own branch, opens a PR and moves the issue to `inReview` (if set); once you approve, it merges the PR and moves the issue to `inAcceptance` (if set). `/optivem:setup` recommends `"scaled-trunk-based"` when `main` is protected to require PRs, otherwise `"trunk-based"`.

The owner (organisation or user) is always derived at runtime from the clone's `origin` remote (`gh repo view` as a fallback).

## Design principles

- **Generic:** no hardcoded organisations, repositories or paths. Owner, board and workspace are derived at runtime; personal policies come from your own `CLAUDE.md`.
- **Issues are the source of truth:** work starts as a GitHub issue and progress lives in commits and issue checkboxes.
- **Autonomous by default:** questions up front, one hand-back at the end.

### Approvals: defaults and questions

Decided in optivem/claude-skills#64 (2026-12-05). A default is done without asking and listed in the skill's final summary, so you can review and reverse it.

| Action | Decision | Why |
|---|---|---|
| Creating issues: new tickets, sub-issues, follow-ups, a tracker for a blocker, the `manage` tracking issue | Default | Reversible (close it); asking keeps you in the loop for no gain |
| Blocked-by and sub-issue links | Default | Reversible (remove the link) |
| Triage closes with an evidence comment (done, duplicate, obsolete) | Default | Reversible (reopen); the comment carries the evidence |
| Sub-issue splits and refined issue bodies | Default | Reversible (edit history, close the sub-issue) |
| Closing a solved ticket | Asked, as one batched question in the final summary (`manage`: its **Needs you** section) | You confirm the work is what you wanted |
| Closing a **discussion** ticket (label `discussion`, or a `Decide:` title) | Asked, always, also unattended and when triage finds it done or obsolete | Its outcome is a finding or a decision, not a change a gate can verify |

Open design decisions are still asked up front. Other approvals (priority labels, queue order, plan deletions) are unchanged.

**Discussion tickets.** The `discussion` label marks discussion, spike, research and exploratory tickets. `/optivem:setup` creates it with the priority labels; `/optivem:create-issue` adds it when the ticket asks a question rather than a change. `/optivem:solve-issues` works such a ticket by posting its findings and a recommendation as a comment and lists it under **Needs you**; it stays open until you approve closing it. A `Decide:` ticket is treated the same way, with or without the label.

### Continuous improvement

When a skill hits a gap in the plugin (a fallback such as no board, a script error, a refused command, an unclear step, a step you had to do by hand, a correction or extra instruction you had to give, or avoidable token waste), it files it as an improvement issue straight away, without asking, and carries on; the run's summary lists the filed issues. A correction or instruction you give is never only saved to Claude's memory, which stays on one computer: it becomes an improvement issue, so the fix reaches every computer the plugin is installed on. Each draft is a plugin-format issue (Why, Steps to reproduce, Done when, skill and plugin version) with your repo names, paths, issue text, code and settings values replaced by placeholders such as `<repo>` and `<path>`. Before filing, `scripts/improve.sh` searches the open issues; a match gets a 👍 and the new case as a comment instead. Filed issues are labelled `from-users` in the `improvementRepo` setting (default `optivem/claude-skills`; `null` turns this off); when the session can't file there, you get a prefilled `issues/new` link. When such a ticket is closed, its closing comment names the plugin version with the fix, so everyone who 👍'd it is notified. Triaging the improvement repo shows how many `from-users` tickets came in over the last 7 days and per skill. The shared rule is in [`skills/issues/solve-issues/improvements.md`](skills/issues/solve-issues/improvements.md).

## Contributing

To develop or publish the plugin, see [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
