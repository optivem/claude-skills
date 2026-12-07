#!/usr/bin/env bash
# Tests for scripts/deny-rules.sh and config/deny-rules.json (optivem/claude-skills#279). Run: bash scripts/tests/deny-rules.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }

export HOME="$tmp/home"; mkdir -p "$HOME/.claude"
unset CLAUDE_CONFIG_DIR
s="$HOME/.claude/settings.json"
dr() { bash "$scripts/deny-rules.sh" "$@"; }

check "the list has 24 distinct rules" '[ "$(dr --list | sort -u | wc -l | tr -d " ")" = 24 ]'
check "the list holds the PowerShell and Bash rules" 'dr --list | grep -qxF "PowerShell(*Invoke-Expression*)" && dr --list | grep -qxF "Bash(*wget *|sh*)"'

# No settings file: everything is missing; --write creates it.
check "--missing, no file: the whole list" '[ "$(dr --missing | wc -l | tr -d " ")" = 24 ]'
dr --write >/dev/null
check "--write creates the file with every rule" '[ "$(jq ".permissions.deny | length" "$s")" = 24 ]'
check "--missing after --write: nothing" '[ -z "$(dr --missing)" ]'
dr --write >/dev/null
check "--write twice: no duplicates" '[ "$(jq ".permissions.deny | length" "$s")" = 24 ]'

# The user's own entries and other keys are kept, in order; a user rule already in the list is not repeated.
printf '{"model":"m","permissions":{"allow":["Bash(ls*)"],"deny":["Bash(rm -rf*)","Bash(*DownloadString*)"]}}\n' > "$s"
check "--missing, partial: 23 left" '[ "$(dr --missing | wc -l | tr -d " ")" = 23 ]'
dr --write >/dev/null
check "user entries kept first, in order" '[ "$(jq -r ".permissions.deny[0]" "$s")" = "Bash(rm -rf*)" ] && [ "$(jq -r ".permissions.deny[1]" "$s")" = "Bash(*DownloadString*)" ]'
check "24 list rules plus the user's one" '[ "$(jq ".permissions.deny | length" "$s")" = 25 ]'
check "allow rules and other keys kept" '[ "$(jq -r ".model" "$s")" = m ] && [ "$(jq -r ".permissions.allow[0]" "$s")" = "Bash(ls*)" ]'
check "nothing missing now" '[ -z "$(dr --missing)" ]'

# A broken file is left as it is.
printf 'not json' > "$s"
dr --write >/dev/null 2>&1; rc=$?
check "invalid JSON: exit 1" '[ "$rc" = 1 ]'
check "invalid JSON: file untouched" '[ "$(cat "$s")" = "not json" ]'
dr --missing >/dev/null 2>&1; rc=$?
check "invalid JSON: --missing fails too" '[ "$rc" = 1 ]'

# Valid JSON of an unexpected shape (permissions.deny not a list): loud failure, file untouched, no temp file left.
printf '{"permissions":{"deny":"x"}}' > "$s"
dr --write >/dev/null 2>&1; rc=$?
check "deny not a list: --write exits 1" '[ "$rc" = 1 ]'
check "deny not a list: file untouched" '[ "$(cat "$s")" = "{\"permissions\":{\"deny\":\"x\"}}" ]'
check "deny not a list: no temp file left" '[ -z "$(ls "$(dirname "$s")" | grep optivem)" ]'

# CLAUDE_CONFIG_DIR moves the settings file.
rm -f "$s"; export CLAUDE_CONFIG_DIR="$tmp/cfg"
dr --write >/dev/null
check "CLAUDE_CONFIG_DIR honoured" '[ -f "$tmp/cfg/settings.json" ] && [ ! -f "$s" ]'
unset CLAUDE_CONFIG_DIR

# A UTF-8 BOM in settings.json is read (optivem/claude-skills#293).
printf '\357\273\277{"model":"m"}\n' > "$s"
check "BOM: --missing works" 'dr --missing >/dev/null 2>&1'
dr --write >/dev/null 2>&1
check "BOM: --write keeps the other keys" '[ "$(jq -r .model "$s")" = m ] && [ "$(jq ".permissions.deny | length" "$s")" = 24 ]'

# A symlinked settings.json stays a symlink and its target is updated (skipped where ln -s makes a copy).
real="$tmp/dotfiles/settings.json"; mkdir -p "$tmp/dotfiles"; echo '{"model":"m"}' > "$real"; rm -f "$s"
if ln -s "$real" "$s" 2>/dev/null && [ -L "$s" ]; then
  dr --write >/dev/null 2>&1
  check "symlink: still a symlink, target updated" '[ -L "$s" ] && [ "$(jq ".permissions.deny | length" "$real")" = 24 ]'
fi
rm -f "$s"

dr --bogus >/dev/null 2>&1; rc=$?
check "bad argument: exit 2" '[ "$rc" = 2 ]'

echo "deny-rules: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
