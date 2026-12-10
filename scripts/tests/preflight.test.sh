#!/usr/bin/env bash
# Tests for scripts/preflight.sh with `gh`, `claude` and `curl` stubbed on PATH (no network). Run: bash scripts/tests/preflight.test.sh
# Covers: scripts/board.sh scripts/deny-rules.sh scripts/version.sh scripts/migrate.sh scripts/migrations/
# Plugin line: it reuses version.sh --check's cached answer, no second fetch (optivem/claude-skills#133).
# Status line: native issue statuses, a warn while old status labels wait for /optivem:setup (optivem/claude-skills#259).
# Workflow line: a leftover implement-issues.yml (optivem/claude-skills#181). Pipeline-bug line: missing or stale caller (optivem/claude-skills#527).
# Sonar-caller line: missing or stale sonar-findings caller in a sonar.enabled repo (optivem/claude-skills#619).
# Toolchain lines: only in a cloud session (optivem/claude-skills#185); a missing one's hosts probed (optivem/claude-skills#212);
# install lines at the pinned version (optivem/claude-skills#221).
# Registry lines: the compose files' image registries probed (optivem/claude-skills#213), built services skipped (#224), Docker Hub's auth and blob hosts too (#223). --needs for setup (optivem/claude-skills#215).
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }

export HOME="$tmp/home"; mkdir -p "$HOME/.claude/plugins" "$tmp/bin"
unset CLAUDE_CONFIG_DIR CLAUDE_CODE_REMOTE
export TMPDIR="$tmp" STUB_DIR="$tmp"
# The plugin copy under test (not under plugins/cache, so its installed version comes from installed_plugins.json).
plugin="$tmp/plugin"; mkdir -p "$plugin/.claude-plugin"
mkdir -p "$plugin/scripts"; cp "$src"/scripts/*.sh "$plugin/scripts/"; cp -r "$src/scripts/migrations" "$plugin/scripts/"; cp -r "$src/config" "$plugin/"  # not scripts/tests: copying it took ~20 s on Windows
printf '{"version":"9.9.9","repository":"https://github.com/o/r"}\n' > "$plugin/.claude-plugin/plugin.json"
# Speed (optivem/claude-skills#349): on Windows Git Bash each preflight.sh run costs seconds, mostly in spawning board.sh,
# deny-rules.sh and version.sh. Sections that do not test them run with trivial stand-ins (fast); the sections that do
# test them put the real scripts back (real <name>...).
realdir="$tmp/real"; mkdir -p "$realdir"
for s in board deny-rules version; do cp "$plugin/scripts/$s.sh" "$realdir/$s.sh"; done
real() { local s; for s in "$@"; do cp "$realdir/$s.sh" "$plugin/scripts/$s.sh"; done; }
fast() { local s; for s in "$@"; do
  case "$s" in
    board) printf '#!/usr/bin/env bash
case "$*" in *" source") echo board ;; *" find") exit 4 ;; esac
exit 0
' ;;
    deny-rules) printf '#!/usr/bin/env bash
exit 0
' ;;
    version) printf '#!/usr/bin/env bash
echo status=unknown
' ;;
  esac > "$plugin/scripts/$s.sh"
done; }
installed() { printf '{"plugins":{"optivem@claude-skills":[{"version":"%s"}]}}\n' "$1" > "$HOME/.claude/plugins/installed_plugins.json"; }

cat > "$tmp/bin/curl" <<'SH'
#!/usr/bin/env bash
# Host probes (-sI): exit 56 (proxy refusal) for a host in STUB_BLOCKED, else reachable; logged apart from version fetches.
case " $* " in *" -sI "*)
  echo "${*: -1}" >> "$STUB_DIR/probe.log"
  for b in ${STUB_BLOCKED:-}; do [ "${*: -1}" = "https://$b" ] && exit 56; done
  exit 0 ;;
esac
echo "$*" >> "$STUB_DIR/curl.log"
[ -n "${STUB_LATEST:-}" ] || exit 7
echo "{\"version\":\"$STUB_LATEST\"}"
SH
printf '#!/usr/bin/env bash\nexit 1\n' > "$tmp/bin/gh"
printf '#!/usr/bin/env bash\necho "[]"\n' > "$tmp/bin/claude"
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH"

repo="$tmp/repo"; git init -q -b main "$repo"; git -C "$repo" remote add origin https://github.com/a/b.git
repo_m="$(git -C "$repo" rev-parse --show-toplevel)"  # the form git prints: C:/Users/... on Windows Git Bash where mktemp gave /tmp/...
run() { out="$(bash "$plugin/scripts/preflight.sh" "$repo" 2>&1)"; plugin_line="$(grep ' plugin:' <<<"$out" | head -n1)"; }

installed 2.0.0; rm -f "$tmp"/optivem-version-* "$tmp/curl.log"
STUB_LATEST=2.0.0 run
check "current: ok line" '[ "$plugin_line" = "ok plugin: 2.0.0 installed, 2.0.0 on main" ]'
check "plugin line first" '[ "$(head -n1 <<<"$out")" = "$plugin_line" ]'

# A skill's Version first step ran a moment ago: preflight reuses its cached answer (no second fetch).
rm -f "$tmp"/optivem-version-* "$tmp/curl.log"
STUB_LATEST=2.1.0 bash "$plugin/scripts/version.sh" --check >/dev/null
STUB_LATEST=2.1.0 run
check "stale: warn line names both versions" 'grep -q "^warn plugin: installed 2.0.0 is older than 2.1.0 on main" <<<"$plugin_line"'
check "stale: says the run updates and continues" 'grep -q "continues on the new copy" <<<"$plugin_line"'
check "reuses the cached answer: one fetch in all" '[ "$(wc -l < "$tmp/curl.log")" -eq 1 ]'

installed 2.1.0; rm -f "$tmp"/optivem-version-*
STUB_LATEST="" run
check "offline: info line" 'grep -q "^info plugin: could not compare the installed version (2.1.0) with main" <<<"$plugin_line"'

fast board deny-rules version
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

real board
# Statuses (optivem/claude-skills#259): old status labels are a pending migration (migrate.sh), never the open list.
git -C "$repo" symbolic-ref HEAD refs/heads/main; rm -f "$repo/.claude/optivem.json"
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *graphql*) echo "GraphQL is not available in this session" >&2; exit 1 ;;
  *repos/a/b/pulls*) printf '%s
' ${STUB_PRS:-} ;;
  *repos/a/b/branches*) printf '%s
' main ${STUB_STRAY:-} ;;
  *repos/a/b/compare/main...merged-x*) echo 0 ;;
  *repos/a/b/compare/main...work/y*) echo 3 ;;
  *repos/a/b/compare/*) exit 1 ;;
  "api -i user"*) [ -n "${STUB_USER:-}" ] ;;
  *repos/a/b/labels/discussion*) [ -n "${STUB_OLD_DEC:-}" ] ;;
  *repos/a/b/labels/decision*) [ -z "${STUB_OLD_DEC:-}" ] ;;
  *repos/a/b/labels*) [ -n "${STUB_NO_STATUS_LABELS:-}" ] || printf '%s\n' "status: backlog" "status: ready" "status: in-progress" ;;
  *) exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"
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

fast board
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

# A workflow left from before 2.0.0 (optivem/claude-skills#181): preflight warns; implement-workflow.sh leaves its name out.
STUB_LATEST=2.1.0 run
check "no leftover workflow: no workflow line" '! grep -q "^warn workflow " <<<"$out"'
mkdir -p "$repo/.github/workflows"
printf 'name: Implement issues\non: workflow_dispatch\n' > "$repo/.github/workflows/implement-issues.yml"
printf 'name: Build\non: push\n' > "$repo/.github/workflows/ci.yml"
STUB_LATEST=2.1.0 run
check "leftover workflow: one warn line naming the fix" '[ "$(grep -c "^warn workflow a/b: .github/workflows/implement-issues.yml is left from before 2.0.0 (now implement.yml), so both can run; fix: /optivem:setup workflows replaces it" <<<"$out")" -eq 1 ]'
out="$(bash "$src/scripts/implement-workflow.sh" "$repo" 2>&1 >/dev/null)"
check "implement-workflow.sh: leaves implement-issues.yml out of the names" 'grep -qx "workflows: \[\"Build\"\]" <<<"$out"'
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

# Toolchains (optivem/claude-skills#185): only in a cloud session, inferred from the repo's files; PATH without them.
# PATH without dotnet, java, node and docker. A PATH directory holding none of them is kept whole; one that does (/usr/bin on Linux)
# is mirrored by symlinks minus those four. (Mirroring every directory took minutes on Windows, where PATH holds thousands of files.)
nobin="$tmp/nobin"; mkdir -p "$nobin"; nopath="$nobin"
IFS=: read -ra pdirs <<<"$PATH"
for d in "${pdirs[@]}"; do
  [ -d "$d" ] || continue
  has=false; for t in dotnet java node docker; do [ -e "$d/$t" ] || [ -e "$d/$t.exe" ] || [ -e "$d/$t.cmd" ] && has=true; done
  if ! $has; then nopath="$nopath:$d"; continue; fi
  for f in "$d"/*; do
    b="${f##*/}"; case "$b" in dotnet|java|node|docker|dotnet.*|java.*|node.*|docker.*) continue ;; esac
    [ -f "$f" ] && [ -x "$f" ] && [ ! -e "$nobin/$b" ] && ln -s "$f" "$nobin/$b"
  done
done
for f in "$tmp/bin"/*; do ln -sf "$f" "$nobin/${f##*/}"; done  # the gh, curl and claude stubs stay first
tc() { out="$(PATH="$nopath" bash "$plugin/scripts/preflight.sh" "$repo" 2>&1)"; }
printf '<Project/>\n' > "$repo/App.csproj"; mkdir -p "$repo/system-test"; printf 'services: {}\n' > "$repo/system-test/docker-compose.yml"
git -C "$repo" add App.csproj system-test/docker-compose.yml
rm -f "$tmp/probe.log"; STUB_LATEST=2.1.0 tc
check "desktop: no toolchain line" '! grep -q " toolchain:" <<<"$out"'
check "desktop: no host probes" '[ ! -s "$tmp/probe.log" ]'
CLAUDE_CODE_REMOTE=true STUB_LATEST=2.1.0 tc
check "cloud, no dotnet, hosts reachable: info line, the run installs it" '[ "$(grep -c "^info toolchain: dotnet is not installed in this cloud session, but a/b needs it .*are reachable, so the run installs it itself before the gate: curl .*dotnet-install.sh.*/optivem:setup cloud adds that line to the cloud environment.s setup script" <<<"$out")" -eq 1 ]'
check "cloud, no dotnet, hosts reachable: no toolchain warn" '! grep -q "^warn toolchain" <<<"$out"'
check "cloud: each dotnet host probed once" '[ "$(grep -c "^https://builds.dotnet.microsoft.com$" "$tmp/probe.log")" -eq 1 ]'
rm -f "$tmp/probe.log"
CLAUDE_CODE_REMOTE=true STUB_BLOCKED=builds.dotnet.microsoft.com STUB_LATEST=2.1.0 tc
check "cloud, no dotnet, a host blocked: one warn naming that host and a setup-script line" '[ "$(grep -c "^warn toolchain: dotnet is not installed in this cloud session, but a/b needs it (.csproj/.sln), and builds.dotnet.microsoft.com can.t be reached .*fix: /optivem:setup cloud (proposes the cloud environment change), or by hand: allow builds.dotnet.microsoft.com in the cloud environment.*setup script: curl" <<<"$out")" -eq 1 ]'
check "cloud, a host blocked: no info line for dotnet" '! grep -q "^info toolchain: dotnet" <<<"$out"'
check "cloud, no docker: system tests skipped there" 'grep -q "^info toolchain: docker .*system tests .*skipped in the cloud" <<<"$out"'
check "cloud: no line for a toolchain the repo does not need" '! grep -qE " toolchain: (java|node)" <<<"$out"'
printf '#!/usr/bin/env bash\n' > "$nobin/dotnet"; chmod +x "$nobin/dotnet"
CLAUDE_CODE_REMOTE=true STUB_LATEST=2.1.0 tc
check "cloud, dotnet installed: ok line, no warn" 'grep -q "^ok toolchain: dotnet (needed by a/b)" <<<"$out" && ! grep -q "^warn toolchain" <<<"$out"'
# Pinned versions (optivem/claude-skills#201): warn when the installed SDK doesn't satisfy what the repo pins.
printf '#!/usr/bin/env bash\necho 8.0.100\n' > "$nobin/dotnet"
printf '{"sdk":{"version":"9.0.100"}}\n' > "$repo/global.json"; git -C "$repo" add global.json
CLAUDE_CODE_REMOTE=true STUB_LATEST=2.1.0 tc
check "cloud, dotnet older than global.json: one version warn" '[ "$(grep -c "^warn toolchain: dotnet 8.0.100 is installed in this cloud session, but a/b pins 9.0.100 (global.json)" <<<"$out")" -eq 1 ]'
printf '#!/usr/bin/env bash\necho 9.0.101\n' > "$nobin/dotnet"
CLAUDE_CODE_REMOTE=true STUB_LATEST=2.1.0 tc
check "cloud, dotnet satisfies global.json: no version warn" '! grep -q "pins" <<<"$out"'
printf '#!/usr/bin/env bash\necho 8.0.100\n' > "$nobin/dotnet"
STUB_LATEST=2.1.0 tc
check "desktop: silent about pinned versions" '! grep -q "pins" <<<"$out"'
printf '{"name":"x","engines":{"node":">=20"}}\n' > "$repo/package.json"; git -C "$repo" add package.json
printf '#!/usr/bin/env bash\necho v18.19.0\n' > "$nobin/node"; chmod +x "$nobin/node"
CLAUDE_CODE_REMOTE=true STUB_LATEST=2.1.0 tc
check "cloud, node older than engines.node: version warn" 'grep -q "^warn toolchain: node v18.19.0 is installed .* pins >=20 (package.json engines.node)" <<<"$out"'
git -C "$repo" rm -q --cached global.json package.json; rm -f "$repo/global.json" "$repo/package.json" "$nobin/node"
# Image registries (optivem/claude-skills#213): each distinct host in the compose files probed; blocked: warn naming it.
cat > "$repo/system-test/docker-compose.yml" <<'YML'
services:
  db:
    image: postgres:16
  idp:
    image: "quay.io/keycloak/keycloak:26.0"   # identity provider
  app:
    image: ghcr.io/o/app:1
  web:
    image: nginx
  custom:
    image: ${REGISTRY}/x:1
  local:
    build:
      context: ./local
    image: registry.example.com/local:dev
  local2:
    image: mytag/local2
    build: .
YML
git -C "$repo" add system-test/docker-compose.yml; rm -f "$tmp/probe.log"
CLAUDE_CODE_REMOTE=true STUB_BLOCKED=quay.io STUB_LATEST=2.1.0 tc
check "registries, no docker: not probed" '! grep -q " registry:" <<<"$out" && ! grep -q quay.io "$tmp/probe.log" 2>/dev/null'
printf '#!/usr/bin/env bash\n' > "$nobin/docker"; chmod +x "$nobin/docker"
CLAUDE_CODE_REMOTE=true STUB_BLOCKED=quay.io STUB_LATEST=2.1.0 tc
check "registry blocked: one warn naming the host, the image and the fix" '[ "$(grep -c "^warn registry: quay.io blocked (needed by quay.io/keycloak/keycloak:26.0), .*fix: /optivem:setup cloud (proposes the cloud environment change), or by hand: allow quay.io in the cloud environment" <<<"$out")" -eq 1 ]'
check "registry: Docker Hub for images without a host, one line naming its three hosts" '[ "$(grep -c "^ok registry: registry-1.docker.io reachable (needed by nginx, postgres:16; a Docker Hub pull needs registry-1.docker.io, auth.docker.io, production.cloudflare.docker.com)" <<<"$out")" -eq 1 ]'
check "registry: Docker Hub auth and blob hosts probed" 'grep -qx "https://auth.docker.io" "$tmp/probe.log" && grep -qx "https://production.cloudflare.docker.com" "$tmp/probe.log"'
check "registry: ghcr.io reachable" 'grep -q "^ok registry: ghcr.io reachable (needed by ghcr.io/o/app:1)" <<<"$out"'
check "registry: interpolated image skipped with an info line" 'grep -q "^info registry: \${REGISTRY}/x:1 (compose file in a/b) names its registry through a variable" <<<"$out"'
check "registry: a service with build: is skipped (local tag, never pulled)" '! grep -q "registry.example.com\|mytag/local2" <<<"$out" && ! grep -q registry.example.com "$tmp/probe.log"'
check "registry: each host probed once" '[ "$(grep -c "^https://registry-1.docker.io$" "$tmp/probe.log")" -eq 1 ]'
CLAUDE_CODE_REMOTE=true STUB_BLOCKED=auth.docker.io STUB_LATEST=2.1.0 tc
check "Docker Hub auth host blocked: one warn naming it, the images and the fix" '[ "$(grep -c "^warn registry: auth.docker.io blocked (needed by nginx, postgres:16; a Docker Hub pull needs .*allow auth.docker.io in the cloud environment" <<<"$out")" -eq 1 ]'
check "Docker Hub auth host blocked: no ok line for Docker Hub" '! grep -q "^ok registry: registry-1.docker.io" <<<"$out"'
CLAUDE_CODE_REMOTE=true STUB_LATEST=2.1.0 tc
check "registries all reachable: no registry warn" '! grep -q "^warn registry" <<<"$out"'
STUB_LATEST=2.1.0 tc
check "desktop: no registry line" '! grep -q " registry:" <<<"$out"'
# --needs (optivem/claude-skills#215): what the cloud environment needs, for /optivem:setup; same detection, any session.
rm -f "$nobin/docker"; rm -f "$tmp/probe.log"
out="$(PATH="$nopath" STUB_BLOCKED="quay.io api.nuget.org production.cloudflare.docker.com" bash "$plugin/scripts/preflight.sh" --needs "$repo" 2>&1)"; rc=$?
check "--needs: exit 0, no check lines" '[ "$rc" -eq 0 ] && ! grep -qE "^(ok|warn|info|fail) " <<<"$out"'
check "--needs: dotnet installed, with its install line" 'grep -qx "toolchain dotnet installed curl -fsSL https://dot.net/v1/dotnet-install.sh .*" <<<"$out"'
check "--needs: docker missing, no install line" 'grep -qx "toolchain docker missing -" <<<"$out"'
check "--needs: a toolchain host, blocked" 'grep -qx "host api.nuget.org blocked toolchain:dotnet" <<<"$out" && grep -qx "host dot.net reachable toolchain:dotnet" <<<"$out"'
check "--needs: registry hosts with their images" 'grep -qx "host quay.io blocked image:quay.io/keycloak/keycloak:26.0" <<<"$out" && grep -qx "host registry-1.docker.io reachable image:nginx,postgres:16" <<<"$out"'
check "--needs: Docker Hub auth and blob hosts listed, one blocked" 'grep -qx "host auth.docker.io reachable image:nginx,postgres:16" <<<"$out" && grep -qx "host production.cloudflare.docker.com blocked image:nginx,postgres:16" <<<"$out"'
check "--needs: a service with build: is not listed" '! grep -q "registry.example.com\|mytag/local2" <<<"$out"'
check "--needs: interpolated image skipped" 'grep -qx "skip \${REGISTRY}/x:1" <<<"$out"'
check "--needs: no toolchain the repo does not ask for" '! grep -qE "^toolchain (java|node) " <<<"$out"'
check "--needs: no gh calls, no plugin line" '! grep -q " plugin:" <<<"$out"'
# Pinned versions (optivem/claude-skills#221): --needs prints each pin, and the install line installs the pinned version.
printf '{"sdk":{"version":"9.0.100"}}\n' > "$repo/global.json"; printf 'v20.11.1\n' > "$repo/.nvmrc"
printf '{"name":"x"}\n' > "$repo/package.json"; printf '3.12.1\n' > "$repo/.python-version"
git -C "$repo" add global.json .nvmrc package.json .python-version
needs() { out="$(PATH="$nopath" bash "$plugin/scripts/preflight.sh" --needs "$repo" 2>&1)"; }
needs
check "--needs: pin lines for global.json, .nvmrc and .python-version" 'grep -qxF "pin dotnet 9.0.100 global.json a/b" <<<"$out" && grep -qxF "pin node v20.11.1 .nvmrc a/b" <<<"$out" && grep -qxF "pin python 3.12.1 .python-version a/b" <<<"$out"'
check "--needs: installed dotnet older than global.json: outdated, install line for that version" 'grep -qxF "toolchain dotnet outdated curl -fsSL https://dot.net/v1/dotnet-install.sh | bash -s -- --version 9.0.100 --install-dir /usr/local/dotnet && ln -sf /usr/local/dotnet/dotnet /usr/local/bin/dotnet" <<<"$out"'
check "--needs: node missing, install line for the .nvmrc version" 'grep -qxF "toolchain node missing curl -fsSL https://nodejs.org/dist/v20.11.1/node-v20.11.1-linux-x64.tar.xz | tar -xJ -C /usr/local --strip-components=1" <<<"$out"'
printf '#!/usr/bin/env bash\necho 9.0.101\n' > "$nobin/dotnet"
printf '20\n' > "$repo/.nvmrc"
needs
check "--needs: dotnet meeting global.json: installed" 'grep -q "^toolchain dotnet installed .*--version 9.0.100 " <<<"$out"'
check "--needs: .nvmrc with a major only: the line resolves the latest v20" 'grep -q "^toolchain node missing .*nodejs.org/dist/index.json.*startswith(\"v20.\")" <<<"$out"'
git -C "$repo" rm -q --cached .nvmrc; rm -f "$repo/.nvmrc"; printf 'nodejs 18.20.4\n# comment\ndotnet 8.0.400\n' > "$repo/.tool-versions"; git -C "$repo" add .tool-versions
needs
check "--needs: .tool-versions pins" 'grep -qxF "pin node 18.20.4 .tool-versions a/b" <<<"$out" && grep -qxF "pin dotnet 8.0.400 .tool-versions a/b" <<<"$out"'
check "--needs: .tool-versions node version installed" 'grep -q "^toolchain node missing .*node-v18.20.4-linux-x64" <<<"$out"'
# The run's own install line (preflight, cloud) follows the pin too.
git -C "$repo" rm -q --cached .python-version; rm -f "$repo/.python-version" "$nobin/dotnet"
CLAUDE_CODE_REMOTE=true STUB_LATEST=2.1.0 tc
check "cloud, no dotnet, global.json pinned: the run installs that version" 'grep -q "^info toolchain: dotnet is not installed .*--version 9.0.100 " <<<"$out"'
git -C "$repo" rm -q --cached global.json package.json .tool-versions; rm -f "$repo/global.json" "$repo/package.json" "$repo/.tool-versions"
rm -f "$nobin/docker"
git -C "$repo" rm -q --cached App.csproj system-test/docker-compose.yml; rm -rf "$repo/App.csproj" "$repo/system-test"

# Allow rules (optivem/claude-skills#200, #234): missing ones are info (never asked), and --allow-rules lists them for setup,
# including one per custom commitCommand/syncCommand.
four='Bash(bash */scripts/commit.sh*)'$'\n''Bash(bash */scripts/sync.sh*)'$'\n''Bash(bash */scripts/close.sh*)'$'\n''Bash(bash */scripts/issue.sh*)'
three="$four"$'\n''Bash(gh workflow run*)'$'\n''Bash(gh run rerun*)'
rules() { out="$(bash "$plugin/scripts/preflight.sh" --allow-rules "$repo" 2>&1)"; }
rm -f "$HOME/.claude/settings.json" "$repo/.claude/settings.json" "$repo/.claude/optivem.json" "$HOME/.claude/optivem.json"
rules
check "--allow-rules, none set: the four script rules and the two workflow rules (optivem/claude-skills#607)" '[ "$out" = "$three" ]'
STUB_LATEST=2.1.0 run
check "missing rules: one info line, no warn" 'grep -q "^info allow rules a/b: missing Bash(bash \*/scripts/commit.sh\*), .*fix: /optivem:setup allow-rules adds them to ~/.claude/settings.json once per computer" <<<"$out" && ! grep -q "^warn allow rules" <<<"$out"'
mkdir -p "$repo/.claude"; printf '{"commitCommand":"gh x commit","syncCommand":"gh x sync"}\n' > "$repo/.claude/optivem.json"
printf '{"permissions":{"allow":["Bash(bash */scripts/commit.sh*)","Bash(bash */scripts/sync.sh*)","Bash(bash */scripts/close.sh*)","Bash(bash */scripts/issue.sh*)","Bash(gh workflow run*)","Bash(gh run rerun*)"]},"model":"m"}\n' > "$HOME/.claude/settings.json"
rules
check "--allow-rules, custom commands: one rule each, the user file's four not repeated" '[ "$out" = "Bash(gh x commit*)"$'"'"'\n'"'"'"Bash(gh x sync*)" ]'
printf '{"permissions":{"allow":["Bash(gh x commit*)","Bash(gh x sync*)"]}}\n' > "$repo/.claude/settings.json"
rules
check "--allow-rules, all present across user and repo files: nothing" '[ -z "$out" ]'
STUB_LATEST=2.1.0 run
check "all present: ok line" 'grep -q "^ok allow rules a/b: commits, syncs and closes are allowed" <<<"$out"'
rm -f "$HOME/.claude/settings.json" "$repo/.claude/settings.json"; printf '{"triggerWorkflows":false}\n' > "$repo/.claude/optivem.json"
rules
check "--allow-rules, triggerWorkflows false: no workflow rules" '[ "$out" = "$four" ]'
rm -f "$HOME/.claude/settings.json" "$repo/.claude/settings.json" "$repo/.claude/optivem.json"

real deny-rules
# Download-and-run deny list (optivem/claude-skills#279): once per computer; missing: info with the fix, never a warn.
STUB_LATEST=2.1.0 run
n_deny=$(jq length "$plugin/config/deny-rules.json" | tr -d '\r')
check "deny rules missing: one info line with the fix" 'grep -q "^info deny rules: $n_deny of the download-and-run deny rules are missing .*fix: /optivem:setup deny-rules" <<<"$out" && ! grep -q "^warn deny rules" <<<"$out"'
bash "$plugin/scripts/deny-rules.sh" --write >/dev/null
STUB_LATEST=2.1.0 run
check "deny rules present: ok line" 'grep -q "^ok deny rules: download-and-run commands are denied" <<<"$out"'
printf 'not json' > "$HOME/.claude/settings.json"
STUB_LATEST=2.1.0 run
check "unreadable settings: a warn, not a silent ok" 'grep -q "^warn deny rules: can.t read" <<<"$out" && ! grep -q "^ok deny rules" <<<"$out"'
rm -f "$HOME/.claude/settings.json"

fast deny-rules
# Unpushed commits (optivem/claude-skills#351): a clone ahead of its upstream gets one warn line, the oldest commit named.
up="$tmp/up"; git init -q -b main "$up"; git -C "$up" remote add origin https://github.com/a/b.git
git -C "$up" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "base"
git -C "$up" update-ref refs/remotes/origin/main HEAD; git -C "$up" config branch.main.remote origin; git -C "$up" config branch.main.merge refs/heads/main
out="$(bash "$plugin/scripts/preflight.sh" "$up" 2>&1)"
check "in sync with the upstream: no unpushed line" '! grep -q "^warn unpushed" <<<"$out"'
git -C "$up" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "first held back"
git -C "$up" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "second held back"
out="$(bash "$plugin/scripts/preflight.sh" "$up" 2>&1)"
check "ahead of the upstream: one warn line with the count and the oldest commit" '[ "$(grep -c "^warn unpushed " <<<"$out")" -eq 1 ] && grep -q "^warn unpushed a/b: 2 commit(s) ahead of origin/main, oldest: [0-9a-f]* first held back;" <<<"$out"'

# Push hold (optivem/claude-skills#606): a hold no live run owns is a warn line with the sync.sh --release fix; a hold
# whose run still owns the clone (claimed.sh --own) is an info line; no hold: no line.
check "no push hold: no push-hold line" '! grep -q "push-hold" <<<"$out"'
printf 'implement run o/hq#1\n' > "$up/.git/optivem-push-hold"
out="$(bash "$plugin/scripts/preflight.sh" "$up" 2>&1)"
check "leftover push hold: a warn line with the sync.sh --release fix" 'grep -q "^warn push-hold a/b: pushes held by implement run o/hq#1, which no live run owns (free);.*fix: bash .*sync.sh --release " <<<"$out"'
bash "$plugin/scripts/claimed.sh" --own "implement run o/hq#1" -C "$up" >/dev/null
out="$(bash "$plugin/scripts/preflight.sh" "$up" 2>&1)"
check "a live run's push hold: an info line, no warn" 'grep -q "^info push-hold a/b: pushes held by implement run o/hq#1 (a live run" <<<"$out" && ! grep -q "^warn push-hold" <<<"$out"'
rm -f "$up/.git/optivem-push-hold" "$up/.git/optivem-owner"

# jq 1.7+ (optivem/claude-skills#612): a jq 1.6 that can't parse a date (as on Windows) is a warn line with the upgrade
# command; the jq running the tests (1.7+) gives no jq line.
check "jq 1.7+: no jq line" '! grep -q "^warn jq:" <<<"$out"'
realjq="$(command -v jq)"; mkdir -p "$tmp/oldjq"
cat > "$tmp/oldjq/jq" <<SH
#!/usr/bin/env bash
[ "\$1" = --version ] && { echo jq-1.6; exit 0; }
case "\$*" in *fromdateiso8601*) echo "jq: error: fromdateiso8601/0 is not implemented on this platform" >&2; exit 5 ;; esac
exec "$realjq" "\$@"
SH
chmod +x "$tmp/oldjq/jq"
out="$(PATH="$tmp/oldjq:$PATH" bash "$plugin/scripts/preflight.sh" "$up" 2>&1)"
check "jq 1.6: one warn jq line with the version, the date failure and the upgrade command" '[ "$(grep -c "^warn jq:" <<<"$out")" -eq 1 ] && grep -q "^warn jq: jq-1.6 is installed and can.t parse a date (needs jq 1.7 or later); fix: .*choco upgrade jq -y.*winget install jqlang.jq" <<<"$out"'

# Branch ruleset (optivem/claude-skills#357): a public trunk-based repo without the ruleset gets a warn line with the fix;
# present: ok; private: an info line (ruleset.sh's own, no warn); a failed check: an info line naming it, never silent.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  "api user"*|"api -i user"*) echo '{"login":"t"}' ;;
  "api repos/a/b --jq .private") [ -z "${STUB_RS_FAIL:-}" ] || exit 1; echo "${STUB_PRIVATE:-false}" ;;
  "api repos/a/b/rulesets --jq"*) [ -z "${STUB_RULESET_ID:-}" ] || echo "$STUB_RULESET_ID" ;;
  *) exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"
STUB_LATEST=2.1.0 run
check "ruleset missing, public: one warn line with the fix" '[ "$(grep -c "^warn ruleset a/b: no branch ruleset" <<<"$out")" -eq 1 ] && grep -q "^warn ruleset a/b: .*/optivem:setup" <<<"$out"'
STUB_RULESET_ID=42 STUB_LATEST=2.1.0 run
check "ruleset present: ok line, no warn" 'grep -qx "ok ruleset a/b: present (id 42)" <<<"$out" && ! grep -q "^warn ruleset" <<<"$out"'
STUB_PRIVATE=true STUB_LATEST=2.1.0 run
check "private repo: an info line, no warn" 'grep -q "^info ruleset a/b: private repo, skipped" <<<"$out" && ! grep -q "^warn ruleset" <<<"$out"'
STUB_RS_FAIL=1 STUB_LATEST=2.1.0 run
check "ruleset check fails: an info line naming it, no warn" 'grep -q "^info ruleset a/b: could not check the branch ruleset" <<<"$out" && ! grep -q "^warn ruleset" <<<"$out"'
mkdir -p "$repo/.claude"; printf '{"branchingStrategy":"scaled-trunk-based"}\n' > "$repo/.claude/optivem.json"
STUB_LATEST=2.1.0 run
check "PR strategy: no warn ruleset" '! grep -q "^warn ruleset" <<<"$out"'
rm -f "$repo/.claude/optivem.json"

# actionsStatusCommand must take --repo (optivem/claude-skills#378): a --help probe; a command that does not list it: one warn.
mkdir -p "$repo/.claude"
printf '#!/usr/bin/env bash
echo "Flags: --repo string"
' > "$tmp/bin/asc-ok"; printf '#!/usr/bin/env bash
echo "Error: no such flag" >&2; exit 1
' > "$tmp/bin/asc-bad"; chmod +x "$tmp/bin/asc-"*
printf '{"actionsStatusCommand":"asc-ok"}
' > "$repo/.claude/optivem.json"
STUB_LATEST=2.1.0 run
check "actionsStatusCommand lists --repo: ok line, no warn" 'grep -qx "ok actionsStatusCommand: accepts --repo" <<<"$out" && ! grep -q "^warn actionsStatusCommand" <<<"$out"'
printf '{"actionsStatusCommand":"asc-bad"}
' > "$repo/.claude/optivem.json"
STUB_LATEST=2.1.0 run
check "actionsStatusCommand without --repo: one warn with the fix" '[ "$(grep -c "^warn actionsStatusCommand: .asc-bad --help. does not list --repo" <<<"$out")" -eq 1 ] && grep -q "fix: add --repo" <<<"$out"'
rm -f "$repo/.claude/optivem.json"
STUB_LATEST=2.1.0 run
check "no actionsStatusCommand: no line" '! grep -q "actionsStatusCommand" <<<"$out"'

# commitCommand should list --no-push and --files-only (optivem/claude-skills#573): a --help probe; a command lacking one: one warn.
printf '#!/usr/bin/env bash\necho "usage: cc [--no-push] [--files-only]"\n' > "$tmp/bin/cc-ok"
printf '#!/usr/bin/env bash\necho "usage: cc [--repo r] [--yes]"\n' > "$tmp/bin/cc-bad"; chmod +x "$tmp/bin/cc-"*
printf '{"commitCommand":"cc-ok"}\n' > "$repo/.claude/optivem.json"
STUB_LATEST=2.1.0 run
check "commitCommand lists both flags: ok line, no warn" 'grep -qx "ok commitCommand: accepts --no-push and --files-only" <<<"$out" && ! grep -q "^warn commitCommand" <<<"$out"'
printf '{"commitCommand":"cc-bad"}\n' > "$repo/.claude/optivem.json"
STUB_LATEST=2.1.0 run
check "commitCommand without the flags: one warn naming them" '[ "$(grep -c "^warn commitCommand: .cc-bad --help. does not list --no-push --files-only" <<<"$out")" -eq 1 ]'
rm -f "$repo/.claude/optivem.json"
STUB_LATEST=2.1.0 run
check "no commitCommand: no line" '! grep -q "commitCommand:" <<<"$out"'

# gh-optivem older than its latest release (optivem/claude-skills#458): the upgrade is named first; current: today's two fixes.
mv "$tmp/bin/gh" "$tmp/bin/gh.orig"
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  "extension list") printf 'gh optivem	optivem/gh-optivem	%s
' "${STUB_GHO_INST:-v0.1.0}" ;;
  "api repos/optivem/gh-optivem/releases/latest --jq .tag_name") echo "v0.2.0" ;;
  *) exec "$(dirname "$0")/gh.orig" "$@" ;;
esac
SH
chmod +x "$tmp/bin/gh"
printf '{"actionsStatusCommand":"gh optivem actions status"}
' > "$repo/.claude/optivem.json"
STUB_LATEST=2.1.0 run
check "gh-optivem older than the release: upgrade named first" 'grep -q "^warn actionsStatusCommand: .*fix: run .gh extension upgrade optivem.*otherwise add --repo" <<<"$out"'
STUB_GHO_INST=v0.2.0 STUB_LATEST=2.1.0 run
check "gh-optivem current: today's two fixes only" 'grep -q "fix: add --repo to that command" <<<"$out" && ! grep -q "extension upgrade" <<<"$out"'
mv "$tmp/bin/gh.orig" "$tmp/bin/gh"
rm -f "$repo/.claude/optivem.json"

# --write-allow-rules (optivem/claude-skills#456): stdin rules merged into permissions.allow, other keys kept, no duplicates.
sf="$tmp/allow-settings.json"; printf '{"model":"m","permissions":{"allow":["B"]}}\n' > "$sf"
out="$(printf 'A\r\nB\n\n' | bash "$plugin/scripts/preflight.sh" --write-allow-rules "$sf" 2>&1)"
check "--write-allow-rules: merged, de-duplicated" '[ "$(jq -c .permissions.allow "$sf" | tr -d "\r")" = "[\"A\",\"B\"]" ]'
check "--write-allow-rules: other keys kept" '[ "$(jq -r .model "$sf" | tr -d "\r")" = m ]'
printf 'not json' > "$sf"; out="$(echo A | bash "$plugin/scripts/preflight.sh" --write-allow-rules "$sf" 2>&1)"; rc=$?
check "--write-allow-rules: invalid JSON left as it is, exit 1" '[ "$rc" = 1 ] && [ "$(cat "$sf")" = "not json" ]'

# A clone dir with --scope/--workspace (optivem/claude-skills#494): one line naming the right order, not the usage text.
out="$(bash "$plugin/scripts/preflight.sh" "$repo" --scope 2>&1)"; rc=$?
check "clone dir before --scope: one-line message, exit 2" '[ "$rc" = 2 ] && [ "$(wc -l <<<"$out")" -eq 1 ] && grep -q "take no clone dir" <<<"$out"'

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
  *repos/a/b/labels/deferred*) [ -z "${STUB_PARKED:-}" ] ;;
  *repos/a/b/labels/parked*) [ -n "${STUB_PARKED:-}" ] ;;
  *repos/a/b/labels*) [ -z "${STUB_DRIFT_STATUS:-}" ] || printf '%s
' "status: backlog" ;;
  *) exit 1 ;;
esac
SH
printf '{"permissions":{"allow":["Bash(bash */scripts/commit.sh*)","Bash(bash */scripts/sync.sh*)","Bash(bash */scripts/close.sh*)","Bash(bash */scripts/issue.sh*)","Bash(gh workflow run*)","Bash(gh run rerun*)"]}}
' > "$HOME/.claude/settings.json"
drift() { out="$(bash "$plugin/scripts/preflight.sh" --drift "$repo" 2>&1)"; }
drift
check "--drift, nothing needed: prints nothing" '[ -z "$out" ]'
STUB_PARKED=1 drift
check "--drift, parked but no deferred: one label-rename line" '[ "$(wc -l <<<"$out")" -eq 1 ] && grep -q "^drift label-rename repo: the .parked. label should be .deferred." <<<"$out"'
rm -f "$HOME/.claude/settings.json"
drift
check "--drift, allow rules missing: one allow-rules line" 'grep -q "^drift allow-rules repo: missing allow rules: Bash(bash \*/scripts/commit.sh\*)" <<<"$out"'
check "--drift writes nothing" '[ ! -e "$HOME/.claude/settings.json" ]'
mkdir -p "$repo/.claude" "$repo/.github/workflows"; printf '{"sonar":{"enabled":true}}\n' > "$repo/.claude/optivem.json"
drift
check "--drift, sonar on without the caller: one sonar-caller line" 'grep -q "^drift sonar-caller repo: sonar.enabled is on but .github/workflows/sonar-findings.yml is missing" <<<"$out"'
rm -rf "$repo/.claude/optivem.json" "$repo/.github"
STUB_DRIFT_STATUS=1 drift
check "--drift, old status labels: one migrate line (optivem/claude-skills#672)" '[ "$(grep -c "^drift migrate repo: migration(s) pending: 001-status-labels" <<<"$out")" -eq 1 ]'

echo "preflight: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
