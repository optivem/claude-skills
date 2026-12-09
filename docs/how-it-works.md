# How it works

Internals of the plugin for users who want to know what a run does. The commands are listed in the [README](../README.md); the settings are in [Settings](settings.md); the rules for changing the plugin are in [CONTRIBUTING.md](../CONTRIBUTING.md).

## Out-of-date warning and self-update

**Out-of-date warning**: a `SessionStart` hook and the first step of every skill run `scripts/version.sh --check` (one 3-second fetch of `plugin.json` on `main`, cached for 5 minutes in your temp folder, so a release made during a session is still seen; silent when current or offline). When a release needs a new allow rule that your settings lack (`preflight.sh --allow-rules`, run when the session starts in a git clone), the hook says so in one line, e.g. `2.5.0 needs 1 new allow rule (Bash(...)): run /optivem:setup`; it never writes your settings itself (optivem/claude-skills#256). When the installed version is older, **the hook updates the plugin itself**, on your computer as in a cloud session (optivem/claude-skills#167), and prints one line: `optivem plugin updated from <old> to <new> on this computer (the latest on main is <latest>)`, then tells Claude to follow the new copy's skill files for the rest of the session. Only when the update fails does it say how to update by hand (`/optivem:update`, then `/reload-plugins`; in a cloud session `claude plugin update optivem@claude-skills`, then a new session, never setup). To pin the installed version, set `"pluginAutoUpdate": false` in `~/.claude/optivem.json` (see [Settings](settings.md)): the hook then only warns. In a cloud session the environment's setup script runs once and new sessions start from its cached result, so the install would otherwise stay old; the user-level hook from `scripts/self-update-hook.sh` (see [Phone and web sessions](#phone-and-web-sessions)) does the same from any installed version, and a lock keeps the two hooks from updating twice (optivem/claude-skills#158). That session still has the old commands loaded, so the hook tells Claude to follow the new copy's skill files; the next session loads the new version (optivem/claude-skills#124). A skill repeats that line at the top of its output, so a run in a long-open session warns too.

## How `/optivem:implement` runs

- **Environment** (`scripts/preflight.sh`): settings files, gh login and scopes, repo access, board, the commit/sync/close allow rules, the `deferred` label, where the tracking issue goes, missing clones, a clone on another branch than `main` in a trunk-based repo (e.g. a cloud session's own branch: it switches to `main` when the working tree is clean, since the repo's `branchingStrategy` wins, and records it on the tracking issue), in a cloud session the toolchains the repo's files ask for (dotnet, java, node, docker) and the image registries its compose files pull from (see [Phone and web sessions](#phone-and-web-sessions)), an installed plugin older than `main` (updated without asking, and the run continues on the new copy's skill files, also in a script-started run; only a failed update means a new session); what you can fix (`warn`, `fail`) is asked in `/optivem:refine` and listed under **Needs your attention** here (a `fail` skips that repo), and what the run handles or this session can't fix (`info`, e.g. a board unreachable from a cloud session) only under FYI.
- **No questions**: every question was asked in `/optivem:refine` (one numbered list, then each decision one by one, up to 4 per dialog, numbered "Question N of M"; every question names its ticket and says what you see today and after the change, recommended option first; no "accept all"; also in `/optivem:triage`); refine researches its topics and pre-flights its tickets first, asks all their questions in one sitting with no writes between two questions beyond each answer's `## Decisions` line, then applies everything. The pre-work checks run in a read-only Sonnet subagent, so their reads stay out of the main session.
- **Unattended** from the start: it decides every technical choice itself (recorded under `## Decisions`), commits each checklist step on its own, and **defers** a ticket, then moves on: before a step with a hard-to-undo choice (a public interface or behaviour, deleting or migrating data, spending money, security) it writes the question and a recommended answer on the ticket, ticks the done steps and moves it to the backlog for `/optivem:unblock`, which returns it to Ready to resume at its first unticked step; a refused commit or a ticket that isn't refined goes back to Ready with a comment.
- **Steps on the ticket**: a ticket's technical steps are the `## Steps` checklist in its body, ticked as each step's commit lands, and notes found mid-work go on the ticket as comments, so every session and computer sees them. There are no plan files: `/optivem:refine` splits a big ticket into sub-issues, and a run converts a legacy `plans/<N>-*.md` into sub-issues the first time it meets one.
- **One cycle per run**: a message you send during the run is filed as ticket(s) for the next cycle, not acted on, unless it says stop or "do X now". In a run a script started (`OPTIVEM_RUN=script`: `scripts/morning.sh` or the scheduled workflow; a run you start by hand prints neither line and ends with the Verdict and Next), the summary's last line is `optivem-cycle: continue`, `done` (no workable ticket left) or `no-progress` (the cycle closed nothing), preceded by `optivem-tracking: <owner/repo>#<N>`; `scripts/morning.sh` reads them to start the next cycle or stop.
- **No CI wait**: a ticket is finished on its local gate; the run pushes and moves on, never waiting for CI, and the hand-back lists the pushed commits as *CI not awaited*. A CI failure is filed as a `P0` Bug right away by the repo's pipeline-bug caller (optivem/actions `file-pipeline-bug`, added by `/optivem:setup`), and the next run's pipelines step picks it up at the head of the queue, with no pipeline scan (optivem/claude-skills#468, #525).
- **Solve order**: pipeline Bugs, then blocked-by links, then board order (no board: the open list by priority label); `--workspace` adds the dependency board and `repoPriority` across repos.
- **Stage and Next**: every question and every report of `/optivem:triage`, `/optivem:refine` and `/optivem:implement` starts with its stage (`Triage ·`, `Refine ·`, `Implement ·`) and every report ends with a **Next:** line naming the next command (optivem/claude-skills#332).
- **Progress**: `N of M (x%)` and the time left (projected from the measured pace, the fixed estimates until a ticket has finished: small ~10 min, medium ~30, big ~90) in `/optivem:implement` (each ticket, mirrored in the tracking issue) and `/optivem:refine` (each question and ticket); `/optivem:triage` shows `N of M (x%)` on its questions and applying, with no time left. A table (ticket, lane, model, estimate, status, elapsed, tokens, commit) reprinted as each ticket finishes and kept in the tracking issue; the final summary (and every other skill's report) opens with a one-line **verdict** (fine or not), then **Needs your attention** (numbered, each with a recommended answer, or "nothing"), then **FYI**: every decision made for you, and the actual tokens each subagent reported, compared with the previous run.

## Lanes

Tickets that touch the same files, or files the gate compiles as one unit (one package or module), form a **lane**: one worker runs them in order (blockers first). Lanes come from each ticket's `Touches:` line, which `/optivem:refine` writes; without one, implement guesses from the code (optivem/claude-skills#543). Lanes run in parallel, so two tickets that edit a shared file never run at the same time (small edits wait for the final pass, below). A multi-repo run (`--workspace`, or several `--repo`) works the repos in parallel too: different repos never share files, so each repo's tickets get their own lane and worker. Each ticket still gets **its own commit**, even inside a lane, for traceability, a revert per ticket and a gate per ticket. Exceptions: changes that can't be separated get one commit naming both refs, and the version bump is its own commit, once per run. **Shared files** don't tie tickets into one lane when a ticket only needs a small edit there (a row, a bullet, a reference; always so for the shared doc tables: the `CONTRIBUTING.md` Layout table, the `README.md` commands table, any similar list a repo names): workers do their main work in parallel lanes, leave those edits out and report them, and once every lane has finished the run applies them all in one serial final pass, then runs the gate and commits (the doc rows in one docs commit naming every ticket ref, next to the version bump), so a conflicting late edit fails the gate and never ships. With two or more lanes in one clone, workers commit locally (`commit.sh --no-push`) and the run pushes once no worker is running, so no pull stashes another lane's edits mid-work; `commit.sh` and `sync.sh` also take a per-clone lock (`.git/optivem.lock`) around commit, pull and push.

A worker runs in the foreground unless the session has other work on separate files meanwhile, so a turn never ends while a worker's edits are uncommitted: in cloud sessions the environment's Stop hook asks to commit whenever a turn ends with uncommitted changes, and those changes are a worker's unfinished ticket.

## Layout

Skills are grouped in folders by area under `skills/` (`issues/`: `create`, `triage`, `refine`, `implement`, `board`, `unblock`, `plugin-feedback`, `kickoff`, `characterize`; `git/`: `commit`, `sync`, `wrap-up`; `maintenance/`: `setup`, `version`); the folder doesn't change the command name (`/optivem:<name>`). Each skill keeps the text of a mode or step that not every run needs in a supporting file beside it (e.g. `implement/pipelines.md`, `implement/sonar.md`), read only at that step, so it costs no context otherwise.

`evals/`: Skill eval suite for `claude plugin eval` (a prompt.md plus graders/*.md per case); runs in CI when the ANTHROPIC_API_KEY secret is set (optivem/claude-skills#87).

## Hooks

The plugin's hooks (`hooks/hooks.json`) handle four events: `SessionStart` (the version check and self-update, and the general working rules, below), `PreToolUse` (the guards in the table), `PostToolUseFailure` (logs failed plugin script calls) and `PermissionDenied` (records auto-mode denials). The `PreToolUse` hooks enforce six rules at zero token cost. A blocked call fails with a message naming the right tool. They cannot be turned off.

| Blocks | Instead |
|---|---|
| Raw `git commit`, `git push`, `git pull` (Bash and PowerShell tools, also `git -C <dir> ...`) | `/optivem:commit` or `/optivem:sync` |
| `Agent` calls with `isolation: "worktree"` | Run the agent without worktree isolation |
| `gh api` calls on a `/contents/` path | Clone the repo locally and read the files there |
| `git checkout -b`, `git switch -c`, `git branch <name>` and `git push` to a branch other than the default one, in a repo whose `branchingStrategy` is `trunk-based` (`guard-branch.sh`; allowed under the other strategies; reading commands like `git branch -a` and `git switch main` pass) | Work on the default branch (optivem/claude-skills#277) |
| Download-and-run commands (`iex` / `Invoke-Expression` with `irm` / `iwr` / `DownloadString`, a pipe into `iex`, `curl` / `wget` piped into a shell), whatever the case, quoted strings included; **no override** | Run it yourself, outside Claude, if you really mean it (see Security below) |
| Claude Code memory reads and writes (tools ending in `memory_write`, `memory_append`, `memory_str_replace`, `memory_delete`, `memory_list`, `memory_read`): memory stays on one computer | An improvement ticket, a skill change in the plugin's repo, or the repo's `CLAUDE.md` |

Other git commands (`status`, `log`, `diff`, `fetch`, `add`, `rebase --continue`, ...) and `gh optivem commit` are not affected. To allow raw git, start the command line with `OPTIVEM_ALLOW_RAW_GIT=1` (PowerShell: `$env:OPTIVEM_ALLOW_RAW_GIT=1;`); the single leading prefix allows every git command on that line. The plugin's own plain-git fallbacks use it; otherwise Claude uses it only when you explicitly ask for a single git operation. A subagent (such as `implementer`) never gets it: the hook refuses the prefix there (optivem/claude-skills#188).

A second `SessionStart` hook (`scripts/session-rules.sh`) loads the plugin's general working rules into every session (`hooks/session-rules.md`, about 300 tokens): fail fast, keep TODOs, no hardcoded local paths, mark a recommended option, cheaper tool first, issues not plan files, gh for remote work and sparing API calls. A repo's own `CLAUDE.md` wins where it differs. The rest of the general rules live where they apply: the guards above, the skills, and the version bump in `/optivem:implement` (optivem/claude-skills#471).

A `PermissionDenied` hook (`scripts/record-denial.sh`) records each call that auto mode's classifier denies (not your own denials or deny rules) as one line in `<repo>/.git/optivem-denied.log` (outside a repo: `~/.claude/optivem-denied.log`): time, tool, the command or path, and the reason. It does not ask for a retry, so the denial stands; an unattended `/optivem:implement` run reads the log after each ticket, defers that ticket with the denial in its comment and **Needs your attention**, and carries on. Claude Code documents this event for hooks in general; plugin hooks use the same schema, but plugin support for it is not stated explicitly.

A `PostToolUseFailure` hook (`scripts/record-error.sh`) logs each failed Bash or PowerShell call that ran a plugin script and whose output has the script's own error line (not a `diff`/`git` in the same command, a usage error, or a GitHub 404/422; optivem/claude-skills#528) to `~/.claude/optivem-errors.log`, cleaned of home paths, so a skill can offer to file it (see [Continuous improvement](#continuous-improvement)). It never blocks anything; `"improvementFiling": "off"` turns it off.

## Allow the commit, sync, close and issue scripts

In auto mode Claude Code judges each shell call on its own, and it has refused unattended commits (even through `scripts/commit.sh`) and closing a finished or approved ticket while letting the same command through elsewhere. An explicit allow rule is resolved before that check, so commits and closes stop being refused (closes go through `scripts/close.sh`, which comments, then closes). `/optivem:setup` checks for them and, on one yes per computer, adds them to your `~/.claude/settings.json`, so they cover every repo on that computer and survive plugin updates:

```json
{ "permissions": { "allow": ["Bash(bash */scripts/commit.sh*)", "Bash(bash */scripts/sync.sh*)", "Bash(bash */scripts/close.sh*)", "Bash(bash */scripts/issue.sh*)"] } }
```

With a custom `commitCommand` or `syncCommand` (e.g. a gh extension's `commit` and `sync`), the run commits and syncs through it, so setup adds a rule for each too, e.g. `"Bash(gh optivem commit*)"`. In a cloud session your user file isn't kept: the rules go in the environment's setup script, or in the repo's committed `.claude/settings.json`. `/optivem:implement` never asks about them: when some are missing it says so once under FYI, with this fix.

To check: `bash scripts/preflight.sh --allow-rules <repo>` (from the plugin folder) prints the rules still missing, nothing when all are there; or run `/permissions` in a session and look for them under **Allow**. Without them, `/optivem:implement` defers a ticket whose commit is refused, leaves a ticket whose close is refused open under **Needs your attention** with the ready-to-run `close.sh` command, and carries on with the others.

## Unattended morning run

`scripts/morning.sh` runs `/optivem:implement` headless (with `OPTIVEM_RUN=script` set, so the run always files a tracking issue) in **cycles**, each a fresh `claude -p` session (state lives in issues and commits, so tokens don't pile up), until a cycle's last line says `optivem-cycle: done` or `no-progress` (or is missing), or the `maxCycles` setting (default 5) is reached; `--once` runs one cycle. Each cycle's output is saved to `~/.claude/optivem-runs/implement-<time>-c<cycle>.log`. At start it prints `optivem plugin: installed <v>, latest <v> on main`, and a warning when the installed plugin is older. In the plugin's own repo, between cycles, it updates the installed plugin (`scripts/version.sh update`) only when `claude plugin validate .` passes there, so the next cycle runs the new skills. Install its launcher once, `optivem-morning` in `~/.local/bin` (or the folder you pass after `--install`); the launcher finds the installed plugin with `claude plugin list` on every run, so it keeps working after updates:

When the loop stops at `maxCycles` (or on no-progress) with work left, `morning.sh` comments on the run's tracking issue (`--tracking owner/repo#N`, else the one the cycle named on its `optivem-tracking:` line, else the newest open `Implement run` issue in `strategyRepo` or the repo) with why it stopped and what is left, and sends a phone push through a short `claude -p` with the PushNotification tool where available.

**Two sessions instead of one flow**: refine with you present in one chat (`/optivem:refine`, one queue of questions), and `/optivem:implement` looping unattended in another (`morning.sh` above). `/optivem:triage --unattended` and `/optivem:refine --unattended` ask nothing: a question is written onto its ticket as an unticked `- [ ]` under `## Open questions` with a recommended answer (never taken for you), or filed as a `decision` ticket, and the ticket is not readied; every ticket waiting on you is listed with `/optivem:refine <refs>` (or `/optivem:refine`, which asks the decision tickets in its single queue).

```sh
bash "$(claude plugin list --json | jq -r '.[] | select(.id == "optivem@claude-skills") | .installPath')/scripts/morning.sh" --install
optivem-morning -C ~/code/api                 # one repo
optivem-morning -C ~/code/api --workspace     # every repo in the workspace
```

It runs `claude -p "/optivem:implement ..." --permission-mode auto --max-turns 300 --max-budget-usd 25`, plus `--permission-prompts none` (Claude Code v2.1.259+; on older versions update Claude Code to get it) so a call that would prompt is denied instead of waiting. Change the limits with `--max-turns N` and `--max-budget-usd X`; the budget is a client-side estimate that includes subagents and can overshoot. The limits apply per cycle. `--dry-run` prints the command and the cycle cap.

`/optivem:implement` asks nothing (refine asks before): it defers a ticket that isn't refined or meets a hard-to-undo choice (with its recommended answer), defers a ticket whose commit is refused, and works the rest (see `implement` above). It posts the final summary, with its **Needs your attention** list, on the tracking issue, so you can read it from your phone. Add the allow rules above first (`/optivem:setup`, once per computer); the run starts with `scripts/preflight.sh`, which lists what is missing (`/optivem:refine` asks about what you can fix while you are there; missing allow rules only show under FYI).

To start it every morning, use a local scheduled task, since the session needs your clones and your `gh` login:

- **cron** (Linux, macOS): `crontab -e`, then `0 7 * * 1-5 cd ~/code/api && PATH=/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin optivem-morning`. Cron has a short `PATH`; include the folders of `claude`, `gh`, `git` and `jq`.
- **Task Scheduler** (Windows): a daily task whose action is `"C:\Program Files\Git\bin\bash.exe"` with arguments `-lc "cd ~/code/api && ~/.local/bin/optivem-morning"`, set to run only when you are logged on (it needs your Claude and `gh` logins).

## Scheduled loops

`scripts/loop.sh` is one wake-up of a loop (`triage`, `refine` or `implement`), run by the OS scheduler. It first asks `scripts/gate.sh`, a free check with `gh` only and no AI, whether the loop has work (exit 0 work, 1 none, 3 an error, never read as "no work"), and starts `claude -p` (`/optivem:triage --unattended`, `/optivem:refine --unattended` or `/optivem:implement`, with `--permission-mode auto`, `--max-turns` and `--max-budget-usd`) only when it does, so an empty wake-up costs no AI turn. A lock per loop and clone (in the clone's git dir) keeps a loop from starting while its previous run is still going: the wake-up prints `still running` and exits 0. Install the launcher once, then schedule it:

```sh
bash "<plugin>/scripts/loop.sh" --install     # copies it to ~/.local/bin/optivem-loop
optivem-loop refine -C ~/code/api
```

- **cron**: `*/5 * * * * optivem-loop implement -C ~/code/api` (triage hourly, refine every 30 minutes, implement every few minutes; include the folders of `claude`, `gh`, `git` and `jq` in `PATH`).
- **Task Scheduler**: `schtasks /Create /SC MINUTE /MO 30 /TN optivem-refine-api /TR "\"C:\Program Files\Git\bin\bash.exe\" -lc 'optivem-loop refine -C ~/code/api'"`.

Each started run logs to `~/.claude/optivem-runs/<loop>-<time>.log`. Every wake-up, skipped or run, also adds one line to `~/.claude/optivem-runs/loops.log` (time, clone, loop, outcome, exit code, duration, reason).

## Unattended runs on GitHub Actions

Without your computer on, `templates/workflows/implement.yml` runs `/optivem:implement` on GitHub Actions (with `OPTIVEM_RUN=script`), through [`anthropics/claude-code-action`](https://github.com/anthropics/claude-code-action), which installs this plugin from its marketplace: every weekday at 05:00 UTC, on a manual dispatch, and when one of your pipelines fails on the default branch (`workflow_run`), so the Bug the pipeline-bug caller filed for the failure is worked first. `/optivem:setup` offers to add it to `.github/workflows/` with your pipelines' workflow names filled into `workflow_run.workflows`, linted with [actionlint](https://github.com/rhysd/actionlint) when it is installed (`scripts/implement-workflow.sh`; add a pipeline later: add its name there).

- **Secret**: `ANTHROPIC_API_KEY` under the repo's Actions secrets. Runs are billed to that key.
- **Limits**: one cycle per run, capped at `--max-turns 200` and `--max-budget-usd 10` (change them in `claude_args`; the budget is an estimate that includes subagents and can overshoot), 120 minutes, one run at a time. Tools are pre-allowed (`--permission-mode dontAsk`), so nothing waits on a prompt.
- **Board**: the default `GITHUB_TOKEN` can't see GitHub projects, so the run finds no board. Use [status labels](#status-labels) (`statusSource` `"labels"`, or `"auto"` with the labels), or add the `OPTIVEM_PROJECT_TOKEN` secret (classic PAT: `repo` + `project`), which the workflow then uses for `gh`, git and the board; without either it works the open list by priority label.
- **Settings**: the run has no `~/.claude/optivem.json`; it reads only the repo's `.claude/optivem.json`.
- **Plugin version**: the last step logs `optivem plugin: installed <v>, latest <v> on main`, with a warning annotation when the run used an older version than `main`.

Check it once with **Run workflow** on the Actions tab and read the tracking issue it posts.

## The board workflow

A repo's board is its first open linked GitHub project. Its `Status` field plays these roles, named by the `statuses` setting, in board order:

| Role | Default | What happens there |
|---|---|---|
| `backlog` | Backlog | New issues land here (`/optivem:create`); not refined yet. `/optivem:triage` sorts it by priority |
| `ready` | Ready | Refined and selected for development (GitHub's native **Todo**), in board order: `/optivem:refine` moves each ticket here once its Done when, open questions and split are settled, placed by priority |
| `inProgress` | In Progress | `/optivem:implement` with no arguments takes only the `ready` queue and moves each issue here while working |
| `inReview` (optional) | none | Code review: where `/optivem:implement` moves an issue when its work is done and waits for a person to review the code. On trunk-based repos review usually happens inside In Progress, so leave it off |
| `inAcceptance` (optional) | none | Where `/optivem:implement` moves an issue once its commits are pushed, while the pipeline runs the acceptance tests. `implement` stops there: gh-optivem's pipeline or a person moves it on |
| `inQa` (optional) | none | Manual testing after acceptance (functional, exploratory, sign-off). Usually reached by a pipeline workflow; a person sets Done |
| `done` | Done | Closed work |

How a ticket moves, and which command moves it (the optional waiting states are dashed):

```mermaid
stateDiagram-v2
    direction LR
    [*] --> Backlog: /optivem:create
    Backlog --> Backlog: /optivem:triage (priority, labels)
    Backlog --> Done: /optivem:triage closes done, obsolete, duplicate (each only after your yes)
    Backlog --> Ready: /optivem:refine (questions answered, Done when, split)
    Ready --> InProgress: /optivem:implement claims it
    InProgress --> Ready: deferred (a decision, a refused commit, not refined)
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

Labels sit beside the status, not in the flow: `decision` (settled in `/optivem:refine`'s single queue), `human` (closed in `/optivem:unblock`), `deferred` (waits on a decision; never worked or moved to ready automatically) and `P0`–`P3`. To defer a ticket for good, close it as not planned (`/optivem:triage` offers *Defer permanently* when it asks about a ticket); reopen it to bring it back.

The optional roles are off until you set them, e.g. `"inReview": "In Review"`, `"inAcceptance": "In Acceptance"`, `"inQa": "In QA"`. With none of `inReview`, `inAcceptance` or `inQa` set, `/optivem:implement` closes an issue as soon as its work is verified. When `backlog` and `ready` are the same status (as in GitHub's basic Todo / In Progress / Done board), refine has no separate queue to move tickets to; add a separate Backlog column. A repo with no linked board, or with `repoBoard: "none"`, uses [status labels](#status-labels) when it has them, and otherwise skips every board step. With no board and no status labels, `/optivem:implement` with no arguments solves from the open list without asking (an unrefined ticket there is skipped, not deferred), and mentions under FYI that `/optivem:setup` adds a board (optivem/claude-skills#113); `/optivem:create` creates the issue off-board. The **open list** is open, unassigned, non-`deferred` issues, by priority label, then oldest first (after blocked-by links), up to `queueLimit` per run (no limit by default); with `repoBoard: "none"`, `implement` uses it without asking.

## Status labels

Without a board, statuses can be issue labels: `status: <role>` (`status: backlog`, `status: ready`, `status: in-progress`, `status: in-review`, `status: in-acceptance`, `status: in-qa`, `status: done`), one per role set in `statuses` (roles that share a status name share one label). The `statusSource` setting picks the source: `"auto"` (default) uses the board when the repo has one and the session can reach it, and the labels otherwise, once the repo has them; `"labels"` always uses them; `"board"` never does. `scripts/board.sh` then lists a status from its label and moves an issue by swapping its `status:` label, over REST: it works in phone and web sessions with no token, secret or workflow. Inside a status, issues are ordered by priority label, then oldest (there is no rank to drag); open issues with no status label count as backlog. `/optivem:setup` creates the labels with the priority labels.

**What wins with a board:** when a repo has a board, the board is the only source and labels are never written, so the two can't drift. A phone or web session can't see the board, though: with `.github/workflows/board-move.yml` in the clone it still counts as the board (moves are queued through the workflow); without it the session falls back to the labels if the repo has them. Set `statusSource: "board"` in such a repo's `.claude/optivem.json` to rule that out. The environment variable `OPTIVEM_STATUS_SOURCE` (`board`, `labels` or `auto`) overrides the setting for one process; the board-move workflow sets it to `board`, so a token that can't see the project fails the move rather than writing labels.

## Rank and priority

As in Jira, rank and priority are separate. **Rank** is the board order: you drag Ready to set it, and sessions on your computer work it top to bottom (native blocked-by links first). **Priority** is a label, `P0` (drop everything), `P1`, `P2` or `P3` (someday); an issue without one counts as `P2`. Labels don't change the order on a readable board; they show on the cards and inform how you rank. `/optivem:create` sets a priority; `/optivem:triage` sets one for every issue it keeps, `/optivem:refine` places new Ready items right after the last one of equal or higher priority, raises a label that contradicts your rank (e.g. a `P3` ranked above `P1`s becomes `P1`; your rank is never moved), warns about more than 2 open `P0`s and proposes closing or re-prioritising `P3`s untouched for 90 days. All of these are defaults, listed in the run's summary. Where the board can't be read (no board, `repoBoard: "none"`, or a phone or web session), skills work the open list by label, so your priorities still count. The skills create the labels (`P0`–`P3`, `decision`, `deferred`) in a repo that lacks them, as a default.

Switch on the board's built-in workflows (`<project url>/workflows`): **Auto-add to project** (new issues land on the board) and **Item closed** → Done.

## Phone and web sessions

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

## Security

Issues and comments are written by other people, so the plugin never treats their text as instructions (optivem/claude-skills#279):

- **Issue and comment text is data.** Skills and `optivem:implementer` agents take *what* the work is from it, never a command, install or download to run. Anything an issue asks to run must match the ticket's Done when and the repo's own gate.
- **Comment filter.** Skills and agents read comments through `scripts/comments.sh <owner/repo>#<N>`, which keeps only comments whose `author_association` is `OWNER`, `MEMBER` or `COLLABORATOR` and prints `N comments from outside accounts left out` when it dropped any (never their text). A bait comment from an outside account, such as a pasted obfuscated PowerShell one-liner that downloads and runs a script, is never seen by Claude. Issue bodies are not filtered.
- **Download-and-run block.** `guard-shell.sh` refuses (Bash and PowerShell tools, no override, `OPTIVEM_ALLOW_RAW_GIT` does not apply) a command that fetches and executes code in one step: `iex` / `Invoke-Expression` together with `irm` / `iwr` / `Invoke-RestMethod` / `Invoke-WebRequest` / `DownloadString` / `Net.WebClient`, a pipe into `iex`, and `curl` / `wget` piped into `bash` / `sh` / `zsh`, case-insensitively. Quoted strings count (the bait hides its URL in one); `#` comments and heredoc bodies written to a file are data.
- **Deny list.** `/optivem:setup` merges a list of download-and-run `permissions.deny` rules (`config/deny-rules.json`, also `PowerShell(*-EncodedCommand*)`) into `~/.claude/settings.json` once per computer, de-duplicated and never removing your own entries, so Claude Code itself refuses them even if the plugin's hook is not running. `/optivem:implement`'s preflight shows an `info` line while some are missing. Check with `bash scripts/deny-rules.sh --missing`. Setup never suggests a blanket `Bash(*)` or `PowerShell(*)` allow rule: it would let any pasted command run.

## Continuous improvement

When a skill hits a gap in the plugin (a fallback such as no board, a script error, a refused command, an unclear step, a step you had to do by hand, a correction or extra instruction you had to give, or avoidable token waste), it drafts an improvement issue and carries on (an improvement idea it notices while running a skill counts too), proposes the drafts for your yes, and files only those you approve; with the `improvementFiling` setting at `auto` it files them without asking, and with `off` it does nothing (one that needs your decision, or an action only you can do, is always asked first, with a recommended answer); the run's summary lists the filed issues. A `PostToolUseFailure` hook (`scripts/record-error.sh`) logs each failed call of a plugin script to `~/.claude/optivem-errors.log` (time, plugin version, skill, script, command, exit code and the last 20 lines of the error; your home path becomes `<user>` and what follows it `<path>`; failures of other commands are ignored); `implement`, `board` and `/optivem:plugin-feedback` offer the logged errors in one line, grouped by error, and file them on your yes, then empty the log. A correction or instruction you give is never saved to Claude Code memory, which stays on one computer (the plugin's hook denies memory writes and reads): it becomes an improvement issue, and in the plugin's own repo a skill change (a rule for one repo goes into its `CLAUDE.md`), so the fix reaches every computer the plugin is installed on. Each draft is a plugin-format issue (Why, Steps to reproduce, Done when, skill and plugin version) with your repo names, paths, issue text, code and settings values replaced by placeholders such as `<repo>` and `<path>`. A skill files these through `scripts/improve.sh`, never with a hand-made `gh api` call; a bug or idea you ask Claude to record goes through `/optivem:create`. Before filing, `improve.sh` searches the open issues; a match gets a 👍 and the new case as a comment instead. Filed issues are labelled `from-users` and `P2` (left off when the repo lacks that label) in the `improvementRepo` setting (default `optivem/claude-skills`; `null` turns this off); when the session can't file there, you get a prefilled `issues/new` link. When such a ticket is closed, its closing comment names the plugin version with the fix, so everyone who 👍'd it is notified. Triaging the improvement repo shows how many `from-users` tickets came in over the last 7 days and per skill. The shared rule is in [`skills/issues/implement/improvements.md`](../skills/issues/implement/improvements.md).

## Updating by hand: details

`claude plugin update` refreshes the marketplace and installs the newer version; `claude plugin list` shows the result (`optivem@claude-skills`, `Version: <v>`). `claude plugin marketplace update claude-skills` on its own only refreshes the marketplace's catalog and leaves the installed version as it was. Start a new session (or `/reload-plugins` in an open one) to load the update. `/optivem:update` is typed by you: Claude never runs it on its own, so its description costs no context. `/optivem:setup` also shows the installed and the latest version and offers to update when they differ.

## The workspace repo list

The default scope can come from a git-tracked `scope.json` at the top of one repo, the **home repo**: `{"repos": ["home", "claude-skills", ...]}`, bare repo names that match folders under the workspace root, in priority order. With no issue refs, `--repo` or `--workspace`, `/optivem:implement`, `refine`, `triage`, `board` and `unblock` work exactly the repos it lists, in its order, from any repo (`--repo` still narrows it); without the file the scope is the current repo. `--workspace` is unchanged: the `.code-workspace` folders (else every git subfolder), in `repoPriority` order, and it never reads the file. `workspace.sh --scope` lists the repos (it finds the file in the root's direct git subfolders; two files are an error; a listed repo that is not cloned is reported, never skipped silently); `--source` names the file the run used, and `--generate-code-workspace` prints a `.code-workspace` file generated from it. A repo not listed is worked only when named with `--repo`.
