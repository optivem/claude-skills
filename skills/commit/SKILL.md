---
name: commit
description: Commit, pull and push in one step, either the current repo or every dirty repo in the workspace. Use when work is ready to share; for a surgical commit of only the files you touched, pass --repo and --paths.
argument-hint: "[--repo <name>] [--paths \"<paths>\"] \"message\""
---

Commit, pull and push. `$ARGUMENTS` supports:

- `"message"`: commit every dirty repo in the workspace with this message (a **whole-workspace sweep**).
- `--repo <name> "message"`: commit only the named repo.
- `--repo <name> --paths "<paths>" "message"`: stage only these paths in the named repo (a **surgical** commit).
- `--include-untracked`: also stage untracked files (otherwise they are left alone).

A commit message is required whenever a repo has changes. If none is given, look at the diff, suggest a message, and wait for approval. Never invent one silently.

Load the plugin settings once (see the plugin README → Settings): `CFG=$(bash "${CLAUDE_SKILL_DIR}/../../scripts/config.sh")`, then read single values with `jq -r '.<key> // empty' <<<"$CFG"`.

## With a configured command

If the `commitCommand` setting is non-null, run it and report its output:

```bash
<commitCommand> --yes --all $ARGUMENTS
```

`--all` is ignored by the command when `--paths` is given.

## Default: plain git

The workspace is the `workspaceRoot` setting, or when it is null the parent folder of the current repo (`"$(cd "$(git rev-parse --show-toplevel)/.." && pwd)"`). The repos are its direct subfolders that contain a `.git` folder. With `--repo <name>`, the only repo is `<workspace>/<name>`. With no `--repo` and only one repo in play, use the current repo.

For each repo that has changes:

1. Stage: with `--paths`, `git -C <repo> add -- <paths>`; otherwise `git -C <repo> add -u` (tracked files only), plus `git -C <repo> add -A` if `--include-untracked` was given.
2. Commit: `git -C <repo> commit -m "<message>"`.
3. Integrate: `git -C <repo> pull` (a merge, never `--rebase`, which can silently drop commits on conflict; on any conflict stop, run `git -C <repo> merge --abort`, and report it. Never resolve conflicts on your own).
4. Push: `git -C <repo> push`. Never force-push.

Never sweep up changes made by others: if a repo has changes you did not make in this session, list them and ask before committing that repo, unless `--paths` limits the commit to your files.

## Report

Which repos were committed and pushed, which were already clean, and any that were skipped or failed (with the reason).
