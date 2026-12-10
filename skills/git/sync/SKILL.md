---
name: sync
description: Pull and push without committing - the current repo, or every repo in the workspace with --all. Skips a repo with uncommitted work; aborts and reports a conflict.
argument-hint: "[--all]"
---

Pull then push without committing anything, like an IDE's "Sync" button (optivem/claude-skills#557). Unlike `/optivem:commit`, it skips repos with uncommitted work (such as another session's), so use it to get up to date (e.g. a clone many commits behind before starting work) or to publish already-made commits.

`$ARGUMENTS` supports:

- (none): the current repo.
- `--all` (or `--workspace`): every repo in the workspace.

Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"`, then call `bash "$S/<name>.sh"`. Settings (docs/settings.md): `bash "$S/config.sh" --get <key>` (empty for null).

**Version first**: follow [version-first.md](../../maintenance/version/version-first.md) (`bash "$S/version.sh" --check`; a stale plugin stops this skill before any other work, with the line).

**A clone owned by a running implement run** (optivem/claude-skills#587, #657): when `sync.sh` prints `optivem: this clone is owned by <run> (N min ago)` (on stderr, so read the whole Bash result), the sync still ran, but a running `/optivem:implement` owns that clone and its lanes are committing there. Show that line to the user, verbatim, and offer the ways forward in one question: **wait** for the run (`bash "$S/claimed.sh" --owner -C <clone>` prints `free` once it has ended; recommended when you need the run's commits on origin), **commit only your own files** first with `/optivem:commit --repo <name> --paths "<your files>"` (a sync of an owned clone is held while the run holds it), or work in another clone. Never retry in a loop. The run's own lane workers never see the note (their commit command carries `OPTIVEM_OWNER`, from `brief.sh commit-cmd --owner`).

## With a configured command

If the `syncCommand` setting is non-null, run it once and report its output. The command decides its own scope (the current repo or the whole workspace).

## Default: plain git

Run [`scripts/sync.sh`](../../../scripts/sync.sh) (its header documents it), passing `--all` when `--all` or `--workspace` is given:

```bash
bash "$S/sync.sh" [--all]
```

Per repo it skips uncommitted work (report it and suggest `/optivem:commit` first; never stash by hand), a detached HEAD, or a trunk-based branch with no upstream, then pulls and pushes per the repo's `branchingStrategy` setting (docs/settings.md): `pull --rebase` and push on `trunk-based`; rebase on `origin/main` and push with lease (own branch only) on `scaled-trunk-based`; merge `origin/main` in and push on `feature-branching`. It never resolves a conflict and never force-pushes `main`.

Explain its non-zero exits: **6** a conflict (aborted, nothing changed; the user resolves it), **7** refused (local commits on `main` under a PR strategy, or a force-push to a branch with others' commits), **1** a failure (pass its message on).

## Report

**Step timings** ([shared-rules.md](../../issues/shared-rules.md) → **Step timings**, optivem/claude-skills#644): with several repos, time each repo's pull and push with `run-log.sh` (`<scratchpad>/sync-run-log.tsv`); the `run-log.sh ... summary` timing line ends the **FYI**.

In the Report format ([shared-rules.md](../../issues/shared-rules.md)), **FYI**: which repos were pulled or pushed, which were already up to date, and which were skipped or failed (with the reason).
