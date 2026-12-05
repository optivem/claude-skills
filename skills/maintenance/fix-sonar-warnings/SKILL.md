---
name: fix-sonar-warnings
description: Fix all open SonarCloud issues (warnings, code smells, bugs, vulnerabilities) on the SonarCloud project(s) connected to a repository, one issue at a time. Use when a repo has open SonarCloud findings to clear.
argument-hint: "[repo folder | path] [--min-severity BLOCKER|CRITICAL|MAJOR|MINOR|INFO]"
---

Fix all open SonarCloud issues (warnings, code smells, bugs, vulnerabilities) on the SonarCloud project(s) connected to a repository, one issue at a time.

## Input

The target repo is provided as `$ARGUMENTS`. If no argument is given:
1. Default to the repo of the currently open file in the IDE (if any).
2. Else default to the current working directory's repo (`git rev-parse --show-toplevel`).
3. If neither can be resolved, ask the user: "Which repo should I fix SonarCloud warnings for?"

`$ARGUMENTS` may contain:
- A local repo folder name (e.g. `my-service`) — resolved under the workspace root (the `workspaceRoot` setting; when null, the parent folder of the current repo, `"$(cd "$(git rev-parse --show-toplevel)/.." && pwd)"`).

The plugin settings (see the plugin README → Settings) are read with `CFG=$(bash "${CLAUDE_SKILL_DIR}/../../../scripts/config.sh" [repo-dir])` and `jq -r '.<key> // empty' <<<"$CFG"`; pass the target repo's dir once it is resolved, so its own settings apply.
- An absolute path to a repo directory.
- `--min-severity <LEVEL>` where `<LEVEL>` ∈ {BLOCKER, CRITICAL, MAJOR, MINOR, INFO} — a severity floor. Only issues at or above this level are fixed; everything below is ignored entirely (not deferred, not reported as skipped — filtered out before any work). Default when omitted: INFO (i.e. fix everything). This is the only knob that actually reduces token cost on a partial run, because it cuts the issue list *before* deciding which subagents to launch (Phase 4) — a project whose every issue falls below the floor gets no subagent at all.

  Severity ordering (high → low): BLOCKER > CRITICAL > MAJOR > MINOR > INFO. `--min-severity CRITICAL` keeps BLOCKER + CRITICAL only.

## Prerequisites

Before starting:
1. Check whether `SONAR_TOKEN` is set in the environment. It is required for private SonarCloud projects (public projects can be read without it). If it is not set, warn the user once: "SONAR_TOKEN is not set — only public SonarCloud projects can be read. Generate one at https://sonarcloud.io/account/security and export it." If a later API call returns 401/403, stop (see **Rules**).
2. Verify `jq` and `curl` are available.

In the `curl` calls below, send `-H "Authorization: Bearer $SONAR_TOKEN"` only when the token is set.

## Process

### Phase 1: Discover SonarCloud projects for this repo

A repository may publish to **multiple** SonarCloud project keys (e.g. a monorepo with frontend + backend + system-test). Enumerate them all before fetching issues. The organisation and project keys are always derived at runtime — never assume an organisation.

1. **Grep the repo** for every `sonar.projectKey` and `sonar.organization` value. Look in:
   - `sonar-project.properties`, `.sonarcloud.properties`
   - `.github/workflows/*.yml` and other CI config (search for `-Dsonar.projectKey=`, `/k:`, `/o:`, `sonar.projectKey=`, `projectKey:`, `organization:`)
   - `build.gradle`, `build.gradle.kts`, `pom.xml`, `package.json`, any `*.csproj`, and SonarScanner wrapper scripts (`*.ps1`, `*.sh`)

   Use Grep with pattern `sonar\.projectKey|sonar\.organization|/k:|/o:` across the repo. Record the source file + line for each hit.

2. **API fallback** — only if the grep finds no project key (e.g. the project is bound through SonarCloud's automatic analysis, with no CI scan job). Derive the organisation and search for projects that match the repo name:
   ```bash
   IFS=/ read OWNER REPO < <(git -C "<repo>" remote get-url origin | sed -E 's#^.*github\.com[:/]##; s#\.git$##')
   ORG="${SONAR_ORG:-$(echo "$OWNER" | tr '[:upper:]' '[:lower:]')}"   # SonarCloud org keys are usually the lower-cased GitHub owner
   curl -s ${SONAR_TOKEN:+-H "Authorization: Bearer $SONAR_TOKEN"} \
     "https://sonarcloud.io/api/components/search?organization=$ORG&qualifiers=TRK&q=$REPO&ps=100" \
     | jq -r '.components[].key'
   ```
   Mark keys found this way as `(from SonarCloud API search)` in the printout below.

3. **Print what was found** — always, before doing anything else. Format:

   ```
   SonarCloud projects for <repo>:
     ✓ <org>_<key-1>   (from .github/workflows/foo-commit-stage.yml:43)
     ✓ <org>_<key-2>   (from .github/workflows/bar-commit-stage.yml:43)
     ✓ <org>_<key-3>   (from system-test/dotnet/Run-Sonar.ps1:30)

   Total: 3 project keys, organization: <org>
   ```

4. If **zero** project keys are found (grep and API search both empty), stop and ask the user: "No `sonar.projectKey` declaration found in this repo. Does it publish to SonarCloud? Provide a project key, or skip." Do not guess.

### Phase 2: Fetch open issues

For each `(organization, projectKey)` pair, call the SonarCloud issues API:

```bash
curl -s ${SONAR_TOKEN:+-H "Authorization: Bearer $SONAR_TOKEN"} \
  "https://sonarcloud.io/api/issues/search?componentKeys=<projectKey>&resolved=false&ps=500&p=1" \
  | jq '.issues'
```

Paginate if `paging.total > paging.pageSize`. Sleep 2+ seconds between paged requests.

Collect all open issues across all project keys into one list. For each issue, extract:
- `key` (SonarCloud issue id)
- `rule` (e.g. `java:S1192`)
- `severity` (BLOCKER / CRITICAL / MAJOR / MINOR / INFO)
- `type` (BUG / VULNERABILITY / CODE_SMELL / SECURITY_HOTSPOT)
- `component` (file path as `<projectKey>:<repoRelativePath>`) → strip the `<projectKey>:` prefix to get the repo-relative path
- `line` (1-indexed)
- `message`

**Apply the `--min-severity` floor here, before anything else.** If the user passed `--min-severity <LEVEL>`, drop every issue whose severity ranks below `<LEVEL>` (ordering BLOCKER > CRITICAL > MAJOR > MINOR > INFO). Filtered-out issues are gone for the rest of the run — not counted, not deferred, not reported as skipped. Default floor (no flag) is INFO, which keeps everything. Filtering at this point is what makes a partial run cheap: a project left with zero qualifying issues never gets a subagent in Phase 4.

Write the qualifying issues for each project to `<repo>/.tmp/sonar/<projectKey>.json` (make sure `.tmp/` is git-ignored).

### Phase 3: Present plan

Summarize to the user:

```
Open SonarCloud issues: N total (after --min-severity <LEVEL> floor: M to fix)
  By severity: BLOCKER=x, CRITICAL=x, MAJOR=x, MINOR=x, INFO=x
  By type:     BUG=x, VULNERABILITY=x, CODE_SMELL=x, HOTSPOT=x
  Top rules:   java:S1192 (12), java:S125 (8), ...
```

(Omit the `after --min-severity ... floor` clause when no floor was passed.) If the count to fix is zero, report "No SonarCloud issues to fix for <repo>." and stop.

Otherwise **proceed without asking**, processing issues in this order:
1. BLOCKER bugs + vulnerabilities first
2. CRITICAL bugs + vulnerabilities
3. MAJOR → MINOR → INFO
4. Within a severity, group by file to minimize back-and-forth edits on the same file.

### Phase 4 (preferred): Delegate each SonarCloud project to its own subagent

When the repo has multiple SonarCloud project keys, do **not** fix all issues in the main conversation — that bloats context with file reads from every project. Instead, spawn one subagent per project key **that has at least one qualifying issue after the `--min-severity` floor** (a project filtered down to zero gets no subagent — this is where the floor pays off in tokens), each scoped to a single SonarCloud project. The main thread:

1. Has already written the fetched issues for each project to `<repo>/.tmp/sonar/<projectKey>.json` (Phase 2).
2. Launches a subagent per project (in parallel where independent) with a self-contained prompt that includes:
   - The project key and the path to its issues JSON.
   - The repo-relative source root (e.g. `backend/java`, `frontend/typescript`).
   - The skip list (e.g. rules already deemed intentional, such as `typescript:S7739` for a test DSL that deliberately defines `.then` — pass these in explicitly so the subagent doesn't re-investigate).
   - The deferred-notes path `<repo>/.tmp/sonar/deferred-<group>.md` (see **Deferred items become one issue** below): one file per subagent, suffixed with the project/group so concurrent subagents don't race on the same file. Pass the exact path in; do not let the subagent invent its own name.
   - Instructions to fix the issues and run the local build/typecheck for that project once. Subagents do **not** commit — they return the list of files they changed, and the main thread makes the single combined commit in Phase 5 after the full verification gate passes.
3. Each subagent returns a short structured summary (fixed count, deferred count, per-rule breakdown, files changed) — the main thread aggregates these into the commit message and the final report.
4. **If any subagent deferred issues**, the main thread merges all deferred-notes files into one proposed GitHub issue (see **Deferred items become one issue** below).

Subagent prompts should be self-contained: include the rule's expected fix where it's a known mechanical pattern (e.g. "`new Error(...)` → `new TypeError(...)` for S7786", "return type `: ClassName` → `: this` for S6565 on fluent builder methods that `return this`"), so the subagent doesn't need to re-fetch rule descriptions.

Use the **general-purpose** agent type with full tool access. Do not use worktree isolation.

If the repo has only **one** SonarCloud project key, skip subagent delegation and inline the work — Phase 4 (inline) below applies.

### Phase 4 (inline, single-project fallback): Fix issues one by one

For each issue:

1. **Read** the file at `component`:`line` (with a few lines of context).
2. **Understand the rule.** If the rule isn't obvious from `message` + file context, fetch the rule description once:
   ```bash
   curl -s ${SONAR_TOKEN:+-H "Authorization: Bearer $SONAR_TOKEN"} \
     "https://sonarcloud.io/api/rules/show?key=<rule>&organization=<org>" | jq '.rule.htmlDesc'
   ```
   Cache rule descriptions in-memory across the run — don't re-fetch for repeated rules.
3. **Apply the fix** with Edit (or Write for new files, e.g. missing `equals`/`hashCode` helper).
4. **Verify locally.** If the repo has a build target that compiles the changed language, run it once per batch (group fixes per-file, then run build after the batch on that file). Do not run a full build after every single issue.
5. **Defer blockers — do not stop the whole run.** If a fix is ambiguous, affects public API, or the build fails after your change, do **not** halt the run waiting for input. Instead, append the issue to the deferred-notes file (see **Deferred items become one issue** below) and continue with the remaining issues.

   Each deferred finding gets its own section with: SonarCloud project key, rule, file:line, message, what was tried, the open question / decision needed.
6. **Do not mark the issue as resolved via the API.** SonarCloud will auto-resolve issues on the next analysis run after the commit is analysed.

### Deferred items become one issue

Deferred findings are tracked as **one GitHub issue per run**, not as plan files. Scratch notes during the run go to the git-ignored `.tmp/` folder:

```bash
TS="$(date -u +%Y%m%d-%H%M)"                    # resolve once at the start of the run
# single inline run:   .tmp/sonar/deferred.md
# per subagent:        .tmp/sonar/deferred-<group>.md   e.g. -java-tests, -dotnet-tests, -typescript
```

After the commit (Phase 5), if anything was deferred, the main thread merges the notes into one issue draft for the repo:

- **Title**: `SonarCloud: <N> deferred findings from the <TS> fix run`
- **Body** (the `/optivem:create-issue` shape): **Why** (these findings need a decision or an API change, so they were not auto-fixed), **Done when** (each finding is fixed or marked won't-fix with a reason), **Steps** (one checkbox per finding, grouped per SonarCloud project key, each with rule, file:line, message, what was tried and the decision needed, with a recommendation).
- **Label**: `sonar` if the repo has it, otherwise none.

Check first for an open issue from an earlier run (`gh api -X GET search/issues -f q='repo:<owner>/<repo> is:issue is:open "SonarCloud" "deferred findings" in:title' --jq '.items[] | "#\(.number) \(.title)"'`). If one exists, propose adding the new findings to it as a comment instead.

Creating the issue is the one step that waits for the user (Phase 6). Delete the `.tmp/sonar/deferred*.md` notes once the issue exists.

### Phase 5: Commit

**Before committing anything, run the target repo's full verification gate — on EVERY project in the repo, not just the ones you touched.** This is mandatory. A SonarCloud fix in one project (e.g. a shared library or interface) can break a sibling project that depends on it, so every project must be verified before a single commit lands.

**Preferred: the verification gate named in the target repo's CLAUDE.md** (e.g. a compile-all / build-all script at the repo root). Read the repo's CLAUDE.md for it, and follow any other rules it sets for changes. The gate must exit non-zero if any project fails.

If the repo's CLAUDE.md names no gate, fall back to per-language commands for every project in the repo (run in parallel where independent):
- Java: `./gradlew compileJava --no-daemon -q` (or `mvn compile -q`)
- TypeScript: `npx tsc --noEmit` (or `npm run type-check` / `npm run lint` if defined)
- .NET: `dotnet build --nologo -v q`

If a project fails to compile, **do not commit anything**. Investigate the failure — most often it's an over-broad `replace_all` that hit a pattern in addition to the intended targets (e.g. a SonarCloud rule asked to change a return type on a fluent method, but `replace_all` of `: ClassName {` also caught a factory method that genuinely returns a different class). Fix the root cause, re-run the gate, and only then commit.

When all fixes for the repo are verified:

1. **One combined commit per repo, not per SonarCloud project.** Even when the repo publishes to multiple SonarCloud project keys, make a single commit covering all the fixes for the whole run. The commit message must enumerate every SonarCloud project key touched and a per-project rule breakdown so traceability is preserved without splitting commits.
   - Example commit message:
     ```
     fix: resolve N SonarCloud issues across M projects

     - my-org_api-java (12): java:S106×3, java:S112×2, java:S2142×1
     - my-org_web-typescript (5): typescript:S7721×3, typescript:S7735×1, typescript:S4325×1
     - my-org_tests-typescript (80): typescript:S6565×42, typescript:S2933×13, ...
     ```
   - Commit only the files the run touched, all in one commit. Do NOT split one SonarCloud run into multiple commits.
2. **Auto-commit — do not block on the user.** The only thing that waits for the user is filing the deferred-findings issue (see **Deferred items become one issue**).
3. Commit with the configured commit command, or plain git when none is set:
   - If the target repo's `commitCommand` setting is non-null (`jq -r '.commitCommand // empty'` on `config.sh <repo>`), use it, scoped to the repo and to the files the run touched (`--yes` is required because the agent shell has no TTY):
     ```bash
     <commitCommand> --repo <repo-name> --yes --paths "<space-separated files the run changed>" "<message>"
     ```
   - Otherwise plain git:
     ```bash
     OPTIVEM_ALLOW_RAW_GIT=1 git -C <repo> add -- <files the run changed> && git -C <repo> commit -m "<message>" && git -C <repo> pull --rebase && git -C <repo> push
     ```

### Phase 6: Report

Produce a final report:

```
SonarCloud fix run — <repo>
  Fixed:    N issues across M files
  Skipped:  K issues (list with reason: needs API change / human judgment / blocked on decision)
  Unclear:  J issues (list with question)
  Commits:  <sha>
  Deferred: D findings (proposed issue below)
```

If anything was deferred, show the proposed issue (title, repo, one line per finding with its recommended decision) and ask once: *"File this issue? (yes / not yet)"*. On yes, create it and give the next step: `/optivem:solve-issues <owner>/<repo>#<N>`.

## Rules

- Read-only on SonarCloud: never call `projects/delete`, `issues/do_transition`, or any mutating SonarCloud endpoint. The goal is to fix the code — SonarCloud re-analysis will clear the issues.
- Never edit generated code, `.tmp/`, `dist/`, `build/`, `target/`, `node_modules/`, or archived folders.
- Respect the project's existing style — match formatting, indentation, naming conventions of the surrounding file.
- If a rule is disputed or the fix would regress behavior (e.g. the "duplicate string literal" rule asking you to extract a constant that hurts readability), skip and list it under **Skipped** with the reason.
- Sleep 2+ seconds between SonarCloud API calls and 1+ minute between any `gh` status polls (rate limits).
- Never use `gh api` to read file contents — all file reads happen locally (the repo is already checked out).
- On auth failure (HTTP 401/403), stop immediately and report — do not retry.
