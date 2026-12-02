#!/usr/bin/env bash
# PreToolUse hook for the Agent tool. Reads the hook JSON on stdin and blocks (exit 2, reason on
# stderr) an agent started with isolation "worktree": worktrees leave orphaned directories behind.
set -euo pipefail
isolation="$(jq -r '.tool_input.isolation // empty' | tr -d '\r')"
if [ "$isolation" = worktree ]; then
  echo 'optivem: Agent calls with isolation: "worktree" are blocked (worktrees leave orphaned directories that block git). Run the agent without worktree isolation (omit the isolation parameter).' >&2
  exit 2
fi
exit 0
