---
name: setup
description: Check the optivem plugin's prerequisites and create or update its settings files (user and repo), working out values from the board and workspace; apply a one-sentence settings change; or, with --update, update the plugin.
argument-hint: "[repo-dir] [--user-only | --repo-only] | \"<change>\" | --update"
disable-model-invocation: true
---

Set up the plugin's settings for this user and, optionally, for one repo. Setup is optional (optivem/claude-skills#189): every setting has a default and the runs create what they need, so it runs at most once per computer (or cloud environment) and once per repo, never per session; never end with "run setup, then a new session". Work out every value you can, recommend one answer per question, and write nothing until the user confirms. `$S` is `${CLAUDE_SKILL_DIR}/../../../scripts`.

**Version first**: follow [version-first.md](../version/version-first.md) (`bash "$S/version.sh" --check`; a stale plugin is updated without asking and this skill continues on the new copy).

`$ARGUMENTS`: an optional repo folder (default: the current repo), and `--user-only` or `--repo-only` to limit what gets written. An argument that is a sentence rather than a folder or flag is a **change** (e.g. `"turn off In Review, except shop"`): skip to [Change on request](#change-on-request). `--update` only updates the plugin: follow [update.md](update.md) and stop.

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

  - **No open linked project** (exit 4): `implement` needs a board or status labels to fill a queue in its triage step. Offer four choices: **Triage with a board** (create one; recommended when the user works on their computer), **Status labels** (no board, no token: keep `"auto"` and create the `status: <role>` labels below; recommended when the user works from phone or web sessions), **No statuses: triage only classifies and closes, and issues are solved straight from the open list** (`repoBoard: "none"` and `statusSource: "board"`), or **skip for now** (keep `"auto"`). To create one, propose its statuses in board order, and let the user keep or drop each optional one: Backlog, Selected (optional), Ready, In Progress, In Review (optional), In Acceptance (optional), In QA (optional), Done. Recommend the set (and names) the sibling repos' boards use: run `board.sh -C <path> find` for the repos `workspace.sh` lists. Map the chosen names to roles as below; the board is created in step 5.
  - **Statuses fit the roles:** map them by name. backlog: Inbox, Todo, Backlog, New. selected (optional): Selected, Next, Up next, Committed. ready: Ready, Refined, Todo, Next (when there is no separate selected column). inProgress: Now, In Progress, Doing. inReview (optional): In Review, Code Review, Review. inAcceptance (optional): In Acceptance, Acceptance. inQa (optional): In QA, QA, Testing. done: Done, Closed. Leave out any role whose name equals the default. For an optional role the board has a status for, **respect a role the user turned off**: if its effective setting is `null`, don't propose it; ask whether to turn it on (recommended: keep it off when a settings file sets it to `null` explicitly). Propose it only when no settings file exists yet.
  - **Statuses describe something else** (e.g. In Review / Waiting on author, a review or support queue), or the board is driven by automation: recommend `repoBoard: "none"` for this repo, so the skills never move its items.
- **Status source** (`statusSource`, default `"auto"`: the board when reachable, otherwise `status: <role>` labels): show the effective value. For a repo with a board and no board-move workflow that is used from phone or web sessions, recommend `"board"` in the repo file, so those sessions (which can't see the board) never write labels.
- **One column for backlog and ready** (e.g. GitHub's basic Todo board): say that triage (in `implement`) can then only close and merge, and recommend adding a separate Ready column.
- **Where each value belongs:** a value that holds for all of the user's repos goes in `~/.claude/optivem.json`. One that applies to this repo only, such as `repoBoard: "none"` or statuses that differ from the user's usual ones, goes in `<repo>/.claude/optivem.json`. To judge "usual", look at the boards of two or three sibling repos in the workspace.
- **Workspace** (`workspaceRoot`): count the git repos `bash "$S/workspace.sh"` lists (with `workspaceRoot` null, the parent folder of the current repo). If there are several, keep the default (`null`). Otherwise ask where the repos live.
- **Branching strategy** (`branchingStrategy`, repo-level unless all the user's repos work the same way): read `main`'s protection with `gh api repos/<owner/repo>/branches/<main>/protection --jq '.required_pull_request_reviews != null'` (a 403 or 404, or exit 5 from a cloud session: no protection known), and its rulesets with `gh api repos/<owner/repo>/rules/branches/<main> --jq 'any(.[]; .type == "pull_request")'`. PRs required → recommend `"scaled-trunk-based"`; otherwise `"trunk-based"` (the default). Mention `"feature-branching"` for teams whose branches live for days and keep merge commits.
- **Custom commands** (`commitCommand`, `syncCommand`, `actionsStatusCommand`): check `gh extension list` and the old `CLAUDE.md` section for a tool with commit, sync or actions-status subcommands. Recommend it if found, otherwise `null` (plain git; for CI status, `scripts/actions.sh` over REST).
- **Dependency board** (`dependencyBoard`): list the owner's open projects (`gh project list --owner "$OWNER"`). Recommend one only if it is clearly not a repo board (e.g. it holds issues from many repos); otherwise `null`.
- **Strategy repo** (`strategyRepo`): ask only if the owner has a private repo whose name suggests strategy or planning. Otherwise `null`: the `implement` tracking issue then goes to the run's repo (with `--workspace`, the first by `repoPriority`). `"none"` only when the user wants no tracking issue at all.
- **Priority, discussion, human, parked and status labels** (`P0`–`P3`, `discussion`, `human` (an action only a person can do; `/optivem:status --walk` walks through them), `parked`, and in label mode the `status: <role>` labels; not a setting): `bash "$S/priority.sh" -C "<repo-dir>" missing` lists the ones the repo lacks (REST, so it works in phone and web sessions too; it lists the status labels when `board.sh source` prints `labels`). Label mode needs no token or secret: don't ask for one. If any are missing, recommend creating them: triage and `create` set them, without a board the open list is worked by them, `discussion` and `human` tickets are never closed without a person's approval, and `parked` ones are skipped.
- **Allow the commit, sync and close scripts** (not a setting): in auto mode each Bash call is judged on its own, and unattended commits and closes have been refused; a `permissions.allow` rule is resolved first and removes the doubt. If neither `<repo>/.claude/settings.json` nor `~/.claude/settings.json` has all three, recommend adding `"Bash(bash */scripts/commit.sh*)"`, `"Bash(bash */scripts/sync.sh*)"` and `"Bash(bash */scripts/close.sh*)"` (they match how skills call them, `bash "<plugin dir>/scripts/commit.sh" ...`) to the repo's `.claude/settings.json`, committed so cloud sessions read it; the user file is the alternative (every repo, but not cloud sessions).
- **ATDD** (`atdd`, `acceptanceTestPaths`, repo-level): look for an acceptance suite in the clone (folders or files named `acceptance`, `features/*.feature`, `e2e`, `system-test`, or an acceptance stage in the repo's `CLAUDE.md` or pipeline). Found: recommend `atdd: true` and the suite's globs as `acceptanceTestPaths` (e.g. `["tests/acceptance/**"]`). Not found: keep the defaults (`false`, `[]`) without asking.
- **Review gate** (`reviewGate`, repo-level when it differs): `code` (the default) for a repo with code; `code+security` when it handles auth, secrets, payments or user input from the network (a web service or API); `none` for a repo of docs or prompts only.
- **Continuous improvement** (`improvementRepo`, default `optivem/claude-skills`): show the effective value. Don't ask unless the user wants it off (`null`) or pointed at a fork.
- **Queue size** (`queueLimit`): show the effective value (`null`: no limit, every still-valid issue is queued and solved in one run). Don't ask about it unless the user wants smaller batches.
- **Plugin self-update** (`pluginAutoUpdate`, default `true`, user-level): show the effective value. Don't ask unless the user wants to pin the installed version (`false`: the session-start check only warns).
- **Self-update hook** (not a setting, optivem/claude-skills#169): `bash "$S/self-update-hook.sh" --check` (exit 1: missing). On a computer (`CLAUDE_CODE_REMOTE` is not `true`) a missing hook is installed **by default** in step 5: a user-level `SessionStart` hook in `~/.claude/settings.json` that refreshes the marketplace and runs its `version.sh --check --hook`, so a stale plugin updates itself at session start from any installed version. List it in the confirm message, naming the opt-out: `"pluginAutoUpdate": false` in `~/.claude/optivem.json` pins the installed version (the hook then only warns). In a cloud session, don't install it there (the container's disk isn't kept): show the setup script block from the README's *Phone and web sessions* (its last line, `bash ~/.claude/plugins/marketplaces/claude-skills/scripts/self-update-hook.sh || true`, installs the hook) for the user to paste into the cloud environment's **Setup script** once.
- **Morning cycles** (`maxCycles`, default 5): show the effective value (most `implement` cycles one `morning.sh` run starts). Don't ask unless the user wants more or fewer.

## 4. Confirm

Show, in one message:
- the proposed content of each file to write, keeping only the keys that differ from the defaults, plus `"$schema"`
- a diff against the existing file, if there is one
- one line per value saying where it came from (detected, from the old section, or asked)

Ask each value you couldn't work out as its own question with a recommended answer (`implement` **Ask one by one**). Then ask: *"Write these files? (yes / change …)"*, adding *"and create the labels <missing labels> in `<owner/repo>`"* when some are missing.

## 5. Write and check

- **Create the board** first, if chosen: `bash "$S/board.sh" -C "<repo-dir>" create <status name>...` (the chosen names, in board order). It creates the project titled after the repo, sets its Status options, links it to the repo and prints like `find`. Tell the user to switch on the project's "Item closed" → Done workflow by hand (no API) at `<url>/workflows`.
- **Acceptance workflow**, when `statuses.inAcceptance` is set and `<repo>/.github/workflows/acceptance-result.yml` is missing: offer to copy `${CLAUDE_SKILL_DIR}/../../../templates/workflows/acceptance-result.yml` there (the confirmed diff applies; the header says how the acceptance pipeline calls it). With a board, name the repo secret it needs: `OPTIVEM_PROJECT_TOKEN`, a token with project access (classic PAT: `repo` + `project`), which the user adds under the repo's Actions secrets; in label mode (`board.sh source` prints `labels`) it needs no secret, only `issues: write` in the calling job's `permissions` (the header shows it). The repo's `.claude/optivem.json` must hold `inAcceptance` (and `inQa`), since the workflow runs without the user file. Don't edit the pipeline itself; tell the user to add the calling job. Commit it like the repo file.
- **Board-move workflow** (optional, for users who want board moves from phone/web sessions; never offered in label mode), when the repo has a board and `<repo>/.github/workflows/board-move.yml` is missing: offer to copy `${CLAUDE_SKILL_DIR}/../../../templates/workflows/board-move.yml` there (the confirmed diff applies). It lets phone/web sessions, which can't reach the board, queue board moves (`board.sh move` dispatches it). Name the repo secret it needs: `OPTIVEM_PROJECT_TOKEN`, a token with project access (classic PAT: `repo` + `project`), added under the repo's Actions secrets; the repo's `.claude/optivem.json` must hold the `statuses.*` names. Commit it like the repo file.
- **Implement-issues workflow** (optional: unattended runs on GitHub Actions without the user's computer, README → Unattended runs on GitHub Actions), when `<repo>/.github/workflows/implement.yml` is missing: offer to add it from the template with `bash "$S/implement-workflow.sh" "<repo-dir>"`: it prints the file with the repo's pipeline workflow names (each `.github/workflows/*.yml`'s `name:`) filled into `workflow_run.workflows`, and lints it (actionlint when installed, else a YAML parse; its stderr says which). Show that output in the confirmed diff, with the names it found (a `warn workflows:` line: none found, the `"CI"` placeholder stays: ask for the names). On yes, `bash "$S/implement-workflow.sh" --write "<repo-dir>"` writes it (exit 1: the lint failed, nothing written: report its output; 3: the file exists). Name the repo secret it needs, `ANTHROPIC_API_KEY` (each run is billed; `--max-budget-usd` caps one run), and that the run sees no board without `OPTIVEM_PROJECT_TOKEN`: recommend status labels for such a repo. Commit it like the repo file.
  **A leftover `<repo>/.github/workflows/implement-issues.yml`** (or `.yaml`; the name before 2.0.0, preflight warns on it): replace it with `implement.yml` **by default**, listed in the confirm message: delete the old file and, when `implement.yml` is missing, write the new one as above (`implement-workflow.sh` leaves the old file's name out of `workflow_run.workflows`); commit the deletion with it, so the two never both run.
- **Allow rules**, if approved: merge them into `permissions.allow` of the chosen `settings.json`, keeping every other key (`jq '.permissions.allow = ((.permissions.allow // []) + $r | unique)' --argjson r '[...]'`). Commit the repo file like the repo settings file.
- **Self-update hook**, on a computer when missing (a default, unless the user said no): `bash "$S/self-update-hook.sh"` (idempotent; exit 1: `~/.claude/settings.json` is not valid JSON, left as it is: report it). Re-check with `--check`.
- **Create the missing labels** (priority, discussion, human, parked and, in label mode, status), if approved: `bash "$S/priority.sh" -C "<repo-dir>" create`. In label mode, open issues need no filling: those without a status label count as backlog.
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

Plugin gaps setup hits are filed as improvement tickets without asking (`implement` rules).

In the Report format (`implement`): a one-line **Verdict**, then **Needs your attention** (numbered, each with a recommended answer, or *nothing*: the prerequisites still missing), then **FYI** (the files written, the effective settings), and the next step (e.g. `/optivem:implement` once the board is set up).
