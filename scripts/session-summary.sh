#!/usr/bin/env bash
# Periodic summary of the session log (optivem/claude-skills#642): groups the signals session-log.sh wrote to
# ~/.claude/optivem-session.log since the last summary and proposes one improvement ticket per group that recurs, for a
# skill to file on the user's yes, or on its own under "improvementFiling": "auto" ("off": nothing is proposed).
# Groups (kind and what): fail by plugin script; retry, refused and heavy by tool and the plugin script or the
# command's bare first word (git, npm); correction as one group. A fail group is proposed from one signal, the others from --min
# signals (default 2). A proposal carries only the kind, tool, script or command name, counts and dates, never a
# prompt, path or command line, so nothing private reaches the public tracker.
#
# Usage: session-summary.sh [--since <days>] [--min <n>]  the proposals as JSON: {filing, from, entries, proposals:
#                                                        [{kind, what, count, sessions, first, last, title, body}]}
#        session-summary.sh --count                       print "<entries> <proposals>" (0 0 without a log)
#        session-summary.sh --due [<days>]                print "yes" when no summary was marked done in <days>
#                                                        (default 7) and the log has new entries, else "no"
#        session-summary.sh --done                        mark a summary as done now (after filing or declining)
# The window is the entries since the last --done (all entries before the first); --since <days> overrides it.
# Reads the log only; never files, sends or deletes anything.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
log="$dir/optivem-session.log"
mark="$dir/optivem-session-summary.last"
mode=report since="" min=2 days=7
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 0 ;;
    --since) [[ "${2:-}" =~ ^[0-9]+$ ]] || { echo "session-summary.sh: --since needs a number of days" >&2; exit 2; }
      since="$2"; shift 2 ;;
    --min) [[ "${2:-}" =~ ^[1-9][0-9]*$ ]] || { echo "session-summary.sh: --min needs a positive number" >&2; exit 2; }
      min="$2"; shift 2 ;;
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

case "$mode" in
  done) mkdir -p "$dir" 2>/dev/null; echo "$now" >"$mark"; exit 0 ;;
  due)
    new=0
    [ -s "$log" ] && new="$(jq -rs --arg f "${last:-}" 'map(select(type == "object" and (.time // "") > $f)) | length' "$log" 2>/dev/null)"
    if [ "${new:-0}" -gt 0 ] && { [ -z "$last" ] || [[ "$last" < "$(ago "$days")" ]]; }; then echo yes; else echo no; fi
    exit 0 ;;
esac

filing="$(bash "$here/config.sh" --get improvementFiling . 2>/dev/null | tr -d '\r')"
case "$filing" in ask|auto|off) ;; *) filing=ask ;; esac

summary='
  # The plugin script a summary names (<plugin>/scripts/x.sh, $S/x.sh), else the first word of a command when it is a
  # bare name (git, npm; never a path or file name), else none.
  def what: (.summary // "") as $s
    | ([$s | capture("(<plugin>/scripts/|\\$\\{?S\\}?/|scripts/)(?<n>[A-Za-z0-9_-]+\\.sh)"; "g").n] | first)
      // (if (.tool // "") | test("^(Bash|PowerShell)$") then
            ($s | sub("^\\s*([A-Z_]+=[^ ]*\\s+)*"; "") | split(" ")[0]
             | if test("^[A-Za-z][A-Za-z0-9_-]*$") then . else null end)
          else null end);
  def title: if .kind == "fail" then "Plugin script \(.what) failed \(.count) times in \(.sessions) session\(if .sessions == 1 then "" else "s" end)"
    elif .kind == "retry" then "\(.what // .tool) was run again after failing \(.count) times"
    elif .kind == "refused" then "\(.what // .tool) calls were refused \(.count) times"
    elif .kind == "heavy" then "Token-heavy \(.tool) results\(if .what then " from " + .what else "" end) (\(.count) times)"
    else "The user corrected Claude \(.count) times in \(.sessions) session\(if .sessions == 1 then "" else "s" end)" end;
  def done_when: if .kind == "fail" then "\(.what) no longer fails in these calls, or fails with a message that says what to do; a test covers it."
    elif .kind == "retry" then "\(.what // .tool) passes on the first try: the step that runs it gives the right arguments, or its error says how to fix the call."
    elif .kind == "refused" then "The step that runs \(.what // .tool) is no longer refused: an allow rule, or a command that needs none."
    elif .kind == "heavy" then "\(.tool) results\(if .what then " from " + .what else "" end) stay under the heavy threshold: a filter, a summary or a log file instead of the full output."
    else "The skill steps the user corrected are found (the session log, `session-log.sh --session <id>`) and fixed." end;
  [ .[] | select(type == "object" and (.kind // "") != "" and (.time // "") > $from) ] as $e
  | ($e | map(. + {what: (if .kind == "correction" then null else what end),
                   tool: (if .kind == "correction" then null else .tool end)})
     | group_by([.kind, .tool, .what])
     | map({kind: .[0].kind, tool: .[0].tool, what: .[0].what, count: length,
            sessions: (map(.session) | unique | length), first: (map(.time) | min), last: (map(.time) | max)})
     | map(select(.kind != "fail" or .what != null))
     | map(select(.count >= (if .kind == "fail" then 1 else $min end)))
     | sort_by(-.count)
     | map(. + {title: title}
         | . + {body: "## Why\n\nThe session log (`session-summary.sh`, optivem/claude-skills#642) recorded \(.count) `\(.kind)` signals\(if .what then " for `" + .what + "`" else "" end)\(if .tool then " (" + .tool + ")" else "" end) in \(.sessions) session\(if .sessions == 1 then "" else "s" end), \(.first[0:10]) to \(.last[0:10]).\n\n## Done when\n\n- \(done_when)\n"})) as $p
  | {filing: $filing, from: (if $from == "" then null else $from end), entries: ($e | length),
     proposals: (if $filing == "off" then [] else $p end)}'

result="$(if [ -s "$log" ]; then jq -s --arg from "${from:-}" --arg filing "$filing" --argjson min "$min" "$summary" "$log" 2>/dev/null
  else jq -n --arg from "${from:-}" --arg filing "$filing" --argjson min "$min" "[] | $summary"; fi)" \
  || { echo "session-summary.sh: could not read $log" >&2; exit 1; }
if [ "$mode" = count ]; then jq -r '"\(.entries) \(.proposals | length)"' <<<"$result"; else printf '%s\n' "$result"; fi
exit 0
