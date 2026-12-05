#!/usr/bin/env bash
# PreToolUse hook for Claude Code memory tools (optivem/claude-skills#152). Reads the hook JSON on stdin
# and blocks (exit 2, reason on stderr) any tool whose name ends in memory_write, memory_append,
# memory_str_replace, memory_delete, memory_list or memory_read: the user works on several computers
# and memory stays on one, so every rule lives in the plugin or the repo. Other tools pass (exit 0).
set -euo pipefail
tool="$(jq -r '.tool_name // empty' | tr -d '\r')"
case "$tool" in
  *memory_write|*memory_append|*memory_str_replace|*memory_delete)
    echo "optivem: saving to Claude Code memory is off (memory stays on one computer; the user works on several). Put the rule where every computer gets it: file an improvement ticket (implement-issues/improvements.md, improve.sh file), and in the plugin's own repo change the skill; a rule for one repo goes into that repo's CLAUDE.md." >&2
    exit 2 ;;
  *memory_list|*memory_read)
    echo "optivem: reading Claude Code memory is off (memory stays on one computer; the user works on several). Every rule lives in the plugin's skills or the repo (CLAUDE.md, its docs): read those instead. A rule that is missing there becomes an improvement ticket (implement-issues/improvements.md)." >&2
    exit 2 ;;
esac
exit 0
