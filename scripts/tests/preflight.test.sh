#!/usr/bin/env bash
# Tests for scripts/preflight.sh with `gh`, `claude` and `curl` stubbed on PATH (no network), on the shared harness
# (preflight-harness.sh). Run: bash scripts/tests/preflight.test.sh
# Covers: scripts/board.sh scripts/version.sh scripts/migrate.sh scripts/migrations/
# Plugin line: it reuses version.sh --check's cached answer, no second fetch (optivem/claude-skills#133).
# Status line: native issue statuses, a warn while old status labels wait for /optivem:setup (optivem/claude-skills#259).
# Branch line, stray remote branches. The other lines: preflight-workflows, -cloud, -rules and -repo.test.sh.
. "$(dirname "$0")/preflight-harness.sh"

fast $stand_ins
real version
installed 2.0.0; rm -f "$tmp"/optivem-version-* "$tmp/curl.log"
STUB_LATEST=2.0.0 run
check "current: ok line" '[ "$plugin_line" = "ok plugin: 2.0.0 installed, 2.0.0 on main" ]'
check "plugin line first" '[ "$(head -n1 <<<"$out")" = "$plugin_line" ]'

# A skill's Version first step ran a moment ago: preflight reuses its cached answer (no second fetch).
rm -f "$tmp"/optivem-version-* "$tmp/curl.log"
STUB_LATEST=2.1.0 bash "$plugin/scripts/version.sh" --check >/dev/null
STUB_LATEST=2.1.0 run
check "stale: warn line names both versions" 'grep -q "^warn plugin: installed 2.0.0 is older than 2.1.0 on main" <<<"$plugin_line"'
check "stale: says an interactive run goes on with the loaded copy (optivem/claude-skills#916)" 'grep -q "an interactive run goes on with the loaded copy" <<<"$plugin_line"'
check "reuses the cached answer: one fetch in all" '[ "$(wc -l < "$tmp/curl.log")" -eq 1 ]'

installed 2.1.0; rm -f "$tmp"/optivem-version-*
STUB_LATEST="" run
check "offline: info line" 'grep -q "^info plugin: could not compare the installed version (2.1.0) with main" <<<"$plugin_line"'

fast board deny-rules version
# grep abort (optivem/claude-skills#840): a grep that aborts on its case-insensitive plus fixed-string flags is one warn line.
printf '#!/usr/bin/env bash\ncase "$*" in *i*F*) exit 134 ;; esac\nexit 0\n' > "$tmp/abortgrep"; chmod +x "$tmp/abortgrep"
STUB_LATEST=2.1.0 run
check "working grep: no grep line" '! grep -q "^warn grep:" <<<"$out"'
OPTIVEM_GREP_PROBE="$tmp/abortgrep" STUB_LATEST=2.1.0 run
check "aborting grep: one warn line" '[ "$(grep -c "^warn grep:" <<<"$out")" -eq 1 ]'
check "aborting grep: names the exit and the Git for Windows fix" 'grep -q "^warn grep: .*aborts (exit 134).*winget upgrade --id Git.Git" <<<"$out"'

# Branch line (optivem/claude-skills#150): a non-default branch in a trunk-based repo gets one warn line with the fix.
STUB_LATEST=2.1.0 run
check "on main: no branch line" '! grep -q " branch " <<<"$out"'
git -C "$repo" symbolic-ref HEAD refs/heads/claude/session-x
STUB_LATEST=2.1.0 run
check "session branch, trunk-based: one warn line" '[ "$(grep -c "^warn branch " <<<"$out")" -eq 1 ]'
check "session branch: names the branch and the fix" 'grep -q "on claude/session-x, but branchingStrategy is trunk-based (commits go to main); fix: git -C $repo_m switch main" <<<"$out"'
mkdir -p "$repo/.claude"; printf '{"branchingStrategy":"scaled-trunk-based"}\n' > "$repo/.claude/optivem.json"
STUB_LATEST=2.1.0 run
check "PR strategy: no branch line" '! grep -q "^warn branch " <<<"$out"'

real board migrate
# Statuses (optivem/claude-skills#259): old status labels are a pending migration (migrate.sh), never the open list.
git -C "$repo" symbolic-ref HEAD refs/heads/main; rm -f "$repo/.claude/optivem.json"
gh_repo_stub
STUB_LATEST=2.1.0 run
check "old status labels: no open-list line" '! grep -q "open list" <<<"$out"'
check "old status labels: one warn naming the pending migration (optivem/claude-skills#259)" '[ "$(grep -c "^warn statuses a/b: migration(s) pending: 001-status-labels; fix: /optivem:setup" <<<"$out")" -eq 1 ]'
STUB_NO_STATUS_LABELS=1 STUB_LATEST=2.1.0 run
check "no status labels: ok native statuses line" 'grep -qx "ok statuses a/b: native issue statuses" <<<"$out"'
check "no board line" '! grep -q "^[a-z]* board " <<<"$out"'
STUB_USER=1 STUB_LATEST=2.1.0 run
check "decision label present: ok line, no old-label warn" 'grep -q "^ok label .*: decision" <<<"$out" && ! grep -q "old .discussion. label" <<<"$out"'
STUB_USER=1 STUB_OLD_DEC=1 STUB_LATEST=2.1.0 run
check "old discussion label: one warn line naming the rename (optivem/claude-skills#534)" '[ "$(grep -c "^warn label .*: still the old .discussion. label; rename it (its tickets keep it): gh label edit discussion --name decision -R a/b (priority.sh create does it)" <<<"$out")" -eq 1 ]'

fast board migrate
# Stray remote branches (optivem/claude-skills#278): trunk-based repo, each non-default branch gets one warn line.
STUB_LATEST=2.1.0 run
check "only main on the remote: no stray-branch line" '! grep -q "stray-branch" <<<"$out"'
STUB_STRAY="merged-x work/y odd-z" STUB_LATEST=2.1.0 run
check "stray: three warn lines" '[ "$(grep -c "^warn stray-branch " <<<"$out")" -eq 3 ]'
check "stray 0 ahead: delete command as the fix" 'grep -qx "warn stray-branch a/b: origin has branch merged-x, 0 commits ahead of main (nothing unique); fix: gh api -X DELETE repos/a/b/git/refs/heads/merged-x" <<<"$out"'
check "stray with unique commits: never deleted, no delete command" 'grep -q "origin has branch work/y, 3 commit(s) ahead of main (unique work); never deleted automatically" <<<"$out" && ! grep -q "DELETE.*work/y" <<<"$out"'
check "stray, compare fails: says so" 'grep -q "origin has branch odd-z; could not compare it with main" <<<"$out"'
# Branches of open PRs (optivem/claude-skills#395): folded into one info line, not warned about.
STUB_PRS="dependabot/npm/a dependabot/npm/b" STUB_STRAY="dependabot/npm/a dependabot/npm/b work/y" STUB_LATEST=2.1.0 run
check "open-PR branches: only the non-PR branch warns" '[ "$(grep -c "^warn stray-branch " <<<"$out")" -eq 1 ] && grep -q "origin has branch work/y" <<<"$out"'
check "open-PR branches: one info line with the count" '[ "$(grep -c "^info stray-branch a/b: 2 branch(es) belong to open PRs" <<<"$out")" -eq 1 ]'
# rehearsal/* branches (optivem/claude-skills#537): kept on purpose, one info line with the count; others still warn.
STUB_STRAY="rehearsal/a rehearsal/b work/y" STUB_LATEST=2.1.0 run
check "rehearsal branches: only the other branch warns" '[ "$(grep -c "^warn stray-branch " <<<"$out")" -eq 1 ] && grep -q "origin has branch work/y" <<<"$out" && ! grep -q "warn stray-branch.*rehearsal" <<<"$out"'
check "rehearsal branches: one info line with the count" '[ "$(grep -c "^info stray-branch a/b: 2 branch(es) matching keepBranches (rehearsal/\*) kept on purpose" <<<"$out")" -eq 1 ]'
# keepBranches (optivem/claude-skills#406): the repo's own globs replace the default.
mkdir -p "$repo/.claude"; printf '{"keepBranches":["work/*","demo-*"]}\n' > "$repo/.claude/optivem.json"
STUB_STRAY="work/y demo-1 rehearsal/a" STUB_LATEST=2.1.0 run
check "keepBranches: matching branches kept, the rest warns" '[ "$(grep -c "^warn stray-branch " <<<"$out")" -eq 1 ] && grep -q "origin has branch rehearsal/a" <<<"$out" && grep -q "^info stray-branch a/b: 2 branch(es) matching keepBranches (work/\* demo-\*) kept on purpose" <<<"$out"'
rm -f "$repo/.claude/optivem.json"
mkdir -p "$repo/.claude"; printf '{"branchingStrategy":"scaled-trunk-based"}
' > "$repo/.claude/optivem.json"
STUB_STRAY="merged-x" STUB_LATEST=2.1.0 run
check "PR strategy: no stray-branch line" '! grep -q "stray-branch" <<<"$out"'
rm -f "$repo/.claude/optivem.json"

finish preflight
