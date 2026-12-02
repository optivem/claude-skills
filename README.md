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

```
/plugin marketplace update claude-skills
/plugin update optivem@claude-skills
```

Then restart Claude Code (or run `/reload-plugins`) to load the new version. Outside a session, the same commands work as `claude plugin marketplace update claude-skills` and `claude plugin update optivem@claude-skills`. After an update that adds settings, run `/optivem:setup` again.

## What's inside

| Skill | What it does |
|---|---|
| `setup` | Check prerequisites and create your settings files, working out values from your boards and workspace and confirming each with you |
| `create-issue` | Turn an idea, bug or hand-off into a well-formed GitHub issue |
| `issue-triager` | Empty a project board's Inbox: plan, close or merge each issue |
| `solve-issues` | Work issues end to end: pre-flight, implement, verify, commit, propose closing |
| `fix-bug` | Root-cause a failure (CI run, log, stack trace) and file or fix it |
| `create-plan`, `refine-plan`, `review-plan`, `explain-plan`, `execute-plan`, `coordinate-plans` | Plan and execute work that is too big for a single issue |
| `commit`, `sync`, `commit-push-all`, `sync-all`, `check-actions` | Commit, sync and check CI across one or many repos |
| `fix-sonar-warnings` | Fix open SonarCloud issues for a project |
| `token-audit` | Review skills, agents and `CLAUDE.md` files (including its own) for token waste and propose behaviour-preserving cuts |

Plus one agent, `issue-worker`, that implements a single issue on behalf of `solve-issues` and `execute-plan`.

## Prerequisites

| Needed by | Prerequisite |
|---|---|
| all skills | `git`, [`jq`](https://jqlang.org/), and the [`gh` CLI](https://cli.github.com/) authenticated (`gh auth login`) with `repo` and `project` scopes (`gh auth refresh -s project`) |
| `create-issue`, `issue-triager`, `solve-issues` (optional) | A repo board: a GitHub project linked to the repo, with a single-select `Status` field. Without one, these skills still work from issue refs and skip the board steps |
| `commit-push-all`, `sync-all`, `check-actions` | Your repos are cloned side by side under one **workspace** folder |
| `fix-sonar-warnings` | A SonarCloud project bound to the repo; a `SONAR_TOKEN` for private projects |

### The board workflow

A repo's board is its first open linked GitHub project. Its `Status` field plays four roles, named by the `statuses` setting:

| Role | Default | What happens there |
|---|---|---|
| `backlog` | Todo | New issues land here (`/optivem:create-issue`, `/optivem:fix-bug`) |
| `ready` | Todo | Ordered list of what to work on next, in board order. `/optivem:issue-triager` moves issues here from intake, or closes them |
| `inProgress` | In Progress | `/optivem:solve-issues` with no arguments takes the top of the queue and moves it here while working |
| `done` | Done | Closed work |
| `inReview` (optional) | none | Where `/optivem:solve-issues` moves an issue while it waits for CI or a person's check |

When `backlog` and `ready` are the same status (as in GitHub's default board), the triager only closes, merges or marks issues done. If you mark untriaged work with a label instead of a column, set `triageLabel`: new issues get the label, and the triager works from the labelled issues. A repo with no linked board, or with `repoBoard: "none"`, skips every board step.

## Settings

Every setting has a default, and you override only what you need, in two JSON files:

1. `~/.claude/optivem.json`: your own defaults, for every repo.
2. `<repo>/.claude/optivem.json`: overrides for that one repo.

Later wins, key by key: plugin defaults ([`config/defaults.json`](config/defaults.json)), then your file, then the repo's file. Nested objects such as `statuses` merge per key, so a repo can override one status and keep the rest. The schema is in [`config/schema.json`](config/schema.json); add `"$schema"` pointing at it for editor completion. Skills read the effective settings with [`scripts/config.sh`](scripts/config.sh), which you can run yourself to check them:

```bash
bash <plugin-dir>/scripts/config.sh [repo-dir]
```

Example `~/.claude/optivem.json` for a Backlog / Ready / In Progress / In Review / Done board with a `needs-triage` label and a custom commit tool:

```json
{
  "statuses": { "backlog": "Backlog", "ready": "Ready", "inProgress": "In Progress", "inReview": "In Review", "done": "Done" },
  "triageLabel": "needs-triage",
  "commitCommand": "gh my-tool commit",
  "syncCommand": "gh my-tool sync",
  "actionsStatusCommand": "gh my-tool actions status",
  "strategyRepo": "my-org/strategy",
  "dependencyBoard": 29
}
```

Example `<repo>/.claude/optivem.json` for a repo whose board is a review queue that the skills must not touch:

```json
{ "repoBoard": "none" }
```

| Key | Default | Meaning |
|---|---|---|
| `workspaceRoot` | `null`: the parent folder of the current repo | Folder whose subfolders are the git repos that the `*-all` skills and cross-repo work cover |
| `repoBoard` | `"auto"` | `"auto"`: use the repo's first open linked project, skipping board steps if there is none. `"none"`: this repo opts out, and skills never read or move items on a board |
| `statuses` | `{ "backlog": "Todo", "ready": "Todo", "inProgress": "In Progress", "done": "Done", "inReview": null }` | Status names on the repo board, by role (see above). A name missing from the board is an error, never skipped silently |
| `triageLabel` | `null`: triage works from the intake status | Label meaning "not yet triaged". New issues get it, and the triager works from the issues carrying it |
| `commitCommand` | `null`: plain `git` (stage the given paths, `git commit`, `git pull --rebase`, `git push`) | Custom commit + pull + push command. It must accept `--repo <name>`, `--paths "<paths>"`, `--yes`, `--all` and a message |
| `syncCommand` | `null`: `git pull --rebase` then `git push` in each repo | Custom command used to sync the workspace |
| `actionsStatusCommand` | `null`: `gh run list` per repo in the workspace | Custom command used to report CI status across the workspace |
| `strategyRepo` | `null`: no special routing | Private `owner/repo` that receives strategy, product, roadmap and client issues, never a public repo |
| `dependencyBoard` | `null`: step skipped | Number of an owner-level project that holds every open issue, to show dependencies across repos |

The owner (organisation or user) is always derived at runtime with `gh repo view`.

## Design principles

- **Generic:** no hardcoded organisations, repositories or paths. Owner, board and workspace are derived at runtime; personal policies come from your own `CLAUDE.md`.
- **Issues are the source of truth:** work starts as a GitHub issue and progress lives in commits and issue checkboxes.
- **Autonomous by default:** questions up front, one hand-back at the end.

## Contributing

To develop or publish the plugin, see [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
