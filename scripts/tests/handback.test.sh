#!/usr/bin/env bash
# Setup is optional (optivem/claude-skills#189): no script or skill hands back "/optivem:setup, then ..." (a per-session
# setup step), and in a cloud session version.sh's update hint names a new session (only when a newer version is out),
# never setup. No network: curl is stubbed on PATH. Run: bash scripts/tests/handback.test.sh
# Covers: scripts/ skills/
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }

out="$(grep -rnF --exclude=handback.test.sh -e "/optivem:setup, then" "$src/scripts" "$src/skills")"
check 'no "/optivem:setup, then" hand-back in scripts/ or skills/' '[ -z "$out" ]'

# version.sh --check with a newer version on main: the hint fits the session.
export HOME="$tmp/home"; unset CLAUDE_CONFIG_DIR OPTIVEM_RUN
cache="$HOME/.claude/plugins/cache/claude-skills/optivem/2.0.0"
mkdir -p "$cache/scripts" "$cache/.claude-plugin" "$tmp/bin"
cp "$src/scripts/version.sh" "$src/scripts/lib.sh" "$cache/scripts/"
printf '{"version":"2.0.0","repository":"https://github.com/o/r"}\n' > "$cache/.claude-plugin/plugin.json"
printf '#!/usr/bin/env bash\necho "{\\"version\\":\\"$STUB_LATEST\\"}"\n' > "$tmp/bin/curl"; chmod +x "$tmp/bin/curl"
vc() { rm -f "$tmp"/optivem-version-*; out="$(PATH="$tmp/bin:$PATH" TMPDIR="$tmp" bash "$cache/scripts/version.sh" --check)"; }
CLAUDE_CODE_REMOTE=true STUB_LATEST=2.1.0 vc
check "cloud, stale: claude plugin update, then a new session" 'grep -qF "run claude plugin update optivem@claude-skills, then start a new session" <<<"$out"'
check "cloud, stale: no setup in the hint" '! grep -q "optivem:setup" <<<"$out"'
(unset CLAUDE_CODE_REMOTE; STUB_LATEST=2.1.0 vc; echo "$out") > "$tmp/out"; out="$(cat "$tmp/out")"
check "computer, stale: /optivem:update, then /reload-plugins, no new session" 'grep -qF "/optivem:update, then /reload-plugins" <<<"$out" && ! grep -q "new session" <<<"$out"'
CLAUDE_CODE_REMOTE=true STUB_LATEST=2.0.0 vc
check "cloud, current: silent (no new session asked)" '[ -z "$out" ]'

echo "handback: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
