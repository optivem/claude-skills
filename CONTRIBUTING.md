# Contributing

How to develop and publish the `optivem` plugin.

## Layout

| Path | What it holds |
|---|---|
| `.claude-plugin/marketplace.json` | The marketplace: this repo is its own marketplace (`claude-skills`), listing one plugin, `optivem`, from `./` |
| `.claude-plugin/plugin.json` | The plugin manifest, including its `version` |
| `skills/<area>/<name>/SKILL.md` | One skill each, run as `/optivem:<name>`. Areas: `issues`, `plans`, `git`, `maintenance`; each area folder is listed under `skills` in `.claude-plugin/plugin.json` |
| `agents/` | Agents the skills delegate to (`issue-worker`) |
| `config/defaults.json`, `config/schema.json` | Default settings and their schema |
| `scripts/config.sh` | Merges defaults, `~/.claude/optivem.json` and `<repo>/.claude/optivem.json`; skills call it as `${CLAUDE_SKILL_DIR}/../../../scripts/config.sh`. `config.sh --validate <file>` checks a settings file's keys and types against `config/schema.json` (exit 1, one line per error); `setup` runs it before writing |
| `scripts/version.sh` | Prints the installed and the latest plugin version; `version.sh update` runs `claude plugin update optivem@claude-skills`, confirms the result with `claude plugin list` and lists any new settings keys. The `setup` and `update` skills call it |
| `hooks/hooks.json`, `scripts/guard-*.sh` | `PreToolUse` hooks: `guard-shell.sh` blocks raw `git commit`/`push`/`pull` and `gh api` reads of `/contents/` paths (Bash, PowerShell); `guard-agent.sh` blocks `Agent` calls with `isolation: "worktree"`. A command line starting with `OPTIVEM_ALLOW_RAW_GIT=1` may run raw git |
| `scripts/board.sh` | The repo board: `find`, `list <status>` (board order), `move <item> <status>`, `position <item> [after]`, `create <status>...` (makes the repo's board: project, Status options, repo link), `dep-add <issue>` (adds an issue to the `dependencyBoard` project, no Status; exit 4 when that setting is unset). Takes a status role key or name; exits 3 when the repo opted out (`repoBoard: none`), 4 when it has no open board, 5 when the session blocks GraphQL (e.g. a phone or web session) |
| `scripts/acceptance.sh` | Records an acceptance run on tickets (REST + `board.sh`): `refs` extracts `owner/repo#N` from commit messages on stdin; `pass <run-url> <issue>...` comments, removes the `acceptance-failed` label and moves to `inQa` (or `done`, closing it); `fail <run-url> [--tests <text>] <issue>...` comments, adds the label and moves back to `inProgress`. Called by `templates/workflows/acceptance-result.yml` on GitHub |
| `templates/workflows/` | Workflow files `setup` offers to copy into a repo's `.github/workflows/` (`acceptance-result.yml`, `board-move.yml`) |
| `scripts/commit.sh` | The plain-git `commitCommand`: stages (`--paths`, or tracked files; `--include-untracked`), commits, then runs `sync.sh --autostash` on the repo; `--repo <name\|path>`, `--all` (workspace). Refuses (exit 7) to commit on `main` under a PR strategy. Called by `commit`, `solve-issues` and `issue-worker` |
| `scripts/sync.sh` | Pull then push per the repo's `branchingStrategy` (`--all`: the workspace): `pull --rebase` / rebase on `origin/main` + `--force-with-lease` on your own branch / merge `origin/main` in. Exits 6 on a conflict (rebase or merge aborted), 7 when a push is refused (local commits on `main` under a PR strategy, force-push to a branch with others' commits); never force-pushes `main`. Called by `sync` and `commit.sh` |
| `scripts/workspace.sh` | Lists the git repos in the workspace (`workspaceRoot`, or the parent folder of the current repo) as `<owner/repo> <path>`; `--code-workspace` lists only the repos in the root's `.code-workspace` file |
| `scripts/link.sh` | Native issue links (REST): `blocked-by <issue> <blocker>`, `sub-issue <parent> <child>`. Exits 5 when a repo isn't attached to the cloud session |
| `scripts/issue-type.sh` | Native issue type: `<issue>` prints it, `<issue> <Bug\|Feature\|Task>` sets it (GraphQL; `gh issue create` has no `--type`). Exits 3 when the owner has no issue types, 5 when setting it from a session that blocks GraphQL |
| `scripts/priority.sh` | Priority labels `P0`–`P3` (REST): `missing` lists the ones a repo lacks, `create [--dry-run]` creates them (`setup`, or with approval in `triage-issues` / `create-issue`), `set <issue> <P>` swaps an issue's priority label (exit 3 when the repo lacks it), `open-list` prints open, unassigned, non-`parked` issues by label (none = `P2`), then oldest (`solve-issues`, `manage`) |
| `scripts/lib.sh` | Helpers sourced by `board.sh`, `issue-type.sh`, `link.sh` and `priority.sh`: `repo_of` (owner/repo from the origin remote), `ghs` (`gh` that exits 5 when the session blocks the call or the repo isn't attached to it; set `blocked_msg` first), `die` (keeps an exit 5) and `jqr` (CRLF-safe `jq -r`) |

**Deterministic steps go in `scripts/`; skills keep only the judgment** (what to write, what to ask, how to explain a failure). A command sequence that runs the same way every time (a `gh` query, an id lookup, a board move) belongs in a script that fails loudly with an actionable message, so every skill runs it the same way and it can be tested without Claude. Skills call scripts as `${CLAUDE_SKILL_DIR}/../../../scripts/<name>.sh`. Issue reads and writes use REST (`gh api repos/<owner>/<repo>/issues/...`), never `gh issue ...`, which uses GraphQL and fails in phone and web sessions; scripts take the repo from `git remote get-url origin`, not `gh repo view`.

## Develop

1. Clone the repo and edit skills, agents or config in place.
2. Try your changes without publishing, in one of two ways:
   - **One session:** `claude --plugin-dir <path-to-clone>` loads the plugin straight from the clone, alongside the installed one.
   - **As an install:** `/plugin marketplace add <path-to-clone>`, then `/plugin install optivem@claude-skills`. Remove the marketplace again afterwards so you go back to the GitHub one.
3. After each edit, run `/reload-plugins` in the session to pick it up.
4. Check the manifests and skills: `claude plugin validate .`

When you change a setting, update all four together: `config/schema.json`, `config/defaults.json`, the README's Settings section, and the `setup` skill that detects and writes it. Run `bash scripts/config.sh` afterwards to check that the merged settings still look right.

## Publish

Users install from the `main` branch on GitHub, so publishing means pushing a new version there.

1. Bump `version` in `.claude-plugin/plugin.json` ([semver](https://semver.org/)). While on `0.x`, bump the minor version for anything that breaks existing settings files or changes how a skill is called, and the patch version otherwise. Claude Code caches each plugin by version, so a change pushed without a bump may not reach users.
2. Update the README if what users see changed (skills, settings, install steps).
3. Run `claude plugin validate .`
4. Commit and push to `main` (`/optivem:commit`). Put the version and the issue in the message, e.g. `Rename status role keys; v0.4.0 (optivem/claude-skills#7)`.
5. Install the update yourself to check it, using the README's Update steps. If settings keys changed, run `/optivem:setup` to rewrite your settings files.
