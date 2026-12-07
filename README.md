# claude-skills

Generic [Claude Code](https://claude.com/claude-code) skills for issue-driven, trunk-based development, packaged as an installable Claude Code plugin named `optivem`.

**Goal:** get from idea to implementation with the least hassle and the least micromanaging of AI. You give Claude the goal and the big picture; it organises the work itself (tickets, order, splits, plans, fixes, commits) and comes back only for what truly needs you.

## Install

```
/plugin marketplace add optivem/claude-skills
/plugin install optivem@claude-skills
```

Skills then run as `/optivem:<skill>`, e.g. `/optivem:implement`, straight away: **setup is optional**. Every setting has a default, a run creates the labels it needs, and a run with no `~/.claude/optivem.json` works in full. You need `/optivem:setup` only **once per computer** (or, for cloud sessions, once per cloud environment through its setup script) and **once per repo** (its settings are committed), never per session. It is safe to run again: it changes nothing unless something is missing or out of date, and writes only after you confirm a diff. It checks prerequisites, creates your settings and installs the **self-update hook** (a user-level `SessionStart` hook in `~/.claude/settings.json`, from `scripts/self-update-hook.sh`), so a stale plugin updates itself whenever a session starts, whatever version you installed. To pin the installed version instead, set `"pluginAutoUpdate": false` in `~/.claude/optivem.json` (see [Settings](#settings)): the hook then only warns. For cloud sessions the one extra step is the setup script in [Phone and web sessions](#phone-and-web-sessions), whose last line installs the same hook.

**Already installed before 2.0.0?** It won't update itself: see [Update](#update).

To try a local clone instead: `/plugin marketplace add <path-to-clone>`, then the same install command.

### Update

**On your computer** a stale plugin updates itself when a session starts (see **Out-of-date warning** below; `pluginAutoUpdate: false` pins it). That needs **2.0.0 or later**: an older install has no self-update hook, so it never updates itself. Update it once by hand (`claude plugin update optivem@claude-skills` in a terminal, or `! claude plugin update optivem@claude-skills` in a session) and start a new session; from then on it updates itself (`/optivem:setup` adds a user-level hook as a backup). To update by hand, run:

```
/optivem:setup --update
/reload-plugins
```

`/optivem:setup --update` shows the installed and the latest version, updates the plugin when they differ, and confirms the new version. `/reload-plugins` then loads it (a skill can't reload itself). If the new version added settings, it suggests running `/optivem:setup` again. You type `/optivem:setup` yourself: Claude never runs it on its own, so its description costs no context.

Without the skill, run `/plugin`, open **Installed**, and update `optivem` there. In a terminal:

```
claude plugin update optivem@claude-skills
claude plugin list
```

`claude plugin update` refreshes the marketplace and installs the newer version; `claude plugin list` shows the result. `claude plugin marketplace update claude-skills` on its own only refreshes the marketplace's catalog and leaves the installed version as it was. Start a new session (or `/reload-plugins` in an open one) to load the update.

Don't type `/plugin update optivem@claude-skills` in a session. The `/plugin` slash command has no `update` argument, so it opens the plugin browser on **Discover**. The cursor starts on the top result there, and pressing Enter installs that plugin (for example Superpowers).

**In cloud sessions (the Claude app on a phone, or Claude Code on the web)** there is nothing to run: put the setup script from [Phone and web sessions](#phone-and-web-sessions) in your cloud environment once, and every new session starts on the latest version.

### Check the installed version

```
/optivem:version
```

Prints the version this session runs, the version on `main`, and whether an update is waiting (read-only).

Without the skill: in a session, run `/plugin` and open **Installed**. In a terminal, run `claude plugin list`, which prints:

```
❯ optivem@claude-skills
  Version: 0.10.0
```

The latest published version is the `version` in [`.claude-plugin/plugin.json`](.claude-plugin/plugin.json) on `main`.

`/optivem:setup` shows the installed and the latest version, and offers to update when they differ.

**Out-of-date warning**: a `SessionStart` hook and the first step of every skill run `scripts/version.sh --check` (one 3-second fetch of `plugin.json` on `main`, cached for 5 minutes in your temp folder, so a release made during a session is still seen; silent when current or offline). When a release needs a new allow rule that your settings lack (`preflight.sh --allow-rules`, run when the session starts in a git clone), the hook says so in one line, e.g. `2.5.0 needs 1 new allow rule (Bash(...)): run /optivem:setup`; it never writes your settings itself (optivem/claude-skills#256). When the installed version is older, **the hook updates the plugin itself**, on your computer as in a cloud session (optivem/claude-skills#167), and prints one line: `optivem plugin updated from <old> to <new> on this computer (the latest on main is <latest>)`, then tells Claude to follow the new copy's skill files for the rest of the session. Only when the update fails does it say how to update by hand (`/optivem:setup --update`, then `/reload-plugins`; in a cloud session `claude plugin update optivem@claude-skills`, then a new session, never setup). To pin the installed version, set `"pluginAutoUpdate": false` in `~/.claude/optivem.json` (see [Settings](#settings)): the hook then only warns. In a cloud session the environment's setup script runs once and new sessions start from its cached result, so the install would otherwise stay old; the user-level hook from `scripts/self-update-hook.sh` (see [Phone and web sessions](#phone-and-web-sessions)) does the same from any installed version, and a lock keeps the two hooks from updating twice (optivem/claude-skills#158). That session still has the old commands loaded, so the hook tells Claude to follow the new copy's skill files; the next session loads the new version (optivem/claude-skills#124). A skill repeats that line at the top of its output, so a run in a long-open session warns too.

## Commands

Four main commands carry the workflow: **create** tickets, **triage** the backlog now and then, **refine** the top tickets while you are there to answer, then **implement** them unattended. Four utilities cover the rest.

### Main commands

| Command | What it does |
|---|---|
| `/optivem:create` | Create tickets: get work onto the board. `--repo <owner/repo|name|path>` files every ticket in that repo instead of routing by content (a short name is matched against your workspace repos). `--type bug|feature|story|task|spike|discussion` states the kind of ticket (`story` = Feature, `spike` = a Task with the `spike` label, `discussion` = the discussion ticket) and `--priority P0|P1|P2|P3` the priority label, each applied to every ticket of a batch; an unknown value fails with the valid list, and the report marks every parameter of every ticket (repo, type, priority) as given or deduced, with a reason for each deduced one. An idea, a bug, a failure (CI run, log, stack trace), a hand-off, a list, or a transcript (or a path to one) becomes one or more well-formed GitHub issues, each in the repo that will do the work: native type Bug, Feature or Task, a proposed priority, blocked-by and sub-issue links, the repo board's intake. A failure is filed straight away; the rest is created without asking. Only questions that decide which tickets exist (split, repo, duplicate) are asked first; every other open question is written onto the ticket with a recommended answer and asked once, in `/optivem:refine` (batch mode: one table for the whole input) |
| `/optivem:triage` | Sort the backlog, now and then (weekly, or `--unattended`): every open issue is compared with the code and closed with evidence when it is done, obsolete or a duplicate; the rest get a priority label (`P0`–`P3`), and discussion and `human` tickets their labels. Only product judgments are asked (close as not planned, an unclear issue). It moves nothing to the ready queue, and ends with **Next up for refine**: the tickets a plain `/optivem:refine` would take, in its order and with its `refineLimit`. A full pass costs about 1k tokens per open issue, so it is its own command rather than part of every refine. `--repo <name>`, `--workspace` |
| `/optivem:refine` | Get tickets ready, with you present. With no arguments, the current repo's workable backlog tickets, highest priority first (all of them; `--top <N>` or the `refineLimit` setting limits it); or refs. Per ticket: a testable Done when, the open questions, a big ticket split into sub-issues (or a plan decision when it can't be split), a refined body; then **every question once**, one by one, each answer written onto its ticket under `## Decisions`, and each ready ticket moved to the ready queue (Todo), placed by priority. When topics wait on your judgment it first asks **Discuss first** or **Refine now** (Discuss first runs the `/optivem:discuss` flow). It changes no code. Its hand-back prints the exact `/optivem:implement` command. `--repo <name>` (with `--label <label>`), `--workspace` |
| `/optivem:implement` | Get work off the board, **asking nothing**. With no arguments, on the current repo: checks the environment, fixes **red pipelines first** (untracked failures are filed as Bugs; with the [`sonar`](#settings) setting on, untracked SonarCloud findings are filed as one `P3` ticket), takes **only the ready queue** (refined tickets; an empty queue: it says so and stops, never queues from the backlog), checks each ticket can start (claimed, blocked, waiting on a release, already done, refined), then implements, verifies and commits each ticket in the solve order (lanes in parallel), with a tracking issue and phone notifications, closes each finished ticket automatically ("Done in <sha>, released in <version>"), and ends with a summary and a **Needs your attention** list. A ticket that reaches it unrefined (no Done when, or an unanswered open question) is parked with a "run `/optivem:refine`" note. With refs (`#12`, `api#12`, `my-org/api#12`) it skips the environment check and pipelines. A big ticket arrives split into sub-issues, or gets an internal plan that is created, run and deleted for you. Flags: `--repo <name>` (with `--label <label>`), `--workspace`, `--unattended` (retired: ignored for one release, then removed; the run asks nothing anyway), `--top <N>` (take at most N ready tickets this run, overriding `queueLimit`; the rest stay ready for the next cycle), `--once` (one cycle: what every run is; `scripts/morning.sh` loops cycles without it) |

How `/optivem:implement` runs:

- **Environment** (`scripts/preflight.sh`): settings files, gh login and scopes, repo access, board, the commit/sync/close allow rules, the `parked` label, where the tracking issue goes, missing clones, a clone on another branch than `main` in a trunk-based repo (e.g. a cloud session's own branch: it switches to `main` when the working tree is clean, since the repo's `branchingStrategy` wins, and records it on the tracking issue), in a cloud session the toolchains the repo's files ask for (dotnet, java, node, docker) and the image registries its compose files pull from (see [Phone and web sessions](#phone-and-web-sessions)), an installed plugin older than `main` (updated without asking, and the run continues on the new copy's skill files, also in a script-started run; only a failed update means a new session); what you can fix (`warn`, `fail`) is asked in `/optivem:refine` and listed under **Needs your attention** here (a `fail` skips that repo), and what the run handles or this session can't fix (`info`, e.g. a board unreachable from a cloud session) only under FYI.
- **No questions**: every question was asked in `/optivem:refine` (one numbered list, then each decision one by one, up to 4 per dialog, numbered "Question N of M"; every question names its ticket and says what you see today and after the change, recommended option first; no "accept all"; also in `/optivem:triage` and `/optivem:discuss`). The pre-work checks run in a read-only Sonnet subagent, so their reads stay out of the main session.
- **Unattended** from the start: it decides the rest itself, and **parks** a ticket (unassigned, back to Ready, a comment with the question and a recommended answer) for a decision that is expensive to rework, a refused commit or a ticket that isn't refined, and moves on.
- **One cycle per run**: a message you send during the run is filed as ticket(s) for the next cycle, not acted on, unless it says stop or "do X now". In a run a script started (`OPTIVEM_RUN=script`: `scripts/morning.sh` or the scheduled workflow; a run you start by hand prints neither line and ends with the Verdict and Next), the summary's last line is `optivem-cycle: continue`, `done` (no workable ticket left) or `no-progress` (the cycle closed nothing), preceded by `optivem-tracking: <owner/repo>#<N>`; `scripts/morning.sh` reads them to start the next cycle or stop.
- **Solve order**: pipeline Bugs, then blocked-by links, then board order (no board: the open list by priority label); `--workspace` adds the dependency board and `repoPriority` across repos.
- **Stage and Next**: every question and every report of `/optivem:triage`, `/optivem:refine` and `/optivem:implement` starts with its stage (`Triage ·`, `Refine ·`, `Implement ·`) and every report ends with a **Next:** line naming the next command (optivem/claude-skills#332).
- **Progress**: `N of M (x%)` and the time left (projected from the measured pace, the fixed estimates until a ticket has finished: small ~10 min, medium ~30, big ~90) in `/optivem:implement` (each ticket, mirrored in the tracking issue) and `/optivem:refine` (each question and ticket); `/optivem:triage` shows `N of M (x%)` on its questions and applying, with no time left. A table (ticket, lane, model, estimate, status, elapsed, tokens, commit) reprinted as each ticket finishes and kept in the tracking issue; the final summary (and every other skill's report) opens with a one-line **verdict** (fine or not), then **Needs your attention** (numbered, each with a recommended answer, or "nothing"), then **FYI**: every decision made for you, and the actual tokens each subagent reported, compared with the previous run.

### Utilities

| Command | What it does |
|---|---|
| `/optivem:status` | Read-only: open tickets per board status (no board: by priority label), red pipelines with their errors (tracked or not), and what waits on you (decisions, discussion tickets, parked tickets, `human` tickets, the last run's **Needs your attention**). While any pipeline is red it shows only the failures (workflow, short commit, first error, tracked or not) and `Next: /optivem:implement`; when all are green, a verdict line, the waiting items one per line and the counts on one line. The counting is `scripts/status.sh`, which you can run yourself. `--repo <name>` or `--workspace`. `--audit` has a read-only Sonnet subagent compare your setup (skills, hooks, permissions, workflows, evals, scheduled runs, MCP, `CLAUDE.md`, models) with what Claude Code offers today, read from the live docs and `claude --help`, and reports the unused features with their value, cost and a recommendation; each gap you accept is filed as an improvement ticket, and the date goes in the newest tracking issue (`Last audit:`), so `/optivem:implement` offers the audit in its hand-back at most once a month |
| `/optivem:discuss` | Go through what waits on your judgment, one topic at a time: discussion and `Decide:` tickets, parked decisions, open questions on tickets. Claude orders the agenda (what unblocks the most work first, then priority, quick before deep, oldest) and explains the order; per topic a short brief, the options and a recommended answer; each answer is written on its ticket, a settled discussion ticket is closed, a parked ticket goes back to the queue and follow-up tickets are filed. `--repo <name>` or `--workspace`, or refs. Only runs when you type it |
| `/optivem:commit` | Commit, pull and push the current repo or every dirty repo in the workspace (`commit "message"`, or no message: written from the diff and shown; `--repo` and `--paths` for a surgical commit; changes another session made are asked about once, for all repos). `--sync [--all]` pulls and pushes without committing. |
| `/optivem:feedback` | File feedback on the plugin as a ticket in `optivem/claude-skills` from any repo: `/optivem:feedback "<what was wrong or what you want>"`. It adds the context itself (skill used, plugin version, source repo, the quoted output, no private repo content), files it through `create`'s flow without approval and reports the ref in one line. Only runs when you type it |
| `/optivem:walk` | Goes through the open `human` tickets one by one (what to do, how to prove it, a check where it can run one) and closes each only when you confirm it. `--repo <name>` or `--workspace` |
| `/optivem:pause` | Pause work safely, after a read-only safety check (`scripts/pause-check.sh`; see below): stops background tasks, commits and pushes everything, leaves a **Resume notes** comment and the right board status on every touched issue, updates active plans, and ends with the resume command and "Safe to /clear" or why not. Formerly `/optivem:commit --stop`. Only runs when you type it |
| `/optivem:setup` | Check, create or change your settings (safe to re-run). Checks prerequisites and creates your settings files, working out values from your boards and workspace and confirming each with you. `/optivem:setup "<change>"` (e.g. `"turn off In Review, except shop"`) changes settings across the workspace: your file for the rule, repo files for the exceptions, one diff to confirm, one commit per repo. `--update` updates the plugin. Only runs when you type it |
| `/optivem:version` | Print the plugin version this session runs, the version on `main`, and whether an update is waiting (read-only). |

Plus one agent, `issue-worker`, that implements one lane of tickets (one commit each) on behalf of `/optivem:implement` when a run has several tickets or a broad change; a single small ticket is done in the session itself, which costs fewer tokens.

### Lanes

Tickets that touch the same files, or files the gate compiles as one unit (one package or module), form a **lane**: one worker runs them in order (blockers first). Lanes run in parallel, so two tickets that touch a shared file never run at the same time. Each ticket still gets **its own commit**, even inside a lane, for traceability, a revert per ticket and a gate per ticket. Exceptions: changes that can't be separated get one commit naming both refs, and the version bump is its own commit, once per run. With two or more lanes in one clone, workers commit locally (`commit.sh --no-push`) and the run pushes once no worker is running, so no pull stashes another lane's edits mid-work; `commit.sh` and `sync.sh` also take a per-clone lock (`.git/optivem.lock`) around commit, pull and push.

A worker runs in the foreground unless the session has other work on separate files meanwhile, so a turn never ends while a worker's edits are uncommitted: in cloud sessions the environment's Stop hook asks to commit whenever a turn ends with uncommitted changes, and those changes are a worker's unfinished ticket.

### Renamed in 2.0.0

The two main commands got shorter names. The old names were removed in 2.3.0:

| Old command | Now |
|---|---|
| `/optivem:create-issues` | `/optivem:create` |
| `/optivem:implement-issues` | `/optivem:implement` |

The workflow template is now `templates/workflows/implement.yml`, written to `.github/workflows/implement.yml`: a leftover `.github/workflows/implement-issues.yml` gets a `warn workflow` line from `/optivem:implement`'s environment check, and `/optivem:setup` replaces it with `implement.yml` (a default, listed in its confirm message), so the two never both run.

### Renamed / merged

The plugin had more commands before v1.0.0. Each old command maps to a new command and flag:

| Old command | Now |
|---|---|
| `/optivem:create-issue` | `/optivem:create` |
| `/optivem:manage` | `/optivem:implement` (same flags: `--repo`, `--workspace`); a transcript goes to `/optivem:create` first |
| `/optivem:solve-issues` | `/optivem:refine`, then `/optivem:implement` (refs: the same as before; no arguments: implement also fixes pipelines first) |
| `/optivem:triage-issues`, `/optivem:implement --triage-only` | `/optivem:triage` (`--workspace` for every repo) |
| `/optivem:implement --no-triage` | `/optivem:implement` (it no longer triages; 2.7.0) |
| The `selected` status role | Gone in 2.7.0: Backlog = not refined yet, the ready status (Todo) = refined and selected; `/optivem:refine` moves tickets between them. A settings file that still names `statuses.selected` fails the settings check with a "removed, delete it" message; `/optivem:setup` drops it |
| `/optivem:check-actions` | `/optivem:status` (read-only), or `/optivem:implement` (files and fixes untracked failures) |
| `/optivem:create-plan`, `/optivem:execute-plan` | Internal to `/optivem:implement <ref>` |
| `/optivem:fix-sonar-warnings` | `/optivem:implement` with the [`sonar`](#settings) setting on (`"sonar": { "enabled": true }` in the repo's `.claude/optivem.json`, `minSeverity` for the floor): step 1 files the untracked findings as one `P3` ticket, worked in the normal order |
| `/optivem:sync` | `/optivem:commit --sync` |
| `/optivem:stop`, `/optivem:commit --stop` | `/optivem:pause` |
| `/optivem:update` | `/optivem:setup --update` |
| `/optivem:audit-tokens` | Removed from the plugin: maintainer tooling in this repo's `.claude/skills/audit-tokens/` |
| `/optivem:coordinate-plans`, `/optivem:check-consistency` | Removed (optivem/claude-skills#60) |

## What's inside

Skills are grouped in folders by area under `skills/` (`issues/`: `create`, `triage`, `refine`, `implement`, `status`, `discuss`, `walk`, `feedback`; `git/`: `commit`, `pause`; `maintenance/`: `setup`, `version`); the folder doesn't change the command name (`/optivem:<name>`). Each skill keeps the text of a mode or step that not every run needs in a supporting file beside it (e.g. `implement/plan.md`, `commit/sync.md`), read only at that step, so it costs no context otherwise.

`evals/`: Skill eval suite for `claude plugin eval` (a prompt.md plus graders/*.md per case); runs in CI when the ANTHROPIC_API_KEY secret is set (optivem/claude-skills#87).

### Hooks

The plugin ships `PreToolUse` hooks (`hooks/hooks.json`) that enforce six rules at zero token cost. A blocked call fails with a message naming the right tool. They cannot be turned off.

| Blocks | Instead |
|---|---|
| Raw `git commit`, `git push`, `git pull` (Bash and PowerShell tools, also `git -C <dir> ...`) | `/optivem:commit` or `/optivem:commit --sync` |
| `Agent` calls with `isolation: "worktree"` | Run the agent without worktree isolation |
| `gh api` calls on a `/contents/` path | Clone the repo locally and read the files there |
| `git checkout -b`, `git switch -c`, `git branch <name>` and `git push` to a branch other than the default one, in a repo whose `branchingStrategy` is `trunk-based` (`guard-branch.sh`; allowed under the other strategies; reading commands like `git branch -a` and `git switch main` pass) | Work on the default branch (optivem/claude-skills#277) |
| Download-and-run commands (`iex` / `Invoke-Expression` with `irm` / `iwr` / `DownloadString`, a pipe into `iex`, `curl` / `wget` piped into a shell), whatever the case, quoted strings included; **no override** | Run it yourself, outside Claude, if you really mean it (see Security below) |
| Claude Code memory reads and writes (tools ending in `memory_write`, `memory_append`, `memory_str_replace`, `memory_delete`, `memory_list`, `memory_read`): memory stays on one computer | An improvement ticket, a skill change in the plugin's repo, or the repo's `CLAUDE.md` |

Other git commands (`status`, `log`, `diff`, `fetch`, `add`, `rebase --continue`, ...) and `gh optivem commit` are not affected. To allow raw git, start the command line with `OPTIVEM_ALLOW_RAW_GIT=1` (PowerShell: `$env:OPTIVEM_ALLOW_RAW_GIT=1;`); the single leading prefix allows every git command on that line. The plugin's own plain-git fallbacks use it; otherwise Claude uses it only when you explicitly ask for a single git operation. A subagent (such as `issue-worker`) never gets it: the hook refuses the prefix there (optivem/claude-skills#188).

A `PermissionDenied` hook (`scripts/record-denial.sh`) records each call that auto mode's classifier denies (not your own denials or deny rules) as one line in `<repo>/.git/optivem-denied.log` (outside a repo: `~/.claude/optivem-denied.log`): time, tool, the command or path, and the reason. It does not ask for a retry, so the denial stands; an unattended `/optivem:implement` run reads the log after each ticket, parks that ticket with the denial in its comment and **Needs your attention**, and carries on. Claude Code documents this event for hooks in general; plugin hooks use the same schema, but plugin support for it is not stated explicitly.

### Allow the commit, sync and close scripts

In auto mode Claude Code judges each shell call on its own, and it has refused unattended commits (even through `scripts/commit.sh`) and closing a finished or approved ticket while letting the same command through elsewhere. An explicit allow rule is resolved before that check, so commits and closes stop being refused (closes go through `scripts/close.sh`, which comments, then closes). `/optivem:setup` checks for them and, on one yes per computer, adds them to your `~/.claude/settings.json`, so they cover every repo on that computer and survive plugin updates:

```json
{ "permissions": { "allow": ["Bash(bash */scripts/commit.sh*)", "Bash(bash */scripts/sync.sh*)", "Bash(bash */scripts/close.sh*)"] } }
```

With a custom `commitCommand` or `syncCommand` (e.g. a gh extension's `commit` and `sync`), the run commits and syncs through it, so setup adds a rule for each too, e.g. `"Bash(gh optivem commit*)"`. In a cloud session your user file isn't kept: the rules go in the environment's setup script, or in the repo's committed `.claude/settings.json`. `/optivem:implement` never asks about them: when some are missing it says so once under FYI, with this fix.

To check: `bash scripts/preflight.sh --allow-rules <repo>` (from the plugin folder) prints the rules still missing, nothing when all are there; or run `/permissions` in a session and look for them under **Allow**. Without them, `/optivem:implement` parks a ticket whose commit is refused, leaves a ticket whose close is refused open under **Needs your attention** with the ready-to-run `close.sh` command, and carries on with the others.

### Unattended morning run

`scripts/morning.sh` runs `/optivem:implement` headless (with `OPTIVEM_RUN=script` set, so the run always files a tracking issue) in **cycles**, each a fresh `claude -p` session (state lives in issues and commits, so tokens don't pile up), until a cycle's last line says `optivem-cycle: done` or `no-progress` (or is missing), or the `maxCycles` setting (default 5) is reached; `--once` runs one cycle. Each cycle's output is saved to `~/.claude/optivem-runs/implement-<time>-c<cycle>.log`. At start it prints `optivem plugin: installed <v>, latest <v> on main`, and a warning when the installed plugin is older. In the plugin's own repo, between cycles, it updates the installed plugin (`scripts/version.sh update`) only when `claude plugin validate .` passes there, so the next cycle runs the new skills. Install its launcher once, `optivem-morning` in `~/.local/bin` (or the folder you pass after `--install`); the launcher finds the installed plugin with `claude plugin list` on every run, so it keeps working after updates:

When the loop stops at `maxCycles` (or on no-progress) with work left, `morning.sh` comments on the run's tracking issue (`--tracking owner/repo#N`, else the one the cycle named on its `optivem-tracking:` line, else the newest open `Implement run` issue in `strategyRepo` or the repo) with why it stopped and what is left, and sends a phone push through a short `claude -p` with the PushNotification tool where available.

```sh
bash "$(claude plugin list --json | jq -r '.[] | select(.id == "optivem@claude-skills") | .installPath')/scripts/morning.sh" --install
optivem-morning -C ~/code/api                 # one repo
optivem-morning -C ~/code/api --workspace     # every repo in the workspace
```

It runs `claude -p "/optivem:implement ..." --permission-mode auto --max-turns 300 --max-budget-usd 25`, plus `--permission-prompts none` (Claude Code v2.1.259+; on older versions update Claude Code to get it) so a call that would prompt is denied instead of waiting. Change the limits with `--max-turns N` and `--max-budget-usd X`; the budget is a client-side estimate that includes subagents and can overshoot. The limits apply per cycle. `--dry-run` prints the command and the cycle cap.

`/optivem:implement` asks nothing (refine asks before): it parks a ticket that isn't refined or meets a decision expensive to rework (with its recommended answer), parks a ticket whose commit is refused, and works the rest (see `implement` above). It posts the final summary, with its **Needs your attention** list, on the tracking issue, so you can read it from your phone. Add the allow rules above first (`/optivem:setup`, once per computer); the run starts with `scripts/preflight.sh`, which lists what is missing (`/optivem:refine` asks about what you can fix while you are there; missing allow rules only show under FYI).

To start it every morning, use a local scheduled task, since the session needs your clones and your `gh` login:

- **cron** (Linux, macOS): `crontab -e`, then `0 7 * * 1-5 cd ~/code/api && PATH=/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin optivem-morning`. Cron has a short `PATH`; include the folders of `claude`, `gh`, `git` and `jq`.
- **Task Scheduler** (Windows): a daily task whose action is `"C:\Program Files\Git\bin\bash.exe"` with arguments `-lc "cd ~/code/api && ~/.local/bin/optivem-morning"`, set to run only when you are logged on (it needs your Claude and `gh` logins).

### Unattended runs on GitHub Actions

Without your computer on, `templates/workflows/implement.yml` runs `/optivem:implement` on GitHub Actions (with `OPTIVEM_RUN=script`), through [`anthropics/claude-code-action`](https://github.com/anthropics/claude-code-action), which installs this plugin from its marketplace: every weekday at 05:00 UTC, on a manual dispatch, and when one of your pipelines fails on the default branch (`workflow_run`), so the failure is filed as a Bug and worked first. `/optivem:setup` offers to add it to `.github/workflows/` with your pipelines' workflow names filled into `workflow_run.workflows`, linted with [actionlint](https://github.com/rhysd/actionlint) when it is installed (`scripts/implement-workflow.sh`; add a pipeline later: add its name there).

- **Secret**: `ANTHROPIC_API_KEY` under the repo's Actions secrets. Runs are billed to that key.
- **Limits**: one cycle per run, capped at `--max-turns 200` and `--max-budget-usd 10` (change them in `claude_args`; the budget is an estimate that includes subagents and can overshoot), 120 minutes, one run at a time. Tools are pre-allowed (`--permission-mode dontAsk`), so nothing waits on a prompt.
- **Board**: the default `GITHUB_TOKEN` can't see GitHub projects, so the run finds no board. Use [status labels](#status-labels) (`statusSource` `"labels"`, or `"auto"` with the labels), or add the `OPTIVEM_PROJECT_TOKEN` secret (classic PAT: `repo` + `project`), which the workflow then uses for `gh`, git and the board; without either it works the open list by priority label.
- **Settings**: the run has no `~/.claude/optivem.json`; it reads only the repo's `.claude/optivem.json`.
- **Plugin version**: the last step logs `optivem plugin: installed <v>, latest <v> on main`, with a warning annotation when the run used an older version than `main`.

Check it once with **Run workflow** on the Actions tab and read the tracking issue it posts.

## Prerequisites

| Needed by | Prerequisite |
|---|---|
| all skills | `git`, [`jq`](https://jqlang.org/), and the [`gh` CLI](https://cli.github.com/) authenticated (`gh auth login`) with `repo` and `project` scopes (`gh auth refresh -s project`) |
| `create`, `implement` (optional) | A repo board: a GitHub project linked to the repo, with a single-select `Status` field. Without one, these skills still work from issue refs and skip the board steps |
| `create`, `implement` (optional) | Native issue types (Bug, Feature, Task) need a repo owned by an organization with issue types enabled (organization settings → Planning → Issue types). Without them, issues get no type, and no labels are used in their place |
| `commit` (whole workspace), `commit --sync --all`, `status`, `--workspace` runs | Your repos are cloned side by side under one **workspace** folder |
| `implement` with `sonar.enabled` | A SonarCloud project bound to the repo; a `SONAR_TOKEN` for private projects |

### The board workflow

A repo's board is its first open linked GitHub project. Its `Status` field plays these roles, named by the `statuses` setting, in board order:

| Role | Default | What happens there |
|---|---|---|
| `backlog` | Backlog | New issues land here (`/optivem:create`); not refined yet. `/optivem:triage` sorts it by priority |
| `ready` | Ready | Refined and selected for development (GitHub's native **Todo**), in board order: `/optivem:refine` moves each ticket here once its Done when, open questions and split are settled, placed by priority |
| `inProgress` | In Progress | `/optivem:implement` with no arguments takes only the `ready` queue and moves each issue here while working |
| `inReview` (optional) | none | Code review: where `/optivem:implement` moves an issue when its work is done and waits for a person to review the code. On trunk-based repos review usually happens inside In Progress, so leave it off |
| `inAcceptance` (optional) | none | Where `/optivem:implement` moves an issue once its commits are pushed, while the pipeline runs the acceptance tests. `implement` stops there: the `acceptance-result` workflow (below) or a person moves it on |
| `inQa` (optional) | none | Manual testing after acceptance (functional, exploratory, sign-off). Usually reached by a pipeline workflow; a person sets Done |
| `done` | Done | Closed work |

How a ticket moves, and which command moves it (the optional waiting states are dashed):

```mermaid
stateDiagram-v2
    direction LR
    [*] --> Backlog: /optivem:create
    Backlog --> Backlog: /optivem:triage (priority, labels)
    Backlog --> Done: /optivem:triage closes done, obsolete, duplicate
    Backlog --> Ready: /optivem:refine (questions answered, Done when, split)
    Ready --> InProgress: /optivem:implement claims it
    InProgress --> Ready: parked (a decision, a refused commit, not refined)
    InProgress --> Done: gate passed, auto-close
    InProgress --> InReview: optional
    InReview --> InAcceptance: optional
    InProgress --> InAcceptance: optional
    InAcceptance --> InProgress: acceptance failed
    InAcceptance --> InQa: acceptance passed
    InAcceptance --> Done: passed, no QA
    InQa --> Done: a person
    Done --> [*]
    state "Ready (Todo)" as Ready
    state "In Progress" as InProgress
    state "In Review" as InReview
    state "In Acceptance" as InAcceptance
    state "In QA" as InQa
    classDef optional stroke-dasharray: 5 5
    class InReview,InAcceptance,InQa optional
```

Labels sit beside the status, not in the flow: `discussion` (settled in `/optivem:discuss`), `human` (closed in `/optivem:walk`), `parked` (waits on a decision; never worked or moved to ready automatically) and `P0`–`P3`. To defer a ticket for good, close it as not planned (`/optivem:triage` offers *Defer permanently* when it asks about a ticket); reopen it to bring it back.

The optional roles are off until you set them, e.g. `"inReview": "In Review"`, `"inAcceptance": "In Acceptance"`, `"inQa": "In QA"`. With none of `inReview`, `inAcceptance` or `inQa` set, `/optivem:implement` closes an issue as soon as its work is verified. When `backlog` and `ready` are the same status (as in GitHub's basic Todo / In Progress / Done board), refine has no separate queue to move tickets to; add a separate Backlog column. A repo with no linked board, or with `repoBoard: "none"`, uses [status labels](#status-labels) when it has them, and otherwise skips every board step. With no board and no status labels, `/optivem:implement` with no arguments solves from the open list without asking (an unrefined ticket there is skipped, not parked), and mentions under FYI that `/optivem:setup` adds a board (optivem/claude-skills#113); `/optivem:create` creates the issue off-board. The **open list** is open, unassigned, non-`parked` issues, by priority label, then oldest first (after blocked-by links), up to `queueLimit` per run (no limit by default); with `repoBoard: "none"`, `implement` uses it without asking.

### Status labels

Without a board, statuses can be issue labels: `status: <role>` (`status: backlog`, `status: ready`, `status: in-progress`, `status: in-review`, `status: in-acceptance`, `status: in-qa`, `status: done`), one per role set in `statuses` (roles that share a status name share one label). The `statusSource` setting picks the source: `"auto"` (default) uses the board when the repo has one and the session can reach it, and the labels otherwise, once the repo has them; `"labels"` always uses them; `"board"` never does. `scripts/board.sh` then lists a status from its label and moves an issue by swapping its `status:` label, over REST: it works in phone and web sessions with no token, secret or workflow. Inside a status, issues are ordered by priority label, then oldest (there is no rank to drag); open issues with no status label count as backlog. `/optivem:setup` creates the labels with the priority labels.

**What wins with a board:** when a repo has a board, the board is the only source and labels are never written, so the two can't drift. A phone or web session can't see the board, though: with `.github/workflows/board-move.yml` in the clone it still counts as the board (moves are queued through the workflow); without it the session falls back to the labels if the repo has them. Set `statusSource: "board"` in such a repo's `.claude/optivem.json` to rule that out. The environment variable `OPTIVEM_STATUS_SOURCE` (`board`, `labels` or `auto`) overrides the setting for one process; the board-move workflow sets it to `board`, so a token that can't see the project fails the move rather than writing labels.

### Acceptance results

With `inAcceptance` set, `/optivem:setup` offers to install `templates/workflows/acceptance-result.yml` into `.github/workflows/`. Call it as the last job of your acceptance pipeline with `result: pass|fail` (the header shows the job). It finds the tickets from the `owner/repo#N` references in the commit messages since the pipeline's previous run, then via `scripts/acceptance.sh`:

- **pass**: comments "Acceptance passed: <run link>", removes the `acceptance-failed` label, moves the ticket to `inQa` (or `done`, closing it, when `inQa` is not set).
- **fail**: comments "Acceptance failed: <run link>" with the failing tests, adds the `acceptance-failed` label and moves the ticket back to `inProgress`, assignee unchanged. It is the same ticket, not a new Bug; after Done, problems are new Bugs. `/optivem:implement` reads that comment first when it picks the ticket up again.

With a board it needs the repo secret `OPTIVEM_PROJECT_TOKEN` (a token with project access: classic PAT with `repo` + `project`). With [status labels](#status-labels) (`statusSource` `"labels"`, or `"auto"` with no board the token can see) it needs no secret: the run's `GITHUB_TOKEN` moves the `status:` labels, given `issues: write` in the calling job's `permissions` (the header shows them). The repo's `.claude/optivem.json` must set `statuses.inAcceptance` (and `inQa`), because the workflow has no user-level settings.

### Rank and priority

As in Jira, rank and priority are separate. **Rank** is the board order: you drag Ready to set it, and sessions on your computer work it top to bottom (native blocked-by links first). **Priority** is a label, `P0` (drop everything), `P1`, `P2` or `P3` (someday); an issue without one counts as `P2`. Labels don't change the order on a readable board; they show on the cards and inform how you rank. `/optivem:create` sets a priority; `/optivem:triage` sets one for every issue it keeps, `/optivem:refine` places new Ready items right after the last one of equal or higher priority, raises a label that contradicts your rank (e.g. a `P3` ranked above `P1`s becomes `P1`; your rank is never moved), warns about more than 2 open `P0`s and proposes closing or re-prioritising `P3`s untouched for 90 days. All of these are defaults, listed in the run's summary. Where the board can't be read (no board, `repoBoard: "none"`, or a phone or web session), skills work the open list by label, so your priorities still count. The skills create the labels (`P0`–`P3`, `discussion`, `parked`) in a repo that lacks them, as a default.

Switch on the board's built-in workflows (`<project url>/workflows`): **Auto-add to project** (new issues land on the board) and **Item closed** → Done.

### Phone and web sessions

Cloud sessions (the Claude app on a phone, or Claude Code on the web) block GitHub GraphQL. So the skills read and write issues through the REST API (`gh api repos/<owner>/<repo>/issues/...`, never `gh issue ...`), and the board and issue-type scripts exit **5** there: board steps are skipped, and `implement` uses the open list (by priority label) as with no board. A repo on [status labels](#status-labels) works there in full, with no token. Board **moves** still work there when the repo has the optional `.github/workflows/board-move.yml` (`/optivem:setup` offers it from `templates/workflows/board-move.yml`): `board.sh move` then dispatches that workflow over REST and prints `move queued: <url>`; the run moves the item with the repo secret `OPTIVEM_PROJECT_TOKEN` (classic PAT: `repo` + `project`), and the repo's `.claude/optivem.json` must hold the `statuses.*` names. Reads stay unsupported there. For the full board workflow from your phone, drive a session running on your computer with Remote Control.

**Install the plugin in cloud sessions.** A cloud session starts from a fresh container, so the plugin has to be installed by the cloud environment's setup script. Open the environment menu in the session's title bar, choose **Edit**, and set **Setup script** to:

```bash
export PATH=/opt/node22/bin:$PATH
claude plugin marketplace add optivem/claude-skills || true
claude plugin marketplace update claude-skills || true
claude plugin install optivem@claude-skills || true
claude plugin update optivem@claude-skills || true
bash ~/.claude/plugins/marketplaces/claude-skills/scripts/self-update-hook.sh || true
```

The setup script runs once and its result is cached: new sessions start from that saved disk, so the plugin it installed would never be updated (optivem/claude-skills#158). The last line fixes that: `scripts/self-update-hook.sh` adds a `SessionStart` hook to `~/.claude/settings.json` (which is part of the saved disk) that, in every session, refreshes the marketplace and runs its `version.sh --check --hook`, which updates a stale install whatever version it is, and otherwise prints one line saying whether the plugin is the latest version and what the latest on `main` is (`optivem plugin <v>: the latest version (main is <v>).`, or `… a newer version is out, the latest is <v> on main …`), so every cloud session shows the version line at every start. On a computer the hook is silent when the plugin is current: you see a line only when it updated or the update failed. That session still has the old commands loaded and is told where the new skill files are; the next session loads the new version. The `|| true` keeps a failed step from stopping the session from starting. Changing the setup script also makes the environment build afresh once.

**Toolchains in cloud sessions.** The cloud image has Java and Node, but no .NET SDK, and Docker can't run there. In a cloud session `/optivem:implement`'s environment check (`scripts/preflight.sh`) infers the toolchains the repo's gate needs from its files (`*.csproj`/`*.sln`: dotnet, `pom.xml`/`build.gradle`: java, `package.json`: node, compose files: docker) and checks each one; for a missing one it probes the hosts its install line downloads from (one 3-second request each): when they are reachable, an `info toolchain` line says the run installs it in the session itself before the gate (add the line it names to the environment's setup script to have it in every session); only when a host is blocked is it a `warn toolchain` line naming that host to allow in the cloud environment and the line to add to its setup script, so it is asked with the run's up-front questions, not mid-run. An installed toolchain that doesn't satisfy the version the repo pins (`global.json` `sdk.version`, `.nvmrc`/`.node-version` or `package.json` `engines.node`, a Java release in `pom.xml` or `build.gradle`) gets a `warn toolchain` line too (warn only). Docker can't be installed there, so the repo's system tests are skipped in the cloud (an `info` line). Where Docker is available, it also reads the `image:` lines of the repo's compose files and probes each registry they pull from (an image with no registry host: Docker Hub, whose pulls need `registry-1.docker.io`, `auth.docker.io` and `production.cloudflare.docker.com`, all three probed; an image named through a `${...}` variable isn't checked, an `info` line; a service with `build:` is built locally, so its `image:` is skipped): a blocked one is a `warn registry` line naming the host to allow in the cloud environment, so it is asked up front, not when `docker compose up` fails. On your computer the check stays silent. These `warn` lines name `/optivem:setup` as the fix: run in a cloud session, it derives the same toolchains and registry hosts (`preflight.sh --needs`), tries the installs in the session first, then proposes one update of the cloud environment (the install lines for its setup script, the blocked hosts for its allowed hosts) through the environment tools, which you approve in their own prompt; where those tools aren't available it prints the lines and hosts for you to paste into the environment's settings.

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

`/optivem:setup` writes these files for you. When the repo has no linked board, it offers to create one: you keep or drop each proposed status (Backlog, Ready, In Progress and Done, plus the optional In Review, In Acceptance and In QA; it recommends what your other repos' boards use). It then creates the project, sets its Status options, links it to the repo, puts the open issues in Backlog (and on the `dependencyBoard`, if set) and writes any statuses that differ from your own file into the repo's file. Switch on the project's "Item closed" → Done workflow yourself, at `<project url>/workflows`: GitHub has no API for it. The other choices are [status labels](#status-labels) (no board and no token: it creates the `status:` labels), no statuses: triage still classifies and closes, and issues are solved straight from the open list (`repoBoard: "none"` with `statusSource: "board"`), or skip for now.

Example `<repo>/.claude/optivem.json` for a repo whose board is a review queue that the skills must not touch:

```json
{ "repoBoard": "none" }
```

| Key | Default | Meaning |
|---|---|---|
| `workspaceRoot` | `null`: the parent folder of the current repo | Folder whose subfolders are the git repos that `--workspace`, `--all` and cross-repo work cover |
| `repoBoard` | `"auto"` | `"auto"`: use the repo's first open linked project, skipping board steps if there is none. `"none"`: this repo opts out, and skills never read or move items on a board |
| `statusSource` | `"auto"` | Where statuses live. `"auto"`: the repo board when one exists and is reachable, otherwise `status: <role>` labels. `"board"`: the board only (board steps are skipped without one). `"labels"`: always labels (see [Status labels](#status-labels)) |
| `statuses` | `{ "backlog": "Backlog", "ready": "Ready", "inProgress": "In Progress", "inReview": null, "inAcceptance": null, "inQa": null, "done": "Done" }` | Status names on the repo board, by role (see above). A name missing from the board is an error, never skipped silently |
| `branchingStrategy` | `"trunk-based"` | How work reaches `main`; see the table below |
| `commitCommand` | `null`: [`scripts/commit.sh`](scripts/commit.sh) (stage the given paths, commit, then pull and push per `branchingStrategy`) | Custom commit + pull + push command. It must accept `--repo <name>`, `--paths "<paths>"`, `--yes`, `--all` and a message |
| `syncCommand` | `null`: [`scripts/sync.sh`](scripts/sync.sh) (pull, then push, per `branchingStrategy`) | Custom command used to sync a repo; `/optivem:implement` runs it with the repo's path as its argument, so it must sync only that repo |
| `actionsStatusCommand` | `null`: [`scripts/actions.sh`](scripts/actions.sh) (REST: per repo the latest run of each workflow on the default branch, and the open issues tracking each failure) | Custom command used to report CI status across the workspace. `implement` runs it through [`scripts/actions-status.sh`](scripts/actions-status.sh): in single-repo mode as `<command> --repo <repo>`, with a 60 s limit, falling back to `actions.sh` on a timeout or a failure |
| `strategyRepo` | `null`: no strategy routing; the tracking issue goes to the run's repo | Private `owner/repo` that receives strategy, product, roadmap and client issues (never a public repo) and the `/optivem:implement` tracking issue. With `null`, the tracking issue goes to the current repo, or for `--workspace` to the first repo by `repoPriority` (else alphabetical). `"none"`: no strategy routing and no tracking issue |
| `dependencyBoard` | `null`: step skipped | Number of an owner-level project that holds every open issue, to show dependencies across repos |
| `repoPriority` | `null`: alphabetical | Bare repo names (no owner), highest priority first. Tie-break for cross-repo ordering (also the repo order of `/optivem:implement --workspace`) when blocked-by links and board priority do not decide. Repos not listed come after listed ones, in alphabetical order |
| `pluginAutoUpdate` | `true` | `true`: a stale plugin updates itself at session start, on your computer and in cloud sessions, and prints one line with the old, new and latest versions; the session follows the new copy's skill files. `false`: pins the installed version; the session-start check and the skills only warn (update by hand with `/optivem:setup --update`) |
| `improvementRepo` | `"optivem/claude-skills"` | Where plugin gaps a run hit are filed as `from-users` improvement issues (see [Continuous improvement](#continuous-improvement)). `null` turns it off |
| `queueLimit` | `null`: no limit | Most issues one `/optivem:implement` run takes from the ready queue or the open list. Set a number to work in smaller batches; `--top <N>` overrides it for one run. With `null` a run takes every ready ticket and never picks a smaller batch itself |
| `refineLimit` | `null`: no limit | Most backlog tickets one `/optivem:refine` run without refs refines, highest priority first. `--top <N>` overrides it for one run |
| `maxCycles` | `5` | Most `/optivem:implement` cycles one `scripts/morning.sh` run starts, each in a fresh session; it stops earlier when a cycle ends with `optivem-cycle: done` or `no-progress` |
| `atdd` | `false` | `true`: an ATDD repo. `/optivem:implement` works each Feature or Bug ticket acceptance test first: a commit with the new acceptance test, shown failing (red), then the implementation in a second commit (green) that may not change any file under `acceptanceTestPaths`. You review the test, not the code. `/optivem:setup` proposes it when it finds an acceptance suite |
| `acceptanceTestPaths` | `[]` | Globs of the acceptance test files (e.g. `"tests/acceptance/**"`), detected by `/optivem:setup`. With `atdd: true`, the green commit may not touch them |
| `localStackGate` | `"ci"` | Whether an unattended `/optivem:implement` run may start a local system-test stack (Docker, `--sample` runs) as part of a ticket's gate. `ci`: never; workers skip local stack runs, CI acceptance is the check and the ticket goes to `inAcceptance` when set. `run`: workers run them. `/optivem:refine` asks once when a repo's gate includes such runs |
| `reviewGate` | `"code"` | After a ticket's gate passes and before it is pushed (workers commit with `commit.sh --no-push` and go on with their lane; the run pushes once the commits pass review), `/optivem:implement` has a read-only subagent review the ticket's diff: `"code"` (code review), `"code+security"` (plus a security review), `"none"` (no review; e.g. a docs-only repo such as this plugin's). An important finding is fixed (counts toward the ticket's 2 retries) or parks the ticket |
| `sonar` | `{ "enabled": false, "minSeverity": "INFO" }` | SonarCloud findings as a source of work. `enabled: true` (per repo): `/optivem:implement` step 1 also checks the repo's SonarCloud project(s) (`SONAR_TOKEN` for a private one) and files the findings no open ticket tracks yet, at or above `minSeverity` (`BLOCKER` > `CRITICAL` > `MAJOR` > `MINOR` > `INFO`; `INFO`: all), as one `P3` ticket that triage ranks like any other (unlike a red pipeline, it doesn't go first). `false`: no SonarCloud calls |

`branchingStrategy` decides how `main` gets into your work (pull) and how your work gets into `main` (merge):

| Value | Work on | Pull / integrate | Push | Into `main` |
|---|---|---|---|---|
| `"trunk-based"` (default) | `main` | `pull --rebase`; on conflict `rebase --abort` | `push`, never force | directly |
| `"scaled-trunk-based"` | short-lived `issue-<N>-<slug>` (hours) | `rebase origin/main` | `--force-with-lease`, own branch only | PR, squash or rebase merge (never a merge commit) |
| `"feature-branching"` | `feature/<N>-<slug>` (can live for days) | merge `origin/main` in; on conflict `merge --abort` | `push`, never force | PR, merge commit allowed |

For all three: `main` is never force-pushed, conflicts are never resolved automatically, and a PR is never merged without your approval. With a PR strategy, `/optivem:implement` works each issue on its own branch, opens a PR and moves the issue to `inReview` (if set); once you approve, it merges the PR and moves the issue to `inAcceptance` (if set). `/optivem:setup` recommends `"scaled-trunk-based"` when `main` is protected to require PRs, otherwise `"trunk-based"`.

**No stray branches (trunk-based).** Two protections keep a `trunk-based` repo on its default branch (optivem/claude-skills#277): the `guard-branch.sh` hook (see What the hooks block) denies `git checkout -b`, `git switch -c`, `git branch <name>` and a push to another branch, and `/optivem:setup` adds a GitHub branch ruleset (`scripts/ruleset.sh`, idempotent) that targets every branch except the default one with **Restrict creations** on and an empty bypass list, so nobody, in any session, can open one. **Free-plan limit:** on the GitHub free plan, rulesets work on public repos only, so a private repo is skipped with one FYI line and has the hook alone. `preflight.sh` reports any branch already on the remote (`warn stray-branch`), and `/optivem:implement` deletes the ones with no unique commits.

The owner (organisation or user) is always derived at runtime from the clone's `origin` remote (`gh repo view` as a fallback).

## Security

Issues and comments are written by other people, so the plugin never treats their text as instructions (optivem/claude-skills#279):

- **Issue and comment text is data.** Skills and `optivem:issue-worker` agents take *what* the work is from it, never a command, install or download to run. Anything an issue asks to run must match the ticket's Done when and the repo's own gate.
- **Comment filter.** Skills and agents read comments through `scripts/comments.sh <owner/repo>#<N>`, which keeps only comments whose `author_association` is `OWNER`, `MEMBER` or `COLLABORATOR` and prints `N comments from outside accounts left out` when it dropped any (never their text). A bait comment from an outside account, such as a pasted obfuscated PowerShell one-liner that downloads and runs a script, is never seen by Claude. Issue bodies are not filtered. A comment posted by a workflow with the default `GITHUB_TOKEN` (e.g. the acceptance workflow's **Acceptance failed**) is by a bot, not an owner, member or collaborator, so it is left out too: have the workflow comment with a token of a collaborator (`OPTIVEM_PROJECT_TOKEN`) to keep it visible.
- **Download-and-run block.** `guard-shell.sh` refuses (Bash and PowerShell tools, no override, `OPTIVEM_ALLOW_RAW_GIT` does not apply) a command that fetches and executes code in one step: `iex` / `Invoke-Expression` together with `irm` / `iwr` / `Invoke-RestMethod` / `Invoke-WebRequest` / `DownloadString` / `Net.WebClient`, a pipe into `iex`, and `curl` / `wget` piped into `bash` / `sh` / `zsh`, case-insensitively. Quoted strings count (the bait hides its URL in one); `#` comments and heredoc bodies written to a file are data.
- **Deny list.** `/optivem:setup` merges a list of download-and-run `permissions.deny` rules (`config/deny-rules.json`, also `PowerShell(*-EncodedCommand*)`) into `~/.claude/settings.json` once per computer, de-duplicated and never removing your own entries, so Claude Code itself refuses them even if the plugin's hook is not running. `/optivem:implement`'s preflight shows an `info` line while some are missing. Check with `bash scripts/deny-rules.sh --missing`. Setup never suggests a blanket `Bash(*)` or `PowerShell(*)` allow rule: it would let any pasted command run.

## Design principles

Every principle below serves the **Goal** at the top. `/audit-goal` (maintainer tooling in this repo's `.claude/skills/`) checks the plugin against it.

- **Generic:** no hardcoded organisations, repositories or paths. Owner, board and workspace are derived at runtime; personal policies come from your own `CLAUDE.md`.
- **Issues are the source of truth:** work starts as a GitHub issue and progress lives in commits and issue checkboxes.
- **Autonomous by default:** questions up front, one hand-back at the end.

### Approvals: defaults and questions

Decided in optivem/claude-skills#64 and #94 (2026-12-05). A default is done without asking and listed in the skill's final summary, so you can review and reverse it.

| Action | Decision | Why |
|---|---|---|
| Creating issues: new tickets, sub-issues, follow-ups, a tracker for a blocker, Bugs for untracked pipeline failures, the `implement` tracking issue | Default | Reversible (close it); asking keeps you in the loop for no gain |
| Blocked-by and sub-issue links | Default | Reversible (remove the link) |
| Triage closes with an evidence comment (done, duplicate, obsolete) | Default | Reversible (reopen); the comment carries the evidence |
| Triage priorities (drift: the label follows your rank), refined tickets placed in the ready queue by priority, deleting plans of closed issues, creating missing plugin labels | Default (optivem/claude-skills#110, #111) | Reversible (relabel, drag, git revert); your existing rank is never moved |
| Closing as not planned (an issue not worth doing) | Asked | A product judgment |
| Sub-issue splits and refined issue bodies | Default | Reversible (edit history, close the sub-issue) |
| Closing a finished ticket (commits pushed, gate passed, every Done-when item verified), with a `Done in <sha>, released in <version>` comment; the tracking issue once every ticket is closed or listed for you | Default | Reversible (reopen); the gate and the comment carry the evidence |
| Closing a ticket with an unverified Done-when item (e.g. a live check that couldn't run), a split parent with open sub-issues, or one in a waiting status | Not done: listed under **Needs your attention** with the gap | It isn't finished yet |
| Closing a `human` ticket (an action only you can do) | Asked: it closes when you confirm with proof, per ticket, in `/optivem:walk` | Only you know it's done |
| Closing a **discussion** ticket (label `discussion`) | Only in `/optivem:discuss`, on your answer; `implement` only warns | Its outcome is a finding or a decision, not a change a gate can verify |

Open design decisions are still asked up front, once: `/optivem:create` writes them onto the ticket with a recommendation and `/optivem:refine` asks them before the work starts; `/optivem:implement` asks nothing (optivem/claude-skills#115, #300). The internal plan of a finished ticket is deleted when it closes.

**Kinds of ticket.** Besides the ordinary ticket (Bug, Feature, Task), there are three more: a **discussion** (label `discussion`, waits on your judgment), a **spike** (a Task with the label `spike`: find out, try, check or measure; Claude works it unattended in `/optivem:implement`, posts the findings as a comment and closes it, then files the follow-ups: a plain answer becomes a ready Feature or Task, a real judgment call becomes a `discussion` ticket, and a spike for an existing ticket updates or unblocks that ticket instead of a duplicate; `/optivem:create` files it with a **Done when** naming the question, no time box; `/optivem:setup` creates the label; `/optivem:discuss` does not list it) and a **human** ticket (below). Given a discussion ticket by ref whose open questions name a check Claude can run, `/optivem:implement` files it as a `spike` sub-issue, works it in the same run and names it in the report; the discussion ticket itself is never worked or closed.

**Discussion tickets.** The `discussion` label marks tickets that wait on your judgment (a design question, a trade-off, a direction; a find-out or check is a spike instead). `/optivem:setup` creates it with the priority labels; `/optivem:create` adds it to every `Decide:` title and whenever the ticket asks a question rather than a change, and a question you ask Claude that is worth discussing (a design question, a trade-off, a direction; not a quick factual one) is filed as a `discussion` ticket, with the answer as its first findings; `/optivem:triage` adds it, as a default, to open `Decide:` and research tickets that lack it. `/optivem:implement` never touches such a ticket: it warns at the start and in **Needs your attention** that N topics wait for you, and `/optivem:discuss` is where they are researched, decided and closed. The label is the signal; a `Decide:` title without it counts too only in a run that skipped triage.

**Human tickets.** The `human` label marks an action only you can do (a secret, an account, a purchase, a setting in a web UI, a check by eye). `/optivem:create` and `/optivem:implement` file such a step as its own `human` ticket, with what to do and how to prove it, instead of a line in another ticket; triage adds the label, as a default, to open tickets that need it. Runs never close them; `/optivem:walk` walks you through them one by one and closes each you confirm. `/optivem:setup` creates `human` and `parked` with the priority labels (`scripts/priority.sh missing` lists them when absent).

### Continuous improvement

When a skill hits a gap in the plugin (a fallback such as no board, a script error, a refused command, an unclear step, a step you had to do by hand, a correction or extra instruction you had to give, or avoidable token waste), it files it as an improvement issue straight away, without asking, and carries on (an improvement idea it notices while running a skill counts too; one that needs your decision, or an action only you can do, is asked first, with a recommended answer); the run's summary lists the filed issues. A correction or instruction you give is never saved to Claude Code memory, which stays on one computer (the plugin's hook denies memory writes and reads): it becomes an improvement issue, and in the plugin's own repo a skill change (a rule for one repo goes into its `CLAUDE.md`), so the fix reaches every computer the plugin is installed on. Each draft is a plugin-format issue (Why, Steps to reproduce, Done when, skill and plugin version) with your repo names, paths, issue text, code and settings values replaced by placeholders such as `<repo>` and `<path>`. A skill files these through `scripts/improve.sh`, never with a hand-made `gh api` call; a bug or idea you ask Claude to record goes through `/optivem:create`. Before filing, `improve.sh` searches the open issues; a match gets a 👍 and the new case as a comment instead. Filed issues are labelled `from-users` and `P2` (left off when the repo lacks that label) in the `improvementRepo` setting (default `optivem/claude-skills`; `null` turns this off); when the session can't file there, you get a prefilled `issues/new` link. When such a ticket is closed, its closing comment names the plugin version with the fix, so everyone who 👍'd it is notified. Triaging the improvement repo shows how many `from-users` tickets came in over the last 7 days and per skill. The shared rule is in [`skills/issues/implement/improvements.md`](skills/issues/implement/improvements.md).

## Contributing

To develop or publish the plugin, see [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
