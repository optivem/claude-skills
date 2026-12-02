---
name: sync
description: Pull then push the current repo (no commit), like an IDE's "Sync" button. Use to bring a clean repo up to date and publish already-made commits.
---

Pull then push the current repo without committing anything.

Load the plugin settings once (see the plugin README → Settings): `CFG=$(bash "${CLAUDE_SKILL_DIR}/../../scripts/config.sh")`, then read single values with `jq -r '.<key> // empty' <<<"$CFG"`.

## With a configured command

If the `syncCommand` setting is non-null, run it for the current repo and report its output.

## Default: plain git

```bash
git pull && git push
```

If the working tree has uncommitted changes, report that and suggest `/optivem:commit` first. Pull is a merge, never `--rebase` (a rebase can silently drop commits on conflict). On a merge conflict, stop, run `git merge --abort`, and report it. Never resolve conflicts on your own and never force-push.

Report whether anything was pulled or pushed.
