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

Run [`scripts/sync.sh`](../../../scripts/sync.sh) (its header documents it):

```bash
bash "${CLAUDE_SKILL_DIR}/../../../scripts/sync.sh" $ARGUMENTS
```

Per repo it skips uncommitted work (suggest `/optivem:commit` first), a detached HEAD, or a trunk-based branch with no upstream, then pulls and pushes per the repo's `branchingStrategy` setting (README → Settings): `pull --rebase` and push on `trunk-based`; rebase on `origin/main` and push with lease (own branch only) on `scaled-trunk-based`; merge `origin/main` in and push on `feature-branching`. It never resolves a conflict and never force-pushes `main`.

Explain its non-zero exits: **6** a conflict (aborted, nothing changed; the user resolves it), **7** refused (local commits on `main` under a PR strategy, or a force-push to a branch with others' commits), **1** a failure (pass its message on).

## Report

Which repos were pulled or pushed, which were already up to date, and which were skipped or failed (with the reason).
