#!/usr/bin/env bash
# Tests for scripts/session-rules.sh (optivem/claude-skills#471): the SessionStart hook prints valid hook JSON whose
# additionalContext is hooks/session-rules.md, the hook is registered, and the always-loaded text stays small.
# No network. Run: bash scripts/tests/session-rules.test.sh
# Covers: hooks/session-rules.md hooks/hooks.json
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }

out="$(bash "$src/scripts/session-rules.sh")"; rc=$?
check "exit 0" '[ "$rc" -eq 0 ]'
check "one line of JSON" '[ "$(wc -l <<<"$out")" -eq 1 ] && jq -e . >/dev/null <<<"$out"'
check "SessionStart event" '[ "$(jq -r .hookSpecificOutput.hookEventName <<<"$out" | tr -d "\r")" = SessionStart ]'
# jq on Windows ends lines with CRLF: compare without carriage returns.
ctx="$(jq -r .hookSpecificOutput.additionalContext <<<"$out" | tr -d "\r")"
want="$(tr -d "\r" < "$src/hooks/session-rules.md")"
check "context is the rules file" '[ "$ctx" = "$want" ]'
for w in "Fail fast" "TODO" "hardcoded local paths" "recommended" "Cheaper tool first" "plan file" "rate limit"; do
  check "rules name: $w" 'grep -qF "$w" "$src/hooks/session-rules.md"'
done
# Small: about 4 characters per token, so 2400 characters is about 600 tokens.
chars="$(wc -c < "$src/hooks/session-rules.md")"
check "always-loaded rules stay under ~600 tokens ($chars chars)" '[ "$chars" -lt 2400 ]'
out="$(bash "$src/scripts/session-rules.sh" --print | tr -d "\r")"
check "--print: plain text" '[ "$out" = "$want" ]'
out="$(jq -r '.hooks.SessionStart[].hooks[].command' "$src/hooks/hooks.json")"
check "registered as a SessionStart hook" 'grep -q "scripts/session-rules.sh" <<<"$out"'

echo "session-rules: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
