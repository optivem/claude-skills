---
name: setup
description: Check prerequisites and set up the plugin settings - checks the optivem plugin's prerequisites and writes its settings files (user and repo), working out values from the board and workspace; applies a one-sentence settings change.
argument-hint: "[repo-dir | --repo <name>... | --workspace] [--user-only | --repo-only] [--loops [list | remove]] | <finding> | \"<change>\""
disable-model-invocation: true
---

Set up the plugin's settings for this user and for the repos in scope (by default the current repo, `--scope` for the scope.json repos, like triage, refine and implement). Setup is optional: every setting has a default and the runs create what they need, so it runs at most once per computer (or cloud environment) and once per repo, never per session; never end with "run setup, then a new session". Work out every value you can, recommend one answer per question, and write nothing until the user confirms. Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"`, then call `bash "$S/<name>.sh"`.

**Version first**: follow [version-first.md](../version/version-first.md) (`bash "$S/version.sh" --check`; a stale plugin stops this skill before any other work, with the line).

`$ARGUMENTS`: the repos, as the other skills take them: a repo folder (that one repo), `--repo <name|owner/repo|path>` (repeatable), `--workspace`, `--scope` (the repos in scope.json, in its order), or nothing: the current repo, or the repos of its own scope.json when it has one (optivem/claude-skills#540, #810, #833). **Scope first** ([shared-rules.md](../../issues/shared-rules.md) → **Scope**: resolve with `scope.sh --missing`, report the source, *N of M repos* and missing clones). What differs: a folder argument is just that folder, no scope.sh; no pull step (setup's commits pull through `commit.sh`). Several repos: follow [Several repos](#several-repos). `--user-only` or `--repo-only` limit what gets written. An argument that is a sentence rather than a folder or flag is a **change** (e.g. `"turn off In Review, except shop"`): skip to [Change on request](#change-on-request). `--loops` (start the scheduled loops), `--loops list` or `--loops remove`: skip to [Loops](#loops). A **finding** name (`allow-rules`, `deny-rules`, `hook`, `labels`, `board`, `workflows`, `pipeline-bug`, `sonar-caller`, `ruleset`, `cloud`; preflight's fix lines name it, e.g. `/optivem:setup allow-rules`): skip to [One finding](#one-finding).

Validate any settings file before writing it: write its proposed content to a temp file and run `bash "$S/config.sh" --validate <file>` (exit 1 lists each key or type that breaks `config/schema.json`). Fix the proposal; never write a file that fails.

## Several repos

When the scope holds more than one repo, the **user-level** parts run once: prerequisites (step 1), `~/.claude/optivem.json`, the allow and deny rules, the self-update hook, the status line and the cloud environment. The **repo-level** parts run for each repo, in scope order, with `<repo-dir>` its path: its current state (step 2), its repo settings file, branching strategy, labels, ATDD, review gate, SonarCloud, workflow templates, branch ruleset and repo cloud setup script (steps 3 and 5). Run each per-repo read-only check for every repo in one call, never a loop, e.g. `bash "$S/each-repo.sh" --dir <repo dir>... -- bash "$S/pipeline-bug-workflow.sh" --check {dir}` (optivem/claude-skills#645). Look at the repos' boards and settings side by side once, so a value shared by every repo is proposed for the user file, not repeated in each repo file. A repo whose files exist and need nothing is one `<owner/repo>: nothing to change` line. Step 4 is **one confirm** for every repo: the user-level part first, then one block per repo that changes (its files, diffs, labels and workflows), so one yes covers them all (`change <repo> …` adjusts one). In step 5, write and commit each repo on its own (one commit per repo, staging only its files) and report a repo that fails, then carry on with the others. A scope.json repo with no clone on this computer (`bash "$S/workspace.sh" --scope --missing` prints its name) is listed under **Needs your attention**: clone it, then run setup again.

## 1. Prerequisites

Check these and report each as ok or missing, with the fix:
- `git --version`, `jq --version`
- Plugin version: run `bash "$S/version.sh"` and report the installed and latest version. If they differ, offer to update (recommended: yes). On yes, run `bash "$S/version.sh" update`, then tell the user to run `/reload-plugins` (a skill can't reload itself). A failed version check is reported but doesn't stop setup.
- gh-optivem (`gh optivem`, called by `/optivem:characterize`, `/optivem:workspace` and a `gh optivem` command in a setting such as `actionsStatusCommand`; `atdd: true` doesn't need it, since the plugin is disconnected from gh-optivem's ATDD engine for now, optivem/claude-skills#643): `bash "$S/version.sh" gh-optivem --check` prints `gh_optivem_status=`. `missing` or `stale` (older than its latest release, `gh_optivem_latest=`): report it with the fix and offer it (recommended: yes): `bash "$S/version.sh" gh-optivem` installs or upgrades it (or by hand: `gh extension install optivem/gh-optivem` / `gh extension upgrade optivem`). `unknown`: report that the version could not be checked, and go on. `dev`: a local dev link (`gh_optivem_path=`); report it as is, nothing to install (to switch to the release: `gh extension remove optivem && gh extension install optivem/gh-optivem`).
- `gh auth status`: logged in, with the `repo` scope (no `project` scope: the plugin uses no GitHub project, optivem/claude-skills#281)
- Duplicate skills: local files in `~/.claude/commands/` or `~/.claude/skills/` with the same name as a plugin skill, so each skill would exist twice. Recommend moving them to a backup folder.
- An old `## optivem plugin settings` section in any `CLAUDE.md`: its values are the starting point in step 3, and once the JSON file is written, recommend removing the section.

Stop only if `gh` isn't logged in or `jq` is missing. Everything else is reported and setup continues.

## 2. Current state

```bash
bash "$S/config.sh" "<repo-dir>"
```

Show which of `~/.claude/optivem.json` and `<repo>/.claude/optivem.json` exist, and the effective settings. If both files exist, no migration is pending (below) and nothing below suggests a change, say so and stop.

**Pending migrations** (optivem/claude-skills#258): `bash "$S/migrate.sh" list -C "<repo-dir>"` (a `pending=<n>` last line). With any pending, run `bash "$S/migrate.sh" show -C "<repo-dir>"` and list what it would change in the confirm message (step 4); on yes, step 5 applies it first, before writing any settings file: `bash "$S/migrate.sh" apply -C "<repo-dir>"` (`applied` / `failed` lines; report a `failed` or `error` line under **Needs your attention**). Setup is the only command that applies migrations (optivem/claude-skills#673): each migration checks the live state, so a run on another computer, or again, is a no-op for one already applied. A repo settings file a migration changed is committed with that repo's other setup files (one commit per repo).

## 3. Work out values

Detect, then turn each finding into one recommendation. Keys and defaults are in `${CLAUDE_SKILL_DIR}/../../../config/schema.json`.

- **Statuses** (not a setting): ticket status is GitHub's native issue status (Backlog, Todo, In progress, In review, Done; optivem/claude-skills#259), over REST, so there is nothing to set and no token to ask for. Old `status: <role>` labels and a leftover `statusSource`, `statuses`, `repoBoard` or `dependencyBoard` key are moved by the pending migrations (step 2).
- **Where each value belongs:** a value that holds for all of the user's repos goes in `~/.claude/optivem.json`. One that applies to this repo only goes in `<repo>/.claude/optivem.json`.
- **Workspace** (`workspaceRoot`): count the git repos `bash "$S/workspace.sh"` lists (with `workspaceRoot` null, the parent folder of the current repo). If there are several, keep the default (`null`). Otherwise ask where the repos live.
- **Branching strategy** (`branchingStrategy`, repo-level unless all the user's repos work the same way): `bash "$S/repo.sh" requires-pr <owner/repo> <main>` reads `main`'s protection and rulesets and prints `yes`, `no` or `unknown` (protection unreadable; exit 5 from a cloud session: no protection known). `yes` → recommend `"scaled-trunk-based"`; otherwise `"trunk-based"` (the default). Mention `"feature-branching"` for teams whose branches live for days and keep merge commits.
- **Custom commands** (`commitCommand`, `syncCommand`, `actionsStatusCommand`): check `gh extension list` and the old `CLAUDE.md` section for a tool with commit, sync or actions-status subcommands. Recommend it if found, otherwise `null` (plain git; for CI status, `scripts/actions.sh` over REST).
- **Home repo** (`homeRepo`, where run records go): ask only if the owner has a repo whose name suggests it (e.g. `home`, `hq`); keep it private when the runs cover private repos. Otherwise `null`: the `implement` tracking issue then goes to the run's repo (with `--workspace`, the first by `repoPriority`). `"none"` only when the user wants no tracking issue at all.
- **Priority, decision, spike, human, deferred, live-check and setup labels** (`P0`–`P3`, `decision` (`priority.sh create` renames an old `discussion` label), `spike` (a Task to find out, try, check or measure; `/optivem:implement` works it), `human` (an action only a person can do; `/optivem:unblock` walks through them), `deferred`, `live-check` (a `human` ticket whose code has shipped and only a real run by a person is left; usually also `deferred`), `setup` (a `human` ticket to create an account or token or do a one-off admin step), `run` (a skill run's ticket, opened by `run-ticket.sh`; left out of triage, refine and the counts); not a setting): `bash "$S/priority.sh" -C "<repo-dir>" missing` lists the ones the repo lacks (REST, so it works in phone and web sessions too). If any are missing, recommend creating them: triage and `create` set them, without a board the open list is worked by them, `decision` and `human` tickets are never closed without a person's approval, and `deferred` ones are skipped.
- **Allow the commit, sync, close and issue scripts** (not a setting; once per computer): in auto mode each Bash call is judged on its own, and unattended commits and closes have been refused; a `permissions.allow` rule is resolved first and removes the doubt. `bash "$S/preflight.sh" --allow-rules "<repo-dir>"` prints the rules still missing, one per line: `"Bash(bash */scripts/commit.sh*)"`, `"Bash(bash */scripts/sync.sh*)"` and `"Bash(bash */scripts/close.sh*)"` (they match how skills call them, `bash "<plugin dir>/scripts/commit.sh" ...`), plus `"Bash(<command>*)"` for a custom `commitCommand` or `syncCommand`, which commits and syncs in their place, and `"Bash(gh workflow run*)"` and `"Bash(gh run rerun*)"` unless the `triggerWorkflows` setting is `false` (optivem/claude-skills#607: `implement` triggers and re-runs workflows, prod stages included, as a default, so auto mode must not refuse them). Nothing printed: say so in one line. Otherwise, on a computer, recommend adding them to `~/.claude/settings.json` (one yes covers every repo on it and survives plugin updates; `implement` never asks about them, it only shows an FYI line). In a cloud session the user file isn't kept, so the rules belong in the environment's setup script (with the cloud environment update below); until then, the repo's `.claude/settings.json`, committed, is the fallback.
- **Deny download-and-run commands** (not a setting; once per computer, optivem/claude-skills#279): a bait comment on an issue can tell a reader to paste a one-liner that downloads and runs a script. `bash "$S/deny-rules.sh" --missing` prints the `permissions.deny` rules (`config/deny-rules.json`: the list `guard-shell.sh` also enforces) that `~/.claude/settings.json` still lacks, one per line (exit 1: the file isn't valid JSON, report it). Nothing printed: say so in one line. Otherwise add them **by default** on a computer, listed in the confirm message (they only refuse commands nobody should run from a suggestion; one yes covers every repo). Never suggest a blanket `Bash(*)` or `PowerShell(*)` allow rule, and never re-add one the user removed. In a cloud session the user file isn't kept: say the rules belong in the cloud environment's own settings, under FYI.
- **ATDD** (`atdd`, `acceptanceTestPaths`, repo-level): look for an acceptance suite in the clone (folders or files named `acceptance`, `features/*.feature`, `e2e`, `system-test`, or an acceptance stage in the repo's `CLAUDE.md` or pipeline). Found: recommend `atdd: true` and the suite's globs as `acceptanceTestPaths` (e.g. `["tests/acceptance/**"]`). Not found: keep the defaults (`false`, `[]`) without asking, unless the repo is new (no source files yet, at most a README and an initial commit): then ask whether it is meant to be ATDD (recommended: no, unless the user says so).
- **Protected paths** (`protectedPaths`, repo-level, default `[]`): human-owned files the agent may not change (CI workflows, lint config, existing tests, `CLAUDE.md`); `/optivem:implement`'s gate fails a ticket that touches one its Done when doesn't name (`scripts/protected-paths.sh`). Keep the default without asking; mention it once under FYI when the repo has `.github/workflows/` (optivem/claude-skills#510).
- **Review gate** (`reviewGate`, repo-level when it differs): `code` (the default) for a repo with code; `code+security` when it handles auth, secrets, payments or user input from the network (a web service or API); `none` for a repo of docs or prompts only.
- **Run stale hours** (`runStaleHours`, default 2): after how many hours without an update an open run ticket counts as stale in `/optivem:progress`. Show the effective value; don't ask unless the user wants it changed.
- **Ready target** (`readyTarget`, default 5, repo-level when it differs): how many tickets `/optivem:refine --unattended` keeps in the ready queue. Show the effective value; don't ask unless the user wants it changed.
- **Large change** (`largeChange`, default `{ "lines": 300, "files": 10 }`, repo-level when it differs): with `reviewGate: none`, a change above either count, or touching a hard-to-undo area, still gets a fresh read-only review before it is pushed. Show the effective value; don't ask unless the user wants it changed (`null`: only the hard-to-undo areas).
- **SonarCloud** (`sonar`: `{ "enabled": false, "minSeverity": "INFO" }`, repo-level): look for a SonarCloud project in the clone (`sonar-project.properties`, `.sonarcloud.properties`, or `sonar.projectKey` / `sonar.organization` in CI config or build files). Found: ask whether CI should file its findings as tickets (the sonar-findings workflow; implement then works them like any other ticket; recommended: `enabled: true` in the repo file, keeping `minSeverity: "INFO"` unless the user wants only the higher severities, `BLOCKER` > `CRITICAL` > `MAJOR` > `MINOR` > `INFO`; a private project also needs `SONAR_TOKEN` in the environment). Not found: keep the default (off) without asking. With `enabled: true`, step 5 also offers the sonar-findings caller workflow, which files the findings from CI.
- **Continuous improvement** (`improvementRepo`, default `optivem/claude-skills`): show the effective value. Don't ask unless the user wants it off (`null`) or pointed at a fork.
- **Improvement filing** (`improvementFiling`, default `auto`, user-level): show the effective value and offer the choice (also on a later run, to change it): `auto` (recommended, files plugin gaps and logged plugin errors without asking), `ask` (proposes each in the run's one sitting of questions and files it on yes), `off` (proposes, files and logs nothing).
- **Queue size** (`queueLimit`): show the effective value (`null`: no limit, every still-valid issue is queued and solved in one run). Don't ask about it unless the user wants smaller batches.
- **Direct work threshold** (`directBelow`, default 5): show the effective value (at most this many tickets: triage and refine work in the session, no helper subagent). Don't ask unless the user wants it changed (`0`: always a subagent).
- **Plugin self-update** (`pluginAutoUpdate`, default `true`, user-level): show the effective value. Don't ask unless the user wants to pin the installed version (`false`: the session-start check only warns).
- **Workflow runs** (`triggerWorkflows`, default `true`, user-level): show the effective value. Don't ask unless the user wants `/optivem:implement` to defer prod stage and release workflow runs instead of running them (`false`; the workflow allow rules are then not added).
- **Self-update hook** (not a setting): `bash "$S/self-update-hook.sh" --check` (exit 1: missing). On a computer (`CLAUDE_CODE_REMOTE` is not `true`) a missing hook is installed **by default** in step 5: a user-level `SessionStart` hook in `~/.claude/settings.json` that refreshes the marketplace and runs its `version.sh --check --hook`, so a stale plugin updates itself at session start from any installed version. List it in the confirm message, naming the opt-out: `"pluginAutoUpdate": false` in `~/.claude/optivem.json` pins the installed version (the hook then only warns). In a cloud session, don't install it there (the container's disk isn't kept): its line goes into the cloud environment's setup script, with the plugin-install lines, in the one environment update below.
- **Stage in the status line** (not a setting; once per computer, user-level): `bash "$S/stage.sh" statusline-command` prints the command that shows the running stage (`optivem: refine · 3/7 tickets`) and the last finished one (`optivem: last: triage, 2h ago`); it finds the installed plugin copy itself, so updates don't break it. When `~/.claude/settings.json` has no `statusLine`, propose `"statusLine": {"type": "command", "command": "<that command>"}` (recommended: the user can see which stage runs without scrolling back). When it has one that doesn't contain `stage.sh`, propose appending `; <that command>` to its `command` (the segment prints on its own line), showing the before and after; keep it unchanged if the user says no. Never write it without the confirm in step 4; skip it in a cloud session.
- **Cloud environment** (not a setting), in a cloud session only (`CLAUDE_CODE_REMOTE=true`): read [cloud.md](cloud.md) for the detection (plugin lines, toolchains, image registries) and list its proposal in the confirm message; step 5 applies it.
- **Repo cloud setup script** (not a setting, repo-level, on a computer too; optivem/claude-skills#712): for each repo in scope without a `.claude/cloud-setup.sh`, offer the one `bash "$S/cloud-setup.sh" draft "<repo-dir>"` drafts from its build files, so a cloud session in that repo starts with its toolchain; read [cloud.md](cloud.md) (**The repo's own `.claude/cloud-setup.sh`**) for the detection and how the environment's setup script calls it. An existing one is never replaced.
- **Morning cycles** (`maxCycles`, default 5): show the effective value (most `implement` cycles one `morning.sh` run starts). Don't ask unless the user wants more or fewer.

## 4. Confirm

Show, in one message:
- the proposed content of each file to write, keeping only the keys that differ from the defaults, plus `"$schema"`
- a diff against the existing file, if there is one
- one line per value saying where it came from (detected, from the old section, or asked)

Ask each value you couldn't work out as its own question with a recommended answer (`refine` **Ask one by one**). Then ask: *"Write these files? (yes / change …)"*, adding *"and create the labels <missing labels> in `<owner/repo>`"* when some are missing.

**An unanswered confirm** (optivem/claude-skills#572): when the session ends or moves on with a question here (or step 5's) still unanswered, nothing is written, and the pending answer goes on a `human` ticket before the report, so `/optivem:unblock` asks it later: one ticket in the repo (user-level parts: the first repo in scope), its body the proposed files and diff in short, the question with its recommended answer, and *Run `/optivem:setup` to apply* (an open `human` ticket for the same setup answer is reused). The report names its ref; nothing stays only in chat. The run still ends with the report, its verdict line first: *"nothing written: waiting on <questions>"*, then the list of pending changes (each file and the labels, workflows or rules it would have written), so nobody takes an unanswered setup for an applied one (optivem/claude-skills#240).

## 5. Write and check

- **Workflow templates**, each offered only when its condition holds (the confirmed diff applies; commit it like the repo file): the **pipeline-Bug workflow** (recommended; `pipeline-bug.yml` missing or stale) and the **sonar-findings workflow** (recommended; `sonar.enabled` is true, effective or proposed, and `sonar-findings.yml` missing or stale): read [workflows.md](workflows.md) when offering.
  **No CI implement workflow** (optivem/claude-skills#781): implement runs only locally, on the user's Claude subscription (`/optivem:implement`, `/optivem:fix-pipelines` for a red pipeline), never on GitHub Actions billed to `ANTHROPIC_API_KEY`; setup never offers one. **A leftover `<repo>/.github/workflows/implement.yml`** or `implement-issues.yml` (or `.yaml`; preflight warns on it): delete it **by default**, listed in the confirm message, and commit the deletion like the repo file.
- **Allow rules**, if approved: merge the `--allow-rules` lines into `permissions.allow` of the chosen `settings.json` (on a computer `~/.claude/settings.json`), keeping every other key (`bash "$S/preflight.sh" --allow-rules "<repo-dir>" | bash "$S/preflight.sh" --write-allow-rules <settings.json>`; exit 1: the file isn't valid JSON, left as it is: report it). Re-run `--allow-rules`: it must print nothing. Commit a repo file like the repo settings file.
- **Deny rules**, on a computer when missing (a default, unless the user said no): `bash "$S/deny-rules.sh" --write` merges them into `permissions.deny` of `~/.claude/settings.json` (de-duplicated, the user's own entries and every other key kept; exit 1: the file isn't valid JSON, left as it is: report it). Re-run `--missing`: it must print nothing.
- **Self-update hook**, on a computer when missing (a default, unless the user said no): `bash "$S/self-update-hook.sh"` (idempotent; exit 1: `~/.claude/settings.json` is not valid JSON, left as it is: report it). Re-check with `--check`.
- **Branch ruleset**, for each public `trunk-based` repo (a default, listed in the confirm message). First, when the repo has remote branches besides the default one that look kept on purpose (a shared prefix such as `rehearsal/*` on several branches, `bash "$S/repo.sh" branches <owner/repo>`) and `allowedBranches` is unset, offer `allowedBranches: ["<prefix>/*"]` in the confirm message (a repo file setting; the ruleset then lets those be created, and the `guard-branch.sh` hook too). Then: `bash "$S/ruleset.sh" "<repo-dir>"` (idempotent: creates or updates the ruleset that restricts creating any branch but the default one, empty bypass list; needs admin rights on the repo, exit 1 names the failed call: report it). A private repo is skipped by the script with an `info` line (free-plan limit: rulesets work on public repos only): list it under FYI once. `--check` reads without writing. Never run it against a repo the user did not choose.
- **Cloud environment**, when step 3 found something it needs: follow [cloud.md](cloud.md), **Step 5**.
- **Repo cloud setup script**, if approved: write and commit it per [cloud.md](cloud.md), **Step 5** (**The repo's `.claude/cloud-setup.sh`**).
- **Create the missing labels** (priority, decision, spike, human, deferred, live-check, setup), if approved: `bash "$S/priority.sh" -C "<repo-dir>" create` (it renames an old `discussion` label).
- Write the approved files. Create `<repo>/.claude/` if needed. Never overwrite a file without the confirmed diff.
- Re-run `config.sh`. It must succeed, and the effective settings must match what was approved.
- A repo-level file is shared with everyone who works on the repo: mention that it should be committed (`/optivem:commit`).
- If an old `CLAUDE.md` settings section exists, offer to remove it now.

## One finding

For a finding argument (optivem/claude-skills#241): apply that one fix and nothing else. Steps 1 to 3 are skipped except the detection for that finding, no other setting or question is raised (no ATDD, review gate, board or statuses unless the finding is one of them), and the confirm covers only its change. The repos come from the scope flags as usual.

| Finding | Detection (step 3) | Write (step 5) |
|---|---|---|
| `allow-rules` | **Allow the commit, sync, close and issue scripts** | **Allow rules** |
| `deny-rules` | **Deny download-and-run commands** | **Deny rules** |
| `hook` | **Self-update hook** | **Self-update hook** |
| `labels` | **Priority, decision, spike, human, deferred, live-check, setup and status labels** | **Create the missing labels** |
| `board` | **Repo board** (a board or status labels) | **Create the board**, the repo settings file |
| `workflows` | a leftover `implement.yml` or `implement-issues.yml` (deleted) and the optional board-move workflow | **Workflow templates** |
| `pipeline-bug` | the pipeline-Bug caller (`pipeline-bug-workflow.sh --check`) | **Workflow templates**: the pipeline-Bug workflow only |
| `sonar-caller` | the sonar-findings caller (`sonar-findings-workflow.sh --check`) | **Workflow templates**: the sonar-findings workflow only |
| `ruleset` | the branch ruleset (`ruleset.sh --check`) | **Branch ruleset** |
| `cloud` | **Cloud environment**, **Repo cloud setup script** | **Cloud environment**, **Repo cloud setup script** |

Nothing to fix: one line saying so (e.g. `allow-rules: nothing missing`), nothing written. Otherwise show the change and ask once: *"Apply it? (yes / no)"* (recommended: yes); an unanswered confirm is handled as in step 4. An unknown finding name: list the names above and stop. The report is the usual one, limited to that finding.

## Change on request

For a `"<change>"` argument. Prerequisites and detection (steps 1 and 3) are skipped.

1. **Read the current state:** the user file `~/.claude/optivem.json`, and for each repo `bash "$S/workspace.sh"` lists (`<owner/repo> <path>`), its `<path>/.claude/optivem.json` and effective settings (`config.sh "<path>"`).
2. **Map the sentence to keys** (key names and values in `config/schema.json`, e.g. "off" → `null`). Ask once if the sentence can't be mapped to a key and value, or names a repo the workspace doesn't have.
3. **Place each value:**
   - The general rule goes in the user file.
   - Each exception ("except shop", "only in api") goes in that repo's file, set to the value it should keep. Match repos by bare name.
   - A repo file that sets the key to the general rule's value already: drop the key there (it's now redundant). A repo file that sets it to another value and isn't named as an exception: say it overrides the new rule, and recommend removing the key so the rule applies (ask).
   - If the change targets only some repos ("turn on ATDD in shop and api"), write only those repo files.
   - Keep each file to `"$schema"` plus the keys that differ from what it would inherit; a repo file left with only `"$schema"` is deleted.
4. **Validate** every proposed file with `config.sh --validate` (see above).
5. **Confirm:** show one diff covering every file (path, then the diff; new files in full), plus each repo's effective value of the changed keys after the change. Ask: *"Write these files? (yes / change …)"*. Write nothing before yes.
6. **Write:** the user file is just written. For each changed repo file, write it, then commit it, one commit per repo, staging only that file: with the `commitCommand` setting, `<commitCommand> --repo <path> --yes --paths ".claude/optivem.json" "<message>"`; when it's `null`, `bash "$S/commit.sh" --repo <path> --paths ".claude/optivem.json" "<message>"`. Message: `Settings: <change>`. Report a repo whose commit fails and carry on with the others.
7. Re-run `config.sh "<path>"` for each repo touched and check the changed keys have the confirmed values.

## Loops

Only when the user typed `--loops` (optivem/claude-skills#561). It starts, lists or stops the three scheduled loops on this computer, one set per repo in scope: triage daily, refine hourly and implement every 15 minutes (the `loopMinutes` setting). Each wake-up runs `scripts/loop.sh`, which asks a free `gh` check whether the loop has work and starts a windowless `claude -p` only then, so an idle wake-up costs no tokens; every wake-up is one line in `~/.claude/optivem-runs/loops.log`. Prerequisites, detection and the settings files (steps 1 to 5) are skipped.

- **`--loops`**: for each repo, show what will be registered, `bash "$S/loop-jobs.sh" install -C "<repo-dir>" --print` (Task Scheduler tasks `\optivem\<loop>-<repo>` on Windows, crontab lines on macOS and Linux), and ask once for every repo: *"Start these loops? (yes / no)"* (recommended: yes; installing again replaces the jobs, never doubles them). On yes run it without `--print`; it also installs the `optivem-loop` launcher in `~/.local/bin`. Exit 1: report its message under **Needs your attention** and carry on with the next repo.
- **`--loops list`**: `bash "$S/loop-jobs.sh" list`, once (every repo's jobs on this computer); show its lines and the last lines of `~/.claude/optivem-runs/loops.log`. Nothing to confirm.
- **`--loops remove`**: for each repo, `bash "$S/loop-jobs.sh" remove -C "<repo-dir>"` after one confirm naming the repos (recommended: yes). A run already going finishes on its own.

The report names the jobs started or removed, the logs (`~/.claude/optivem-runs/loops.log`, and `<loop>-<time>.log` per started run) and that questions the loops leave on tickets are answered in `/optivem:unblock` and `/optivem:refine`.

## Cloud pipeline watch

Only when the user typed `--loops` and asks for the watch to run while no computer is on (optivem/claude-skills#696, part of #668). Pipelines are watched all the time, not only when a session runs, so one **cloud scheduled task** (claude.ai, every 30 to 60 minutes, the repos of the scope attached, the cloud environment of `scripts/cloud-setup.sh`) runs this and nothing else:

1. `bash "$S/pipeline-watch.sh" --workspace` first: a script, no agent, no model call. Its last line is the verdict.
2. Verdict `nothing` (exit 1): stop. An idle wake-up costs no tokens.
3. Verdict `work` (exit 0, open pipeline Bugs no run works on): start `/optivem:fix-pipelines` (with `OPTIVEM_RUN=script`).
4. Verdict `failure` (exit 3, a watcher missing, disabled, failing or silent): do not start a fix; the dashboard shows the repo as **not watched** (Watchers check, red) and the fix is `/optivem:setup --repo <repo>` or the `gh workflow enable` line it names. Any unworked Bug lines it printed still go to `/optivem:fix-pipelines`.

A pipeline Bug reaches the user's moves (the dashboard's Waiting on you) only when its fix is stuck (a secret, an approval, a release) or past its normal time (`stuckFlagHours`); a broken or stale watcher (no completed run for 7 days) always does. Registering the task is a step in claude.ai: show the user this text and the repos to attach; setup cannot create it.

## Report

Plugin gaps setup hits are proposed as improvement tickets and filed on the user's yes ([shared-rules.md](../../issues/shared-rules.md), **Plugin gaps**).

Setup always ends with this report, also when it stops on a question with no answer (see **An unanswered confirm**: the verdict is *"nothing written: waiting on <questions>"* plus the pending changes). When a later message assumes setup ran (e.g. "I've run setup") and this session has no report saying it wrote something, re-check the state first (`config.sh`, `preflight.sh --allow-rules`, `deny-rules.sh --missing`, `self-update-hook.sh --check`, `priority.sh missing`) and answer with what is and isn't applied, never with what setup would have done (optivem/claude-skills#240).

**Step timings** ([shared-rules.md](../../issues/shared-rules.md) → **Step timings**, optivem/claude-skills#644): time each numbered step (and the per-repo workflow-state checks) with `run-log.sh` (`<scratchpad>/setup-run-log.tsv`); the `run-log.sh ... summary` timing line ends the **FYI**.

In the Report format ([shared-rules.md](../../issues/shared-rules.md)): **Needs your attention** is the prerequisites still missing, **FYI** (the scope: the repos covered and, with `--scope`, that they came from scope.json, and the FYI line when the current repo is not listed; the files written, per repo; the effective settings), and the next step (e.g. `/optivem:implement` once the board is set up).
