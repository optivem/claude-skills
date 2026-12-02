# claude-skills

Generic [Claude](https://claude.com/claude-code) skills for issue-driven, trunk-based development, packaged as an installable Claude Code plugin.

> **Status: work in progress.** The skills are being extracted and generalised; see [#1](https://github.com/optivem/claude-skills/issues/1).

## What's inside (planned)

| Skill | What it does |
|---|---|
| `create-issue` | Turn an idea, bug or hand-off into a well-formed GitHub issue |
| `issue-triager` | Empty a project board's Inbox: plan, close or merge each issue |
| `solve-issues` | Work issues end to end: pre-flight, implement, verify, commit, propose closing |
| `fix-bug` | Root-cause a failure (CI run, log, stack trace) and file or fix it |
| `create-plan`, `refine-plan`, `review-plan`, `explain-plan`, `execute-plan`, `coordinate-plans` | Plan and execute work that is too big for a single issue |
| `commit`, `sync`, `commit-push-all`, `sync-all`, `check-actions` | Commit, sync and check CI across one or many repos |
| `fix-sonar-warnings` | Fix open SonarCloud issues for a project |

Plus one agent, `issue-worker`, that implements a single issue on behalf of `solve-issues` and `execute-plan`.

## Install (once released)

```
/plugin marketplace add optivem/claude-skills
/plugin install optivem@claude-skills
```

Skills then run as `/optivem:<skill>`, e.g. `/optivem:solve-issues`.

## Design principles

- **Generic:** no hardcoded organisations, repositories or paths. Owner, board and workspace are derived at runtime; personal policies come from your own `CLAUDE.md`.
- **Issues are the source of truth:** work starts as a GitHub issue and progress lives in commits and issue checkboxes.
- **Autonomous by default:** questions up front, one hand-back at the end.
