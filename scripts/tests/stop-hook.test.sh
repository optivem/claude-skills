#!/usr/bin/env bash
# Tests for the Stop and Notification hooks (optivem/claude-skills#691): wrap-up-check.sh --hook warns only (exit 0,
# a systemMessage), is silent in a cloud session or when stop_hook_active is true; notify-input.sh logs and exits 0;
# hooks.json lists both. Run: bash scripts/tests/stop-hook.test.sh
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; mkdir -p "$HOME"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
unset CLAUDE_CODE_REMOTE
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }
hook() { out="$(cd "$1" && printf '%s' "$2" | bash "$src/scripts/wrap-up-check.sh" --hook 2>&1)"; rc=$?; }
a="$tmp/a"; git init -q -b main "$a"; echo x > "$a/f"; git -C "$a" add f; git -C "$a" commit -qm one

hook "$a" '{}'
check "safe clone: silent, exit 0" '[ $rc -eq 0 ] && [ -z "$out" ]'
mkdir -p "$a/.git/rebase-merge"
hook "$a" '{"stop_hook_active": false}'
check "unsafe clone: warns with a systemMessage, exit 0 (never blocks)" '[ $rc -eq 0 ] && jq -e ".systemMessage | test(\"rebase is in progress\")" <<<"$out" >/dev/null'
hook "$a" '{"stop_hook_active": true}'
check "stop_hook_active: skipped" '[ $rc -eq 0 ] && [ -z "$out" ]'
out="$(cd "$a" && echo '{}' | CLAUDE_CODE_REMOTE=true bash "$src/scripts/wrap-up-check.sh" --hook 2>&1)"; rc=$?
check "cloud session (CLAUDE_CODE_REMOTE): skipped" '[ $rc -eq 0 ] && [ -z "$out" ]'
hook "$tmp" '{}'
check "outside a clone: silent, exit 0" '[ $rc -eq 0 ] && [ -z "$out" ]'

out="$(echo '{"message":"Claude needs your permission to use Bash"}' | bash "$src/scripts/notify-input.sh" 2>&1)"; rc=$?
check "notification: exit 0 with a systemMessage" '[ $rc -eq 0 ] && jq -e ".systemMessage | test(\"permission to use Bash\")" <<<"$out" >/dev/null'
check "notification: logged" 'grep -q "permission to use Bash" "$HOME/.claude/optivem-notifications.log"'
out="$(echo 'not json' | bash "$src/scripts/notify-input.sh" 2>&1)"; rc=$?
check "notification: bad input still exits 0" '[ $rc -eq 0 ]'

out="$(jq -r '.hooks.Stop[0].hooks[0].command, .hooks.Notification[0].hooks[0].command' "$src/hooks/hooks.json")"
check "hooks.json lists Stop and Notification" 'grep -q "wrap-up-check.sh.* --hook" <<<"$out" && grep -q "notify-input.sh" <<<"$out"'

echo "stop-hook: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
