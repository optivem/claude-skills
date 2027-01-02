#!/usr/bin/env bash
# PostToolUseFailure hook: logs a failed Bash or PowerShell call that ran one of the plugin's own scripts (the command
# names the plugin's install path, a plugin cache path, or "$S/<script>.sh" for a script in this folder), so a skill can
# offer to file it in the improvementRepo (optivem/claude-skills#275). Any other failure (the user's build, Claude's own
# ad-hoc commands) is ignored, and so is a call whose failing part is not a plugin script (optivem/claude-skills#528):
# its output has no error line of the plugin's own ("optivem: ..." or "<script>.sh: ..."; e.g. a `diff` or `git` that
# failed in the same command), it exited 2 (a usage error: Claude gave a script bad arguments), or GitHub answered 404
# or 422 (a wrong owner, repo or number Claude passed) or 5xx (GitHub is down). A gate run's `quiet-run: exit` line, a
# test's `<name>: N passed, M failed` summary and a claim refused because the ticket is taken are not error lines
# (optivem/claude-skills#750, optivem/claude-skills#912). Appends one JSON line to ~/.claude/optivem-errors.log (one log
# per computer): time, plugin version, skill (from a skills/<group>/<name>/ path in the command, else null), script (the
# one the error line names; else the command's only plugin script; else null, never a guess; optivem/claude-skills#1064),
# command, exit code, error (the script's own last error line) and the last 20 lines of the output, with home paths replaced by <user> and the plugin's path by <plugin>. Nothing is
# logged when the improvementFiling setting is "off". Always exits 0.
#
# Usage: record-error.sh < hook-input.json   (registered in hooks/hooks.json)
#        record-error.sh --entry < hook-input.json   print the entry this call would log (nothing when it is not a
#                                             plugin error), whatever improvementFiling says; session-log.sh reads it
#        record-error.sh --log                print the log path
#        record-error.sh --count              print "<entries> <groups>" (0 0 when there is no log; exit 1 when unreadable)
#        record-error.sh --report             the entries grouped by error, as a JSON array (count, skill, script,
#                                             exit, error, version, first, last, command, stderr), most frequent first (exit 1 when unreadable)
#        record-error.sh --clear              empty the log (after filing)
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/.." && pwd)"
log="$HOME/.claude/optivem-errors.log"

case "${1:-}" in
  -h|--help) sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 0 ;;
  --log) echo "$log"; exit 0 ;;
  --clear) [ -f "$log" ] && : > "$log"; exit 0 ;;
esac
entry=false
command -v jq >/dev/null 2>&1 || { [ -z "${1:-}" ] && exit 0; echo "record-error.sh: jq is needed" >&2; exit 1; }

# Groups the log's lines: same skill, script, exit code and first error line.
report='[ .[] | select(type == "object") ] | group_by([.skill, .script, .exit, .error])
  | map({count: length, skill: .[0].skill, script: .[0].script, exit: .[0].exit, error: .[0].error,
         version: .[-1].version, first: .[0].time, last: .[-1].time, command: .[-1].command, stderr: .[-1].stderr})
  | sort_by(-.count)'
unreadable() { echo "record-error.sh: cannot read $log (see above): fix it, or empty it with --clear" >&2; exit 1; }
case "${1:-}" in
  --count)
    if [ -s "$log" ]; then
      jq -rs "$report | \"\\(map(.count) | add // 0) \\(length)\"" "$log" || unreadable
    else echo "0 0"; fi
    exit 0 ;;
  --report)
    if [ -s "$log" ]; then jq -s "$report" "$log" || unreadable; else echo "[]"; fi
    exit 0 ;;
  --entry) entry=true ;;
  '') ;;
  *) echo "record-error.sh: unknown argument: $1" >&2; exit 2 ;;
esac

input="$(cat)"
cmd="$(jq -r '(.tool_input // {}) | .command // empty' <<<"$input" 2>/dev/null)"
[ -n "$cmd" ] || exit 0

# Lower case, forward slashes, and a Git Bash /c/... path as c:/..., so every spelling of a path compares equal.
norm() { printf '%s' "$1" | tr 'A-Z\\' 'a-z/' | sed -E 's#(^|[^a-z0-9_.-])/([a-z])/#\1\2:/#g'; }
ncmd="$(norm "$cmd")"
nroot="$(norm "$root")"
names="$(cd "$here" && ls -1 *.sh 2>/dev/null | sed 's/\.sh$//' | paste -sd'|' -)"
# Whether a (normalized) command text runs one of the plugin's scripts.
is_plugin() {
  case "$1" in *"$nroot/"*) return 0 ;; esac
  printf '%s' "$1" | grep -Eq '/plugins/cache/[^/ ]+/optivem/' && return 0
  [ -n "$names" ] && printf '%s' "$1" | grep -Eq "\\\$\{?s\}?/($names)\.sh" && return 0
  return 1
}
plugin=false
is_plugin "$ncmd" && plugin=true
[ "$plugin" = true ] || exit 0

# The failing part must be a plugin script: its own error line in the output, no usage error, no wrong ref.
err="$(jq -r '(.error // .tool_response.stderr // .tool_response // "") | if type == "string" then . else tojson end' \
  <<<"$input" 2>/dev/null | tr -d '\r')"
own="^[[:space:]]*(optivem|${names:-optivem})(\.sh)?: "
# Lines that look like a plugin script's error but are not one (the same pattern works in grep -E and jq):
# quiet-run.sh's `quiet-run: exit <rc>; full log: ...`, printed whatever the wrapped command did
# (optivem/claude-skills#750); a test's own summary; and issue.sh claim refusing a taken ticket (#912).
noise='^[[:space:]]*(quiet-run: exit [0-9]+; full log:|[A-Za-z0-9_.-]+: [0-9]+ passed, [0-9]+ failed[[:space:]]*$|optivem: [^ ]+#[0-9]+ is taken: .*; skip it[[:space:]]*$)'
err="$(printf '%s\n' "$err" | grep -Ev "$noise")"
printf '%s\n' "$err" | grep -Eq "$own" || exit 0
# In a compound command the error belongs to the call that printed it: when the last call of the command is not a
# plugin script and the last output line is not a plugin error line, a later call (gh, git, ...) is what failed.
last_seg="$(printf '%s' "$ncmd" | sed -E 's/&&|\|\||;/\n/g' | grep -Ev '^[[:space:]]*$' | tail -n 1)"
last_out="$(printf '%s\n' "$err" | grep -Ev '^[[:space:]]*$' | grep -Eiv 'exit code:? *[0-9]+[[:space:]]*$' | tail -n 1)"
if ! is_plugin "$last_seg" && ! printf '%s\n' "$last_out" | grep -Eq "$own"; then exit 0; fi
printf '%s\n' "$err" | grep -Eiq 'exit code:? *2[[:space:]]*$' && exit 0
printf '%s\n' "$err" | grep -Eq '\((HTTP )?(404|422)\)|HTTP (404|422)|Not Found|Could not resolve to an? (issue|Issue)' && exit 0
printf '%s\n' "$err" | grep -Eq '\(HTTP 5[0-9]{2}\)|HTTP 5[0-9]{2}:|No server is currently available' && exit 0

cwd="$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null)"
[ -d "${cwd:-}" ] || cwd=.
if "$entry"; then log=/dev/stdout
else
  [ "$(bash "$here/config.sh" --get improvementFiling "$cwd" 2>/dev/null)" = off ] && exit 0
  mkdir -p "$(dirname "$log")" 2>/dev/null
fi

version="$(jq -r '.version // empty' "$root/.claude-plugin/plugin.json" 2>/dev/null)"
# For an error line that names no script: the command's only plugin script, called through $S or a plugin path. A
# script of the user's own repo does not count, and with two or more, which one failed is not known.
called="$(printf '%s' "${ncmd//"$nroot"/@plugin@}" | grep -oE "[^][[:space:]\"';=|&()<>\`]*/($names)\.sh" \
  | grep -E '^\$(s|\{s\})/|@plugin@/|/plugins/cache/[^/]+/optivem/' | sed -E 's#.*/##; s/\.sh$//' | sort -u)"
case "$called" in *$'\n'*) called="" ;; esac
# The two paths go in as one JSON array: Git Bash would turn a bare /c/... or /tmp/... argument into a Windows path.
ctx="$(printf '%s\n%s' "$root" "$HOME" | jq -Rsc 'split("\n")')"
jq -c --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg v "$version" --argjson ctx "$ctx" --arg own "$own" --arg noise "$noise" --arg names "$names" --arg called "$called" '
  # Backslashes become slashes; the plugin path (this copy, or any copy in the plugin cache) becomes <plugin> and a
  # home path <user>; what follows <user> (a clone, a file) becomes <path>, so no private repo or file name is kept.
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
  ((.tool_input.command // "") | tostring) as $cmd
  | ((.error // .tool_response.stderr // .tool_response // "") | if type == "string" then . else tojson end) as $err
  | ($err | split("\n") | map(select(test("\\S"))) | .[-20:] | join("\n") | clean) as $tail
  | ([$err | gsub("\r"; "") | split("\n")[] | select(test($own) and (test($noise) | not))] | last) as $own_line
  | {
      time: $t,
      version: $v,
      skill: ($cmd | gsub("\\\\"; "/") | capture("(^|/)skills/[^/]+/(?<s>[a-z0-9-]+)/").s // null),
      script: ((($own_line // "") | capture("^\\s*(optivem: )?(?<s>" + $names + ")(\\.sh)?: ").s)
        // (if $called == "" or (($own_line // "") | test("^\\s*(optivem: )?[A-Za-z0-9_.-]+\\.sh: ")) then null else $called end)),
      command: ($cmd | .[0:500] | clean),
      exit: ($err | capture("(?i)exit code:? *(?<n>[0-9]+)").n | tonumber? // null),
      error: ($own_line // "" | clean),
      stderr: $tail
    }' <<<"$input" >>"$log"
exit 0
