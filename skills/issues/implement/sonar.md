# implement: SonarCloud findings (step 1)

SonarCloud findings are an automated source of work, like red pipelines: step 1 files the untracked ones as one ticket, and the run works it in the normal solve order. Read this file in step 1 (not with refs or `--label`) only for a repo whose `sonar.enabled` setting is `true` (`bash "$S/config.sh" --get sonar.enabled <clone dir>`; `--workspace` or a scope.json scope: per repo, with its own clone). Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"`, then call `bash "$S/<name>.sh"`.

`sonar.minSeverity` (`bash "$S/config.sh" --get sonar.minSeverity <clone dir>`; BLOCKER > CRITICAL > MAJOR > MINOR > INFO, default INFO: everything) is a severity floor: only findings at or above it are filed; everything below is filtered out (not deferred, not reported as skipped).

Unlike a red pipeline, the findings ticket does **not** go to the head of the solve order: it is filed at `P3` and ranked by triage (step 2) like any other ticket.

Log this step in the run log ([tracking.md](tracking.md) → **Run log**): `run-log.sh ... start sonar` before section 1, `end sonar "<projects read, findings, tickets filed>"` after section 5, so the time it takes shows on the run ticket.

## Prerequisites

1. `SONAR_TOKEN` is required for private SonarCloud projects (public ones can be read without it). If it is not set, say once under FYI: "SONAR_TOKEN is not set: only public SonarCloud projects can be read. Generate one at https://sonarcloud.io/account/security and export it (in a cloud session: in the environment's settings)." In the `curl` calls below, send `-H "Authorization: Bearer $SONAR_TOKEN"` only when it is set.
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
3. **Zero keys**: skip it and list under **Needs your attention**: "`sonar.enabled` is on, but no `sonar.projectKey` was found. Does it publish to SonarCloud? Provide a key, or turn `sonar.enabled` off." (implement asks nothing). Never guess.

## 2. Fetch the open findings

Per `(organization, projectKey)`:

```bash
curl -s ${SONAR_TOKEN:+-H "Authorization: Bearer $SONAR_TOKEN"} \
  "https://sonarcloud.io/api/issues/search?componentKeys=<projectKey>&resolved=false&ps=500&p=1" | jq '.issues'
```

Paginate while `paging.total > paging.pageSize`, 2+ seconds between requests. Keep per finding: `key`, `rule` (e.g. `java:S1192`), `severity`, `type` (BUG / VULNERABILITY / CODE_SMELL / SECURITY_HOTSPOT), `component` minus its `<projectKey>:` prefix (the repo-relative path), `line`, `message`. **Apply the `sonar.minSeverity` floor here.** On HTTP 401/403, stop this source at once and report it under **Needs your attention** (the rest of the run goes on); don't retry.

## 3. Tracked or not

A finding already tracked by an open ticket is never filed again. Every ticket this file creates lists its findings' keys (below), so list the repo's open SonarCloud tickets in one call, `bash "$S/issue.sh" open <owner>/<repo> --title-prefix "SonarCloud:" --full`, write their bodies to a file and pipe the step 2 findings (one JSON object per line, with `key`, `rule`, `line` and `component`) through `bash "$S/sonar-untracked.sh" --bodies <file>`: it drops every finding whose `key` appears in a body, or whose `<rule> <path>:<line>` (or `<rule> <path>` when the line moved) does (SonarCloud re-keys findings on a re-analysis, so a key match alone files the same finding again, optivem/claude-skills#604), and prints the untracked ones. Those tickets are already in the queue or the backlog; list them as "already tracked: `<owner/repo>#N`".

## 4. File the untracked ones (a default, no question)

Zero untracked findings: one FYI line ("SonarCloud: no untracked findings for <repo>"), nothing filed.

Otherwise file **one** ticket straight away with `/optivem:create --defer-questions`: a Task titled `SonarCloud: fix <M> findings in <repo>`, with

- **Why**: the counts (by severity, by type, the top rules) and the floor (`sonar.minSeverity`);
- **Done when**: the repo's gate passes on every project in the repo, and the fixed findings are gone after the next analysis;
- **Steps**: one checkbox per project key, with its rule breakdown and where the key came from (file:line, or SonarCloud API search);
- **Findings**: one line per finding, `<key> <severity> <rule> <path>:<line> <message>`, grouped per project key (the keys are what step 3 matches on a later run);
- **How to work it** (copied into the ticket, so the worker needs no other file): fix in this order: BLOCKER bugs and vulnerabilities, CRITICAL bugs and vulnerabilities, then MAJOR, MINOR, INFO, grouped by file; fetch a rule's description only when the message and code don't make it clear (`https://sonarcloud.io/api/rules/show?key=<rule>&organization=<org>`, `.rule.htmlDesc`); build once per file, not per finding; run the gate on **every** project in the repo, not only the touched ones (a fix in a shared library can break a sibling); fix each finding **the proper way, at its root cause**: remove the cause, not the symptom, even when that is a moderately larger change (move inline scripts and styles to static files, serve a dev-only tool such as Swagger only in Development); suppressing the finding, accepting it as "won't fix" or loosening the rule is never the default, and a fix that would regress behaviour as written is reworked into the proper fix (optivem/claude-skills#549); defer a finding only when the proper fix is unclear, too costly for this ticket (a big refactor, a public API change, work across repos), still breaks the build, or is a real trade-off for the user (a disputed rule): list it as deferred in the hand-back (its key, rule, file:line, message, what was tried, the decision needed, with a recommendation that names the proper fix first and offers "accept in SonarCloud" only as the fallback, with the reason), never stop the ticket for it; never mark a finding resolved through the SonarCloud API (the next analysis clears it); never edit generated code or `dist/`, `build/`, `target/`, `node_modules/`; one commit, its message listing every project key with its rule breakdown.

Label it `sonar` if the repo has that label, then set its priority: `bash "$S/priority.sh" -C <clone dir> set <owner/repo>#<N> P3`. It lands in the repo board's intake (backlog), so triage ranks it in step 2; never put it at the head of the solve order. When the body would pass 60,000 characters, file one such ticket per project key instead.

Deferred findings from a worked findings ticket become one follow-up ticket through the run's normal hand-back, titled `SonarCloud: <D> deferred findings in <repo>` and listing their keys the same way, so they stay tracked and step 3 won't file them again.

## 5. Into the run

List the filed ticket in the hand-back under the defaults, with the counts. Read-only on SonarCloud: never call `projects/delete`, `issues/do_transition` or any mutating endpoint. 2+ seconds between SonarCloud API calls. Never use `gh api` to read file contents; the repo is checked out.
