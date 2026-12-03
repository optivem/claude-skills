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

The workspace is the `workspaceRoot` setting, or when it is null the parent folder of the current repo (`"$(cd "$(git rev-parse --show-toplevel)/.." && pwd)"`). The repos are its direct subfolders that contain a `.git` folder. With `--repo <name>`, the only repo is `<workspace>/<name>`. With no `--repo` and only one repo in play, use the current repo.

For each repo that has changes:

1. Stage: with `--paths`, `git -C <repo> add -- <paths>`; otherwise `git -C <repo> add -u` (tracked files only), plus `git -C <repo> add -A` if `--include-untracked` was given.
2. Commit: `OPTIVEM_ALLOW_RAW_GIT=1 git -C <repo> commit -m "<message>"`.
3. Integrate: `OPTIVEM_ALLOW_RAW_GIT=1 git -C <repo> pull --rebase` (rebases only your unpushed commits; on any conflict stop, run `git -C <repo> rebase --abort`, and report it. Never resolve conflicts on your own).
4. Push: `OPTIVEM_ALLOW_RAW_GIT=1 git -C <repo> push`. Never force-push.

For each repo that is already clean and has an upstream, run only steps 3 and 4, so clean repos are brought up to date too. Skip repos in a detached HEAD state or without an upstream.

Never sweep up changes made by others: if a repo has changes you did not make in this session, list them and ask before committing that repo, unless `--paths` limits the commit to your files.

## Report

Which repos were committed and pushed, which were already clean, and any that were skipped or failed (with the reason).
