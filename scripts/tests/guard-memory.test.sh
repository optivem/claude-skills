#!/usr/bin/env bash
# Tests for scripts/guard-memory.sh: feeds hook JSON ({"tool_name":...}) per case and checks allow
# (exit 0) or block (exit 2, with a reason naming where the rule goes). Run: bash scripts/tests/guard-memory.test.sh
set -uo pipefail
hook="$(cd "$(dirname "$0")/.." && pwd)/guard-memory.sh"
pass=0; fail=0
logdir="$(mktemp -d)"; trap 'rm -rf "$logdir"' EXIT; export CLAUDE_CONFIG_DIR="$logdir"  # the session log, kept out of the real one

expect() {  # $1 allow|block, $2 tool name
  local got rc err
  err="$(jq -n --arg t "$2" '{tool_name:$t,tool_input:{path:"/x/note.md"}}' | bash "$hook" 2>&1 >/dev/null)"
  rc=$?
  case "$rc" in 0) got=allow ;; 2) got=block ;; *) got="exit $rc" ;; esac
  if [ "$got" = block ] && ! printf '%s' "$err" | grep -q 'improvement ticket'; then got="block without the improvement-ticket pointer"; fi
  if [ "$got" = "$1" ]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1)); printf 'FAIL: expected %s, got %s: %s\n' "$1" "$got" "$2"
  fi
}

expect block mcp__memory__memory_write
expect block mcp__memory__memory_append
expect block mcp__memory__memory_str_replace
expect block mcp__memory__memory_delete
expect block mcp__memory__memory_read
expect block mcp__memory__memory_list
expect block mcp__other_server__memory_write
expect allow Read
expect allow Bash
expect allow mcp__memory__memory_search_docs_unrelated
expect allow mcp__github__issue_read

# hooks.json routes the memory tools to the guard.
root="$(cd "$(dirname "$0")/../.." && pwd)"
m="$(jq -r '.hooks.PreToolUse[] | select(any(.hooks[]; .command | contains("guard-memory.sh"))) | .matcher' "$root/hooks/hooks.json")"
for t in mcp__memory__memory_write mcp__memory__memory_read mcp__memory__memory_list mcp__memory__memory_str_replace; do
  if printf '%s' "$t" | grep -Eq "^(${m})\$"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: hooks.json matcher '$m' misses $t"; fi
done
if printf 'Read' | grep -Eq "^(${m})\$"; then fail=$((fail + 1)); echo "FAIL: hooks.json matcher '$m' matches Read"; else pass=$((pass + 1)); fi

# A block is appended to the session log as a refused line (optivem/claude-skills#653).
jq -n '{hook_event_name:"PreToolUse",session_id:"s653",tool_name:"mcp__memory__memory_write",tool_input:{path:"/x/note.md"}}' | bash "$hook" >/dev/null 2>&1
if jq -e 'select(.kind == "refused" and .session == "s653")' "$logdir/optivem-session.log" >/dev/null 2>&1; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: guard-memory block not logged as refused"; fi

echo "guard-memory: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
