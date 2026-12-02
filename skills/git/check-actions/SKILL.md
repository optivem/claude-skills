---
name: check-actions
description: Check GitHub Actions status across every repo in the workspace and explain any failures. Use before committing more work on top of a red pipeline, or at the start of a session.
---

Report the latest GitHub Actions status of every repo in the workspace.

Load the plugin settings once (see the plugin README → Settings): `CFG=$(bash "${CLAUDE_SKILL_DIR}/../../../scripts/config.sh")`, then read single values with `jq -r '.<key> // empty' <<<"$CFG"`.

## With a configured command

If the `actionsStatusCommand` setting is non-null, run it and report its output.

## Default: `gh`

The workspace is the `workspaceRoot` setting, or when it is null the parent folder of the current repo (`"$(cd "$(git rev-parse --show-toplevel)/.." && pwd)"`). For each direct subfolder that contains a `.git` folder and a GitHub remote:

```bash
gh run list -R <owner>/<repo> --branch <default-branch> --limit 20 \
  --json workflowName,status,conclusion,headSha,displayTitle,createdAt,databaseId,url
```

Keep the most recent run per workflow. A repo with no runs has no workflows. For each failed run, get the details with `gh run view <id> -R <owner>/<repo> --log-failed` and keep the relevant lines.

Keep `gh` calls to one list per repo, plus one view per failure, to avoid rate limits.

## Report

Which repos are passing, which are failing, and which have no workflows. For each failure, show the workflow name, the commit that triggered it, and the error details.
