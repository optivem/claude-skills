#!/usr/bin/env bash
# Tests for scripts/guard-agent.sh: an Agent call with isolation "worktree" is blocked (exit 2) and logged as a refused
# line in the session log (optivem/claude-skills#653); any other passes and logs nothing. Run: bash scripts/tests/guard-agent.test.sh
# Covers: scripts/guard-agent.sh scripts/session-log.sh
set -uo pipefail
hook="$(cd "$(dirname "$0")/.." && pwd)/guard-agent.sh"
logdir="$(mktemp -d)"; trap 'rm -rf "$logdir"' EXIT; export CLAUDE_CONFIG_DIR="$logdir"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }

jq -n '{hook_event_name:"PreToolUse",session_id:"s1",tool_name:"Agent",tool_input:{isolation:"worktree"}}' | bash "$hook" >/dev/null 2>&1; rc=$?
check "worktree isolation is blocked (exit 2)" '[ "$rc" -eq 2 ]'
check "the block is logged as refused" 'jq -e "select(.kind == \"refused\" and .session == \"s1\" and .tool == \"Agent\")" "$logdir/optivem-session.log" >/dev/null 2>&1'
jq -n '{hook_event_name:"PreToolUse",session_id:"s2",tool_name:"Agent",tool_input:{description:"x"}}' | bash "$hook" >/dev/null 2>&1; rc=$?
check "no isolation passes" '[ "$rc" -eq 0 ]'
check "a pass is not logged" '! grep -q s2 "$logdir/optivem-session.log"'

echo "guard-agent: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
