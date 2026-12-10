#!/usr/bin/env bash
# PreToolUse hook for the Agent tool. Reads the hook JSON on stdin and blocks (exit 2, reason on
# stderr) an agent started with isolation "worktree": worktrees leave orphaned directories behind.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
input="$(cat)"
isolation="$(jq -r '.tool_input.isolation // empty' <<<"$input" | tr -d '\r')"
if [ "$isolation" = worktree ]; then
  printf '%s' "$input" | bash "$here/session-log.sh" --refused >/dev/null 2>&1 || true; echo 'optivem: Agent calls with isolation: "worktree" are blocked (worktrees leave orphaned directories that block git). Run the agent without worktree isolation (omit the isolation parameter).' >&2
  exit 2
fi
exit 0
