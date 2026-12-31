#!/usr/bin/env bash
# The context size of the subagent that calls this, against the worker's limit (optivem/claude-skills#1022): a
# worker runs it before each ticket and after each gate, and hands over past the limit (agents/implementer.md).
# Usage: context-size.sh <marker>
#   <marker>: a word the calling agent makes up for this one call and types literally into the command (never a shell
#     variable, since the transcript holds the command as typed), e.g. ctx-1022-k3v9qa. Every subagent of a session has
#     the same CLAUDE_CODE_SESSION_ID, and the running call is already in the caller's own transcript, so the marker is
#     what tells that transcript apart. 8 or more of A-Z a-z 0-9 _ -.
# Reads `agent-<id>.jsonl` under $OPTIVEM_TRANSCRIPTS, else ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects (as
# token-budget.sh does), of the session $CLAUDE_CODE_SESSION_ID when it is set.
# Context size = input + cache read + cache creation tokens of the transcript's last request.
# The limit, 200000 tokens, is the decision of optivem/claude-skills#1022.
# Prints one `context: ...` line. Exit codes: 0 within the limit, 1 past it, 2 bad arguments,
# 3 unknown (the size could not be read; never taken as within the limit).
set -uo pipefail
limit=200000
[ $# -eq 1 ] && [[ "$1" =~ ^[A-Za-z0-9_-]{8,}$ ]] || { sed -n '4,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
marker="$1"
unknown() { echo "context: unknown: $1"; exit 3; }
command -v jq >/dev/null 2>&1 || unknown "jq is needed to read the transcript"
logs="${OPTIVEM_TRANSCRIPTS:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects}"
session="${CLAUDE_CODE_SESSION_ID:-}"
[[ "$session" =~ ^[A-Za-z0-9_-]*$ ]] || unknown "'$session' is not a session id"
shopt -s nullglob
files=("$logs"/*/${session:-*}/subagents/agent-*.jsonl)
[ ${#files[@]} -gt 0 ] || unknown "no subagent transcript under $logs"
# The caller's transcript: the one where an agent's own tool call names this script with the marker. A marker read in a
# file or a brief is not such a call.
own=()
while IFS= read -r f; do
  hit="$(grep -F -- "$marker" "$f" | jq -rR --arg m "$marker" 'fromjson? | objects | select(.type == "assistant")
    | .message.content[]? | objects | select(.type == "tool_use") | .input.command? // empty
    | select(contains("context-size.sh") and contains($m)) | "hit"')" || unknown "could not read $f"
  [ -z "$hit" ] || own+=("$f")
done < <(grep -lF -- "$marker" "${files[@]}")
[ ${#own[@]} -gt 0 ] || unknown "no subagent transcript has this call (was the marker typed literally?)"
[ ${#own[@]} -eq 1 ] || unknown "${#own[@]} transcripts have a call with this marker; use a new one"
size="$({ grep -F '"usage"' "${own[0]}" || [ $? -eq 1 ]; } | jq -nR 'reduce (inputs | fromjson? | objects
    | select(.type == "assistant" and .message.usage? != null and .message.model != "<synthetic>") | .message.usage) as $u
    (null; ($u.input_tokens // 0) + ($u.cache_read_input_tokens // 0) + ($u.cache_creation_input_tokens // 0))
  | . // empty' | tr -d '\r')" || unknown "could not read ${own[0]}"
[[ "$size" =~ ^[1-9][0-9]*$ ]] || unknown "no request with a token count in ${own[0]}"
if [ "$size" -gt "$limit" ]; then echo "context: $size tokens, past the $limit limit: hand over"; exit 1; fi
echo "context: $size tokens, within the $limit limit"
