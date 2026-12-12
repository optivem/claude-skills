#!/usr/bin/env bash
# Tests for scripts/preflight.sh: toolchains in a cloud session (optivem/claude-skills#185, #212), pinned versions
# (#201, #221), image registries (#213, #223, #224) and --needs (#215), on the shared harness (preflight-harness.sh;
# `gh`, `claude` and `curl` stubbed, no network). Run: bash scripts/tests/preflight-cloud.test.sh
. "$(dirname "$0")/preflight-harness.sh"

fast $stand_ins
gh_repo_stub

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
git -C "$repo" rm -qf --cached .nvmrc; rm -f "$repo/.nvmrc"; printf 'nodejs 18.20.4\n# comment\ndotnet 8.0.400\n' > "$repo/.tool-versions"; git -C "$repo" add .tool-versions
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

# Go and Python (optivem/claude-skills#726): go.mod, .python-version and pyproject.toml are detected, with install lines.
printf 'module x\n\ngo 1.22\n' > "$repo/go.mod"; printf '[project]\nrequires-python = ">=3.11"\n' > "$repo/pyproject.toml"
git -C "$repo" add go.mod pyproject.toml
needs
check "--needs: go missing, install line resolves the newest 1.22 release" 'grep -q "^toolchain go [a-z]* .*go.dev/dl/?mode=json.*startswith(\"go1.22\").*linux-amd64.tar.gz" <<<"$out"'
check "--needs: python missing, install line from pyproject requires-python" 'grep -qx "toolchain python [a-z]* apt-get update && apt-get install -y python3.11 python3.11-venv python3-pip" <<<"$out"'
check "--needs: go and python pins" 'grep -qxF "pin go 1.22 go.mod a/b" <<<"$out" && grep -qxF "pin python 3.11 pyproject.toml requires-python a/b" <<<"$out"'
check "--needs: go and python hosts probed" 'grep -qx "host go.dev reachable toolchain:go" <<<"$out" && grep -qx "host pypi.org reachable toolchain:python" <<<"$out"'
printf '3.12.1\n' > "$repo/.python-version"; printf 'module x\n\ngo 1.23.4\n' > "$repo/go.mod"; git -C "$repo" add .python-version
needs
check "--needs: .python-version wins over pyproject, exact pin" 'grep -qx "toolchain python [a-z]* apt-get update && apt-get install -y python3.12 python3.12-venv python3-pip" <<<"$out"'
check "--needs: a full go.mod version installs that tarball" 'grep -q "^toolchain go [a-z]* curl -fsSL https://go.dev/dl/go1.23.4.linux-amd64.tar.gz" <<<"$out"'
# nobin mirrors /usr/bin by symlinks on Linux: remove the link first, so the stub never writes through it to the real binary.
rm -f "$nobin/go" "$nobin/python3"
printf '#!/usr/bin/env bash\necho "go version go1.22.3 linux/amd64"\n' > "$nobin/go"; chmod +x "$nobin/go"
printf '#!/usr/bin/env bash\necho "Python 3.12.4"\n' > "$nobin/python3"; chmod +x "$nobin/python3"
needs
check "--needs: go older than go.mod: outdated; python meeting the pin: installed" 'grep -q "^toolchain go outdated " <<<"$out" && grep -q "^toolchain python installed " <<<"$out"'
rm -f "$nobin/go" "$nobin/python3"
git -C "$repo" rm -qf --cached go.mod pyproject.toml .python-version; rm -f "$repo/go.mod" "$repo/pyproject.toml" "$repo/.python-version"

finish preflight-cloud
