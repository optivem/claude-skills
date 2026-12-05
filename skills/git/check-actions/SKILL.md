---
name: check-actions
description: Check GitHub Actions status across every repo in the workspace (or one repo with --repo), explain any failures and offer to file an issue for each untracked one. Use before committing more work on top of a red pipeline, or at the start of a session.
argument-hint: "[--repo <owner/repo|path>] [--defer-questions]"
---

Report the latest GitHub Actions status of every repo in the workspace (with `--repo <owner/repo|path>`: only that repo), then offer to file an issue for each failing workflow nobody tracks yet.

Load the plugin settings once (see the plugin README → Settings): `CFG=$(bash "${CLAUDE_SKILL_DIR}/../../../scripts/config.sh")`, then read single values with `jq -r '.<key> // empty' <<<"$CFG"`.

## With a configured command

If the `actionsStatusCommand` setting is non-null, run it and report its output (with `--repo`: only that repo's lines). For [File issues](#file-issues), take the failing repos from that output and run the `gh` list below once per failing repo to get the failing runs and their URLs.

## Default: `gh`

The workspace is the `workspaceRoot` setting, or when it is null the parent folder of the current repo (`"$(cd "$(git rev-parse --show-toplevel)/.." && pwd)"`). With `--repo`, check only that repo (a path, or the folder `workspace.sh` lists for `owner/repo`). Otherwise, for each direct subfolder that contains a `.git` folder and a GitHub remote (default branch: `git -C <path> symbolic-ref --short refs/remotes/origin/HEAD`, minus `origin/`):

```bash
gh api "repos/<owner>/<repo>/actions/runs?branch=<default-branch>&per_page=20" \
  --jq '.workflow_runs[] | [.name, .status, .conclusion, .head_sha[:7], .display_title, .created_at, .id, .html_url] | @tsv'
```

REST, not `gh run list`, so it works in sessions that block GraphQL. Keep the most recent run per workflow. A repo with no runs has no workflows. For each failed run, get the details with `gh run view <id> -R <owner>/<repo> --log-failed` and keep the relevant lines.

Keep `gh` calls to one list per repo, plus one view per failure, plus one issue search per failure (below), to avoid rate limits.

## Report

Which repos are passing, which are failing, and which have no workflows. For each failure, show the workflow name, the commit that triggered it, and the error details.

## File issues

For each failing workflow (latest run per workflow on the default branch), look for an open issue that already tracks it, by workflow name or run:

```bash
gh api -X GET search/issues -f q='repo:<owner>/<repo> is:issue is:open "<workflow name>" in:title,body' -f per_page=10 \
  --jq '.items[] | "#\(.number) \(.title)"'
```

Judge whether a hit covers this failure (same workflow; same run id or error). List each failure as "already tracked: `<owner/repo>#N`" or "untracked". A tracked failure is never filed again.

For the untracked ones, ask once, batched: *"File issues for: <repo> / <workflow>, …? (all, recommended / pick / none)"*. File each approved one as a Bug with `/optivem:create-issue <run URL>` (its Failures section: run link, failing job and step, error tail; it lands in the repo board's intake). `/optivem:solve-issues` root-causes it when it is worked. Nothing is filed without that one approval.

**Called from `/optivem:manage`** (`--defer-questions`, or the prompt says so): don't ask; return the tracked/untracked list. Manage files the untracked ones under its own up-front rule.
