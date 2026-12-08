---
name: setup
description: Check the optivem plugin's prerequisites and create or update its settings files (user and repo), working out values from the board and workspace; apply a one-sentence settings change.
argument-hint: "[repo-dir] [--user-only | --repo-only] | \"<change>\""
disable-model-invocation: true
---

Set up the plugin's settings for this user and, optionally, for one repo. Setup is optional: every setting has a default and the runs create what they need, so it runs at most once per computer (or cloud environment) and once per repo, never per session; never end with "run setup, then a new session". Work out every value you can, recommend one answer per question, and write nothing until the user confirms. Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"`, then call `bash "$S/<name>.sh"`.

**Version first**: follow [version-first.md](../version/version-first.md) (`bash "$S/version.sh" --check`; a stale plugin is updated without asking and this skill continues on the new copy).

`$ARGUMENTS`: an optional repo folder (default: the current repo), and `--user-only` or `--repo-only` to limit what gets written. An argument that is a sentence rather than a folder or flag is a **change** (e.g. `"turn off In Review, except shop"`): skip to [Change on request](#change-on-request).

Validate any settings file before writing it: write its proposed content to a temp file and run `bash "$S/config.sh" --validate <file>` (exit 1 lists each key or type that breaks `config/schema.json`). Fix the proposal; never write a file that fails.

## 1. Prerequisites

Check these and report each as ok or missing, with the fix:
- `git --version`, `jq --version`
- Plugin version: run `bash "$S/version.sh"` and report the installed and latest version. If they differ, offer to update (recommended: yes). On yes, run `bash "$S/version.sh" update`, then tell the user to run `/reload-plugins` (a skill can't reload itself). A failed version check is reported but doesn't stop setup.
- `gh auth status`: logged in, with the `repo` and `project` scopes (fix: `gh auth refresh -s project`)
- Duplicate skills: local files in `~/.claude/commands/` or `~/.claude/skills/` with the same name as a plugin skill, so each skill would exist twice. Recommend moving them to a backup folder.
- An old `## optivem plugin settings` section in any `CLAUDE.md`: its values are the starting point in step 3, and once the JSON file is written, recommend removing the section.

Stop only if `gh` isn't logged in or `jq` is missing. Everything else is reported and setup continues.

## 2. Current state

```bash
bash "$S/config.sh" "<repo-dir>"
```

Show which of `~/.claude/optivem.json` and `<repo>/.claude/optivem.json` exist, and the effective settings. If both files exist and nothing below suggests a change, say so and stop.

## 3. Work out values

Detect, then turn each finding into one recommendation. Keys and defaults are in `${CLAUDE_SKILL_DIR}/../../../config/schema.json`.

- **Repo board** (`repoBoard`, `statuses`): find the repo's board and its Status options with `bash "$S/board.sh" -C "<repo-dir>" find` (prints `number=`, `title=`, `owner=` and one `status=<name>` line per option). Exit 3: the repo already has `repoBoard: "none"`. Exit 5 (boards unreachable from this session): keep the board settings as they are, say so once, and leave board setup and the dependency board for a session on your computer.

  - **No open linked project** (exit 4): `refine` needs a board or status labels to move refined tickets to the ready queue. Offer four choices: **A board** (create one; recommended when the user works on their computer), **Status labels** (no board, no token: keep `"auto"` and create the `status: <role>` labels below; recommended when the user works from phone or web sessions), **No statuses: issues are refined in place and solved straight from the open list** (`repoBoard: "none"` and `statusSource: "board"`), or **skip for now** (keep `"auto"`). To create one, propose its statuses in board order, and let the user keep or drop each optional one: Backlog, Ready (Todo), In Progress, In Review (optional), In Acceptance (optional), In QA (optional), Done. Recommend the set (and names) the sibling repos' boards use: run `board.sh -C <path> find` for the repos `workspace.sh` lists. Map the chosen names to roles as below; the board is created in step 5.
  - **Statuses fit the roles:** map them by name. backlog: Inbox, Backlog, New. ready: Ready, Todo, Refined, Next, Up next, Selected (refined and selected for development; there is no separate selected role since 2.7.0: a `statuses.selected` key in a settings file is dropped when it is rewritten). inProgress: Now, In Progress, Doing. inReview (optional): In Review, Code Review, Review. inAcceptance (optional): In Acceptance, Acceptance. inQa (optional): In QA, QA, Testing. done: Done, Closed. Leave out any role whose name equals the default. For an optional role the board has a status for, **respect a role the user turned off**: if its effective setting is `null`, don't propose it; ask whether to turn it on (recommended: keep it off when a settings file sets it to `null` explicitly). Propose it only when no settings file exists yet.
  - **Statuses describe something else** (e.g. In Review / Waiting on author, a review or support queue), or the board is driven by automation: recommend `repoBoard: "none"` for this repo, so the skills never move its items.
- **Status source** (`statusSource`, default `"auto"`: the board when reachable, otherwise `status: <role>` labels): show the effective value. For a repo with a board and no board-move workflow that is used from phone or web sessions, recommend `"board"` in the repo file, so those sessions (which can't see the board) never write labels.
- **One column for backlog and ready** (e.g. GitHub's basic Todo board): say that `/optivem:refine` then has no separate ready queue to move refined tickets to, and recommend a separate Ready (Todo) column.
- **Where each value belongs:** a value that holds for all of the user's repos goes in `~/.claude/optivem.json`. One that applies to this repo only, such as `repoBoard: "none"` or statuses that differ from the user's usual ones, goes in `<repo>/.claude/optivem.json`. To judge "usual", look at the boards of two or three sibling repos in the workspace.
- **Workspace** (`workspaceRoot`): count the git repos `bash "$S/workspace.sh"` lists (with `workspaceRoot` null, the parent folder of the current repo). If there are several, keep the default (`null`). Otherwise ask where the repos live.
- **Branching strategy** (`branchingStrategy`, repo-level unless all the user's repos work the same way): read `main`'s protection with `gh api repos/<owner/repo>/branches/<main>/protection --jq '.required_pull_request_reviews != null'` (a 403 or 404, or exit 5 from a cloud session: no protection known), and its rulesets with `gh api repos/<owner/repo>/rules/branches/<main> --jq 'any(.[]; .type == "pull_request")'`. PRs required → recommend `"scaled-trunk-based"`; otherwise `"trunk-based"` (the default). Mention `"feature-branching"` for teams whose branches live for days and keep merge commits.
- **Custom commands** (`commitCommand`, `syncCommand`, `actionsStatusCommand`): check `gh extension list` and the old `CLAUDE.md` section for a tool with commit, sync or actions-status subcommands. Recommend it if found, otherwise `null` (plain git; for CI status, `scripts/actions.sh` over REST).
- **Dependency board** (`dependencyBoard`): list the owner's open projects (`gh project list --owner "$OWNER"`). Recommend one only if it is clearly not a repo board (e.g. it holds issues from many repos); otherwise `null`.
- **Strategy repo** (`strategyRepo`): ask only if the owner has a private repo whose name suggests strategy or planning. Otherwise `null`: the `implement` tracking issue then goes to the run's repo (with `--workspace`, the first by `repoPriority`). `"none"` only when the user wants no tracking issue at all.
- **Priority, discussion, spike, human, parked and status labels** (`P0`–`P3`, `discussion`, `spike` (a Task to find out, try, check or measure; `/optivem:implement` works it), `human` (an action only a person can do; `/optivem:walk` walks through them), `parked`, and in label mode the `status: <role>` labels; not a setting): `bash "$S/priority.sh" -C "<repo-dir>" missing` lists the ones the repo lacks (REST, so it works in phone and web sessions too; it lists the status labels when `board.sh source` prints `labels`). Label mode needs no token or secret: don't ask for one. If any are missing, recommend creating them: triage and `create` set them, without a board the open list is worked by them, `discussion` and `human` tickets are never closed without a person's approval, and `parked` ones are skipped.
- **Allow the commit, sync and close scripts** (not a setting; once per computer): in auto mode each Bash call is judged on its own, and unattended commits and closes have been refused; a `permissions.allow` rule is resolved first and removes the doubt. `bash "$S/preflight.sh" --allow-rules "<repo-dir>"` prints the rules still missing, one per line: `"Bash(bash */scripts/commit.sh*)"`, `"Bash(bash */scripts/sync.sh*)"` and `"Bash(bash */scripts/close.sh*)"` (they match how skills call them, `bash "<plugin dir>/scripts/commit.sh" ...`), plus `"Bash(<command>*)"` for a custom `commitCommand` or `syncCommand`, which commits and syncs in their place. Nothing printed: say so in one line. Otherwise, on a computer, recommend adding them to `~/.claude/settings.json` (one yes covers every repo on it and survives plugin updates; `implement` never asks about them, it only shows an FYI line). In a cloud session the user file isn't kept, so the rules belong in the environment's setup script (with the cloud environment update below); until then, the repo's `.claude/settings.json`, committed, is the fallback.
- **Deny download-and-run commands** (not a setting; once per computer, optivem/claude-skills#279): a bait comment on an issue can tell a reader to paste a one-liner that downloads and runs a script. `bash "$S/deny-rules.sh" --missing` prints the `permissions.deny` rules (`config/deny-rules.json`: the list `guard-shell.sh` also enforces) that `~/.claude/settings.json` still lacks, one per line (exit 1: the file isn't valid JSON, report it). Nothing printed: say so in one line. Otherwise add them **by default** on a computer, listed in the confirm message (they only refuse commands nobody should run from a suggestion; one yes covers every repo). Never suggest a blanket `Bash(*)` or `PowerShell(*)` allow rule, and never re-add one the user removed. In a cloud session the user file isn't kept: say the rules belong in the cloud environment's own settings, under FYI.
- **ATDD** (`atdd`, `acceptanceTestPaths`, repo-level): look for an acceptance suite in the clone (folders or files named `acceptance`, `features/*.feature`, `e2e`, `system-test`, or an acceptance stage in the repo's `CLAUDE.md` or pipeline). Found: recommend `atdd: true` and the suite's globs as `acceptanceTestPaths` (e.g. `["tests/acceptance/**"]`). Not found: keep the defaults (`false`, `[]`) without asking.
- **Review gate** (`reviewGate`, repo-level when it differs): `code` (the default) for a repo with code; `code+security` when it handles auth, secrets, payments or user input from the network (a web service or API); `none` for a repo of docs or prompts only.
- **SonarCloud** (`sonar`: `{ "enabled": false, "minSeverity": "INFO" }`, repo-level): look for a SonarCloud project in the clone (`sonar-project.properties`, `.sonarcloud.properties`, or `sonar.projectKey` / `sonar.organization` in CI config or build files). Found: ask whether `implement` should file its findings (recommended: `enabled: true` in the repo file, keeping `minSeverity: "INFO"` unless the user wants only the higher severities, `BLOCKER` > `CRITICAL` > `MAJOR` > `MINOR` > `INFO`; a private project also needs `SONAR_TOKEN` in the environment). Not found: keep the default (off) without asking.
- **Continuous improvement** (`improvementRepo`, default `optivem/claude-skills`): show the effective value. Don't ask unless the user wants it off (`null`) or pointed at a fork.
- **Improvement filing** (`improvementFiling`, default `ask`, user-level): show the effective value. Don't ask unless the user wants it changed: `ask` proposes each improvement ticket and logged plugin error and files it on yes; `auto` files without asking; `off` proposes, files and logs nothing.
- **Queue size** (`queueLimit`): show the effective value (`null`: no limit, every still-valid issue is queued and solved in one run). Don't ask about it unless the user wants smaller batches.
- **Direct work threshold** (`directBelow`, default 5): show the effective value (fewer tickets than this: triage and refine work in the session, no helper subagent). Don't ask unless the user wants it changed (`0`: always a subagent).
- **Plugin self-update** (`pluginAutoUpdate`, default `true`, user-level): show the effective value. Don't ask unless the user wants to pin the installed version (`false`: the session-start check only warns).
- **Self-update hook** (not a setting): `bash "$S/self-update-hook.sh" --check` (exit 1: missing). On a computer (`CLAUDE_CODE_REMOTE` is not `true`) a missing hook is installed **by default** in step 5: a user-level `SessionStart` hook in `~/.claude/settings.json` that refreshes the marketplace and runs its `version.sh --check --hook`, so a stale plugin updates itself at session start from any installed version. List it in the confirm message, naming the opt-out: `"pluginAutoUpdate": false` in `~/.claude/optivem.json` pins the installed version (the hook then only warns). In a cloud session, don't install it there (the container's disk isn't kept): its line goes into the cloud environment's setup script, with the plugin-install lines, in the one environment update below.
- **Stage in the status line** (not a setting; once per computer, user-level): `bash "$S/stage.sh" statusline-command` prints the command that shows the running stage (`optivem: refine · 3/7 tickets`) and the last finished one (`optivem: last: triage, 2h ago`); it finds the installed plugin copy itself, so updates don't break it. When `~/.claude/settings.json` has no `statusLine`, propose `"statusLine": {"type": "command", "command": "<that command>"}` (recommended: the user can see which stage runs without scrolling back). When it has one that doesn't contain `stage.sh`, propose appending `; <that command>` to its `command` (the segment prints on its own line), showing the before and after; keep it unchanged if the user says no. Never write it without the confirm in step 4; skip it in a cloud session.
- **Cloud environment** (not a setting), in a cloud session only (`CLAUDE_CODE_REMOTE=true`): read [cloud.md](cloud.md) for the detection (plugin lines, toolchains, image registries) and list its proposal in the confirm message; step 5 applies it.
- **Morning cycles** (`maxCycles`, default 5): show the effective value (most `implement` cycles one `morning.sh` run starts). Don't ask unless the user wants more or fewer.

## 4. Confirm

Show, in one message:
- the proposed content of each file to write, keeping only the keys that differ from the defaults, plus `"$schema"`
- a diff against the existing file, if there is one
- one line per value saying where it came from (detected, from the old section, or asked)

Ask each value you couldn't work out as its own question with a recommended answer (`refine` **Ask one by one**). Then ask: *"Write these files? (yes / change …)"*, adding *"and create the labels <missing labels> in `<owner/repo>`"* when some are missing.

## 5. Write and check

- **Create the board** first, if chosen: `bash "$S/board.sh" -C "<repo-dir>" create <status name>...` (the chosen names, in board order). It creates the project titled after the repo, sets its Status options, links it to the repo and prints like `find`. Tell the user to switch on the project's "Item closed" → Done workflow by hand (no API) at `<url>/workflows`.
- **Workflow templates**, each offered only when its condition holds (the confirmed diff applies; commit it like the repo file): the **board-move workflow** (optional; a board, `board-move.yml` missing) and the **implement-issues workflow** (optional; `implement.yml` missing): read [workflows.md](workflows.md) when offering.
  **A leftover `<repo>/.github/workflows/implement-issues.yml`** (or `.yaml`; the name before 2.0.0, preflight warns on it): replace it with `implement.yml` **by default**, listed in the confirm message: delete the old file and, when `implement.yml` is missing, write the new one as in [workflows.md](workflows.md) (`implement-workflow.sh` leaves the old file's name out of `workflow_run.workflows`); commit the deletion with it, so the two never both run.
- **Allow rules**, if approved: merge the `--allow-rules` lines into `permissions.allow` of the chosen `settings.json` (on a computer `~/.claude/settings.json`), keeping every other key (`jq '.permissions.allow = ((.permissions.allow // []) + $r | unique)' --argjson r "$(bash "$S/preflight.sh" --allow-rules "<repo-dir>" | jq -R . | jq -s .)"`, written through a temp file; a file that isn't valid JSON is left as it is: report it). Re-run `--allow-rules`: it must print nothing. Commit a repo file like the repo settings file.
- **Deny rules**, on a computer when missing (a default, unless the user said no): `bash "$S/deny-rules.sh" --write` merges them into `permissions.deny` of `~/.claude/settings.json` (de-duplicated, the user's own entries and every other key kept; exit 1: the file isn't valid JSON, left as it is: report it). Re-run `--missing`: it must print nothing.
- **Self-update hook**, on a computer when missing (a default, unless the user said no): `bash "$S/self-update-hook.sh"` (idempotent; exit 1: `~/.claude/settings.json` is not valid JSON, left as it is: report it). Re-check with `--check`.
- **Branch ruleset**, for each public `trunk-based` repo (a default, listed in the confirm message). First, when the repo has remote branches besides the default one that look kept on purpose (a shared prefix such as `rehearsal/*` on several branches, `gh api repos/<owner/repo>/branches --jq '.[].name'`) and `allowedBranches` is unset, offer `allowedBranches: ["<prefix>/*"]` in the confirm message (a repo file setting; the ruleset then lets those be created, and the `guard-branch.sh` hook too). Then: `bash "$S/ruleset.sh" "<repo-dir>"` (idempotent: creates or updates the ruleset that restricts creating any branch but the default one, empty bypass list; needs admin rights on the repo, exit 1 names the failed call: report it). A private repo is skipped by the script with an `info` line (free-plan limit: rulesets work on public repos only): list it under FYI once. `--check` reads without writing. Never run it against a repo the user did not choose.
- **Cloud environment**, when step 3 found something it needs: follow [cloud.md](cloud.md), **Step 5**.
- **Create the missing labels** (priority, discussion, spike, human, parked and, in label mode, status), if approved: `bash "$S/priority.sh" -C "<repo-dir>" create`. In label mode, open issues need no filling: those without a status label count as backlog.
- Write the approved files. Create `<repo>/.claude/` if needed. Never overwrite a file without the confirmed diff. For a new board, the repo file gets only the statuses that differ from the effective user-level ones.
- Re-run `config.sh`. It must succeed, and the effective settings must match what was approved.
- For every status name in the effective `statuses`, check that it exists on the repo board (unless `repoBoard` is `"none"` or there is no board): compare them with the `status=` lines of `board.sh find`. Report any that are missing.
- **Fill a new board:** add each open issue (`gh api "repos/<owner/repo>/issues?state=open&per_page=100&page=<P>" --jq '.[] | select(.pull_request|not) | .number'`, page by page until one returns fewer than 100) with `board.sh -C "<repo-dir>" move <N> backlog`. If `dependencyBoard` is set, also add each to it as `create` does: `board.sh -C "<repo-dir>" dep-add <N>` (no Status).
- A repo-level file is shared with everyone who works on the repo: mention that it should be committed (`/optivem:commit`).
- If an old `CLAUDE.md` settings section exists, offer to remove it now.

## Change on request

For a `"<change>"` argument. Prerequisites and detection (steps 1 and 3) are skipped.

1. **Read the current state:** the user file `~/.claude/optivem.json`, and for each repo `bash "$S/workspace.sh"` lists (`<owner/repo> <path>`), its `<path>/.claude/optivem.json` and effective settings (`config.sh "<path>"`).
2. **Map the sentence to keys** (key names and values in `config/schema.json`; status roles by name as in step 3, e.g. In Review → `statuses.inReview`, "off" → `null`). Ask once if the sentence can't be mapped to a key and value, or names a repo the workspace doesn't have.
3. **Place each value:**
   - The general rule goes in the user file.
   - Each exception ("except shop", "only in api") goes in that repo's file, set to the value it should keep. Match repos by bare name.
   - A repo file that sets the key to the general rule's value already: drop the key there (it's now redundant). A repo file that sets it to another value and isn't named as an exception: say it overrides the new rule, and recommend removing the key so the rule applies (ask).
   - If the change targets only some repos ("turn on In QA in shop and api"), write only those repo files.
   - Keep each file to `"$schema"` plus the keys that differ from what it would inherit; a repo file left with only `"$schema"` is deleted.
4. **Validate** every proposed file with `config.sh --validate` (see above).
5. **Confirm:** show one diff covering every file (path, then the diff; new files in full), plus each repo's effective value of the changed keys after the change. Ask: *"Write these files? (yes / change …)"*. Write nothing before yes.
6. **Write:** the user file is just written. For each changed repo file, write it, then commit it, one commit per repo, staging only that file: with the `commitCommand` setting, `<commitCommand> --repo <path> --yes --paths ".claude/optivem.json" "<message>"`; when it's `null`, `bash "$S/commit.sh" --repo <path> --paths ".claude/optivem.json" "<message>"`. Message: `Settings: <change>`. Report a repo whose commit fails and carry on with the others.
7. Re-run `config.sh "<path>"` for each repo touched and check the changed keys have the confirmed values.

## Report

Plugin gaps setup hits are proposed as improvement tickets and filed on the user's yes ([shared-rules.md](../../issues/shared-rules.md), **Plugin gaps**).

In the Report format ([shared-rules.md](../../issues/shared-rules.md)): **Needs your attention** is the prerequisites still missing, **FYI** (the files written, the effective settings), and the next step (e.g. `/optivem:implement` once the board is set up).
