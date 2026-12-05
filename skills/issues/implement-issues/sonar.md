# implement-issues: SonarCloud findings (`--sonar`)

Fix the open SonarCloud findings (warnings, code smells, bugs, vulnerabilities) of the SonarCloud project(s) connected to a repo: the current repo, or `--repo <name>` (a folder name resolved under the workspace root, or an absolute path). The findings are filed as one ticket, then implemented; findings that need a decision become one more ticket. This replaces steps 1 to 6 of SKILL.md; its defaults, plugin gaps, **Unattended** and hand-back rules still apply.

`$S` is `${CLAUDE_SKILL_DIR}/../../../scripts`. Settings: `CFG=$(bash "$S/config.sh" <repo dir>)`.

`--min-severity <LEVEL>` (BLOCKER > CRITICAL > MAJOR > MINOR > INFO) is a severity floor: only findings at or above it are fixed; everything below is filtered out before any work (not deferred, not reported as skipped). Default INFO (everything). It is the knob that cuts tokens on a partial run, since a project left with no qualifying finding gets no subagent.

## Prerequisites

1. `SONAR_TOKEN` is required for private SonarCloud projects (public ones can be read without it). If it is not set, warn once: "SONAR_TOKEN is not set: only public SonarCloud projects can be read. Generate one at https://sonarcloud.io/account/security and export it." In the `curl` calls below, send `-H "Authorization: Bearer $SONAR_TOKEN"` only when it is set.
2. `jq` and `curl` are available.

## 1. Discover the SonarCloud projects

A repo may publish to **several** project keys (e.g. a monorepo with frontend + backend + system-test). The organisation and keys are always derived at runtime, never assumed.

1. **Grep the repo** for `sonar\.projectKey|sonar\.organization|/k:|/o:` (also `-Dsonar.projectKey=`, `projectKey:`, `organization:`) in `sonar-project.properties`, `.sonarcloud.properties`, `.github/workflows/*.yml` and other CI config, `build.gradle(.kts)`, `pom.xml`, `package.json`, `*.csproj` and SonarScanner wrapper scripts (`*.ps1`, `*.sh`). Record the source file and line for each hit.
2. **API fallback**, only if the grep finds no key (e.g. automatic analysis, no CI scan job):
   ```bash
   IFS=/ read OWNER REPO < <(git -C "<repo>" remote get-url origin | sed -E 's#^.*github\.com[:/]##; s#\.git$##')
   ORG="${SONAR_ORG:-$(echo "$OWNER" | tr '[:upper:]' '[:lower:]')}"   # org keys are usually the lower-cased GitHub owner
   curl -s ${SONAR_TOKEN:+-H "Authorization: Bearer $SONAR_TOKEN"} \
     "https://sonarcloud.io/api/components/search?organization=$ORG&qualifiers=TRK&q=$REPO&ps=100" | jq -r '.components[].key'
   ```
   Mark keys found this way `(from SonarCloud API search)`.
3. **Print what was found**, always, before anything else:
   ```
   SonarCloud projects for <repo>:
     ✓ <org>_<key-1>   (from .github/workflows/foo-commit-stage.yml:43)
     ✓ <org>_<key-2>   (from SonarCloud API search)
   Total: 2 project keys, organization: <org>
   ```
4. **Zero keys**: this is a question for the step 4 batch ("No `sonar.projectKey` found. Does it publish to SonarCloud? Provide a key, or skip."; unattended: skip, under **Needs your attention**). Never guess.

## 2. Fetch the open findings

Per `(organization, projectKey)`:

```bash
curl -s ${SONAR_TOKEN:+-H "Authorization: Bearer $SONAR_TOKEN"} \
  "https://sonarcloud.io/api/issues/search?componentKeys=<projectKey>&resolved=false&ps=500&p=1" | jq '.issues'
```

Paginate while `paging.total > paging.pageSize`, 2+ seconds between requests. Keep per finding: `key`, `rule` (e.g. `java:S1192`), `severity`, `type` (BUG / VULNERABILITY / CODE_SMELL / SECURITY_HOTSPOT), `component` minus its `<projectKey>:` prefix (the repo-relative path), `line`, `message`. **Apply the `--min-severity` floor here.** Write the qualifying findings per project to `<repo>/.tmp/sonar/<projectKey>.json` (make sure `.tmp/` is git-ignored).

## 3. Summary and ticket

```
Open SonarCloud findings: N total (after --min-severity <LEVEL> floor: M to fix)
  By severity: BLOCKER=x, CRITICAL=x, MAJOR=x, MINOR=x, INFO=x
  By type:     BUG=x, VULNERABILITY=x, CODE_SMELL=x, HOTSPOT=x
  Top rules:   java:S1192 (12), java:S125 (8), ...
```

(Omit the floor clause without a floor.) Zero to fix: report "No SonarCloud findings to fix for <repo>." and stop.

Otherwise **file the run's ticket** (a default, no question) with `/optivem:create-issues --defer-questions`: a Task titled `SonarCloud: fix <M> findings in <repo>`, Why (the findings and their source), Done when (the repo's gate passes and the fixed findings are gone after the next analysis), Steps (one checkbox per project key, with its rule breakdown). Label `sonar` if the repo has it. Claim it, then **proceed without asking**, in this order: BLOCKER bugs and vulnerabilities, CRITICAL bugs and vulnerabilities, then MAJOR → MINOR → INFO; within a severity, group by file.

## 4. Fix

**Several project keys: one subagent per project** that has at least one qualifying finding (`general-purpose` agent, full tools, never worktree isolation), in parallel where independent, so file reads from every project stay out of this session. Each prompt is self-contained:

- the project key and the path to its findings JSON, and the repo-relative source root (e.g. `backend/java`);
- the skip list (rules already deemed intentional, e.g. `typescript:S7739` for a test DSL that deliberately defines `.then`), so it doesn't re-investigate;
- the known mechanical fixes (e.g. "`new Error(...)` → `new TypeError(...)` for S7786", "return type `: ClassName` → `: this` for S6565 on fluent builder methods that `return this`"), so it doesn't re-fetch rule descriptions;
- its deferred-notes path, `<repo>/.tmp/sonar/deferred-<group>.md` (one per subagent, so they don't race; pass the exact path);
- fix the findings and run that project's local build/typecheck once; **do not commit**; return a short summary: fixed count, deferred count, per-rule breakdown, files changed.

**One project key: inline**, per finding:

1. Read the file at `component`:`line` with a few lines of context.
2. If the rule isn't obvious from `message` and the code, fetch its description once and cache it for the run: `curl -s ${SONAR_TOKEN:+-H "Authorization: Bearer $SONAR_TOKEN"} "https://sonarcloud.io/api/rules/show?key=<rule>&organization=<org>" | jq '.rule.htmlDesc'`.
3. Apply the fix with Edit (or Write for a new file, e.g. a missing `equals`/`hashCode` helper).
4. Build per batch (group fixes per file, then build once after that file), not after every finding.
5. **Defer, don't stop**: a fix that is ambiguous, affects a public API, or breaks the build goes to the deferred notes (`.tmp/sonar/deferred.md`; per finding: project key, rule, file:line, message, what was tried, the decision needed) and the run continues.
6. Never mark a finding resolved via the API: the next analysis clears it.

## 5. Gate and commit

**Before committing, run the repo's full verification gate on every project in the repo, not only the ones touched**: a fix in a shared library can break a sibling. Use the gate named in the repo's `CLAUDE.md` (it must exit non-zero if any project fails). With none named, per language for every project: Java `./gradlew compileJava --no-daemon -q` (or `mvn compile -q`), TypeScript `npx tsc --noEmit` (or `npm run type-check` / `npm run lint`), .NET `dotnet build --nologo -v q`.

If a project fails, **commit nothing**: find the root cause (most often an over-broad `replace_all` that also hit a method returning a different class), fix it, re-run the gate (at most 2 retries; then the ticket is blocked, and its patch is saved as in **Unattended**).

Then **one combined commit per repo** (not per project key; the run's ticket is the one ticket), without asking, with the commit command (`commitCommand` with `--repo <repo> --yes --paths "<files>"`, or `bash "$S/commit.sh" --repo <repo> --paths "<files>"`), staging only the files the run changed. The message references the ticket and enumerates every project key with its rule breakdown:

```
Resolve N SonarCloud findings across M projects (<owner/repo>#<T>)

- my-org_api-java (12): java:S106×3, java:S112×2, java:S2142×1
- my-org_web-typescript (5): typescript:S7721×3, typescript:S7735×1, typescript:S4325×1
```

Tick the ticket's Steps checkboxes.

## 6. Deferred findings become one ticket

If anything was deferred, merge every `.tmp/sonar/deferred*.md` into one ticket (a default, no question): first check for an open one from an earlier run (`gh api -X GET search/issues -f q='repo:<owner>/<repo> is:issue is:open "SonarCloud" "deferred findings" in:title' --jq '.items[] | "#\(.number) \(.title)"'`) and add the new findings to it as a comment instead. Otherwise `/optivem:create-issues --defer-questions`: title `SonarCloud: <D> deferred findings from the <YYYYMMDD-HHMM UTC> fix run`, Why (these need a decision or an API change, so they were not auto-fixed), Done when (each is fixed or marked won't-fix with a reason), Steps (one checkbox per finding, grouped per project key: rule, file:line, message, what was tried, the decision needed with a recommendation), label `sonar` if the repo has it. Delete the notes once it exists.

## 7. Hand back

In the Report format (SKILL.md): Verdict, Needs your attention, then FYI:

```
SonarCloud fix run — <repo> (<owner/repo>#<T>)
  Fixed:    N findings across M files
  Skipped:  K (each with the reason: needs an API change / human judgment / a decision)
  Commits:  <sha>
  Deferred: D findings → <owner/repo>#<D>
```

The run's ticket joins the hand-back's close question (Needs your attention); the deferred ticket is listed under the defaults, with *"Next: `/optivem:implement-issues <owner/repo>#<D>`"*.

## Rules

- Read-only on SonarCloud: never call `projects/delete`, `issues/do_transition` or any mutating endpoint; the code fix plus re-analysis clears the findings.
- Never edit generated code, `.tmp/`, `dist/`, `build/`, `target/`, `node_modules/` or archived folders.
- Match the surrounding file's style (formatting, indentation, naming).
- A disputed rule, or a fix that would regress behaviour (e.g. extracting a constant that hurts readability), is skipped and listed under **Skipped** with the reason.
- 2+ seconds between SonarCloud API calls, 1+ minute between any `gh` status polls.
- Never use `gh api` to read file contents; the repo is checked out.
- On HTTP 401/403, stop at once and report; don't retry.
