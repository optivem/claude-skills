#!/usr/bin/env bash
# Session signal logger (optivem/claude-skills#640, the base of #404's live warning and summary): a hook for several
# events that appends one JSON line per signal to a per-computer log, so a later step can say where a session lost time.
# Signals (kind):
#   fail        a failed Bash or PowerShell call that ran one of the plugin's own scripts (PostToolUseFailure)
#   retry       a Bash or PowerShell command run again after it failed in the same session (PostToolUse, PostToolUseFailure)
#   refused     a call the auto-mode classifier denied (PermissionDenied) or that failed as denied or blocked
#               (PostToolUseFailure: a hook's block, a rejected permission prompt)
#               A guard that blocks a call (guard-shell, guard-branch, guard-agent, guard-memory) logs it itself with
#               `session-log.sh --refused < hook-input.json`: a PreToolUse block may never reach PostToolUseFailure
#               (optivem/claude-skills#653).
#   correction  a user prompt that starts by correcting Claude ("no, ...", "wrong", "don't ...", "that's not ...")
#               (UserPromptSubmit)
#   heavy       a tool result of about OPTIVEM_HEAVY_TOKENS tokens or more (default 10000, 4 characters a token) (PostToolUse)
# Each line: time, session, kind, tool, summary (the command, path or prompt, 300 characters), tokens (heavy only), with
# home paths replaced by <user>/<path> and the plugin's path by <plugin>. Never blocks: always exits 0.
# A fail that record-error.sh counts as a plugin error also has `script` and `error` (the script's own error line,
# cleaned); a heavy line has `skill`, the plugin skill running then (the last /optivem:<skill> prompt or Skill call;
# another slash command clears it), when there is one (optivem/claude-skills#913).
# A serious error is shown to the user during the session (optivem/claude-skills#641): a fail that record-error.sh counts
# as a plugin error (the same rule, optivem/claude-skills#933: not a usage error, a GitHub 404/422/5xx, a test summary or
# a refused claim of a taken ticket) prints
# {"systemMessage": "optivem: plugin script <script>.sh failed: <its error line>"} (paths cleaned). Nothing else prints.
#
# Usage: session-log.sh < hook-input.json      (registered in hooks/hooks.json)
#        session-log.sh --refused < hook-input.json   log the call as refused (used by the guards)
#        session-log.sh --log                   print the log path
#        session-log.sh --session <id>          print that session's lines
log="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/optivem-session.log"

case "${1:-}" in
  -h|--help) sed -n '2,27p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 0 ;;
  --log) echo "$log"; exit 0 ;;
  --session)
    [ -n "${2:-}" ] || { echo "session-log.sh: --session needs a session id" >&2; exit 2; }
    [ -f "$log" ] && jq -Rc --arg s "$2" 'fromjson? | objects | select(.session == $s)' "$log"
    exit 0 ;;
  --refused) refused_mode=1 ;;
  '') ;;
  *) echo "session-log.sh: unknown argument: $1" >&2; exit 2 ;;
esac
command -v jq >/dev/null 2>&1 || exit 0

heavy="${OPTIVEM_HEAVY_TOKENS:-10000}"
[[ "$heavy" =~ ^[0-9]+$ ]] || heavy=10000
# One jq call reads what every branch needs: event, session, tool, command (or path, URL, prompt), result size, error.
# It also passes the input on (optivem/claude-skills#1140); anything unusual takes slow=1: one jq call per read.
event="" session="" tool="" size="" cmd="" slow=1 input=""
eval "$(jq -r -Rs 'def nonul: split("\u0000") | join("");  # $(...) drops a NUL; @sh would turn it into the text \0
  nonul as $raw
  | try ($raw | fromjson | . as $j
      | [(.hook_event_name // ""), (.session_id // "none"), (.tool_name // ""), ((.tool_input // {}) | .command // "")]
      | if all(.[]; type == "string") then map(nonul) else error("not a string") end
      | . as $f | ($j | (.tool_response // "") | if type == "string" then . else tojson end | length) as $size
      | "slow=0 event=\($f[0] | @sh) session=\($f[1] | @sh) tool=\($f[2] | @sh) size=\($size) cmd=\($f[3] | @sh) input=\($raw | @sh)")
    catch "slow=1 input=\($raw | @sh)"' 2>/dev/null)"  # every value is quoted by jq's @sh
if [ "$slow" = 1 ]; then
  IFS=$'\t' read -r event session tool size <<<"$(jq -r '[
      (.hook_event_name // ""), (.session_id // "none"), (.tool_name // ""),
      ((.tool_response // "") | if type == "string" then . else tojson end | length)
    ] | @tsv' <<<"$input" 2>/dev/null)"
  cmd="$(jq -r '(.tool_input // {}) | .command // empty' <<<"$input" 2>/dev/null)"
fi
[ -n "${event:-}" ] || [ -n "${refused_mode:-}" ] || exit 0
while [[ "$cmd" == *$'\n' || "$cmd" == *$'\r' ]]; do cmd="${cmd%?}"; done
safe="${session//[^A-Za-z0-9_-]/_}"
state="${TMPDIR:-/tmp}/optivem-session-$safe.failed"
# The usual call ends here: a result under the limit, no Skill call, and no failed command to compare with.
if [ -z "${refused_mode:-}" ] && [ "$event" = PostToolUse ] && [ "$tool" != Skill ] \
   && ! [ "${size:-0}" -ge $((heavy * 4)) ] 2>/dev/null && { [ -z "$cmd" ] || [ ! -f "$state" ]; }; then
  exit 0
fi
here="${BASH_SOURCE[0]}"; case "$here" in */*) here="${here%/*}" ;; *) here=. ;; esac
here="$(cd "$here" && pwd)"
root="$(cd "$here/.." && pwd)"
key() { printf '%s' "$1" | cksum | cut -d' ' -f1; }
skillfile="${state%.failed}.skill"
# Remember which plugin skill runs: <name> is "/optivem:implement ..." or a Skill call's "optivem:implement".
note_skill() {
  local n="${1#/}"; n="${n%%[[:space:]]*}"
  [[ "$n" =~ ^optivem:[a-z0-9-]+$ ]] || return 1
  n="${n#optivem:}"
  compgen -G "$root/skills/*/$n/SKILL.md" >/dev/null || return 1
  printf '%s\n' "$n" >"$skillfile" 2>/dev/null
}

# Lower case, forward slashes, and a Git Bash /c/... path as c:/..., so every spelling of a path compares equal.
norm() { printf '%s' "$1" | tr 'A-Z\\' 'a-z/' | sed -E 's#(^|[^a-z0-9_.-])/([a-z])/#\1\2:/#g'; }
is_plugin_cmd() {
  local n names; n="$(norm "$1")"
  case "$n" in *"$(norm "$root")/"*) return 0 ;; esac
  printf '%s' "$n" | grep -Eq '/plugins/cache/[^/ ]+/optivem/' && return 0
  names="$(cd "$here" && ls -1 *.sh 2>/dev/null | sed 's/\.sh$//' | paste -sd'|' -)"
  [ -n "$names" ] && printf '%s' "$n" | grep -Eq "\\\$\{?s\}?/($names)\.sh"
}

# The two paths go in as one JSON array: Git Bash would turn a bare /c/... or /tmp/... argument into a Windows path.
ctx() { printf '%s\n%s' "$root" "$HOME" | jq -Rsc 'split("\n")'; }
# jq definitions shared by the log line and the live warning: clean turns home paths and the plugin path into
# <user>/<path> and <plugin>.
cleandefs='
    def esc: gsub("(?<c>[.^$*+?()\\[\\]{}|])"; "\\\(.c)");
    def spellings: gsub("\\\\"; "/") | [., sub("^(?<d>[A-Za-z]):"; "/\(.d)"), sub("^/(?<d>[A-Za-z])/"; "\(.d):/")]
      | unique | map(select(length > 1) | esc) | join("|");
    ($ctx[0] | spellings) as $root | ($ctx[1] | spellings) as $home
    | def clean: gsub("\\\\"; "/")
        | gsub("(?i)(" + $root + ")"; "<plugin>")
        | gsub("(?i)[^\\s\"'"'"'`]*/plugins/cache/[^/\\s]+/optivem/[^/\\s\"'"'"'`]+"; "<plugin>")
        | gsub("(?i)(" + $home + ")"; "<user>")
        | gsub("(?i)(/home|/users|[a-z]:/users|/[a-z]/users)/[^/\\s\"'"'"'`]+"; "<user>")
        | gsub("<user>/[^\\s\"'"'"'`]*"; "<user>/<path>");'

emit() { # <kind> [<tokens> [<more fields as a JSON object>]]
  [ -d "${log%/*}" ] || mkdir -p "$(dirname "$log")" 2>/dev/null
  local more="${3:-}"; [ -n "$more" ] || more='{}'
  local line
  line="$(jq -c --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg k "$1" --arg n "${2:-}" --argjson more "$more" --argjson ctx "$(ctx)" "$cleandefs"'
    (.tool_input // {}) as $in
    | ($in.command // $in.file_path // $in.path // $in.url // $in.pattern // $in.description // .prompt // "") as $s
    | {time: $t, session: (.session_id // "none"), kind: $k, tool: (.tool_name // null),
       summary: ($s | tostring | gsub("\r"; "") | .[0:300] | clean)}
    + (if $n == "" then {} else {tokens: ($n | tonumber)} end) + $more' <<<"$input" 2>/dev/null)"
  # Appended in one write, with no lock: a native jq.exe writing to the log itself does not keep append mode, so parallel
  # hooks overwrote each other (optivem/claude-skills#1066). bash's printf is one write only up to 1024 bytes, so a longer
  # line goes through cat, which costs one more process. LC_ALL=C: the length counts bytes.
  line="${line%$'\r'}"; [ -n "$line" ] || return 0
  local LC_ALL=C
  if [ "${#line}" -lt 1000 ]; then printf '%s\n' "$line" >>"$log" 2>/dev/null; else cat <<<"$line" >>"$log" 2>/dev/null; fi
}

warn() { # <record-error.sh --entry fields>: show a serious plugin script failure to the user now (optivem/claude-skills#641)
  # Nothing to show when record-error.sh counts no plugin error: one rule for both (optivem/claude-skills#933).
  jq -c '(.error // "" | sub("^\\s+"; "")) as $l | select($l != "")
    | ($l | capture("^(?<s>[A-Za-z0-9_-]+)\\.sh: ").s // null) as $s
    | {systemMessage: ("optivem: plugin script " + (if $s then $s + ".sh " else "" end) + "failed: " + ($l | .[0:300]))}' \
    <<<"$1" 2>/dev/null
}

[ -z "${refused_mode:-}" ] || { emit refused; exit 0; }

case "$event" in
  UserPromptSubmit)
    prompt="$(jq -r '.prompt // ""' <<<"$input" 2>/dev/null)"; prompt="${prompt%%$'\n'*}"; prompt="${prompt//$'\r'/}"
    # A slash command (never a /c/... path) starts another skill or none.
    if [[ "$prompt" =~ ^[[:space:]]*(/[A-Za-z][A-Za-z0-9:_-]*)([[:space:]]|$) ]]; then
      note_skill "${BASH_REMATCH[1]}" || rm -f "$skillfile" 2>/dev/null
    fi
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
      if is_plugin_cmd "$cmd"; then
        # The script and its own error line, decided and cleaned as the error log does.
        more="$(bash "$here/record-error.sh" --entry <<<"$input" 2>/dev/null \
          | jq -c '{script, error} | with_entries(select((.value // "") != ""))' 2>/dev/null)"
        emit fail "" "$more"; warn "$more"
      fi
    fi ;;
  PostToolUse)
    [ "$tool" != Skill ] || note_skill "$(jq -r '.tool_input.skill // ""' <<<"$input" 2>/dev/null | tr -d '\r')"
    if [ -n "$cmd" ] && [ -f "$state" ]; then
      k="$(key "$cmd")"
      # Logged once: a command that now passes is no longer a failed one.
      grep -qx "$k" "$state" && { emit retry; grep -vx "$k" "$state" >"$state.tmp" 2>/dev/null; mv -f "$state.tmp" "$state" 2>/dev/null; }
    fi
    if [ "${size:-0}" -ge $((heavy * 4)) ] 2>/dev/null; then
      more=""
      [ ! -s "$skillfile" ] || more="$(jq -Rc '{skill: rtrimstr("\r")}' "$skillfile" 2>/dev/null)"
      emit heavy "$((size / 4))" "$more"
    fi ;;
esac
exit 0
