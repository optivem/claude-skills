#!/usr/bin/env bash
# Notification hook (optivem/claude-skills#691): Claude Code fires it when a session needs the user (a permission
# prompt, an idle session waiting for input). Reads the hook's JSON on stdin, appends one line to
# ~/.claude/optivem-notifications.log (time, directory, message) and says so in a systemMessage, so an unattended run
# that is stuck on a question is visible; the phone alert itself comes from remote control (the remoteControl setting)
# and the Claude app. No model call; never blocks and always exits 0.
set -uo pipefail
input="$(cat 2>/dev/null || true)"
msg="$(jq -r '.message // empty' <<<"$input" 2>/dev/null | tr -d '\r' | head -n1)"
[ -n "$msg" ] || msg="Claude needs your input"
mkdir -p "$HOME/.claude" 2>/dev/null
printf '%s\t%s\t%s\n' "$(date +%Y-%m-%dT%H:%M:%S%z)" "$(pwd)" "$msg" >>"$HOME/.claude/optivem-notifications.log" 2>/dev/null || true
jq -cn --arg m "optivem: a run needs input: $msg" '{systemMessage: $m}'
exit 0
