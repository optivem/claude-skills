#!/usr/bin/env bash
# Tests for `version.sh --check` in a stale session (optivem/claude-skills#476), with a stubbed `curl` (on PATH) and a
# plugin cache copy in a temp dir: the line tells the user to run /optivem:update and /reload-plugins, and when a newer
# copy is already installed but not loaded, it names that copy and says only /reload-plugins is missing (plus the
# update when that copy is not the latest); silent when current. No network.
# Run: bash scripts/tests/version-check.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; mkdir -p "$HOME/.claude"
export CLAUDE_CONFIG_DIR="$HOME/.claude"; mkdir -p "$CLAUDE_CONFIG_DIR/plugins"
export TMPDIR="$tmp/t"; mkdir -p "$TMPDIR" "$tmp/bin"
unset CLAUDE_CODE_REMOTE
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }

# A plugin cache copy running 2.11.2; main's manifest (the curl stub) says $LATEST.
copy="$tmp/plugins/cache/claude-skills/optivem/2.11.2"
mkdir -p "$copy/scripts" "$copy/.claude-plugin"
cp "$scripts/version.sh" "$scripts/config.sh" "$copy/scripts/"
printf '{"version":"2.11.2","repository":"https://github.com/optivem/claude-skills"}\n' > "$copy/.claude-plugin/plugin.json"
printf '#!/usr/bin/env bash\nprintf '"'"'{"version":"%%s"}\n'"'"' "$LATEST"\n' > "$tmp/bin/curl"
chmod +x "$tmp/bin/curl"
export PATH="$tmp/bin:$PATH"
on_disk() { printf '{"plugins":{"optivem@claude-skills":[{"version":"%s"}]}}\n' "$1" > "$CLAUDE_CONFIG_DIR/plugins/installed_plugins.json"; }
run() { rm -f "$TMPDIR"/optivem-version-*; LATEST="$1" bash "$copy/scripts/version.sh" --check 2>&1 | tr -d '\r'; }

on_disk 2.11.2
out="$(run 2.13.0)"
check "stale, nothing newer installed: names both versions, reload or update, then again ($out)" \
  '[[ "$out" == *"optivem plugin 2.11.2 is loaded (2.11.2 installed): a newer version is out, the latest is 2.13.0 on main. Run /reload-plugins (or /optivem:update, then /reload-plugins), then run this command again."* ]]'

on_disk 2.12.1
out="$(run 2.13.0)"
check "a newer copy installed, not the latest: names it and the latest ($out)" \
  '[[ "$out" == *"optivem plugin 2.11.2 is loaded (2.12.1 installed): a newer version is out, the latest is 2.13.0 on main. Run /reload-plugins (or /optivem:update, then /reload-plugins), then run this command again."* ]]'

on_disk 2.13.0
out="$(run 2.13.0)"
check "the latest already installed: names it ($out)" \
  '[[ "$out" == *"optivem plugin 2.11.2 is loaded (2.13.0 installed): a newer version is out, the latest is 2.13.0 on main. Run /reload-plugins (or /optivem:update, then /reload-plugins), then run this command again."* ]]'

on_disk 2.11.2
out="$(run 2.11.2)"
check "current: silent ($out)" '[ -z "$out" ]'

echo "version-check: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
