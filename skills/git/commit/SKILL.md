---
name: commit
description: Commit, pull and push one repo or all dirty ones - the current repo or every dirty repo in scope (scope.json) (--repo/--paths for a surgical commit). To pull and push without committing, use /optivem:sync (--sync is kept as its alias).
argument-hint: "[--repo <name>] [--paths \"<paths>\"] [--yes] \"message\" | --sync [--all]"
---

Commit, pull and push. To pull and push without committing, use `/optivem:sync`. One alias, in a file read only when its flag is given:

- `--sync [--all]`: an alias of `/optivem:sync` (optivem/claude-skills#557): follow [sync.md](sync.md).

Otherwise `$ARGUMENTS` supports:

- `"message"`: commit every dirty repo in scope with this message (a **whole-workspace sweep**; scope below). Repos holding only this session's changes are committed without a question; the rest are asked about in **one** question (see below).
- `--yes`: skip that question (only for unattended runs).
- `--repo <name> "message"`: commit only the named repo.
- `--repo <name> --paths "<paths>" "message"`: stage only these paths in the named repo (a **surgical** commit).
- `--include-untracked`: also stage untracked files (otherwise they are left alone).

A commit message is required whenever a repo has changes. If none is given, write one per repo from its diff (what changed and why, with any `owner/repo#N` the work belongs to), commit with it without asking, and show each message in the report; a wrong one is fixed by the user's next commit, never by rewriting pushed history.

Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"`, then call `bash "$S/<name>.sh"`. Settings (docs/settings.md): `bash "$S/config.sh" --get <key>` (empty for null).

**Version first**: follow [version-first.md](../../maintenance/version/version-first.md) (`bash "$S/version.sh" --check`; a stale plugin is named once at the top of the output and this skill goes on with the loaded copy).

**Sweep scope** (optivem/claude-skills#526): a whole-workspace sweep covers the repos `bash "$S/scope.sh" -C <clone dir>` lists (the scope.json repos when that file exists, else the current repo; its first line names the source). Run the commit once per dirty repo in scope with `--repo <path>`, not one blanket sweep. Then check the other workspace repos (`bash "$S/workspace.sh"`, `git -C <path> status --porcelain`) and print one line naming each dirty repo outside the scope: *not committed (outside scope.json): <repos>*. An explicit `--repo` is never limited by the scope.

## With a configured command

If the `commitCommand` setting is non-null, run it and report its output:

```bash
<commitCommand> --yes --all $ARGUMENTS
```

`--all` is ignored by the command when `--paths` is given. Keep it on every run without `--paths`, `--repo <name>` runs included: with `--yes` it is what lets the command stage that repo's changes (it never widens a `--repo` scope), and gh-optivem up to v1.7.1 refuses `--yes` with neither (optivem/claude-skills#475). On *"--yes refuses a blanket stage"*, run it once more with `--paths "<every file this session changed in that repo>"`. The command runs without a terminal, so it always gets `--yes` (drop a second `--yes` from `$ARGUMENTS`). For a whole-workspace sweep without `--yes`, first list each dirty repo's changes (`git -C <repo> status --short`); if any repo holds changes this session didn't make, ask **once** for all of them (see below) before running it.

## Default: plain git

Run [`scripts/commit.sh`](../../../scripts/commit.sh) (the same arguments as `commitCommand`; its header documents them):

```bash
bash "$S/commit.sh" [--all] $ARGUMENTS
```

Pass `--all` for a whole-workspace sweep (after the one question below, if any). It stages (`--paths`, or tracked files, plus untracked with `--include-untracked`), commits, then pulls and pushes each repo per its `branchingStrategy` setting (docs/settings.md); clean repos are only synced. It never resolves a conflict, never force-pushes `main`, and force-pushes (with lease) only your own branch under `scaled-trunk-based`.

Never sweep up changes made by others: list every repo with changes you did not make in this session, with those files, in **one** question: *"Also commit these? (no, recommended: they may be another session's work / yes, all / only <repos>)"*; on no, commit only your own files there with `--paths`. Repos with only your changes need no question, and `--paths` limiting the commit to your files needs none.

Explain its non-zero exits: **6** a conflict (the rebase or merge was aborted, the commit stays local; the user resolves it), **7** refused (a PR strategy and the repo is on `main`: suggest a work branch `issue-<N>-<slug>` or `feature/<N>-<slug>`; or a force-push to a branch with others' commits), **1** a failure (pass its message on).

## Report

In the Report format ([shared-rules.md](../../issues/shared-rules.md)), **FYI**: which repos were committed and pushed, which were already clean, and any that were skipped or failed (with the reason).
