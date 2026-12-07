# commit --sync

Pull then push without committing anything. Unlike a commit, it skips repos with uncommitted work (such as another session's), so use it to get up to date or publish already-made commits.

- `--sync`: the current repo.
- `--sync --all`: every repo in the workspace.

Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"` (the shell resolves the `..`; shell state does not persist between calls), then call `bash "$S/<name>.sh"`. Settings (README → Settings): `bash "$S/config.sh" --get <key>` (empty for null).

## With a configured command

If the `syncCommand` setting is non-null, run it once and report its output. The command decides its own scope (the current repo or the whole workspace).

## Default: plain git

Run [`scripts/sync.sh`](../../../scripts/sync.sh) (its header documents it), passing `--all` when given:

```bash
bash "$S/sync.sh" [--all]
```

Per repo it skips uncommitted work (suggest `/optivem:commit` first), a detached HEAD, or a trunk-based branch with no upstream, then pulls and pushes per the repo's `branchingStrategy` setting (README → Settings): `pull --rebase` and push on `trunk-based`; rebase on `origin/main` and push with lease (own branch only) on `scaled-trunk-based`; merge `origin/main` in and push on `feature-branching`. It never resolves a conflict and never force-pushes `main`.

Explain its non-zero exits: **6** a conflict (aborted, nothing changed; the user resolves it), **7** refused (local commits on `main` under a PR strategy, or a force-push to a branch with others' commits), **1** a failure (pass its message on).

## Report

Which repos were pulled or pushed, which were already up to date, and which were skipped or failed (with the reason).
