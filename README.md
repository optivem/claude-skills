# claude-skills

Generic [Claude Code](https://claude.com/claude-code) skills for issue-driven, trunk-based development, packaged as an installable Claude Code plugin named `optivem`.

**Goal:** get from idea to implementation with the least hassle and the least micromanaging of AI. You give Claude the goal and the big picture; it organises the work itself (tickets, order, splits, plans, fixes, commits) and comes back only for what truly needs you.

## Install

```
/plugin marketplace add optivem/claude-skills
/plugin install optivem@claude-skills
```

Skills then run as `/optivem:<skill>`, e.g. `/optivem:implement`, straight away: **setup is optional**. Every setting has a default, a run creates the labels it needs, and a run with no `~/.claude/optivem.json` works in full. Run `/optivem:setup` **once per computer** (cloud sessions: once per cloud environment, through its [setup script](docs/how-it-works.md#phone-and-web-sessions)) and **once per repo** (its settings are committed). It is safe to run again: it changes nothing unless something is missing or out of date, and writes only after you confirm a diff. It checks prerequisites, creates your settings and installs the **self-update hook**, so a stale plugin updates itself whenever a session starts. To pin the installed version, set `"pluginAutoUpdate": false` in `~/.claude/optivem.json` (see [Settings](docs/settings.md)): the hook then only warns.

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

## Check the installed version

`/optivem:version` prints the version this session runs, the version on `main` and whether an update is waiting (read-only). Without the skill: `/plugin`, then **Installed**, or `claude plugin list` in a terminal. The latest published version is the `version` in [`.claude-plugin/plugin.json`](.claude-plugin/plugin.json) on `main`.

## Commands

Four main commands carry the workflow: **create** tickets, **triage** the backlog now and then, **refine** the top tickets while you are there to answer, then **implement** them unattended. Utilities cover the rest. Details are in each skill's `SKILL.md`; how a run works is in [How it works](docs/how-it-works.md).

**When to use which command**: triage → refine → implement: `/optivem:triage` now and then to sort the backlog, `/optivem:refine` while you are there to answer (open topics first, then the top tickets), then `/optivem:implement` unattended.

| Command | What it does |
|---|---|
| `/optivem:create` | Turn an idea, bug, failure, hand-off, list or transcript into well-formed GitHub issues in the right repos; `--repo`, `--type`, `--priority` |
| `/optivem:triage` | Sort the backlog: propose closing what is done, obsolete or duplicate with evidence (you approve each), give the rest a priority; `--repo`, `--workspace` |
| `/optivem:refine` | With you present: first what waits on your judgment (discussion tickets, parked decisions), one topic at a time with each answer written on its ticket; then a testable Done when, every open question asked once, big tickets split, ready tickets moved to the ready queue; changes no code |
| `/optivem:implement` | Work the ready queue unattended, asking nothing: red pipelines first, then each ticket implemented, verified, committed and closed (in an `atdd: true` repo it stops at the push: gh-optivem moves and closes the ticket); parks what needs a decision; `--repo`, `--workspace`, `--top <N>`, refs |
| `/optivem:flow` | One session for the whole flow: triage, then refine with you, then implement in fresh background sessions while it refines the next batch; a ticket parked mid-run is reported in the chat and by push notification; `--unattended` asks nothing (each question is left on its ticket as an unticked open question with a recommended answer, or becomes a `discussion` ticket), repeats triage, refine and implement cycles in fresh sessions until `done` or `no-progress`, and lists every ticket waiting on you with the command; `--repo`, `--workspace` |
| `/optivem:board` | Read-only: tickets per board status, red pipelines and what waits on you; `--audit` compares your setup with what Claude Code offers |
| `/optivem:commit` | Commit, pull and push the current repo or every dirty repo (`--sync` pulls and pushes only) |
| `/optivem:plugin-feedback` | File feedback on the plugin as a ticket from any repo |
| `/optivem:walk` | Go through the open `human` tickets one by one and close each you confirm |
| `/optivem:wrap-up` | Wrap up safely: commit and push everything, leave resume notes, say whether it is safe to `/clear` |
| `/optivem:setup` | Check, create or change your settings (safe to re-run); `/optivem:setup "<change>"` changes settings across the workspace |
| `/optivem:version` | Print the installed and latest plugin version (read-only) |
| `/optivem:update` | Update the plugin to the latest version on `main` |
| `/optivem:audit-tokens` | Review a repo's `CLAUDE.md`, `.claude/` and `~/.claude/` for token waste and propose behaviour-preserving edits |

Plus one agent, `implementer`, that implements one lane of tickets on behalf of `/optivem:implement`.

## Which stage am I in?

`/optivem:triage`, `/optivem:refine`, `/optivem:implement` and `/optivem:flow` start every question and report with the stage name (`Refine · Question 3 of 7 ...`, `Implement · Verdict: ...`) and end every report with a **Next:** line naming the next stage and its command. They also record the running stage in `~/.claude/optivem-stage.json`, which the Claude Code status line can show: `optivem: refine · 3/7 tickets` while a stage runs, `optivem: last: triage, 2h ago` after it. `/optivem:setup` offers to add it to your `statusLine` (the command is `bash scripts/stage.sh statusline-command`'s output).

## Running sessions in parallel

- **`/optivem:implement`, one repo per session**: safe. Each session has its own clone, claims and working tree.
- **`/optivem:refine` in several sessions with disjoint topics or tickets** (different refs, or different `--repo`): safe. A session re-reads each ticket before it asks, and a write re-reads the body before and after, so a lost line is detected and re-written (two writes in the same instant can still race), and one that finds its question already answered keeps the other answer ("already decided elsewhere").
- **`/optivem:refine` alongside `/optivem:implement`**: safe.
- **`/optivem:implement` in two sessions on the same repo**: not supported yet (the same login claims, one shared working tree, run-wide steps done twice). Run it once and let its lanes work in parallel.
- **Several repos at once**: one session is enough, `/optivem:implement --repo a --repo b` (or `--workspace`).

## Prerequisites

| Needed by | Prerequisite |
|---|---|
| all skills | `git`, [`jq`](https://jqlang.org/), and the [`gh` CLI](https://cli.github.com/) authenticated (`gh auth login`) with `repo` and `project` scopes (`gh auth refresh -s project`) |
| `create`, `implement` (optional) | A repo board: a GitHub project linked to the repo, with a single-select `Status` field. Without one, these skills still work from issue refs and skip the board steps |
| `create`, `implement` (optional) | Native issue types (Bug, Feature, Task) need a repo owned by an organization with issue types enabled (organization settings → Planning → Issue types). Without them, issues get no type, and no labels are used in their place |
| `commit` (whole workspace), `commit --sync --all`, `board`, `--workspace` runs | Your repos are cloned side by side under one **workspace** folder |
| `implement` with `sonar.enabled` | A SonarCloud project bound to the repo; a `SONAR_TOKEN` for private projects |

## Settings

Every setting has a default; you override only what you need in `~/.claude/optivem.json` (all repos) and `<repo>/.claude/optivem.json` (one repo). The full reference is in [docs/settings.md](docs/settings.md).

## Plugin errors and improvement tickets

When a plugin script fails (a Bash or PowerShell call that runs one of the plugin's scripts; your own commands are ignored), a hook appends one line to `~/.claude/optivem-errors.log` on that computer: the time, plugin version, skill, script, command, exit code and the last 20 lines of the error, with your home path replaced by `<user>` and the path after it by `<path>`. `/optivem:implement`, `/optivem:board` and `/optivem:plugin-feedback` offer the logged errors in one line and file them in optivem/claude-skills only on your yes, then empty the log; gaps a skill notices itself are proposed the same way. The first offer asks once whether to file without asking from now on. Change it with `improvementFiling` in `~/.claude/optivem.json`: `"ask"` (default), `"auto"`, or `"off"` (nothing is logged, proposed or filed). See [Settings](docs/settings.md).

## More

- [How it works](docs/how-it-works.md): lanes, hooks, allow rules, unattended runs, the board workflow, cloud sessions, security.
- [CONTRIBUTING.md](CONTRIBUTING.md): developing and publishing the plugin, conventions and design principles.

## License

[MIT](LICENSE)
