#!/usr/bin/env bash
# PermissionDenied hook: records a tool call the auto-mode classifier denied, so an unattended run can defer the
# ticket and continue. Reads the hook's JSON on stdin and appends one JSON line (time, session_id, cwd, tool_name,
# summary, reason) to <git toplevel of cwd>/.git/optivem-denied.log (never committed), or outside a repo to
# ~/.claude/optivem-denied.log. The summary is the command, file path, description or URL of the call, cut to 300
# characters; nothing else from tool_input is stored. Never asks for a retry: the denial stands. Always exits 0.
#
# Usage: record-denial.sh < hook-input.json      (registered in hooks/hooks.json)
#        record-denial.sh --log [dir]            print the log path for dir's repo (default: the current directory)
case "${1:-}" in
  -h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 0 ;;
esac

logpath() {
  local g top
  # The common git dir (<toplevel>/.git, also from a linked worktree), made absolute.
  if g="$(git -C "${1:-.}" rev-parse --git-common-dir 2>/dev/null)" && [ -n "$g" ] \
     && top="$(cd "${1:-.}" && cd "$g" && pwd)"; then
    echo "$top/optivem-denied.log"
  else
    echo "$HOME/.claude/optivem-denied.log"
  fi
}
if [ "${1:-}" = "--log" ]; then logpath "${2:-.}"; exit 0; fi

input="$(cat)"
command -v jq >/dev/null 2>&1 || exit 0
cwd="$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null)"
[ -d "${cwd:-}" ] || cwd=.
log="$(logpath "$cwd")"
mkdir -p "$(dirname "$log")" 2>/dev/null
jq -c --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{
    time: $t, session_id, cwd, tool_name,
    summary: ((.tool_input // {}) | (.command // .file_path // .description // .url // .pattern // "")
              | tostring | .[0:300]),
    reason
  }' <<<"$input" >>"$log" 2>/dev/null
exit 0
