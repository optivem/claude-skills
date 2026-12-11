#!/usr/bin/env bash
# Tests for `cloud-setup.sh draft <clone> [--write]` (optivem/claude-skills#712): with stubbed build files in throwaway
# git repos it drafts the repo's own .claude/cloud-setup.sh (the toolchains `preflight.sh --needs` detects, each with
# its install line at the pinned version, guarded by `command -v`; docker only named; the hosts to allow), prints it,
# writes it only with --write and only when missing, and writes nothing for a repo with no toolchain. No network: the
# script skips preflight's host probes. Kept apart from cloud-setup.test.sh, whose PATH holds only stubs.
# Run: bash scripts/tests/cloud-setup-draft.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; mkdir -p "$HOME"
git config --global user.email t@example.com 2>/dev/null; git config --global user.name t 2>/dev/null
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }

# A .NET repo pinning its SDK, with package.json and a compose file.
d="$tmp/draft"; mkdir -p "$d"
git init -q "$d"; printf '<Project/>\n' > "$d/app.csproj"; printf '{"sdk":{"version":"8.0.100"}}\n' > "$d/global.json"
printf '{"name":"x"}\n' > "$d/package.json"; printf 'services:\n  db:\n    image: postgres\n' > "$d/compose.yml"
git -C "$d" add -A
out="$(OPTIVEM_PROBE_CURL=false bash "$scripts/cloud-setup.sh" draft "$d" 2>&1)"; rc=$?
check "draft: exit 0, prints a bash script" '[ "$rc" = 0 ] && head -n1 <<<"$out" | grep -qx "#!/usr/bin/env bash"'
check "draft: dotnet at the pinned version, guarded" 'grep -q "^command -v dotnet >/dev/null 2>&1 || { curl .*dotnet-install.sh .*--version 8.0.100 " <<<"$out" && grep -qx "# dotnet, the repo pins 8.0.100 (global.json)" <<<"$out"'
check "draft: node from package.json" 'grep -q "^command -v node >/dev/null 2>&1 || { curl .*nodejs.org" <<<"$out"'
check "draft: no java line" '! grep -q "command -v java" <<<"$out"'
check "draft: docker only named" 'grep -q "^# docker: " <<<"$out" && ! grep -q "command -v docker" <<<"$out"'
check "draft: names the hosts to allow" 'grep -q "must allow: .*builds.dotnet.microsoft.com.*nodejs.org" <<<"$out"'
check "draft: prints only, writes nothing" '[ ! -e "$d/.claude/cloud-setup.sh" ]'
check "draft: the script is valid bash" 'bash -n <(printf "%s\n" "$out")'
out="$(bash "$scripts/cloud-setup.sh" draft "$d" --write 2>&1)"; rc=$?
check "draft --write: writes the file, executable" '[ "$rc" = 0 ] && grep -q "wrote $d/.claude/cloud-setup.sh" <<<"$out" && [ -x "$d/.claude/cloud-setup.sh" ] && grep -q "dotnet-install.sh" "$d/.claude/cloud-setup.sh"'
echo '# mine' > "$d/.claude/cloud-setup.sh"
out="$(bash "$scripts/cloud-setup.sh" draft "$d" --write 2>&1)"; rc=$?
check "draft --write: an existing file is left as it is" '[ "$rc" = 0 ] && grep -q "exists, left as it is" <<<"$out" && [ "$(cat "$d/.claude/cloud-setup.sh")" = "# mine" ]'
e="$tmp/draft-empty"; git init -q "$e"; echo hi > "$e/README.md"; git -C "$e" add -A
out="$(bash "$scripts/cloud-setup.sh" draft "$e" --write 2>&1)"; rc=$?
check "draft: no toolchain, nothing written" '[ "$rc" = 0 ] && grep -q "nothing to draft" <<<"$out" && [ ! -e "$e/.claude" ]'
out="$(bash "$scripts/cloud-setup.sh" draft "$tmp/nope" 2>&1)"; rc=$?
check "draft: not a clone, exit 1 naming it" '[ "$rc" = 1 ] && grep -q "is not a git clone" <<<"$out"'
out="$(bash "$scripts/cloud-setup.sh" draft 2>&1)"; rc=$?
check "draft: no clone, usage exit 2" '[ "$rc" = 2 ]'

# A Go + Python repo (optivem/claude-skills#726): go.mod and .python-version are detected and drafted.
g="$tmp/draft-go"; mkdir -p "$g"; git init -q "$g"
printf 'module x\n\ngo 1.22\n' > "$g/go.mod"; printf '3.12\n' > "$g/.python-version"; git -C "$g" add -A
out="$(OPTIVEM_PROBE_CURL=false bash "$scripts/cloud-setup.sh" draft "$g" 2>&1)"; rc=$?
check "draft Go/Python: exit 0, a script" '[ "$rc" = 0 ] && head -n1 <<<"$out" | grep -qx "#!/usr/bin/env bash"'
check "draft Go: pinned, guarded by command -v go" 'grep -qx "# go, the repo pins 1.22 (go.mod)" <<<"$out" && grep -q "^command -v go >/dev/null 2>&1 || { v=.*go.dev/dl" <<<"$out"'
check "draft Python: guarded by command -v python3, at the pinned version" 'grep -qx "# python, the repo pins 3.12 (.python-version)" <<<"$out" && grep -qx "command -v python3 >/dev/null 2>&1 || { apt-get update && apt-get install -y python3.12 python3.12-venv python3-pip; }" <<<"$out"'
check "draft Go/Python: names the hosts to allow" 'grep -q "must allow: .*go.dev.*pypi.org" <<<"$out"'
check "draft Go/Python: valid bash" 'bash -n <(printf "%s\n" "$out")'

echo "cloud-setup-draft.test.sh: $pass passed, $fail failed"
[ "$fail" = 0 ]
