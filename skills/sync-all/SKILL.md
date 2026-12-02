---
name: sync-all
description: Pull then push every repo in the workspace (no commit). Use at the start or end of a session to bring all repos up to date.
---

Pull then push every repo in the workspace without committing anything.

Load the plugin settings once (see the plugin README → Settings): `CFG=$(bash "${CLAUDE_SKILL_DIR}/../../scripts/config.sh")`, then read single values with `jq -r '.<key> // empty' <<<"$CFG"`.

## With a configured command

If the `syncCommand` setting is non-null, run it once for the whole workspace and report its output.

## Default: plain git

The workspace is the `workspaceRoot` setting, or when it is null the parent folder of the current repo (`"$(cd "$(git rev-parse --show-toplevel)/.." && pwd)"`). For each direct subfolder that contains a `.git` folder:

1. Skip it (and say why) if it has uncommitted changes, is in a detached HEAD state, or its branch has no upstream.
2. `git -C <repo> pull` (merge, never `--rebase`). On a conflict, run `git -C <repo> merge --abort`, record it, and move on to the next repo.
3. `git -C <repo> push` if the branch is ahead of its upstream. Never force-push.

## Report

Which repos were pulled or pushed, which were already up to date, and which were skipped or failed (with the reason).
