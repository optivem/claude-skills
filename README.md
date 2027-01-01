# claude-skills

Generic [Claude Code](https://claude.com/claude-code) skills for issue-driven, trunk-based development, packaged as an installable Claude Code plugin named `optivem`.

**Goal:** get from idea to implementation with the least hassle and the least micromanaging of AI. You give Claude the goal and the big picture; it organises the work itself (tickets, order, splits, steps, fixes, commits) and comes back only for what truly needs you.

## Start here: your two windows

You work with two windows per computer, and one command opens both:

- **Autonomous window**: works alone all day. It sorts new tickets, prepares questions and mockups, and implements the ready tickets. It asks you nothing.
- **Human window**: waits for you. Type **1** to talk a new idea into tickets, or **2** to answer the questions that wait for you.

**1. Once per computer**, after [Install](#install): paste this into Git Bash, then run `/optivem:setup` in Claude Code, in the folder of your project.

```bash
plugin="$(claude plugin list --json | tr -d '\r' | jq -r '.[] | select(.id == "optivem@claude-skills") | .installPath' | tr '\\' '/' | head -1)"
bash "$plugin/scripts/day.sh" --install
```

**2. Start**, in Git Bash. The first time, do it in the folder of your project:

```bash
~/.local/bin/optivem-day start
```

It remembers the project, so later the same command works from any folder. It tells you which project and jobs it runs, and says so when something is missing. An existing project needs nothing special: its open GitHub issues are the work.

**3. Stop** (a round already going finishes first):

```bash
~/.local/bin/optivem-day stop
```

### What you see

| Where | What |
|---|---|
| Autonomous window | One line when a job starts a round, finishes it (with its cost) or waits for work. You don't see Claude typing here |
| `/optivem:progress`, in any Claude Code session | Which tickets are being worked on now, and how far they are |
| GitHub | The run's ticket, labelled `run`, lists its tickets and results, also on your phone |
| The log file named in the window | The details of a round, mainly after it has finished |
| Human window | A normal Claude Code chat: you see everything and can type |

**The human window needs no `/clear`**: each choice opens a fresh Claude. When you are done, type `/exit`, and the menu is back for the next choice.

### Several computers or projects

Do step 1 on each computer. One computer does everything, each other one only implements. Say so at its first start, and it remembers that too:

| Computer | First start |
|---|---|
| The main one | `~/.local/bin/optivem-day start` |
| Each other one | `~/.local/bin/optivem-day start --jobs implement` |

They share the work through GitHub: each takes a few tickets at a time and locks them, so two computers never work on the same ticket. Answer the questions on any of them. All of them use the same Claude subscription and the same GitHub limits.

For several projects in one window, add `--repo <owner/repo>` for each to `start` (every time, it is not remembered), or list them in a `scope.json`.

### When it is slow or costs too much

Run only one autonomous window per computer, and no `/optivem:implement` next to it. Every run measures its steps and compares its tokens with a budget; what went wrong or took too much becomes an improvement ticket for the plugin. To see for yourself where the time and tokens of the last 14 days went, per skill and per command, paste this into Git Bash. It uses no tokens and can take several minutes:

```bash
bash "$plugin/scripts/skill-timings.sh"     # set $plugin as in step 1
```

More: [the all-day windows](docs/how-it-works.md#the-all-day-windows).

## Install

```
/plugin marketplace add optivem/claude-skills
/plugin install optivem@claude-skills
```

Skills then run as `/optivem:<skill>`, e.g. `/optivem:implement`, straight away: **setup is optional**. Every setting has a default, a run creates the labels it needs, and a run with no `~/.claude/optivem.json` works in full. Run `/optivem:setup` **once per computer** (cloud sessions: once per cloud environment, through its [setup script](docs/how-it-works.md#phone-and-web-sessions)) and **once per repo** (its settings are committed); with no repo given it covers every repo in your `scope.json`, as triage, refine and implement do, with one confirm for them all (`--repo <name>` or a folder: just those). It is safe to run again: it changes nothing unless something is missing or out of date, and writes only after you confirm a diff. It checks prerequisites, creates your settings and installs the **self-update hook**, so a stale plugin updates itself whenever a session starts. To pin the installed version, set `"pluginAutoUpdate": false` in `~/.claude/optivem.json` (see [Settings](docs/settings.md)): the hook then only warns.

To try a local clone instead: `/plugin marketplace add <path-to-clone>`, then the same install command.

## Update

A stale plugin updates itself when a session starts (**2.0.0 or later**; an older install has no self-update hook: update it once by hand with `claude plugin update optivem@claude-skills` in a terminal and start a new session). To update by hand:

```
/optivem:update
/reload-plugins
```

`/optivem:update` shows the installed and the latest version, updates the plugin when they differ and confirms the new version; `/reload-plugins` loads it (a skill can't reload itself). Without the skill, in a terminal:

```
claude plugin update optivem@claude-skills
claude plugin list
```

Don't type `/plugin update optivem@claude-skills` in a session: `/plugin` has no `update` argument, so it opens the plugin browser, where Enter installs the top result. In cloud sessions there is nothing to run: put the [setup script](docs/how-it-works.md#phone-and-web-sessions) in your cloud environment once. How the self-update and the out-of-date warning work: [How it works](docs/how-it-works.md#out-of-date-warning-and-self-update).

### gh-optivem

Some skills call [gh-optivem](https://github.com/optivem/gh-optivem), a `gh` CLI extension, as `gh optivem`: every commit is `gh optivem commit` and every pull and push `gh optivem sync` (version 1.19.0 or newer; an older or missing one stops them and fails the preflight with the upgrade command). The plugin keeps it current on every computer: `/optivem:update` (and the self-update at session start) installs it when it is missing and upgrades it when a newer release is out, at most once an hour at session start, and prints one `gh-optivem: ...` line when something changed. `"pluginAutoUpdate": false` turns this off too. By hand, in a terminal:

```bash
gh extension install optivem/gh-optivem   # first time on a computer
gh extension upgrade optivem              # later releases
```

Or `bash "<plugin>/scripts/version.sh" gh-optivem`, which does whichever is needed.

In cloud sessions `gh extension install` is blocked, so the plugin's `scripts/cloud-setup.sh`, run from the cloud environment's setup script, builds and installs the latest release instead; it also runs each checked-out repo's own `.claude/cloud-setup.sh`: see [Phone and web sessions](docs/how-it-works.md#phone-and-web-sessions). Add that line to the environment's setup script once, and every new container has gh-optivem. Elsewhere `/optivem:update` installs or upgrades gh-optivem even when the plugin itself is current.

## Check the installed version

`/optivem:version` prints the version this session runs, the version on `main`, whether an update is waiting, and the installed and latest gh-optivem (read-only). Without the skill: `/plugin`, then **Installed**, or `claude plugin list` in a terminal. The latest published version is the `version` in [`.claude-plugin/plugin.json`](.claude-plugin/plugin.json) on `main`.

## Commands

Four main commands carry the workflow: **create** tickets, **triage** the backlog now and then, **refine** the top tickets while you are there to answer, then **implement** them unattended. Utilities cover the rest. Details are in each skill's `SKILL.md`; how a run works is in [How it works](docs/how-it-works.md).

**Dashboard**: `gh optivem dashboard` (gh-optivem 1.15.2 or newer; in a clone; add `--workspace` or `--repo <owner/repo>`, `-o <file>`) writes **Optivem Flow**, one self-contained page for your scope with no Claude session and no tokens: one table of ten checks (Setup, Watchers, Trunk, Stale, Blocked, Waiting on you, Ready to build, Not triaged, To refine, Deferred), each a red, yellow or green circle, a count-only status line and the one command that fixes it, with the tickets behind it under "details"; then the ticket counts per status and per repo. It reads only the current state, in about 80 GitHub calls for 7 repos plus one per active pipeline (every pipeline is read), and writes `calls.log` next to the page. Open the file in a browser; run the command again to refresh it. To build it on a fresh machine or publish it, see [Build a workspace dashboard](#build-a-workspace-dashboard).

**When to use which command**: triage → refine → implement: `/optivem:triage` now and then to sort the backlog, `/optivem:refine` while you are there to answer (open topics first, then the top tickets), then `/optivem:implement` unattended. Refine readies everything it can in one sitting; its hand-back (and implement's) names /optivem:refine as Next only when a new run would ready a ticket, otherwise it lists what the remaining tickets wait on. `/optivem:setup <finding>` (e.g. `allow-rules`) applies just the fix a preflight line names.

| Command | What it does |
|---|---|
| `/optivem:characterize` | Cover a legacy app with acceptance tests; `--reference` |
| `/optivem:create` | Turn an idea, bug or failure into tickets; `--repo`, `--type`, `--priority`, `--epic`, `--defer-questions`, `--ideas` |
| `/optivem:fix-pipelines` | Get the red pipelines green, pairing with you until they are; `--repo`, `--workspace`, `--run` |
| `/optivem:implement` | Get work off the board; `--repo`, `--label`, `--workspace`, `--loop`, `--ignore-pipeline`, `--top`, `--started`, `--pipelines`, `--finish`, `--abandon` |
| `/optivem:kickoff` | Take a greenfield idea to its approved use case diagram; `--mockups` |
| `/optivem:mobile-review` | Review from the phone |
| `/optivem:monitor` | Watch running pipelines and say when they finish; `--repo`, `--run` |
| `/optivem:plugin-feedback` | File feedback on the optivem plugin as a ticket |
| `/optivem:progress` | Show where the work stands, read-only, from any session; `--repo` |
| `/optivem:refine` | Get work ready: research what waits on your judgment, check the top backlog tickets (Done when, size, questions, splits), ask every question at once, apply the answers, move tickets to ready; `--repo`, `--label`, `--workspace`, `--top`, `--started`, `--unattended` |
| `/optivem:search` | Find tickets by words; `--open`, `--repo`, `--workspace`, `--scope` |
| `/optivem:triage` | Sort the backlog; `--repo`, `--workspace`, `--include-deferred`, `--unattended` |
| `/optivem:unblock` | Clear what the agent loops wait on, in one sitting; `--pipelines`, `--started`, `--repo`, `--workspace` |
| `/optivem:ux-review` | Review one repo's UX and UI; `--repo`, `--look`, `--reuse` |
| `/optivem:walk` | Renamed to /optivem:unblock; `--repo`, `--workspace` |
| `/optivem:commit` | Commit, pull and push one repo or all dirty ones; `--repo`, `--paths`, `--yes` |
| `/optivem:sync` | Pull and push without committing; `--all` |
| `/optivem:workspace` | Add a repo to this workspace (clone it and add it to the VS Code .code-workspace file) or remove it from there |
| `/optivem:wrap-up` | Wrap up work safely before you stop |
| `/optivem:audit` | Find Claude Code features the workflow doesn't use yet and token waste in skills, agents and CLAUDE.md files; `--features`, `--tokens`, `--repo`, `--workspace`, `--apply`, `--dry-run` |
| `/optivem:cleanup` | Delete leftover lane clones and branches of this repo |
| `/optivem:help` | List the optivem commands and which to use when |
| `/optivem:setup` | Check prerequisites and set up the plugin settings; `--repo`, `--workspace`, `--user-only`, `--repo-only`, `--unattended`, `--loops` |
| `/optivem:update` | Update the optivem plugin to the latest version |
| `/optivem:version` | Show the optivem plugin version and whether an update waits |

Plus two agents that `/optivem:implement` starts: `implementer`, which implements one lane of tickets, and `reviewer`, which reviews its commits read-only before they are pushed.

## Build a workspace dashboard

`gh optivem dashboard` (from [gh-optivem](https://github.com/optivem/gh-optivem): `gh extension install optivem/gh-optivem`, or `gh extension upgrade optivem` for a version before 1.15.2) builds one page across every repo in your workspace's `scope.json` (in the home repo, `{"repos": [...]}`), reading the repos in parallel. It exits 3 when any repo's issues, workflows, a last run, its labels or the run tickets could not be read, or a `scope.json` repo has no clone (the page is still written, with the errors on it), so a build that publishes the page can refuse a half page.

**On your machine**, with your repos cloned side by side, in the home repo: `gh optivem dashboard -o site/index.html`. It uses your `gh` login.

**On a fresh machine or a build server** (no clones, maybe no `gh` or `jq`), set up a workspace with `scripts/dashboard-setup.sh` first, then install gh-optivem and build in it, from the home repo:

```bash
tmp="$(mktemp -d)"
git clone --quiet --depth 1 --branch v<version> https://github.com/optivem/claude-skills "$tmp/plugin"   # a pinned plugin tag
bash "$tmp/plugin/scripts/dashboard-setup.sh" -C . --into "$tmp/ws" > "$tmp/setup.txt"
export PATH="$(sed -n 's/^bin //p' "$tmp/setup.txt"):$PATH"
gh extension install optivem/gh-optivem   # --pin v<version> for a fixed one
out="$PWD/site/index.html"
(cd "$(sed -n 's/^home //p' "$tmp/setup.txt")" && gh optivem dashboard -o "$out")
```

`dashboard-setup.sh` downloads pinned Linux builds of `jq` and `gh` when they are missing, copies the home repo and clones every `scope.json` repo shallow and blob-less (`--repo <name>` for only some, `--owner` for bare names of another owner). It needs `GH_TOKEN` (or a `gh` login) that reads every repo; when implement runs live elsewhere (`homeRepo`), the token must read that repo too. Plugin settings for the build (e.g. `homeRepo`) go in `$HOME/.claude/optivem.json`; point `HOME` at a throwaway folder so a local run never touches your own.

**Publish it on Cloudflare Pages** (free plan: 500 builds a month):

1. In Cloudflare, **Workers & Pages > Create > Pages > Connect to Git**, and pick the home repo.
2. Build command: a script in the home repo with the steps above, writing `site/index.html`; build output directory: `site`.
3. **Settings > Variables and secrets**: add `GH_TOKEN` (encrypted), a token that reads the scope repos.
4. **Settings > Builds > Deploy hooks**: create a hook and store its URL as a repository secret (e.g. `CF_DEPLOY_HOOK`); a scheduled GitHub workflow that POSTs it (e.g. with `optivem/actions/ping-deploy-hook`) refreshes the page.
5. Optionally, put the page behind Cloudflare Access to keep it private.

A failed build keeps the last good page live, so the build script must stop on exit 1 or 3 rather than publish.

## Which stage am I in?

`/optivem:triage`, `/optivem:refine` and `/optivem:implement` start every question and report with the stage name (`Refine · Question 3 of 7 ...`, `Implement · Verdict: ...`) and end every report with a **Next:** line naming the next stage and its command. They also record the running stage in `~/.claude/optivem-stage.json`, which the Claude Code status line can show: `optivem: refine · 3/7 tickets` while a stage runs, `optivem: last: triage, 2h ago` after it. `/optivem:setup` offers to add it to your `statusLine` (the command is `bash scripts/stage.sh statusline-command`'s output).

## Recommended way of working

Two sessions by role, which meet only through the ready queue (optivem/claude-skills#415):

- **Implement session**: start `/optivem:implement` and let it work. Don't refine or discuss there: every message re-sends the whole conversation, so side talk makes each later step cost more, and implement asks nothing anyway.
- **Planning session**: everything that needs you. `/optivem:triage` and `/optivem:refine` to get tickets ready (refine asks every question and decision), `/optivem:create` for new ideas, bugs and questions, `/optivem:unblock` for actions only you can do, and discussions. Filing and refining change no code, so they never clash with the implement session; what you ready there, implement picks up at its next round. `/clear` between topics or rounds.
- **All day, two windows**: `optivem-day start -C <clone>` opens an autonomous window (triage, prepare and implement side by side, each round a fresh Claude) and a human window (ideas and answers); `--jobs implement` on a second computer; the choice is remembered, and `optivem-day stop` ends the loops after their round ([how it works](docs/how-it-works.md#the-all-day-windows)).
- **All-day implement alone**: start the all-day implement loop in its own terminal window: `optivem-morning --watch -C <clone>` (optional `--until 18:00`); it is not tied to a chat session, so /clear or closing chat never stops it; read its progress with /optivem:status.
- **After a run's report**: `/clear` (or a new session) before the next run.
- **Several repos**: the same two sessions with `--workspace` (or `--repo a --repo b`): `/optivem:implement --workspace` in one, `/optivem:triage --workspace` and `/optivem:refine --workspace` in the other.
- **Unattended**: let the scheduled loops be the implement session ([Start the loops](#start-the-loops)) and keep only the planning session open. A loop starts a fresh session each cycle, which is cheaper than looping inside one session (the conversation would grow every cycle).

## Running sessions in parallel

- **`/optivem:implement`, one repo per session**: safe. Each session has its own clone, claims and working tree.
- **`/optivem:refine` in several sessions with disjoint topics or tickets** (different refs, or different `--repo`): safe. A session re-reads each ticket before it asks, and a write re-reads the body before and after, so a lost line is detected and re-written (two writes in the same instant can still race), and one that finds its question already answered keeps the other answer ("already decided elsewhere").
- **`/optivem:refine` alongside `/optivem:implement`**: safe.
- **`/optivem:implement` in two sessions on the same repo**: not supported yet (the same login claims, one shared working tree, run-wide steps done twice). Run it once and let its lanes work in parallel.
- **Several repos at once**: one session is enough, `/optivem:implement --repo a,b` (or `--workspace`).

## Start the loops

| You are | Use |
|---|---|
| Away (overnight, all day) | the scheduled loops: `/optivem:setup --loops` |
| At the keyboard | `/optivem:implement` (ends when the ready queue is done; tickets you refine meanwhile join it by themselves; `--loop` to keep waiting) |

Three scheduled loops can run the board for you on your own computer, each a local job that wakes up on a timer: **triage** daily, **refine** hourly (only while the ready queue holds fewer than `readyTarget` tickets) and **implement** every 15 minutes (the `loopMinutes` setting changes them). Each wake-up first asks a free `gh` check whether its queue has work and starts a windowless `claude -p` only then, so an idle wake-up costs no tokens. The loops hand work to each other only through the tickets: triage writes its findings on a ticket, refine readies it, implement works it. What needs you (a question, a `human` ticket) waits on its ticket for `/optivem:unblock` and `/optivem:refine`.

- **Start**: `/optivem:setup --loops` in the repo (or with `--repo` / `--workspace` for several). It shows the jobs, asks once, and registers them: Task Scheduler tasks under `\optivem\` on Windows (they run with no window), crontab lines on macOS and Linux. Running it again replaces the jobs, never doubles them.
- **Check**: `/optivem:setup --loops list` lists the jobs. Every wake-up, skipped or run, is one line in `~/.claude/optivem-runs/loops.log` (time, repo, loop, `run` or `skipped` and why, exit code, duration), and each started run's full output is in `~/.claude/optivem-runs/<loop>-<time>.log`.
- **Stop**: `/optivem:setup --loops remove`. A run already going finishes on its own.

**One computer**: start the loops there and keep working in a session beside them (`/optivem:create` for new ideas, `/optivem:unblock` and `/optivem:refine` for what the loops leave you); a loop never starts while its previous run is still going.
**Two computers**: start the loops on both, or on the one that stays on and use the other for your own sessions; all work through the same tickets and pushed commits. Each implement round takes its next few ready tickets (the `implement.roundTickets` setting) and leaves the rest; a ticket lock and a `Touches:` comparison keep two computers off the same ticket and the same files.

## Prerequisites

| Needed by | Prerequisite |
|---|---|
| all skills | `git`, [`jq`](https://jqlang.org/) 1.7 or later (jq 1.6 can't parse dates on Windows; to upgrade there: `choco upgrade jq -y` in an elevated shell, or remove the Chocolatey copy and `winget install jqlang.jq`), and the [`gh` CLI](https://cli.github.com/) authenticated (`gh auth login`) with the `repo` scope |
| `create`, `implement` (optional) | Native issue types (Bug, Feature, Task) need a repo owned by an organization with issue types enabled (organization settings → Planning → Issue types). Without them, issues get no type, and no labels are used in their place |
| `commit` (whole workspace), `sync --all`, `--workspace` runs | Your repos are cloned side by side under one **workspace** folder |
| the sonar-findings workflow (`sonar.enabled`) | A SonarCloud project bound to the repo; a `SONAR_TOKEN` Actions secret for private projects |

## Settings

Every setting has a default; you override only what you need in `~/.claude/optivem.json` (all repos) and `<repo>/.claude/optivem.json` (one repo). The full reference is in [docs/settings.md](docs/settings.md).

## Token tips

Day-to-day habits that keep a session cheap (from Anthropic's guidance):

- **`/clear` between unrelated tasks**, since the whole conversation is re-sent with every message; **`/compact`** shrinks a long one you want to keep ([costs](https://code.claude.com/docs/en/costs.md)).
- **`/context` and `/usage`** show where tokens go; `/usage` breaks it down per skill and subagent ([costs](https://code.claude.com/docs/en/costs.md)).
- **`bash scripts/skill-timings.sh`** (in a clone of this repo) shows where time and tokens went per optivem skill over the last 14 days: runs, median and p90 active minutes, model and tool time, requests, cost share, the subagents apart, and the slowest commands. `--days <N>` changes the window, `--min-version <X.Y>` keeps runs of that plugin version or newer. It reads Claude Code's session logs on your computer, costs no tokens, and never prints a prompt, a message or a full command.
- **A lower effort setting for simple tasks**: thinking bills as output, about 5x the price of input ([costs](https://code.claude.com/docs/en/costs.md)).
- **Turn off unused MCP servers** (`/mcp`) and prefer CLI tools, since each server adds its tool list to every message ([costs](https://code.claude.com/docs/en/costs.md)).
- **Keep `CLAUDE.md` under about 200 lines**, with workflow rules in skills, which load only when used ([costs](https://code.claude.com/docs/en/costs.md), [skills](https://code.claude.com/docs/en/skills.md)).

## Plugin errors and improvement tickets

When a plugin script fails (a Bash or PowerShell call that runs one of the plugin's scripts; your own commands are ignored), a hook appends one line to `~/.claude/optivem-errors.log` on that computer: the time, plugin version, skill, script, command, exit code and the last 20 lines of the error, with your home path replaced by `<user>` and the path after it by `<path>`. `/optivem:implement` and `/optivem:plugin-feedback` offer the logged errors in one line and file them in optivem/claude-skills only on your yes, then empty the log; gaps a skill notices itself are proposed the same way. The first offer asks once whether to file without asking from now on. Change it with `improvementFiling` in `~/.claude/optivem.json`: `"ask"` (default), `"auto"`, or `"off"` (nothing is logged, proposed or filed). See [Settings](docs/settings.md).

`scripts/session-summary.sh` groups `~/.claude/optivem-session.log` since the last summary into proposed plugin tickets (weekly, offered at a hand-back; `improvementFiling` ask/auto/off). The log stays on your computer; a proposal holds only counts, kinds and plugin script names.

## More

- [How it works](docs/how-it-works.md): lanes, hooks, allow rules, unattended runs, the board workflow, cloud sessions, security.
- [CONTRIBUTING.md](CONTRIBUTING.md): developing and publishing the plugin, conventions and design principles.

## License

[MIT](LICENSE)
