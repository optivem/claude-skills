---
name: sync
description: Pull then push without committing, like an IDE's "Sync" button: the current repo, or every repo in the workspace with --all. Unlike commit, it never commits and skips repos with uncommitted work (such as another session's), so use it to get up to date or publish already-made commits.
argument-hint: "[--all]"
---

Pull then push without committing anything. `$ARGUMENTS` supports:

- nothing: the current repo.
- `--all`: every repo in the workspace.

Load the plugin settings once (see the plugin README → Settings): `CFG=$(bash "${CLAUDE_SKILL_DIR}/../../../scripts/config.sh")`, then read single values with `jq -r '.<key> // empty' <<<"$CFG"`.

## With a configured command

If the `syncCommand` setting is non-null, run it once and report its output. The command decides its own scope (the current repo or the whole workspace).

## Default: plain git

The repos: without `--all`, the current repo. With `--all`, the direct subfolders of the workspace that contain a `.git` folder. The workspace is the `workspaceRoot` setting, or when it is null the parent folder of the current repo (`"$(cd "$(git rev-parse --show-toplevel)/.." && pwd)"`).

For each repo:

1. Skip it (and say why) if it has uncommitted changes (suggest `/optivem:commit` first), is in a detached HEAD state, or its branch has no upstream.
2. `OPTIVEM_ALLOW_RAW_GIT=1 git -C <repo> pull --rebase` (rebases only your unpushed commits, keeping trunk history linear). On a conflict, run `git -C <repo> rebase --abort`, record it, and move on to the next repo. Never resolve conflicts on your own.
3. `OPTIVEM_ALLOW_RAW_GIT=1 git -C <repo> push` if the branch is ahead of its upstream. Never force-push.

## Report

Which repos were pulled or pushed, which were already up to date, and which were skipped or failed (with the reason).
