# claude-skills

Generic [Claude Code](https://claude.com/claude-code) skills for issue-driven, trunk-based development, packaged as an installable Claude Code plugin named `optivem`.

## What's inside

| Skill | What it does |
|---|---|
| `create-issue` | Turn an idea, bug or hand-off into a well-formed GitHub issue |
| `issue-triager` | Empty a project board's Inbox: plan, close or merge each issue |
| `solve-issues` | Work issues end to end: pre-flight, implement, verify, commit, propose closing |
| `fix-bug` | Root-cause a failure (CI run, log, stack trace) and file or fix it |
| `create-plan`, `refine-plan`, `review-plan`, `explain-plan`, `execute-plan`, `coordinate-plans` | Plan and execute work that is too big for a single issue |
| `commit`, `sync`, `commit-push-all`, `sync-all`, `check-actions` | Commit, sync and check CI across one or many repos |
| `fix-sonar-warnings` | Fix open SonarCloud issues for a project |
| `token-audit` | Review skills, agents and `CLAUDE.md` files (including its own) for token waste and propose behaviour-preserving cuts |

Plus one agent, `issue-worker`, that implements a single issue on behalf of `solve-issues` and `execute-plan`.

## Install

```
/plugin marketplace add optivem/claude-skills
/plugin install optivem@claude-skills
```

Skills then run as `/optivem:<skill>`, e.g. `/optivem:solve-issues`.

To try a local clone instead: `/plugin marketplace add <path-to-clone>`, then the same install command.

### Moving from local copies

If you had these skills as local files in `~/.claude/commands/` or `~/.claude/skills/`, delete those copies after installing so each skill exists only once: `solve-issues`, `create-issue`, `issue-triager`, `fix-bug`, `create-plan`, `refine-plan`, `review-plan`, `explain-plan`, `execute-plan`, `coordinate-plans`, `fix-sonar-warnings`, `commit`, `sync`, `commit-push-all` (or `github-commit-push-all`), `sync-all` (or `github-sync-all`), `check-actions` (or `github-check-actions-all`). Then update any `CLAUDE.md` rule that names them to the `/optivem:` form.

## Prerequisites

| Needed by | Prerequisite |
|---|---|
| all skills | `git`, and the [`gh` CLI](https://cli.github.com/) authenticated (`gh auth login`) with `repo` and `project` scopes (`gh auth refresh -s project`) |
| `create-issue`, `issue-triager`, `solve-issues` | Each repo has one linked GitHub project (its **repo board**) with a single-select `Status` field holding the statuses below |
| `commit-push-all`, `sync-all`, `check-actions` | Your repos are cloned side by side under one **workspace** folder |
| `fix-sonar-warnings` | A SonarCloud project bound to the repo; a `SONAR_TOKEN` for private projects |

### The board workflow

Every issue lands in **Inbox**. `/optivem:issue-triager` moves each one to **Next** (an ordered list you set by dragging) or closes it. `/optivem:solve-issues` with no arguments takes the top of Next, moves it to **Now** while working, and it reaches **Done** when closed.

## Settings

All settings are optional. Put them in your own `CLAUDE.md` (user-level `~/.claude/CLAUDE.md` or a repo's `CLAUDE.md`) under a heading named exactly `## optivem plugin settings`, one `key: value` per line. Skills read this section; any key left out uses its default.

```markdown
## optivem plugin settings

- workspace-root: ~/code/my-org
- commit-command: gh my-tool commit
- sync-command: gh my-tool sync
- actions-status-command: gh my-tool actions status
- strategy-repo: my-org/hq
- dependency-board: 29
- board-statuses: Inbox, Next, Now, Done
```

| Key | Default | Meaning |
|---|---|---|
| `workspace-root` | the parent folder of the current repo (`git rev-parse --show-toplevel`, then `..`) | Folder whose subfolders are the git repos that the `*-all` skills and cross-repo work cover |
| `commit-command` | plain `git`: stage the given paths, `git commit`, `git pull --rebase`, `git push` | Custom command used to commit + pull + push. It must accept `--repo <name>`, `--paths "<paths>"`, `--yes`, `--all` and a message, like the default flow |
| `sync-command` | plain `git pull --rebase` then `git push` in each repo | Custom command used to sync the workspace |
| `actions-status-command` | `gh run list` per repo in the workspace | Custom command used to report CI status across the workspace |
| `strategy-repo` | none (strategy items are filed like any other issue) | Private `owner/repo` that receives strategy, product, roadmap and client issues, never a public repo |
| `dependency-board` | none (step skipped) | Number of an owner-level project that holds every open issue to show dependencies across repos |
| `board-statuses` | `Inbox, Next, Now, Done` | The four Status names of each repo board, in that order |

The owner (organisation or user) and the repo board are always derived at runtime: the owner from `gh repo view`, the board as the repo's first open linked project.

## Design principles

- **Generic:** no hardcoded organisations, repositories or paths. Owner, board and workspace are derived at runtime; personal policies come from your own `CLAUDE.md`.
- **Issues are the source of truth:** work starts as a GitHub issue and progress lives in commits and issue checkboxes.
- **Autonomous by default:** questions up front, one hand-back at the end.

## License

[MIT](LICENSE)
