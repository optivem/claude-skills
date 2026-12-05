---
name: check-actions
description: Check GitHub Actions status across every repo in the workspace (or one repo with --repo), explain any failures and offer to file an issue for each untracked one. Use before committing more work on top of a red pipeline, or at the start of a session.
argument-hint: "[--repo <owner/repo|path>] [--defer-questions]"
---

Report the latest GitHub Actions status of every repo in the workspace (with `--repo <owner/repo|path>`: only that repo), then offer to file an issue for each failing workflow nobody tracks yet.

`$S` is `${CLAUDE_SKILL_DIR}/../../../scripts`. Settings (README → Settings): `CFG=$(bash "$S/config.sh")`, read with `jq -r '.<key> // empty' <<<"$CFG"`. Plugin gaps are filed as improvement tickets without asking (`solve-issues` rules).

## Status

If the `actionsStatusCommand` setting is non-null, run it and report its output (with `--repo`: only that repo's lines); then run the script below with `--repo` once per failing repo for the runs and their tracking.

Otherwise run `bash "$S/actions.sh" [--repo <owner/repo|path>]` (REST; the workspace is `workspace.sh`'s list). It prints per repo `pass`, `none` (no workflows) or `error`, and per failing workflow (latest run on the default branch) its name, commit, run id, URL and `tracked <#N,…>` (open issues mentioning the workflow or run) or `untracked`.

For each failure, get the details with `gh run view <id> -R <owner>/<repo> --log-failed` and keep the relevant lines.

## Report

Which repos are passing, which are failing, and which have no workflows. For each failure, show the workflow name, the commit that triggered it, and the error details.

## File issues

Check each `tracked` hit (same workflow; same run id or error) and list each failure as "already tracked: `<owner/repo>#N`" or "untracked". A tracked failure is never filed again.

For the untracked ones, ask once, batched: *"File issues for: <repo> / <workflow>, …? (all, recommended / pick / none)"*. File each approved one as a Bug with `/optivem:create-issue <run URL>` (its Failures section: run link, failing job and step, error tail; it lands in the repo board's intake). `/optivem:solve-issues` root-causes it when it is worked. Nothing is filed without that one approval.

**Called from `/optivem:manage`** (`--defer-questions`, or the prompt says so): don't ask; return the tracked/untracked list. Manage files the untracked ones under its own up-front rule.
