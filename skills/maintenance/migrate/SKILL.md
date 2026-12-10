---
name: migrate
description: Apply one-time migrations between plugin versions - lists what a new plugin version needs moved in this repo (or the workspace), shows the change and applies it on yes.
argument-hint: "[repo-dir | --repo <name>... | --workspace] [<migration>]"
disable-model-invocation: true
---

Move existing data (labels, settings keys) to the format a newer plugin version expects. A release that drops an old format ships a migration for it and names it in its notes; the session-start hook says once when one is pending. Each migration checks the live state, so running this again, or on another computer, is safe: a migration already applied is a no-op.

`S="${CLAUDE_SKILL_DIR}/../../../scripts"`. `$ARGUMENTS`: the repos, as the other skills take them ([Scope flags](../../issues/shared-rules.md)): a repo folder, `--repo <name|owner/repo|path>` (repeatable) or `--workspace`; nothing: the current repo. A bare word is a migration name: only that one.

1. **List**: `bash "$S/migrate.sh" list [-C <repo-dir>] [--workspace] [--repo <x>]...`. It prints `pending <owner/repo> <name>: <what is left>`, `done <owner/repo> <name>` or `error <owner/repo> <name>: <message>` per repo and migration, then `pending=<n>`. `pending=0` and no `error` line: say *Nothing to migrate* and stop. An `error` line (exit 3) goes under **Needs your attention** with its message (e.g. gh not logged in, the repo not attached to this session); the other repos carry on.
2. **Show**: `bash "$S/migrate.sh" show [<name>] <same scope flags>` prints, per pending migration, `== <owner/repo> <name>` and what applying it changes (labels moved, keys dropped, files rewritten). Show it, then ask once: *"Apply these migrations? (yes / no)"* (recommended: yes; a migration changes issues or settings files, so never without the yes).
3. **Apply** on yes: `bash "$S/migrate.sh" apply [<name>] <same scope flags>`. Each pending migration is applied, then its live state checked again: `applied <owner/repo> <name>`, or `failed <owner/repo> <name>: <what is still left>` (exit 1; report it). A changed repo settings file (`<repo>/.claude/optivem.json`) is shared with everyone on the repo: commit it with `/optivem:commit` (staging only that file), one commit per repo, message `Settings: migrate <name>`.

Report in the Report format ([shared-rules.md](../../issues/shared-rules.md)): **Needs your attention** (error and failed lines), **FYI** (the migrations applied, per repo, and the files changed).
