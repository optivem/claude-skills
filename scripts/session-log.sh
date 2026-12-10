#!/usr/bin/env bash
# Session signal logger (optivem/claude-skills#640, the base of #404's live warning and summary): a hook for several
# events that appends one JSON line per signal to a per-computer log, so a later step can say where a session lost time.
# Signals (kind):
#   fail        a failed Bash or PowerShell call that ran one of the plugin's own scripts (PostToolUseFailure)
#   retry       a Bash or PowerShell command run again after it failed in the same session (PostToolUse, PostToolUseFailure)
#   refused     a call the auto-mode classifier denied (PermissionDenied) or that failed as denied or blocked
#               (PostToolUseFailure: a hook's block, a rejected permission prompt)
#   correction  a user prompt that starts by correcting Claude ("no, ...", "wrong", "don't ...", "that's not ...")
#               (UserPromptSubmit)
#   heavy       a tool result of about OPTIVEM_HEAVY_TOKENS tokens or more (default 10000, 4 characters a token) (PostToolUse)
# Each line: time, session, kind, tool, summary (the command, path or prompt, 300 characters), tokens (heavy only), with
# home paths replaced by <user>/<path> and the plugin's path by <plugin>. Never prints, never blocks: always exits 0.
#
# Usage: session-log.sh < hook-input.json      (registered in hooks/hooks.json)
#        session-log.sh --log                   print the log path
#        session-log.sh --session <id>          print that session's lines
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/.." && pwd)"
log="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/optivem-session.log"

case "${1:-}" in
  -h|--help) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 0 ;;
  --log) echo "$log"; exit 0 ;;
  --session)
    [ -n "${2:-}" ] || { echo "session-log.sh: --session needs a session id" >&2; exit 2; }
    [ -f "$log" ] && jq -c --arg s "$2" 'select(.session == $s)' "$log" 2>/dev/null
    exit 0 ;;
  '') ;;
  *) echo "session-log.sh: unknown argument: $1" >&2; exit 2 ;;
esac
command -v jq >/dev/null 2>&1 || exit 0

input="$(cat)"
heavy="${OPTIVEM_HEAVY_TOKENS:-10000}"
[[ "$heavy" =~ ^[0-9]+$ ]] || heavy=10000
# One jq call reads what every branch needs: event, session, tool, command (or path, URL, prompt), result size, error.
IFS=$'\t' read -r event session tool size <<<"$(jq -r '[
    (.hook_event_name // ""), (.session_id // "none"), (.tool_name // ""),
    ((.tool_response // "") | if type == "string" then . else tojson end | length)
  ] | @tsv' <<<"$input" 2>/dev/null)"
[ -n "${event:-}" ] || exit 0
cmd="$(jq -r '(.tool_input // {}) | .command // empty' <<<"$input" 2>/dev/null)"
state="${TMPDIR:-/tmp}/optivem-session-$(printf '%s' "$session" | tr -c 'A-Za-z0-9_-' '_').failed"
key() { printf '%s' "$1" | cksum | cut -d' ' -f1; }

# Lower case, forward slashes, and a Git Bash /c/... path as c:/..., so every spelling of a path compares equal.
norm() { printf '%s' "$1" | tr 'A-Z\\' 'a-z/' | sed -E 's#(^|[^a-z0-9_.-])/([a-z])/#\1\2:/#g'; }
is_plugin_cmd() {
  local n names; n="$(norm "$1")"
  case "$n" in *"$(norm "$root")/"*) return 0 ;; esac
  printf '%s' "$n" | grep -Eq '/plugins/cache/[^/ ]+/optivem/' && return 0
  names="$(cd "$here" && ls -1 *.sh 2>/dev/null | sed 's/\.sh$//' | paste -sd'|' -)"
  [ -n "$names" ] && printf '%s' "$n" | grep -Eq "\\\$\{?s\}?/($names)\.sh"
}

emit() { # <kind> [<tokens>]
  mkdir -p "$(dirname "$log")" 2>/dev/null
  # The two paths go in as one JSON array: Git Bash would turn a bare /c/... or /tmp/... argument into a Windows path.
  local ctx; ctx="$(printf '%s\n%s' "$root" "$HOME" | jq -Rsc 'split("\n")')"
  jq -c --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg k "$1" --arg n "${2:-}" --argjson ctx "$ctx" '
    def esc: gsub("(?<c>[.^$*+?()\\[\\]{}|])"; "\\\(.c)");
    def spellings: gsub("\\\\"; "/") | [., sub("^(?<d>[A-Za-z]):"; "/\(.d)"), sub("^/(?<d>[A-Za-z])/"; "\(.d):/")]
      | unique | map(select(length > 1) | esc) | join("|");
    ($ctx[0] | spellings) as $root | ($ctx[1] | spellings) as $home
    | def clean: gsub("\\\\"; "/")
        | gsub("(?i)(" + $root + ")"; "<plugin>")
        | gsub("(?i)[^\\s\"'"'"'`]*/plugins/cache/[^/\\s]+/optivem/[^/\\s\"'"'"'`]+"; "<plugin>")
        | gsub("(?i)(" + $home + ")"; "<user>")
        | gsub("(?i)(/home|/users|[a-z]:/users|/[a-z]/users)/[^/\\s\"'"'"'`]+"; "<user>")
        | gsub("<user>/[^\\s\"'"'"'`]*"; "<user>/<path>");
    (.tool_input // {}) as $in
    | ($in.command // $in.file_path // $in.path // $in.url // $in.pattern // $in.description // .prompt // "") as $s
    | {time: $t, session: (.session_id // "none"), kind: $k, tool: (.tool_name // null),
       summary: ($s | tostring | gsub("\r"; "") | .[0:300] | clean)}
    + (if $n == "" then {} else {tokens: ($n | tonumber)} end)' <<<"$input" >>"$log" 2>/dev/null
}

case "$event" in
  UserPromptSubmit)
    jq -e '(.prompt // "") | test("^\\s*(no|nope|wrong|stop|undo|revert|not (that|this|quite|what)|that'"'"'?s (not|wrong)|don'"'"'?t|do not)\\b"; "i")' \
      <<<"$input" >/dev/null 2>&1 && emit correction ;;
  PermissionDenied) emit refused ;;
  PostToolUseFailure)
    err="$(jq -r '(.error // .tool_response.stderr // .tool_response // "") | if type == "string" then . else tojson end' <<<"$input" 2>/dev/null)"
    if printf '%s' "$err" | grep -Eiq "permission.*denied|denied by|blocked by|hook .*block|doesn't want to proceed|user rejected|was rejected|not allowed"; then
      emit refused
    elif [ -n "$cmd" ]; then
      k="$(key "$cmd")"
      if [ -f "$state" ] && grep -qx "$k" "$state"; then emit retry; else printf '%s\n' "$k" >>"$state" 2>/dev/null; fi
      is_plugin_cmd "$cmd" && emit fail
    fi ;;
  PostToolUse)
    if [ -n "$cmd" ] && [ -f "$state" ]; then
      k="$(key "$cmd")"
      # Logged once: a command that now passes is no longer a failed one.
      grep -qx "$k" "$state" && { emit retry; grep -vx "$k" "$state" >"$state.tmp" 2>/dev/null; mv -f "$state.tmp" "$state" 2>/dev/null; }
    fi
    [ "${size:-0}" -ge $((heavy * 4)) ] 2>/dev/null && emit heavy "$((size / 4))" ;;
esac
exit 0
