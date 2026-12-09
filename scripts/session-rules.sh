#!/usr/bin/env bash
# session-rules.sh: SessionStart hook (hooks/hooks.json) that loads the plugin's general working rules
# (hooks/session-rules.md) into every session as additionalContext (optivem/claude-skills#471).
#   session-rules.sh            one line of SessionStart hook JSON
#   session-rules.sh --print    the rules as plain text
# Always exits 0: a missing rules file or jq prints nothing, so a session never fails to start.
set -uo pipefail
rules="$(cd "$(dirname "$0")/.." && pwd)/hooks/session-rules.md"
[ -r "$rules" ] || exit 0
case "${1:-}" in
  --print) cat "$rules" ;;
  "") command -v jq >/dev/null 2>&1 || exit 0
      jq -cRs '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: .}}' < "$rules" ;;
  *) echo "usage: session-rules.sh [--print]" >&2 ;;
esac
exit 0
