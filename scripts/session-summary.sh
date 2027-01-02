#!/usr/bin/env bash
# Periodic summary of the session log (optivem/claude-skills#642): groups the signals session-log.sh wrote to
# ~/.claude/optivem-session.log since the last summary and proposes one improvement ticket per signal that recurs, for a
# skill to file on the user's yes, or on its own under "improvementFiling": "auto" ("off": nothing is proposed).
# One signal, one proposal (optivem/claude-skills#1171): fail by plugin script; retry, refused and heavy by tool;
# correction as one group. The body gives the split per skill and per command: a plugin script, or the command's bare
# first word after any leading `cd` when it is a program on this computer (git, npm), else `other`. A fail group is
# proposed from one signal, the others from --min signals (default 5); the --max heaviest (default 10) are proposed and
# `leftOut` says how many more there were. A fail counts only when it names a script in this folder and has the script's
# own error line, as session-log.sh logged it (optivem/claude-skills#913). A proposal carries only the kind, tool,
# script, program or skill name, counts, dates and those cleaned error lines (an issue ref in them becomes <issue>),
# never a prompt, path or command line, so nothing private reaches the public tracker.
#
# Usage: session-summary.sh [--since <days>] [--min <n>] [--max <n>]  the proposals as JSON: {filing, from, entries,
#                                                        leftOut, proposals: [{kind, what, count, sessions, first, last,
#                                                        title, body}]}
#        session-summary.sh --count                       print "<entries> <proposals>" (0 0 without a log)
#        session-summary.sh --due [<days>]                print "yes" when no summary was marked done in <days>
#                                                        (default 7) and the log has new entries, else "no"
#        session-summary.sh --done                        mark a summary as done now (after filing or declining)
# The window is the entries since the last --done (all entries before the first); --since <days> overrides it.
# A damaged line (not a JSON object) is skipped: their count and line numbers go to stderr, never their content.
# Reads the log only; never files, sends or deletes anything.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
log="$dir/optivem-session.log"
mark="$dir/optivem-session-summary.last"
mode=report since="" min=5 max=10 days=7
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 0 ;;
    --since) [[ "${2:-}" =~ ^[0-9]+$ ]] || { echo "session-summary.sh: --since needs a number of days" >&2; exit 2; }
      since="$2"; shift 2 ;;
    --min) [[ "${2:-}" =~ ^[1-9][0-9]*$ ]] || { echo "session-summary.sh: --min needs a positive number" >&2; exit 2; }
      min="$2"; shift 2 ;;
    --max) [[ "${2:-}" =~ ^[1-9][0-9]*$ ]] || { echo "session-summary.sh: --max needs a positive number" >&2; exit 2; }
      max="$2"; shift 2 ;;
    --count) mode=count; shift ;;
    --due) mode=due; shift; if [[ "${1:-}" =~ ^[0-9]+$ ]]; then days="$1"; shift; fi ;;
    --done) mode=done; shift ;;
    *) echo "session-summary.sh: unknown argument: $1" >&2; exit 2 ;;
  esac
done
command -v jq >/dev/null 2>&1 || { echo "session-summary.sh: jq is needed" >&2; exit 1; }

now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
ago() { date -u -d "@$(( $(date -u +%s) - $1 * 86400 ))" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null \
  || date -u -r "$(( $(date -u +%s) - $1 * 86400 ))" +%Y-%m-%dT%H:%M:%SZ; }
last="$([ -f "$mark" ] && tr -d '\r\n' <"$mark")"
if [ -n "$since" ]; then from="$(ago "$since")"; else from="${last:-}"; fi

# The log's entries as {entries, bad}: one JSON object a line, and the numbers of the damaged lines, which are skipped
# and never printed (they may hold a private command; optivem/claude-skills#1066). A failed read shows jq's message.
read_log() {
  local data bad
  data="$(jq -cRn '[inputs | select(test("\\S")) | {n: input_line_number, o: (try fromjson catch null)}]
    | {entries: [.[].o | objects], bad: [.[] | select(.o | type != "object") | .n]}' "$log")" \
    || { echo "session-summary.sh: could not read $log" >&2; return 1; }
  bad="$(jq -r '.bad | select(length > 0) | "\(length) damaged line\(if length == 1 then "" else "s" end) (\(.[0:10] | map(tostring) | join(", "))\(if length > 10 then ", ..." else "" end))"' <<<"$data" | tr -d '\r')"
  [ -z "$bad" ] || echo "session-summary.sh: skipped $bad in $log" >&2
  printf '%s\n' "$data"
}

case "$mode" in
  done) mkdir -p "$dir" 2>/dev/null; echo "$now" >"$mark"; exit 0 ;;
  due)
    new=0
    if [ -s "$log" ]; then
      data="$(read_log)" || exit 1
      new="$(jq -r --arg f "${last:-}" '.entries | map(select((.time // "") > $f)) | length' <<<"$data" | tr -d '\r')"
    fi
    if [ "${new:-0}" -gt 0 ] && { [ -z "$last" ] || [[ "$last" < "$(ago "$days")" ]]; }; then echo yes; else echo no; fi
    exit 0 ;;
esac

filing="$(bash "$here/config.sh" --get improvementFiling . 2>/dev/null | tr -d '\r')"
case "$filing" in ask|auto|off) ;; *) filing=ask ;; esac

names="$(cd "$here" && ls -1 *.sh | paste -sd'|' -)"

# The command a signal is about, shared by both passes below.
what_defs='
  # The scripts a summary names (<plugin>/scripts/x.sh, $S/x.sh).
  def named: (.summary // "") | [capture("(<plugin>/scripts/|\\$\\{?S\\}?/|scripts/)(?<n>[A-Za-z0-9_-]+\\.sh)"; "g").n];
  # The first word of a command, after any leading `cd ... &&`, when it is a bare name (never a path or a file name).
  def word: if (.tool // "") | test("^(Bash|PowerShell)$") then
      (.summary // "") | sub("^\\s*(cd\\s[^;&|\\n]*(&&|;|\\n)\\s*)+"; "") | sub("^\\s*([A-Z_]+=[^ ]*\\s+)*"; "") | split(" ")[0] // ""
      | if test("^[A-Za-z][A-Za-z0-9_-]*$") then . else null end
    else null end;
'

summary='
  def mine: ($names | split("|")) as $mine | map(select(. as $n | $mine | index($n)));
  # A fail: the first script that is in the plugin folder, the logged one first. Else: a plugin script the summary names,
  # else the first word of the command when it is a program.
  def what: if .kind == "fail" then [(.script // empty) + ".sh", named[]] | mine | first
    else (named | mine | first) // (word as $w | if $w != null and any($programs[]; . == $w) then $w else null end) end;
  # "a 3, b 1" of the values, the most first, at most 10 named.
  def split_of: group_by(.) | map({n: .[0], c: length}) | sort_by([-.c, .n]) as $g
    | ($g[0:10] | map("\(.n) \(.c)")) + (if ($g | length) > 10 then ["\($g[10:] | map(.c) | add) more in \($g | length - 10) others"] else [] end)
    | join(", ");
  def splits: "\n\nBy skill: \(.skills | split_of)." + (if any(.commands[]; . != "other") then "\n\nBy command: \(.commands | split_of)." else "" end);
  def title: if .kind == "fail" then "Plugin script \(.what) failed \(.count) times in \(.sessions) session\(if .sessions == 1 then "" else "s" end)"
    elif .kind == "retry" then "\(.tool) calls were run again after failing \(.count) times"
    elif .kind == "refused" then "\(.tool) calls were refused \(.count) times"
    elif .kind == "heavy" then "Token-heavy \(.tool) results (\(.count) times)"
    else "The user corrected Claude \(.count) times in \(.sessions) session\(if .sessions == 1 then "" else "s" end)" end;
  def done_when: if .kind == "fail" then "\(.what) no longer fails in these calls, or fails with a message that says what to do; a test covers it."
    elif .kind == "retry" then "The most frequent of these \(.tool) calls pass on the first try: the step that runs them gives the right arguments, or the error says how to fix the call."
    elif .kind == "refused" then "The steps that run the most frequent of these \(.tool) calls are no longer refused: an allow rule, or a command that needs none."
    elif .kind == "heavy" then "The most frequent of these \(.tool) results stay under the heavy threshold: a filter, a summary or a log file instead of the full output."
    else "The skill steps the user corrected are found (the session log, `session-log.sh --session <id>`) and fixed." end;
  [ .[] | select(type == "object" and (.kind // "") != "" and (.time // "") > $from) ] as $e
  | ($e | map(. + {cmd: (if .kind == "correction" then null else what end),
                   tool: (if .kind == "correction" then null else .tool end)})
     | map(select(.kind != "fail" or (.cmd != null and (.error // "") != "")))
     | group_by(if .kind == "fail" then [.kind, .cmd] else [.kind, .tool] end)
     | map({kind: .[0].kind, tool: .[0].tool, what: (if .[0].kind == "fail" then .[0].cmd else null end), count: length,
            skills: map(.skill // "no skill"), commands: map(if .kind == "fail" or .kind == "correction" then "other" else .cmd // "other" end),
            errors: (if .[0].kind == "fail" then sort_by(.time) | map(.error | gsub("[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[0-9]+"; "<issue>")) | unique | .[0:3] else [] end),
            sessions: (map(.session) | unique | length), first: (map(.time) | min), last: (map(.time) | max)})
     | map(select(.count >= (if .kind == "fail" then 1 else $min end)))
     | sort_by([-.count, -.sessions, .kind, .tool, .what])
     | map(. + {title: title}
         | . + {body: "## Why\n\nThe session log (`session-summary.sh`, optivem/claude-skills#642) recorded \(.count) `\(.kind)` signals\(if .what then " for `" + .what + "`" else "" end)\(if .tool then " (" + .tool + ")" else "" end) in \(.sessions) session\(if .sessions == 1 then "" else "s" end), \(.first[0:10]) to \(.last[0:10]).\(splits)\(if .errors != [] then "\n\nThe script\u0027s own error:\n\n" + (.errors | map("    " + .) | join("\n")) else "" end)\n\n## Done when\n\n- \(done_when)\n"}
         | del(.skills, .commands))) as $p
  | (if $filing == "off" then [] else $p end) as $p
  | {filing: $filing, from: (if $from == "" then null else $from end), entries: ($e | length),
     leftOut: ([($p | length) - $max, 0] | max), proposals: $p[0:$max]}'

data='{"entries":[]}'
[ ! -s "$log" ] || data="$(read_log)" || exit 1
# The commands' first words that are programs on this computer: a shell word (do, set) or a line of a script is none.
words="$(jq -r "$what_defs"'.entries[] | select(type == "object") | word // empty' <<<"$data" | tr -d '\r' | sort -u)" \
  || { echo "session-summary.sh: could not summarize $log" >&2; exit 1; }
programs="$(for w in $words; do [ "$(type -t "$w")" != file ] || echo "$w"; done | paste -sd' ' -)"
result="$(jq --arg from "${from:-}" --arg filing "$filing" --argjson min "$min" --argjson max "$max" --arg names "$names" \
  --arg programs "$programs" '($programs | split(" ")) as $programs | '"$what_defs"".entries | $summary" <<<"$data")" \
  || { echo "session-summary.sh: could not summarize $log" >&2; exit 1; }
if [ "$mode" = count ]; then jq -r '"\(.entries) \(.proposals | length)"' <<<"$result"; else printf '%s\n' "$result"; fi
exit 0
