#!/usr/bin/env bash
# Tests for scripts/session-rules.sh (optivem/claude-skills#471): the SessionStart hook prints valid hook JSON whose
# additionalContext is hooks/session-rules.md, the hook is registered, and the always-loaded text stays small.
# No network. Run: bash scripts/tests/session-rules.test.sh
# Covers: hooks/session-rules.md hooks/hooks.json scripts/mockup-png.sh
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
pass=0; fail=0
mode_file="$(mktemp -u)"; export OPTIVEM_MOBILE_REVIEW_FILE="$mode_file"  # off, whatever this computer has
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }

out="$(bash "$src/scripts/session-rules.sh")"; rc=$?
check "exit 0" '[ "$rc" -eq 0 ]'
check "one line of JSON" '[ "$(wc -l <<<"$out")" -eq 1 ] && jq -e . >/dev/null <<<"$out"'
check "SessionStart event" '[ "$(jq -r .hookSpecificOutput.hookEventName <<<"$out" | tr -d "\r")" = SessionStart ]'
# jq on Windows ends lines with CRLF: compare without carriage returns.
ctx="$(jq -r .hookSpecificOutput.additionalContext <<<"$out" | tr -d "\r")"
want="$(tr -d "\r" < "$src/hooks/session-rules.md")"
check "context is the rules file" '[ "$ctx" = "$want" ]'
# Mobile review (optivem/claude-skills#1013): a new session is told while it is on, so no skill falls back to dialogs.
date +%F > "$mode_file"
out="$(bash "$src/scripts/session-rules.sh")"; on="$(jq -r .hookSpecificOutput.additionalContext <<<"$out" | tr -d "\r")"
rm -f "$mode_file"
check "mobile review on: one more line, naming the skill" '[ "${on#"$want"}" != "$on" ] && grep -q "Mobile review is on.*/optivem:mobile-review" <<<"$on" && [ "$(wc -l <<<"$on")" -le "$(($(wc -l <<<"$want") + 2))" ]'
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


# --setup-check (optivem/claude-skills#678): setup never run, workspace repos not cloned; silent when all is fine.
out="$(jq -r '.hooks.SessionStart[].hooks[].command' "$src/hooks/hooks.json")"
check "setup check registered as a SessionStart hook" 'grep -q "session-rules.sh.* --setup-check" <<<"$out"'
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/ws/home" "$tmp/ws/api" "$tmp/h/.claude"
for r in home api; do git -C "$tmp/ws/$r" init -q; git -C "$tmp/ws/$r" remote add origin "https://github.com/o/$r.git"; done
echo '{"repos": ["o/api", "o/web"]}' > "$tmp/ws/home/scope.json"
chk() { out="$(cd "$tmp/ws/home" && HOME="$tmp/h" bash "$src/scripts/session-rules.sh" --setup-check)"; rc=$?; ctx="$(jq -r '.hookSpecificOutput.additionalContext // empty' <<<"$out" | tr -d '\r')"; }
chk
check "exit 0" '[ "$rc" -eq 0 ]'
check "setup never run: reported with the fix" 'grep -q "setup has not been run" <<<"$ctx" && grep -q "run /optivem:setup" <<<"$ctx"'
check "missing clone: named with the clone command" 'grep -q "not cloned on this computer: o/web" <<<"$ctx" && grep -q "gh repo clone o/web" <<<"$ctx"'
check "a cloned repo is not reported" '! grep -q "o/api" <<<"$ctx"'
check "one hook JSON line" '[ "$(wc -l <<<"$out")" -eq 1 ] && jq -e .systemMessage >/dev/null <<<"$out"'
echo '{}' > "$tmp/h/.claude/optivem.json"; git -C "$tmp/ws" clone -q "$tmp/ws/api" "$tmp/ws/web" 2>/dev/null; git -C "$tmp/ws/web" remote set-url origin https://github.com/o/web.git
chk
check "all fine: nothing printed" '[ -z "$out" ]'
rm -f "$tmp/h/.claude/optivem.json"; rm -rf "$tmp/ws/web"; echo '{}' > "$tmp/ws/home/scope.json.x"; rm "$tmp/ws/home/scope.json"
chk
check "no scope.json: only the setup line" 'grep -q "setup has not been run" <<<"$ctx" && ! grep -q "not cloned" <<<"$ctx"'

echo "session-rules: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
