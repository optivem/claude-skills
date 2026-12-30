#!/usr/bin/env bash
# Tests for scripts/auto-compact.sh (optivem/claude-skills#1048). Run: bash scripts/tests/auto-compact.test.sh
# Covers: scripts/auto-compact.sh skills/maintenance/setup/SKILL.md docs/settings.md
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }

export HOME="$tmp/home"; mkdir -p "$HOME/.claude"
unset CLAUDE_CONFIG_DIR CLAUDE_CODE_AUTO_COMPACT_WINDOW DISABLE_AUTO_COMPACT
s="$HOME/.claude/settings.json"
ac() { bash "$scripts/auto-compact.sh" "$@"; }
st() { ac --status | tr '\n' ' '; }

check "no file: unset, offered" '[ "$(st)" = "value=unset override=none off=none offer=yes " ]'
ac --write >/dev/null
check "--write creates the file with 150000" '[ "$(jq -r .autoCompactWindow "$s")" = 150000 ]'
check "a set value is shown and not offered" '[ "$(st)" = "value=150000 override=none off=none offer=no " ]'

printf '{"model":"m","env":{"A":"1"},"permissions":{"allow":["Bash(ls*)"]}}\n' > "$s"
ac --write 200000 >/dev/null
check "--write N sets N" '[ "$(jq -r .autoCompactWindow "$s")" = 200000 ]'
check "every other key kept" '[ "$(jq -r .model "$s")" = m ] && [ "$(jq -r .env.A "$s")" = 1 ] && [ "$(jq -r ".permissions.allow[0]" "$s")" = "Bash(ls*)" ]'

echo '{"autoCompactWindow":"auto"}' > "$s"
check "auto counts as unset" '[ "$(st)" = "value=unset override=none off=none offer=yes " ]'

# The environment variable wins over the key: reported, not offered, not written.
echo '{}' > "$s"
check "env override: not offered" '[ "$(CLAUDE_CODE_AUTO_COMPACT_WINDOW=300000 st)" = "value=unset override=300000 off=none offer=no " ]'
CLAUDE_CODE_AUTO_COMPACT_WINDOW=300000 ac --write >/dev/null 2>&1; rc=$?
check "env override: --write fails, file untouched" '[ "$rc" = 1 ] && [ "$(cat "$s")" = "{}" ]'
echo '{"env":{"CLAUDE_CODE_AUTO_COMPACT_WINDOW":"250000"}}' > "$s"
check "settings env override: not offered" '[ "$(st)" = "value=unset override=250000 off=none offer=no " ]'
ac --write >/dev/null 2>&1; rc=$?
check "settings env override: --write fails" '[ "$rc" = 1 ]'

# Compaction off is the user's choice.
echo '{"autoCompactEnabled":false}' > "$s"
check "autoCompactEnabled false: off, not offered" '[ "$(st)" = "value=unset override=none off=autoCompactEnabled offer=no " ]'
echo '{"env":{"DISABLE_AUTO_COMPACT":"1"}}' > "$s"
check "DISABLE_AUTO_COMPACT in settings: off" '[ "$(st)" = "value=unset override=none off=DISABLE_AUTO_COMPACT offer=no " ]'
rm -f "$s"
check "DISABLE_AUTO_COMPACT in the environment: off" '[ "$(DISABLE_AUTO_COMPACT=1 st)" = "value=unset override=none off=DISABLE_AUTO_COMPACT offer=no " ]'

# A broken file is left as it is.
for bad in 'not json' '[1]'; do
  printf '%s' "$bad" > "$s"
  ac --write >/dev/null 2>&1; rc=$?
  check "$bad: --write exits 1, file untouched" '[ "$rc" = 1 ] && [ "$(cat "$s")" = "$bad" ]'
  ac --status >/dev/null 2>&1; rc=$?
  check "$bad: --status fails too" '[ "$rc" = 1 ]'
done
check "no temp file left" '[ -z "$(ls "$HOME/.claude" | grep optivem)" ]'

rm -f "$s"; export CLAUDE_CONFIG_DIR="$tmp/cfg"
ac --write >/dev/null
check "CLAUDE_CONFIG_DIR honoured" '[ -f "$tmp/cfg/settings.json" ] && [ ! -f "$s" ]'
unset CLAUDE_CONFIG_DIR

for args in "--bogus" "--write 99999" "--write abc" "--write 150000 x"; do
  ac $args >/dev/null 2>&1; rc=$?
  check "$args: exit 2" '[ "$rc" = 2 ]'
done

# The setup skill and the docs name it.
root="$scripts/.."
check "setup offers it, outside a cloud session, on a yes only" 'grep -F "**Automatic compaction**" "$root/skills/maintenance/setup/SKILL.md" | grep -F "auto-compact.sh\" --status" | grep -qF "skip it in a cloud session"'
check "docs name the setting and its doc page" 'grep -qF "autoCompactWindow" "$root/docs/settings.md" && grep -qF "https://code.claude.com/docs/en/model-config.md" "$root/docs/settings.md"'

echo "auto-compact: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
