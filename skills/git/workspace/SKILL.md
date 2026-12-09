---
name: workspace
description: Add a repo to this workspace (clone it and add it to the VS Code .code-workspace file) or remove it from there. For "add X to this workspace", "remove X from the workspace"; not Claude Code's /add-dir.
argument-hint: "add|remove <repo>"
---

Adds a repo to, or removes it from, the workspace: the VS Code `.code-workspace` file at the workspace root (e.g. `optivem-core.code-workspace`), not Claude Code's `/add-dir`. All the logic lives in gh-optivem (`gh optivem workspace add|remove`); this skill only calls it and reports its result. It never clones or edits the workspace file itself (optivem/claude-skills#438).

`$ARGUMENTS` supports:

- `add <owner/repo|name>`: clones the repo into the workspace root (when it is not cloned there yet) and appends it at the end of the file's `folders` list, keeping the existing order. A bare `name` takes its owner from the origin remote of the workspace's existing folders.
- `remove <name>`: removes the entry from `folders`. The local clone is kept (it may hold uncommitted work) and its path is printed.

Triggers on phrasing like "add X to this workspace", "clone X and add it to the workspace", "remove X from the workspace". With no repo name, ask for it.

Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"`.

## Steps

1. **gh-optivem first**: `gh optivem workspace --help`. When it fails (gh-optivem missing, or too old to have the command), stop and say: "`gh optivem workspace` is missing; upgrade with `gh extension upgrade optivem` (or `gh extension install optivem/gh-optivem` when it is not installed)". Do nothing else.
2. Run `gh optivem workspace add <repo>` or `gh optivem workspace remove <name>` from the workspace folder (the command finds the `.code-workspace` file by `--workspace <dir>`, `$GH_OPTIVEM_WORKSPACE`, or a walk-up from the current directory).
3. Report its output as is: what was cloned or removed, and for `remove` the kept clone's path. A failure (not on GitHub, entry already in `folders`, no entry of that name, more than one `.code-workspace` file) is reported with its message, never worked around by hand.
