---
name: walk
description: Renamed to /optivem:unblock - this alias runs it and goes away in the next minor version. --repo/--workspace.
argument-hint: "[--repo <owner/repo|path> | --workspace]"
disable-model-invocation: true
---

`/optivem:walk` was renamed to `/optivem:unblock`. Say so in one line, then read `${CLAUDE_SKILL_DIR}/../unblock/SKILL.md` and follow it with the same arguments (its repos come from `scope.sh`, as unblock's **Scope** says: by default the current repo, `--scope` for the scope.json repos, and the report names the source).
