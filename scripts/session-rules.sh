#!/usr/bin/env bash
# session-rules.sh: SessionStart hook (hooks/hooks.json) that loads the plugin's general working rules
# (hooks/session-rules.md) into every session as additionalContext (optivem/claude-skills#471).
#   session-rules.sh            one line of SessionStart hook JSON
#   session-rules.sh --print    the rules as plain text
#   session-rules.sh --setup-check  a second SessionStart hook (optivem/claude-skills#678): one line each when
#               /optivem:setup was never run on this computer (no ~/.claude/optivem.json) and when the workspace repos
#               (scope.json) are not all cloned here, with the command that fixes each; hook JSON, or nothing when all
#               is fine. Local files only: no GitHub call.
# Always exits 0: a missing rules file or jq prints nothing, so a session never fails to start.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
if [ "${1:-}" = --setup-check ]; then
  command -v jq >/dev/null 2>&1 || exit 0
  msg=""
  [ -f "$HOME/.claude/optivem.json" ] || msg="optivem: /optivem:setup has not been run on this computer (no ~/.claude/optivem.json): run /optivem:setup."
  missing="$(bash "$here/workspace.sh" --scope --missing 2>/dev/null | tr -d '\r' | grep . | tr '\n' ' ' | sed 's/ $//')"
  if [ -n "$missing" ]; then
    owner="$(git remote get-url origin 2>/dev/null | tr -d '\r' | sed -E 's#^(https?://[^/]+/|git@[^:]+:|ssh://[^/]+/)##; s#/.*##')"
    cmds=""
    for r in $missing; do
      case "$r" in */*) ;; *) r="${owner:+$owner/}$r" ;; esac
      cmds="${cmds:+$cmds && }gh repo clone $r"
    done
    msg="${msg:+$msg"$'\n'"}optivem: workspace repos not cloned on this computer: ${missing// /, }. In the workspace folder run: $cmds"
  fi
  [ -z "$msg" ] || jq -cn --arg m "$msg" '{systemMessage: $m, hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $m}}'
  exit 0
fi
rules="$(cd "$(dirname "$0")/.." && pwd)/hooks/session-rules.md"
[ -r "$rules" ] || exit 0
case "${1:-}" in
  --print) cat "$rules" ;;
  "") command -v jq >/dev/null 2>&1 || exit 0
      jq -cRs '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: .}}' < "$rules" ;;
  *) echo "usage: session-rules.sh [--print]" >&2 ;;
esac
exit 0
