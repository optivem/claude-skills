---
name: sync
description: Pull then push the current repo (no commit), like an IDE's "Sync" button. Use to bring a clean repo up to date and publish already-made commits.
---

Pull then push the current repo without committing anything.

## With a configured command

If the `sync-command` setting is set (see the plugin README), run it for the current repo and report its output.

## Default: plain git

```bash
git pull --rebase && git push
```

If the working tree has uncommitted changes, `pull --rebase` refuses: report that and suggest `/optivem:commit` first. On a rebase conflict, stop, run `git rebase --abort`, and report it. Never resolve conflicts on your own and never force-push.

Report whether anything was pulled or pushed.
