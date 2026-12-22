---
name: commit
description: Commit, pull and push one repo or all dirty ones - the current repo by default, or every dirty repo in scope with --scope (scope.json) or --workspace (--repo/--paths for a surgical commit). To pull and push without committing, use /optivem:sync.
argument-hint: "[--repo <name>] [--paths \"<paths>\"] [--yes] \"message\""
---

Commit, pull and push. To pull and push without committing, use `/optivem:sync`.

When the user explicitly asks in words to commit ("commit this"), run this skill or the commit script directly; without that ask, never commit on your own.

`$ARGUMENTS` supports:

- `"message"`: commit the current repo with this message. `--scope` (the scope.json repos) or `--workspace` (`--all` is the same) widens it to every dirty repo in that scope (a **whole-workspace sweep**; scope below). Repos holding only this session's changes are committed without a question; the rest are asked about in **one** question (see below).
- `--yes`: skip that question (only for unattended runs).
- `--repo <name> "message"`: commit only the named repo.
- `--repo <name> --paths "<paths>" "message"`: stage only these paths in the named repo (a **surgical** commit).
- `--include-untracked`: also stage untracked files (otherwise they are left alone).

A commit message is required whenever a repo has changes. If none is given, write one per repo from its diff (what changed and why, with any `owner/repo#N` the work belongs to), commit with it without asking, and show each message in the report; a wrong one is fixed by the user's next commit, never by rewriting pushed history.

Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"`, then call `bash "$S/<name>.sh"`. Settings (docs/settings.md): `bash "$S/config.sh" --get <key>` (empty for null).

**Version first**: follow [version-first.md](../../maintenance/version/version-first.md) (`bash "$S/version.sh" --check`; a stale plugin is one warning at the top of the output, and this skill goes on with the loaded copy, optivem/claude-skills#916).

**Sweep scope** (optivem/claude-skills#526): **Scope first** ([shared-rules.md](../../issues/shared-rules.md) → **Scope**: resolve with `scope.sh --missing` plus the run's flag (`--scope` for the scope.json repos, `--workspace` or `--all` for the workspace; no flag is the current repo, or the repos of its own scope.json when it has one, optivem/claude-skills#810, #833), clone the missing repos (step 2), report the source, *N of M repos* and missing clones): a sweep covers its flag's repos. What differs: no pull step (each commit pulls). Run the commit once per dirty repo in scope with `--repo <path>`, not one blanket sweep. Then check the other workspace repos (`bash "$S/workspace.sh"`, `git -C <path> status --porcelain`) and print one line naming each dirty repo outside the scope: *not committed (outside scope): <repos>*. An explicit `--repo` is never limited by the scope.

**A clone owned by a running implement run** (optivem/claude-skills#587, #657): when `commit.sh` prints `optivem: this clone is owned by <run> (N min ago)` (on stderr, so read the whole Bash result), the commit still ran, but a running `/optivem:implement` owns that clone and its lanes are committing there. Show that line to the user, verbatim, and offer the ways forward in one question: **wait** for the run (`bash "$S/claimed.sh" --owner -C <clone>` prints `free` once it has ended; recommended when the changes overlap the run's tickets), **commit only your own files** (`--repo <name> --paths "<your files>"`, never a sweep of the clone, which would take the lanes' uncommitted edits), or work in another clone. Never retry in a loop. The run's own lane workers never see the note (their commit command carries `OPTIVEM_OWNER`, from `brief.sh commit-cmd --owner`).

## With a configured command

If the `commitCommand` setting is non-null, run it and report its output:

```bash
<commitCommand> --yes --all $ARGUMENTS                                    # no --paths
<commitCommand> --yes --repo <repo> --paths "<path> <path>..." "<message>"  # with --paths
```

**Argument shape** (optivem/claude-skills#242): the message is the last **positional** argument, never `-m "<message>"`; `--paths` takes **one** quoted, space-separated value (not one flag per path, not commas); `--paths` always comes with `--repo <repo>` and never with `--all`, which a custom command such as `gh optivem commit` rejects (`--paths requires --repo`, optivem/claude-skills#427). `<repo>` is the `--repo` the user gave, else the current repo, as its bare name (the clone's folder name) or its absolute path, never `.` or another relative path (a custom command has reported `0 committed` for those). So turn a user's `--paths a b -m "msg"` into `--repo <repo> --paths "a b" "msg"`. Keep `--all` on every run without `--paths`, `--repo <name>` runs included: with `--yes` it is what lets the command stage that repo's changes (it never widens a `--repo` scope), and gh-optivem up to v1.7.1 refuses `--yes` with neither (optivem/claude-skills#475). On *"--yes refuses a blanket stage"*, run it once more with `--paths "<every file this session changed in that repo>"`. The command runs without a terminal, so it always gets `--yes` (drop a second `--yes` from `$ARGUMENTS`). For a whole-workspace sweep without `--yes`, first list each dirty repo's changes (`git -C <repo> status --short`); if any repo holds changes this session didn't make, ask **once** for all of them (see below) before running it.

## Default: plain git

Run [`scripts/commit.sh`](../../../scripts/commit.sh) (the same arguments as `commitCommand`; its header documents them):

```bash
bash "$S/commit.sh" [--all] $ARGUMENTS
```

Pass `--all` for a whole-workspace sweep (after the one question below, if any). With `--paths`, pass `--repo <repo>` (the named repo, else the current one, as for `commitCommand` above), never `--all`. An unresolvable `--repo` fails (exit 1) with a message, never a silent `0 committed`. It stages (`--paths`, or tracked files, plus untracked with `--include-untracked`), commits, then pulls and pushes each repo per its `branchingStrategy` setting (docs/settings.md); clean repos are only synced. It never resolves a conflict, never force-pushes `main`, and force-pushes (with lease) only your own branch under `scaled-trunk-based`.

Never sweep up changes made by others: list every repo with changes you did not make in this session, with those files, in **one** question: *"Also commit these? (no, recommended: they may be another session's work / yes, all / only <repos>)"*; on no, commit only your own files there with `--paths`. Repos with only your changes need no question, and `--paths` limiting the commit to your files needs none.

Explain its non-zero exits: **6** a conflict (the rebase or merge was aborted, the commit stays local, the line names the files; the user resolves it; a pull conflict where both sides only added lines at the same place is resolved by the script, both kept with the remote's lines first, pushed, and named on the line as `<file>: resolved: both sides added lines, kept both`, optivem/claude-skills#813), **7** refused (a PR strategy and the repo is on `main`: suggest a work branch `issue-<N>-<slug>` or `feature/<N>-<slug>`; or a force-push to a branch with others' commits), **1** a failure (pass its message on).

## Report

**Step timings** ([shared-rules.md](../../issues/shared-rules.md) → **Step timings**, optivem/claude-skills#644): with several repos, time each repo's commit and push with `run-log.sh` (`<scratchpad>/commit-run-log.tsv`); the `run-log.sh ... summary` timing line ends the **FYI**.

In the Report format ([shared-rules.md](../../issues/shared-rules.md)), **FYI**: which repos were committed and pushed, which were already clean, and any that were skipped or failed (with the reason).
