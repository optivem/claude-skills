---
name: commit
description: Commit, pull and push in one step, either the current repo or every dirty repo in the workspace with one message. Use when work is ready to share, or to wrap up a session that touched several repos; for a surgical commit of only the files you touched, pass --repo and --paths.
argument-hint: "[--repo <name>] [--paths \"<paths>\"] [--yes] \"message\""
---

Commit, pull and push. `$ARGUMENTS` supports:

- `"message"`: commit every dirty repo in the workspace with this message (a **whole-workspace sweep**). Before staging each repo, show its changes and ask y/N.
- `--yes`: skip that per-repo question (only for unattended runs).
- `--repo <name> "message"`: commit only the named repo.
- `--repo <name> --paths "<paths>" "message"`: stage only these paths in the named repo (a **surgical** commit).
- `--include-untracked`: also stage untracked files (otherwise they are left alone).

A commit message is required whenever a repo has changes. If none is given, look at the diff, suggest a message, and wait for approval. Never invent one silently.

Load the plugin settings once (see the plugin README → Settings): `CFG=$(bash "${CLAUDE_SKILL_DIR}/../../../scripts/config.sh")`, then read single values with `jq -r '.<key> // empty' <<<"$CFG"`.

## With a configured command

If the `commitCommand` setting is non-null, run it and report its output:

```bash
<commitCommand> --yes --all $ARGUMENTS
```

`--all` is ignored by the command when `--paths` is given. The command runs without a terminal, so it always gets `--yes` (drop a second `--yes` from `$ARGUMENTS`). For a whole-workspace sweep without `--yes`, first list each dirty repo's changes (`git -C <repo> status --short`) and ask y/N before running it.

## Default: plain git

Run [`scripts/commit.sh`](../../../scripts/commit.sh) (the same arguments as `commitCommand`; its header documents them):

```bash
bash "${CLAUDE_SKILL_DIR}/../../../scripts/commit.sh" [--all] $ARGUMENTS
```

Pass `--all` for a whole-workspace sweep (after the per-repo question above). It stages (`--paths`, or tracked files, plus untracked with `--include-untracked`), commits, then pulls and pushes each repo per its `branchingStrategy` setting (README → Settings); clean repos are only synced. It never resolves a conflict, never force-pushes `main`, and force-pushes (with lease) only your own branch under `scaled-trunk-based`.

Never sweep up changes made by others: if a repo has changes you did not make in this session, list them and ask before committing that repo, unless `--paths` limits the commit to your files.

Explain its non-zero exits: **6** a conflict (the rebase or merge was aborted, the commit stays local; the user resolves it), **7** refused (a PR strategy and the repo is on `main`: suggest a work branch `issue-<N>-<slug>` or `feature/<N>-<slug>`; or a force-push to a branch with others' commits), **1** a failure (pass its message on).

## Report

Which repos were committed and pushed, which were already clean, and any that were skipped or failed (with the reason).
