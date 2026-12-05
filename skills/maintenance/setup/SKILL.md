---
name: setup
description: Check the optivem plugin's prerequisites and create or update its settings files (~/.claude/optivem.json and a repo's .claude/optivem.json), working out values from the repo's board and workspace and confirming each with the user. Use after installing the plugin, on a new computer, or when a skill reports a missing or wrong setting.
argument-hint: "[repo-dir] [--user-only | --repo-only]"
---

Set up the plugin's settings for this user and, optionally, for one repo. Work out every value you can, recommend one answer per question, and write nothing until the user confirms.

`$ARGUMENTS`: an optional repo folder (default: the current repo), and `--user-only` or `--repo-only` to limit what gets written.

## 1. Prerequisites

Check these and report each as ok or missing, with the fix:
- `git --version`, `jq --version`
- Plugin version: run `bash "${CLAUDE_SKILL_DIR}/../../../scripts/version.sh"` and report the installed and latest version. If they differ, offer to update (recommended: yes). On yes, run `bash "${CLAUDE_SKILL_DIR}/../../../scripts/version.sh" update`, then tell the user to run `/reload-plugins` (a skill can't reload itself). A failed version check is reported but doesn't stop setup.
- `gh auth status`: logged in, with the `repo` and `project` scopes (fix: `gh auth refresh -s project`)
- Duplicate skills: local files in `~/.claude/commands/` or `~/.claude/skills/` with the same name as a plugin skill, so each skill would exist twice. Recommend moving them to a backup folder.
- An old `## optivem plugin settings` section in any `CLAUDE.md`: its values are the starting point in step 3, and once the JSON file is written, recommend removing the section.

Stop only if `gh` isn't logged in or `jq` is missing. Everything else is reported and setup continues.

## 2. Current state

```bash
bash "${CLAUDE_SKILL_DIR}/../../../scripts/config.sh" "<repo-dir>"
```

Show which of `~/.claude/optivem.json` and `<repo>/.claude/optivem.json` exist, and the effective settings. If both files exist and nothing below suggests a change, say so and stop.

## 3. Work out values

Detect, then turn each finding into one recommendation. Keys and defaults are in `${CLAUDE_SKILL_DIR}/../../../config/schema.json`.

- **Repo board** (`repoBoard`, `statuses`): find the repo's board and its Status options with `bash "${CLAUDE_SKILL_DIR}/../../../scripts/board.sh" -C "<repo-dir>" find` (prints `number=`, `title=`, `owner=` and one `status=<name>` line per option). Exit code 3 means the repo already has `repoBoard: "none"`. Exit code 5 means this session can't reach boards (GraphQL blocked, e.g. a phone or web session): keep the board settings as they are, say so once, and leave board setup and the dependency board for a session on your computer.

  - **No open linked project** (exit code 4): `triage-issues` needs a board to fill a queue. Offer three choices: **Triage with a board** (create one; recommended), **No triage: solve issues straight from the open list** (`repoBoard: "none"`), or **skip for now** (keep `"auto"`). To create one, propose its statuses in board order, and let the user keep or drop each optional one: Backlog, Selected (optional), Ready, In Progress, In Review (optional), In Acceptance (optional), In QA (optional), Done. Recommend the set (and names) the sibling repos' boards use: run `board.sh -C <path> find` for the repos `workspace.sh` lists. Map the chosen names to roles as below; the board is created in step 5.
  - **Statuses fit the roles:** map them by name. backlog: Inbox, Todo, Backlog, New. selected (optional): Selected, Next, Up next, Committed. ready: Ready, Refined, Todo, Next (when there is no separate selected column). inProgress: Now, In Progress, Doing. inReview (optional): In Review, Code Review, Review. inAcceptance (optional): In Acceptance, Acceptance. inQa (optional): In QA, QA, Testing. done: Done, Closed. Leave out any role whose name equals the default. Set each optional role the board has a status for.
  - **Statuses describe something else** (e.g. In Review / Waiting on author, a review or support queue), or the board is driven by automation: recommend `repoBoard: "none"` for this repo, so the skills never move its items.
- **One column for backlog and ready** (e.g. GitHub's basic Todo board): say that `triage-issues` can then only close and merge, and recommend adding a separate Ready column.
- **Where each value belongs:** a value that holds for all of the user's repos goes in `~/.claude/optivem.json`. One that applies to this repo only, such as `repoBoard: "none"` or statuses that differ from the user's usual ones, goes in `<repo>/.claude/optivem.json`. To judge "usual", look at the boards of two or three sibling repos in the workspace.
- **Workspace** (`workspaceRoot`): count the git repos `bash "${CLAUDE_SKILL_DIR}/../../../scripts/workspace.sh"` lists (with `workspaceRoot` null, the parent folder of the current repo). If there are several, keep the default (`null`). Otherwise ask where the repos live.
- **Branching strategy** (`branchingStrategy`, repo-level unless all the user's repos work the same way): read `main`'s protection with `gh api repos/<owner/repo>/branches/<main>/protection --jq '.required_pull_request_reviews != null'` (a 403 or 404, or exit 5 from a cloud session: no protection known), and its rulesets with `gh api repos/<owner/repo>/rules/branches/<main> --jq 'any(.[]; .type == "pull_request")'`. PRs required → recommend `"scaled-trunk-based"`; otherwise `"trunk-based"` (the default). Mention `"feature-branching"` for teams whose branches live for days and keep merge commits.
- **Custom commands** (`commitCommand`, `syncCommand`, `actionsStatusCommand`): check `gh extension list` and the old `CLAUDE.md` section for a tool with commit, sync or actions-status subcommands. Recommend it if found, otherwise plain git (`null`).
- **Dependency board** (`dependencyBoard`): list the owner's open projects (`gh project list --owner "$OWNER"`). Recommend one only if it is clearly not a repo board (e.g. it holds issues from many repos); otherwise `null`.
- **Strategy repo** (`strategyRepo`): ask only if the owner has a private repo whose name suggests strategy or planning. Otherwise `null`.
- **Queue size** (`queueLimit`): show the effective value (`null`: no limit, every still-valid issue is queued and solved in one run). Don't ask about it unless the user wants smaller batches.

## 4. Confirm

Show, in one message:
- the proposed content of each file to write, keeping only the keys that differ from the defaults, plus `"$schema"`
- a diff against the existing file, if there is one
- one line per value saying where it came from (detected, from the old section, or asked)

Ask once for any value you couldn't work out, each with a recommended answer. Then ask: *"Write these files? (yes / change …)"*.

## 5. Write and check

- **Create the board** first, if chosen: `bash "${CLAUDE_SKILL_DIR}/../../../scripts/board.sh" -C "<repo-dir>" create <status name>...` (the chosen names, in board order). It creates the project titled after the repo, sets its Status options, links it to the repo and prints like `find`. Tell the user to switch on the project's "Item closed" → Done workflow by hand (no API) at `<url>/workflows`.
- Write the approved files. Create `<repo>/.claude/` if needed. Never overwrite a file without the confirmed diff. For a new board, the repo file gets only the statuses that differ from the effective user-level ones.
- Re-run `config.sh`. It must succeed, and the effective settings must match what was approved.
- For every status name in the effective `statuses`, check that it exists on the repo board (unless `repoBoard` is `"none"` or there is no board): compare them with the `status=` lines of `board.sh find`. Report any that are missing.
- **Fill a new board:** add each open issue (`gh api "repos/<owner/repo>/issues?state=open&per_page=100&page=<P>" --jq '.[] | select(.pull_request|not) | .number'`, page by page until one returns fewer than 100) with `board.sh -C "<repo-dir>" move <N> backlog`. If `dependencyBoard` is set, also add each to it as `create-issue` does: `board.sh -C "<repo-dir>" dep-add <N>` (no Status).
- A repo-level file is shared with everyone who works on the repo: mention that it should be committed (`/optivem:commit`).
- If an old `CLAUDE.md` settings section exists, offer to remove it now.

## Report

The files written, the effective settings, the prerequisites still missing, and the next step (e.g. `/optivem:triage-issues` once the board is set up).
