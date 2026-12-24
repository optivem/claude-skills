#!/usr/bin/env bash
# Tests for scripts/preflight.sh: the leftover workflow, pipeline-bug and sonar-findings callers (optivem/claude-skills#181,
# #527, #619), the gate commands (#516) and --drift (#582), on the shared harness (preflight-harness.sh;
# `gh`, `claude` and `curl` stubbed, no network). Run: bash scripts/tests/preflight-workflows.test.sh
# Covers: scripts/migrate.sh scripts/migrations/
. "$(dirname "$0")/preflight-harness.sh"

fast deny-rules version ruleset gh-optivem
gh_repo_stub

# A leftover CI implement workflow (optivem/claude-skills#181, #781): preflight warns, naming the delete fix.
STUB_LATEST=2.1.0 run
check "no leftover workflow: no workflow line" '! grep -q "^warn workflow " <<<"$out"'
mkdir -p "$repo/.github/workflows"
printf 'name: Implement issues\non: workflow_dispatch\n' > "$repo/.github/workflows/implement-issues.yml"
printf 'name: Build\non: push\n' > "$repo/.github/workflows/ci.yml"
STUB_LATEST=2.1.0 run
check "leftover workflow: one warn line naming the fix" '[ "$(grep -c "^warn workflow a/b: .github/workflows/implement-issues.yml runs /optivem:implement on GitHub Actions, billed to ANTHROPIC_API_KEY; .*fix: /optivem:setup workflows deletes it" <<<"$out")" -eq 1 ]'
mv "$repo/.github/workflows/implement-issues.yml" "$repo/.github/workflows/implement.yml"
STUB_LATEST=2.1.0 run
check "leftover implement.yml: one warn line naming the fix" '[ "$(grep -c "^warn workflow a/b: .github/workflows/implement.yml runs /optivem:implement on GitHub Actions, .*fix: /optivem:setup workflows deletes it" <<<"$out")" -eq 1 ]'
rm -rf "$repo/.github"

# The pipeline-Bug caller (optivem/claude-skills#527): missing and stale (a renamed workflow) each warn with the fix.
mkdir -p "$repo/.github/workflows"
printf 'name: Build\non: push\n' > "$repo/.github/workflows/ci.yml"
STUB_LATEST=2.1.0 run
check "pipeline-bug: missing caller warns" '[ "$(grep -c "^warn pipeline-bug a/b: no .github/workflows/pipeline-bug.yml, .*fix: /optivem:setup pipeline-bug adds it" <<<"$out")" -eq 1 ]'
mkdir -p "$plugin/templates"; cp -r "$src/templates/workflows" "$plugin/templates/"
bash "$plugin/scripts/pipeline-bug-workflow.sh" --write "$repo" 2>/dev/null
STUB_LATEST=2.1.0 run
check "pipeline-bug: current caller is ok" 'grep -q "^ok pipeline-bug a/b" <<<"$out" && ! grep -q "^warn pipeline-bug" <<<"$out"'
printf 'name: Build and test\non: push\n' > "$repo/.github/workflows/ci.yml"
STUB_LATEST=2.1.0 run
check "pipeline-bug: renamed workflow warns stale" 'grep -q "^warn pipeline-bug a/b: the caller is stale (missing=\[\"Build\"\] unwatched=\[\"Build and test\"\];.*fix: /optivem:setup pipeline-bug rewrites it" <<<"$out"'
rm -rf "$repo/.github"

# The sonar-findings caller (optivem/claude-skills#619): no line with sonar off; with sonar.enabled, missing and stale
# (a new project key) each warn with the fix, a current caller is ok.
mkdir -p "$repo/.github/workflows" "$repo/.claude"
printf 'name: Build\non: push\njobs:\n  b:\n    steps:\n      - run: ./gradlew build sonar\n' > "$repo/.github/workflows/ci.yml"
printf 'sonar.projectKey=o_app\n' > "$repo/sonar-project.properties"
STUB_LATEST=2.1.0 run
check "sonar-caller: sonar off, no line" '! grep -q "sonar-caller" <<<"$out"'
printf '{"sonar":{"enabled":true}}\n' > "$repo/.claude/optivem.json"
STUB_LATEST=2.1.0 run
check "sonar-caller: missing caller warns" '[ "$(grep -c "^warn sonar-caller a/b: sonar.enabled is on but there is no .github/workflows/sonar-findings.yml, .*fix: /optivem:setup sonar-caller adds it" <<<"$out")" -eq 1 ]'
bash "$plugin/scripts/sonar-findings-workflow.sh" --write "$repo" 2>/dev/null
STUB_LATEST=2.1.0 run
check "sonar-caller: current caller is ok" 'grep -q "^ok sonar-caller a/b" <<<"$out" && ! grep -q "^warn sonar-caller" <<<"$out"'
printf 'sonar.projectKey=o_new\n' > "$repo/sonar-project.properties"
STUB_LATEST=2.1.0 run
check "sonar-caller: a new key warns stale" 'grep -q "^warn sonar-caller a/b: the caller is stale (missing=\[\] unwatched=\[\] unlisted=\[\"o_new\"\];.*fix: /optivem:setup sonar-caller rewrites it" <<<"$out"'
rm -rf "$repo/.github" "$repo/sonar-project.properties" "$repo/.claude/optivem.json"

# Actions turned off (optivem/claude-skills#890): one info line, no caller checked; unreadable is a warn and they are.
mkdir -p "$repo/.github/workflows"; printf 'name: Build\non: push\n' > "$repo/.github/workflows/ci.yml"
STUB_USER=1 STUB_ACTIONS=false STUB_LATEST=2.1.0 run
check "Actions off: the FYI line, no pipeline-bug or sonar-caller line" 'grep -qx "info a/b actions-disabled: pipelines not checked" <<<"$out" && ! grep -qE "^(ok|warn) (pipeline-bug|sonar-caller) " <<<"$out"'
STUB_USER=1 STUB_NOPERM=1 STUB_LATEST=2.1.0 run
check "permission unreadable: a warn, and the caller is still checked" 'grep -q "^warn actions a/b: could not read actions/permissions" <<<"$out" && grep -q "^warn pipeline-bug a/b: no " <<<"$out" && ! grep -q "actions-disabled" <<<"$out"'
rm -rf "$repo/.github"

# Gate commands (optivem/claude-skills#516): a script or tool the gate source names that is gone is a warn line.
printf 'Gate: `bash scripts/tests/run.sh --changed` and `make test`.\n' > "$repo/CLAUDE.md"
run
check "gate: missing script is a warn line naming the file and command" 'grep -q "^warn gate .*: CLAUDE.md: \`bash scripts/tests/run.sh --changed\`: scripts/tests/run.sh not found" <<<"$out"'
mkdir -p "$repo/scripts/tests"; : > "$repo/scripts/tests/run.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$tmp/bin/make"; chmod +x "$tmp/bin/make"
run
check "gate: all commands found: ok line, no warn" 'grep -q "^ok gate .*CLAUDE.md: 2 commands found" <<<"$out" && ! grep -q "^warn gate" <<<"$out"'
rm -f "$tmp/bin/make" "$repo/CLAUDE.md"; rm -rf "$repo/scripts"

# --drift (optivem/claude-skills#582): read-only; silent when nothing is needed, one line per needed step otherwise.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *labels=deferred*) ;;
  *labels=pending-verification*) ;;
  *repos/a/b/labels/deferred*) [ -z "${STUB_PARKED:-}" ] ;;
  *repos/a/b/labels/parked*) [ -n "${STUB_PARKED:-}" ] ;;
  *repos/a/b/labels*) [ -z "${STUB_DRIFT_STATUS:-}" ] || printf '%s
' "status: backlog" ;;
  *) exit 1 ;;
esac
SH
printf '{"permissions":{"allow":["Bash(gh optivem commit*)","Bash(OPTIVEM_OWNER=* gh optivem commit*)","Bash(bash */scripts/sync.sh*)","Bash(bash */scripts/gh-optivem.sh*)","Bash(gh optivem sync*)","Bash(bash */scripts/close.sh*)","Bash(bash */scripts/issue.sh*)","Bash(gh workflow run*)","Bash(gh run rerun*)"]}}
' > "$HOME/.claude/settings.json"
drift() { out="$(bash "$plugin/scripts/preflight.sh" --drift "$repo" 2>&1)"; }
drift
check "--drift, nothing needed: prints nothing" '[ -z "$out" ]'
STUB_PARKED=1 drift
check "--drift, parked but no deferred: one label-rename line" '[ "$(wc -l <<<"$out")" -eq 1 ] && grep -q "^drift label-rename repo: the .parked. label should be .deferred." <<<"$out"'
rm -f "$HOME/.claude/settings.json"
drift
check "--drift, allow rules missing: one allow-rules line" 'grep -q "^drift allow-rules repo: missing allow rules: Bash(gh optivem commit\*)" <<<"$out"'
check "--drift writes nothing" '[ ! -e "$HOME/.claude/settings.json" ]'
mkdir -p "$repo/.claude" "$repo/.github/workflows"; printf '{"sonar":{"enabled":true}}\n' > "$repo/.claude/optivem.json"
drift
check "--drift, sonar on without the caller: one sonar-caller line" 'grep -q "^drift sonar-caller repo: sonar.enabled is on but .github/workflows/sonar-findings.yml is missing" <<<"$out"'
rm -rf "$repo/.claude/optivem.json" "$repo/.github"
rm -f "$repo/.git/optivem-migrate-done"  # an earlier run stamped the migration done (optivem/claude-skills#734)
STUB_DRIFT_STATUS=1 drift
check "--drift, old status labels: one migrate line (optivem/claude-skills#672)" '[ "$(grep -c "^drift migrate repo: migration(s) pending: 001-status-labels" <<<"$out")" -eq 1 ]'
# Repos are checked side by side, output still in the order given (optivem/claude-skills#734): the first repo (with a GitHub
# origin, so it waits on gh) takes longer than the second (no origin), whose lines must still come second.
repo2="$tmp/repo2"; git init -q "$repo2"
out="$(bash "$plugin/scripts/preflight.sh" --drift "$repo" "$repo2" 2>&1)"
check "--drift, two repos: both reported, in the order given" '[ "$(grep -n "^drift allow-rules " <<<"$out" | sed -E "s/^([0-9]+):drift allow-rules ([^:]*):.*/\2/" | paste -sd, -)" = "repo,repo2" ]'
out="$(bash "$plugin/scripts/preflight.sh" --drift "$repo2" "$repo" 2>&1)"
check "--drift, two repos reversed: reversed order" '[ "$(grep "^drift allow-rules " <<<"$out" | sed -E "s/^drift allow-rules ([^:]*):.*/\1/" | paste -sd, -)" = "repo2,repo" ]'

finish preflight-workflows
