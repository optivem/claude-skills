# Contributing

How to develop and publish the `optivem` plugin.

## Layout

| Path | What it holds |
|---|---|
| `.claude-plugin/marketplace.json` | The marketplace: this repo is its own marketplace (`claude-skills`), listing one plugin, `optivem`, from `./` |
| `.claude-plugin/plugin.json` | The plugin manifest, including its `version` |
| `skills/<area>/<name>/SKILL.md` | One skill each, run as `/optivem:<name>`, with its supporting files beside it (read only at the step that needs them). Five skills: `issues/create-issues`, `issues/implement-issues` (`triage.md`, `pipelines.md`, `plan.md`, `sonar.md`, `rare-paths.md`, `improvements.md`), `issues/status`, `git/commit` (`sync.md`, `stop.md`), `maintenance/setup` (`update.md`). Each area folder (`issues`, `git`, `maintenance`) is listed under `skills` in `.claude-plugin/plugin.json` |
| `.claude/skills/audit-tokens/` | Maintainer tooling for this repo, not shipped with the plugin: a project skill that reviews the plugin's skills and agents for token waste (`/audit-tokens` in a session opened in this repo) |
| `.claude/skills/audit-goal/` | Maintainer tooling, not shipped: evaluates the whole plugin against its Goal (README, top: idea to implementation with the least hassle and micromanaging of AI) from the skills' text and recent runs' tracking issues and `from-users` tickets, and files an improvement ticket per gap (`/audit-goal` in a session opened in this repo) |
| `agents/` | Agents the skills delegate to (`issue-worker`, started by `implement-issues`, one per lane) |
| `config/defaults.json`, `config/schema.json` | Default settings and their schema |
| `scripts/config.sh` | Merges defaults, `~/.claude/optivem.json` and `<repo>/.claude/optivem.json`; skills call it as `${CLAUDE_SKILL_DIR}/../../../scripts/config.sh`. `config.sh --get <key> [dir]` prints one effective value (skills read settings this way); `config.sh --validate <file>` checks a settings file's keys and types against `config/schema.json` (exit 1, one line per error); `setup` runs it before writing |
| `scripts/version.sh` | Prints the installed and the latest plugin version; `version.sh update` runs `claude plugin update optivem@claude-skills`, confirms the result with `claude plugin list` and lists any new settings keys. `setup` (and `setup --update`) calls it |
| `hooks/hooks.json`, `scripts/guard-*.sh` | `PreToolUse` hooks: `guard-shell.sh` blocks raw `git commit`/`push`/`pull` and `gh api` reads of `/contents/` paths (Bash, PowerShell); `guard-agent.sh` blocks `Agent` calls with `isolation: "worktree"`. A command line starting with `OPTIVEM_ALLOW_RAW_GIT=1` may run raw git |
| `scripts/record-denial.sh` | `PermissionDenied` hook (fires only when the auto-mode classifier denies a call): appends `{time, session_id, cwd, tool_name, summary, reason}` (summary: the command, path or URL, 300 chars) to `<repo>/.git/optivem-denied.log` (outside a repo `~/.claude/optivem-denied.log`); never asks for a retry, always exits 0. `--log [dir]` prints the path; `implement-issues` reads and empties it after each ticket |
| `scripts/board.sh` | The repo board: `find`, `list <status>` (board order), `move <item> <status>`, `position <item> [after]`, `create <status>...` (makes the repo's board: project, Status options, repo link), `dep-add <issue>` (adds an issue to the `dependencyBoard` project, no Status; exit 4 when that setting is unset). Takes a status role key or name; exits 3 when the repo opted out (`repoBoard: none`), 4 when it has no open board, 5 when the session blocks GraphQL (e.g. a phone or web session) |
| `scripts/acceptance.sh` | Records an acceptance run on tickets (REST + `board.sh`): `refs` extracts `owner/repo#N` from commit messages on stdin; `pass <run-url> <issue>...` comments, removes the `acceptance-failed` label and moves to `inQa` (or `done`, closing it); `fail <run-url> [--tests <text>] <issue>...` comments, adds the label and moves back to `inProgress`. Called by `templates/workflows/acceptance-result.yml` on GitHub |
| `templates/workflows/` | Workflow files `setup` offers to copy into a repo's `.github/workflows/` (`acceptance-result.yml`, `board-move.yml`) |
| `scripts/commit.sh` | The plain-git `commitCommand`: stages (`--paths`, or tracked files; `--include-untracked`), commits, then runs `sync.sh --autostash` on the repo; `--repo <name\|path>`, `--all` (workspace). Refuses (exit 7) to commit on `main` under a PR strategy. Called by `commit`, `implement-issues` and `issue-worker` |
| `scripts/sync.sh` | Pull then push per the repo's `branchingStrategy` (`--all`: the workspace): `pull --rebase` / rebase on `origin/main` + `--force-with-lease` on your own branch / merge `origin/main` in. Exits 6 on a conflict (rebase or merge aborted), 7 when a push is refused (local commits on `main` under a PR strategy, force-push to a branch with others' commits); never force-pushes `main`. Called by `commit --sync` and `commit.sh` |
| `scripts/workspace.sh` | Lists the git repos in the workspace (`workspaceRoot`, or the parent folder of the current repo) as `<owner/repo> <path>`; `--code-workspace` lists only the repos in the root's `.code-workspace` file; `--missing` lists the folders named there that are not clones |
| `scripts/morning.sh` | Unattended launcher: `claude -p "/optivem:implement-issues --unattended <args>" --permission-mode auto --max-turns 300 --max-budget-usd 25` (both overridable; `--permission-prompts none` when the CLI has it), output saved to `~/.claude/optivem-runs/`; `--dry-run` prints the command; `--install [bin-dir]` copies it as the `optivem-morning` launcher, which (outside a plugin folder) runs the installed plugin's copy found with `claude plugin list --json`. For a local scheduled task (README: Unattended morning run) |
| `scripts/preflight.sh` | Read-only environment check before an unattended run (`implement-issues`): settings files (`config.sh --validate`), gh login and scopes, push access per repo, board reachability, the commit/sync allow rules, the `parked` label, where the tracking issue goes (`strategyRepo`, else the repo; reachable, issues on), missing clones (`--workspace`), and an installed plugin older than `main` (`version.sh`; in the plugin's own repo it says to follow the clone's skill files). One `ok`/`warn`/`fail` line per finding; exit 1 only on a `fail` line |
| `scripts/actions.sh` | GitHub Actions status (REST) for `status` and `implement-issues` (pipelines step): per workspace repo (`--repo`: one) `pass`, `none` or `error`, and per failing workflow (latest run on the default branch) its run and `tracked <#N,…>` (open issues naming the workflow or run id, one search per failure) or `untracked` |
| `scripts/improve.sh` | Continuous improvement (REST) in the `improvementRepo` setting (exit 3 when it is `null`): `version`, `search <words>` (dedupe), `file <title> <body-file>` (label `from-users`, then `board.sh move` to the board's backlog, best effort), `plus-one <N> [<body-file>]`, `link <title> <body-file>` (prefilled `issues/new`), `count` (from-users: last 7 days, open, by skill). `file`/`plus-one` exit 4 with the link or URL when they can't write |
| `scripts/link.sh` | Native issue links (REST): `blocked-by <issue> <blocker>`, `sub-issue <parent> <child>`. Exits 5 when a repo isn't attached to the cloud session |
| `scripts/issue-type.sh` | Native issue type: `<issue>` prints it, `<issue> <Bug\|Feature\|Task>` sets it (GraphQL; `gh issue create` has no `--type`). Exits 3 when the owner has no issue types, 5 when setting it from a session that blocks GraphQL |
| `scripts/priority.sh` | Priority labels `P0`–`P3` (REST): `missing` lists the ones a repo lacks (and `discussion`), `create [--dry-run]` creates them (`setup`, or with approval in `implement-issues` triage / `create-issues`), `set <issue> <P>` swaps an issue's priority label (exit 3 when the repo lacks it), `open-list` prints open, unassigned, non-`parked` issues by label (none = `P2`), then oldest (`implement-issues`) |
| `scripts/lib.sh` | Helpers sourced by `board.sh`, `issue-type.sh`, `link.sh` and `priority.sh`: `repo_of` (owner/repo from the origin remote), `ghs` (`gh` that exits 5 when the session blocks the call or the repo isn't attached to it; set `blocked_msg` first), `die` (keeps an exit 5) and `jqr` (CRLF-safe `jq -r`) |

**Deterministic steps go in `scripts/`; skills keep only the judgment** (what to write, what to ask, how to explain a failure). A command sequence that runs the same way every time (a `gh` query, an id lookup, a board move) belongs in a script that fails loudly with an actionable message, so every skill runs it the same way and it can be tested without Claude. Skills call scripts as `$S/<name>.sh` (see Skill conventions). Issue reads and writes use REST (`gh api repos/<owner>/<repo>/issues/...`), never `gh issue ...`, which uses GraphQL and fails in phone and web sessions; scripts take the repo from `git remote get-url origin`, not `gh repo view`.

## Skill conventions

Skill text is loaded into every session that runs the skill, so these shared rules are written in full only here; each skill carries a one-line form.

- **Scripts path**: a skill says once "`$S` is `${CLAUDE_SKILL_DIR}/../../../scripts`" and then calls `bash "$S/<name>.sh"`. A skill that calls a script only once writes the full path instead.
- **Settings**: `bash "$S/config.sh" --get <key> [<clone dir>]`, one call per value (empty for null; dots for nested keys, e.g. `statuses.ready`; objects and arrays as compact JSON), never the whole JSON piped through `jq`; pass the target repo's clone so its own settings apply.
- **Board exits** (`board.sh`, and `issue-type.sh` for 3 and 5): **3** the repo opted out (`repoBoard: none`) or, for `issue-type.sh`, the owner has no issue types; **4** no open linked board; **5** the session blocks GraphQL (a phone or web session). Skills skip the board step, say so once, and state only what they do differently.
- **Recommended answer**: every question shows the recommended option first, marked `(Recommended)`, with one sentence of why; "go with your recommendation" is approval. Stated in `implement-issues`; other skills point to it.
- **Report format**: every final summary, hand-back and tracking-issue comment opens with a one-line **Verdict** (fine or not), then **Needs your attention** (numbered, each with a recommended answer, or *nothing*), then **FYI** (the details); numbers are explained in plain terms (good or bad, compared with what). Stated in `implement-issues` (Report format); other skills carry a one-line pointer.
- **Plugin gaps**: each skill files gaps as improvement tickets as it runs, without asking, and a user's correction is never only saved to memory (the user works on several computers; the plugin is on all of them), it becomes a ticket and, in this repo, a skill change; the rule is `implement-issues/improvements.md`, pointed to from `implement-issues` ("Plugin gaps"); other skills carry a one-line pointer.
- **Supporting files**: a phase, mode or flag that not every run needs (a merged former skill such as `implement-issues/triage.md` or `commit/stop.md`), and text needed only for a non-default setting (`implement-issues/rare-paths.md`: PR strategies, waiting states), go in a file beside `SKILL.md` that the skill names once and reads only at the step that needs it. A skill called by another skill or a subagent is pointed to by its absolute path.
- **Lanes** (README → Lanes): tickets that touch the same files form a lane, run in order by one worker; lanes run in parallel. One commit per ticket, even inside a lane. Workers run in the foreground (`run_in_background: false`) unless the orchestrator has independent work on other files, so no turn ends with a worker's edits uncommitted (a cloud session's Stop hook asks to commit them).
- **User-started skills** (`setup`, which also holds `--update`) set `disable-model-invocation: true`, so their description isn't loaded into every session. Every other description (`create-issues`, `implement-issues`, `status`, `commit`) is 250 characters or less. A user-only mode of a model-invocable skill (`commit --stop`) says in its text that it runs only when the user typed it.
- **Two main commands**: new workflow behaviour goes into `create-issues` (getting work onto the board) or `implement-issues` (getting it off), usually as a supporting file, not as a new skill.

## Develop

1. Clone the repo and edit skills, agents or config in place.
2. Try your changes without publishing, in one of two ways:
   - **One session:** `claude --plugin-dir <path-to-clone>` loads the plugin straight from the clone, alongside the installed one.
   - **As an install:** `/plugin marketplace add <path-to-clone>`, then `/plugin install optivem@claude-skills`. Remove the marketplace again afterwards so you go back to the GitHub one.
3. After each edit, run `/reload-plugins` in the session to pick it up.
4. Check the manifests and skills: `claude plugin validate .`

When you change a setting, update all four together: `config/schema.json`, `config/defaults.json`, the README's Settings section, and the `setup` skill that detects and writes it. Run `bash scripts/config.sh` afterwards to check that the merged settings still look right.

## Publish

**The plugin's board intake**: users file improvement tickets (`improve.sh file`, label `from-users`) but usually can't write to this repo's board, so `improve.sh` can't add them itself. Keep the board's **Auto-add to project** workflow on (`<project url>/workflows`, filter `is:issue`, or at least `label:from-users`) so every filed ticket reaches the backlog.

Users install from the `main` branch on GitHub, so publishing means pushing a new version there.

1. Bump `version` in `.claude-plugin/plugin.json` ([semver](https://semver.org/)). Bump the major version when a command is removed or renamed or a settings file breaks, the minor version for new commands, flags or settings, and the patch version otherwise. Claude Code caches each plugin by version, so a change pushed without a bump may not reach users.
2. Update the README if what users see changed (skills, settings, install steps).
3. Run `claude plugin validate .`
4. Commit and push to `main` (`/optivem:commit`). Put the version and the issue in the message, e.g. `Rename status role keys; v0.4.0 (optivem/claude-skills#7)`.
5. Install the update yourself to check it, using the README's Update steps. If settings keys changed, run `/optivem:setup` to rewrite your settings files.
