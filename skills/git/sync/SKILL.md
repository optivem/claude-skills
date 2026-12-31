---
name: sync
description: Pull and push without committing - the current repo, the repos in scope.json with --scope, or every repo in the workspace with --all. Skips a repo with uncommitted work; aborts and reports a conflict.
argument-hint: "[--all]"
---

Pull then push without committing anything, like an IDE's "Sync" button (optivem/claude-skills#557). Unlike `/optivem:commit`, it skips repos with uncommitted work (such as another session's), so use it to get up to date (e.g. a clone many commits behind before starting work) or to publish already-made commits.

`$ARGUMENTS` supports:

- (none): the repos in scope, which is the current repo, or the repos of its own scope.json when it has one (optivem/claude-skills#810, #833); `--scope` widens it to the repos in scope.json, like the other multi-repo skills (optivem/claude-skills#711): **Scope first** ([shared-rules.md](../../issues/shared-rules.md) → **Scope**: resolve with `scope.sh --missing`, clone the missing repos (step 2), report the source, *N of M repos* and missing clones; `scope.sh` is called with `--scope`): the scope.json repos when that file exists, else the current repo. What differs: syncing them is this skill's own work, below.
- `--all` (or `--workspace`): every repo in the workspace, as before.

Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"`, then call `bash "$S/<name>.sh"`. Settings (docs/settings.md): `bash "$S/config.sh" --get <key>` (empty for null).

**Version first**: follow [version-first.md](../../maintenance/version/version-first.md) (`bash "$S/version.sh" --check`; a stale plugin is one warning at the top of the output, and this skill goes on with the loaded copy, optivem/claude-skills#916).

**A clone owned by a running implement run** (optivem/claude-skills#587, #657): when a sync prints `optivem: this clone is owned by <run> (N min ago)` (on stderr, so read the whole Bash result), the sync still ran, but a running `/optivem:implement` owns that clone and its lanes are committing there. Show that line to the user, verbatim, and offer the ways forward in one question: **wait** for the run (`bash "$S/claimed.sh" --owner -C <clone>` prints `free` once it has ended; recommended when you need the run's commits on origin), **commit only your own files** first with `/optivem:commit --repo <name> --paths "<your files>"` (a sync of an owned clone is held while the run holds it), or work in another clone. Never retry in a loop. The run's own lane workers never see the note (their commit command carries `OPTIVEM_OWNER`, from `brief.sh commit-cmd --owner`).

## The sync

[`scripts/gh-optivem.sh`](../../../scripts/gh-optivem.sh) runs it inside the clone: the `syncCommand` setting when it is non-null, else `gh optivem sync`. Run it once per clone in scope, a few at a time (at most 4 at once, as **Pull first** does):

```bash
bash "$S/gh-optivem.sh" sync <clone dir>                                                  # one clone
bash "$S/each-repo.sh" --workspace --jobs 4 --no-prefix -- bash "$S/gh-optivem.sh" sync {dir}   # --all / --workspace
```

With several clones, `each-repo.sh` names a failed one on stderr with its exit code (`each-repo: <repo> exit 6`). With `--all` and a non-null `syncCommand`, run that command once instead and let it decide its own scope.

A missing or too old gh-optivem fails the sync with the command that fixes it: show it and stop.

Per repo it skips uncommitted work (report it and suggest `/optivem:commit` first; never stash by hand), a detached HEAD, or a clone whose pushes a run holds, then pulls and pushes per the repo's `branchingStrategy` setting (docs/settings.md): `pull --rebase` and push on `trunk-based`; rebase on `origin/main` and push with lease (own branch only) on `scaled-trunk-based`; merge `origin/main` in and push on `feature-branching`. The command itself only aborts on a conflict (resolving it is this session's work, exit 6 below) and never force-pushes `main`.

Explain its non-zero exits: **6** a conflict (aborted, nothing changed, the line names the files; resolve it yourself, asking only when the two sides contradict each other, as [Conflicts](../../issues/shared-rules.md) says; a `pull --rebase` conflict where both sides only added lines at the same place is resolved by the command, both kept with the remote's lines first, pushed, and named on the line as `<file>: resolved: both sides added lines, kept both`; a branch only ahead of origin is pushed without a rebase, so a merge commit made by hand is kept, optivem/claude-skills#813), **7** refused (local commits on `main` under a PR strategy, or a force-push to a branch with others' commits), **1** a failure (pass its message on). A trunk-based branch with no upstream is pushed with its upstream set.

## Report

**Step timings** ([shared-rules.md](../../issues/shared-rules.md) → **Step timings**, optivem/claude-skills#644): with several repos, time each repo's pull and push with `run-log.sh` (`<scratchpad>/sync-run-log.tsv`); the `run-log.sh ... summary` timing line ends the **FYI**.

In the Report format ([shared-rules.md](../../issues/shared-rules.md)), **FYI**: which repos were pulled or pushed, which were already up to date, and which were skipped or failed (with the reason).
