---
name: commit-push-all
description: Commit, pull and push every dirty repo in the workspace with one message. Use to wrap up a session that touched several repos.
argument-hint: "\"message\""
---

Commit, pull and push every dirty repo in the workspace with the same message. This is `/optivem:commit` in its whole-workspace form.

`$ARGUMENTS` must include a commit message: there is no default. If it is missing, refuse and ask for one; do not invent one.

- `"message"`: before staging each repo, show its changes and ask y/N.
- `--yes "message"`: skip the per-repo question (only for unattended runs).

Then do what `/optivem:commit "message"` does for the whole workspace: run the `commitCommand` setting (`<commitCommand> $ARGUMENTS`) if it is non-null (load the settings with `bash "${CLAUDE_SKILL_DIR}/../../scripts/config.sh"`; see the plugin README → Settings), otherwise the plain-git flow described in `/optivem:commit` for each dirty repo.

Report which repos were committed and pushed, and how many were already clean.
