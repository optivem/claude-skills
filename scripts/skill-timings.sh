#!/usr/bin/env bash
# Time and tokens per optivem skill, from Claude Code's own session logs (optivem/claude-skills#907). It costs no model
# tokens, only reads, only on this computer, and never prints a prompt, a message or a full command.
#
# Usage: skill-timings.sh [--days <N>] [--min-version <X.Y>]
#   --days <N>            only runs that began in the last N days (default 14)
#   --min-version <X.Y>   only runs of this optivem plugin version or newer (default: all versions)
#
# It prints three tables: the skills (the main sessions), the subagents by the skill that started them, and the 15
# commands with the most time in total. The definitions:
#   run             one invocation of a skill in a session. A reply with no skill tag counts to the last optivem skill of
#                   its session, a reply tagged with another plugin's skill to none, a reply before the first optivem
#                   skill to none. In the subagent table a run is one subagent; it belongs to the skill its session was
#                   in when it started.
#   model time      from a prompt or the last tool result to the end of the reply.
#   tool time       a tool is running and the model is not; tools running side by side count once. A permission prompt
#                   looks the same in the logs, so it is in here.
#   active minutes  model time + tool time. Left out: waiting for an AskUserQuestion answer, and the time between turns.
#   median, p90     the median (the mean of the middle two for an even count) and the nearest-rank 90th percentile.
#   requests        replies of the model; one logged as several lines, or copied into a forked session, counts once.
#   cost share      of the weighted tokens in the first two tables together (the weights are printed).
#   command         the first script a shell call runs (quiet-run.sh is looked through), else the program's name, else
#                   `(other)` (a loop, an assignment). Its time runs from the call to its result, whatever else the
#                   same call runs; background commands are not counted.
#   plugin version  from the skill's base directory in the log (.../optivem/<version>/skills/...). A skill that goes on
#                   without that line has the session's last known version. A run with an unknown version is left out
#                   with --min-version, and the output says how many.
# The log folder is $SKILL_TIMINGS_LOGS, else ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects. The files changed in the last
# N days are read side by side, one job per CPU, at most 8. Tests set SKILL_TIMINGS_NOW to an epoch second.
#
# Exit codes: 0 ok, 1 error (no log folder, no matching run, or a log file that could not be read: the report of the
# other files is still printed), 2 bad arguments. An unreadable line is only counted and reported.
set -uo pipefail

# Worker (started by this script): --extract <work dir> <log file>...: one JSON line per log file.
if [ "${1:-}" = "--extract" ]; then
  work="$2"; shift 2
  for f in "$@"; do
    case "$f" in
      */subagents/*) kind=sub; s="${f%%/subagents/*}"; s="${s##*/}" ;;
      *) kind=main; s="${f##*/}"; s="${s%.jsonl}" ;;
    esac
    # one file per worker: whole lines, never two workers writing into each other's
    if out="$(jq -ncR --arg s "$s" --arg f "${f##*/}" --arg kind "$kind" -f "$work/extract.jq" "$f" 2>"$work/err.$$")"; then
      printf '%s\n' "$out" | tr -d '\r' >> "$work/part.$$" || exit 1  # e.g. a full disk: xargs then fails the report
    else
      printf '%s: %s\n' "$f" "$(head -n 1 "$work/err.$$" | tr -d '\r' | cut -c1-120)" >> "$work/failed.$$"
    fi
  done
  exit 0
fi

usage() { sed -n '5,7p' "$0" | sed 's/^# //' >&2; exit 2; }
days=14 min=""
while [ $# -gt 0 ]; do
  case "$1" in
    --days) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]{1,5}$ ]] && [ "$((10#$2))" -gt 0 ] || usage; days=$((10#$2)); shift 2 ;;
    --min-version) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || usage; min="$2"; shift 2 ;;
    *) usage ;;
  esac
done

logs="${SKILL_TIMINGS_LOGS:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects}"
[ -d "$logs" ] || { echo "skill-timings: no log folder at $logs" >&2; exit 1; }
now="${SKILL_TIMINGS_NOW:-$(date +%s)}"
since=$((now - days * 86400))
work="$(mktemp -d)" || { echo "skill-timings: no temp folder" >&2; exit 1; }
trap 'rm -rf "$work"' EXIT

cat > "$work/extract.jq" <<'JQ'
def epoch: (.[0:19] + "Z" | fromdateiso8601) + ("0" + (.[19:] | rtrimstr("Z")) | tonumber? // 0);
def optivem: type == "string" and startswith("optivem:");
def weighted:
  (.cache_creation_input_tokens // 0) as $write | ([.cache_creation.ephemeral_1h_input_tokens // 0, $write] | min) as $hour
  | (.input_tokens // 0) + 1.25 * ($write - $hour) + 2 * $hour + 0.1 * (.cache_read_input_tokens // 0)
    + 5 * (.output_tokens // 0);

# A shell command as a name only: the first script it runs, else its program.
def assign: "(?:[A-Za-z_]\\w*=(?:'[^']*'|\"(?:[^\"`$]|\\$(?!\\())*\"|(?:[^\\s\"'`$(]|\\$(?!\\())*)\\s*(?:&&|;|\\s)\\s*)";
def script_re:
  "(?:^|[;&|(\\n]|\\s--\\s|\\b(?:then|do|else)\\s)\\s*" + assign
  + "*(?:(?:bash|sh|pwsh|powershell|python3?|node|source|\\.|time|timeout\\s+\\S+)\\s+)*(?:-[A-Za-z]+\\s+)*[\"']?"
  + "(?:[^\\s\"';&|]*[/\\\\])?(?<n>[\\w.-]{1,60}\\.(?:sh|ps1|py|js|mjs|cjs))(?=[\"'\\s;&|)]|$)";
def program_re:
  "^\\s*(?:#[^\\n]*\\n\\s*|" + assign + "|cd\\s+(?:\"[^\"]*\"|'[^']*'|[^\\s;&\"']+)\\s*(?:&&|;|\\n)\\s*)*"
  + "[\"']?(?:[^\\s\"'=]*[/\\\\])?(?<n>[A-Za-z][\\w.-]{0,30})(?=[\"'\\s;&|)]|$)";
# Text that only names a script: heredoc bodies and comments go, and quoted text keeps no blank or separator, so nothing
# in it looks like the start of a command. A $(...) inside double quotes is code again, whatever is quoted inside it.
def code_only:
  gsub("(?<!<)<<-?[ \\t]*[\"']?(?<w>\\w+)[\"']?(?<rest>[^\\n]*)\\n(?:(?:[\\s\\S]*?\\n)?[ \\t]*\\k<w>\\b|[\\s\\S]*)"; .rest)
  | reduce (match("\\\\[\\s\\S]|\\$\\(|[()\"'#\\n]|[^\\\\$()\"'#\\n]+|[\\\\$]"; "g").string) as $k ({in: ["code"], out: ""};
      .in[-1] as $in
      | if $in == "comment" then (if $k == "\n" then .in |= .[:-1] | .out += $k else . end)
        elif $in == "single" then
          (if $k == "'" or $k == "\\'" then .in |= .[:-1] else . end) | .out += ($k | gsub("[\\s;&|(]"; "_"))
        elif $in == "double" and $k != "$(" then
          (if $k == "\"" then .in |= .[:-1] else . end) | .out += ($k | gsub("[\\s;&|(]"; "_"))
        elif $k == "#" and (.out | test("(?:\\A|\\s)\\z")) then .in += ["comment"]
        else (if $k == "\"" then .in += ["double"] elif $k == "'" then .in += ["single"]
              elif $k == "$(" or $k == "(" then .in += ["code"]
              elif $k == ")" and (.in | length) > 1 then .in |= .[:-1] else . end) | .out += $k end)
  | .out;
def command_name:
  .[0:2000] as $c
  | first($c | code_only | match(script_re; "g") | .captures[] | select(.name == "n") | .string | select(. != "quiet-run.sh"))
    // first($c | capture(program_re) | .n | select(IN("cd", "for", "while", "until", "if", "case", "function") | not)) // "(other)";

def text: if type == "string" then . elif type == "array" then (first(.[] | select(.type? == "text") | .text) // "") else "" end;
def invocation:
  (.message.content | text) as $text
  | ($text[0:1000] | capture("^Base directory for this skill: [^\\n]*[/\\\\]optivem[/\\\\]+(?<v>[0-9]+\\.[0-9]+(?:\\.[0-9]+)?)[/\\\\]+skills[/\\\\]+(?:[^/\\\\\\n]+[/\\\\]+)*(?<n>[^/\\\\\\n]+)[/\\\\]*(?:\\n|$)")? // null) as $base
  | (.invokedSkill | if type == "object" then .name else null end) as $name
  | if ($name | optivem) then {skill: $name, v: $base.v}
    elif $name == null and .isMeta == true and $base != null then {skill: ("optivem:" + $base.n), v: $base.v}
    else null end;

# One log line as a small event; the message text is dropped here.
def event:
  if (.timestamp | type) != "string" then empty
  elif .type == "assistant" and (.message | type) == "object" then
    {t: (.timestamp | epoch), y: "a", id: (.message.id // .requestId // .uuid), tag: .attributionSkill,
     closes: (.message.stop_reason as $r | $r != null and $r != "tool_use" and $r != "pause_turn"),
     cost: (if .message.model == "<synthetic>" then null else (.message.usage // {} | weighted) end),
     tools: [.message.content | arrays | .[] | select(.type? == "tool_use")
       | {id, ask: (.name == "AskUserQuestion"),
          cmd: (if (.name == "Bash" or .name == "PowerShell") and (.input.run_in_background | not) and (.input.command | type) == "string"
                then .input.command | command_name else null end)}]}
  elif .type == "user" then
    [.message.content | arrays | .[] | select(.type? == "tool_result") | .tool_use_id] as $ids
    | if ($ids | length) > 0 then {t: (.timestamp | epoch), y: "r", ids: $ids}
      else {t: (.timestamp | epoch), y: "u", meta: (.isMeta == true), inv: invocation} end
  elif .type == "attachment" and .attachment.type? == "queued_command" then {t: (.timestamp | epoch), y: "q"}
  else empty end;

def newrun($skill; $v; $t): .runs += [{skill: $skill, v: $v, start: $t, model: 0, tool: 0, reps: {}, cmds: []}]
  | (.runs | length - 1) as $i | .last = $i | .of[$skill] = $i | .cur = $i | .segs += [[$t, $i]];
def goto($i; $t): if .cur == $i then . else .cur = $i | .segs += [[$t, $i]] end;
def add($field; $i; $s): if $i == null or $s <= 0 then . else .runs[$i][$field] += $s end;
# the time up to an event that is not a reply: the tools', the user's answer (left out), or the model's
def other_gap($s): if (.open | not) then . elif any(.pend[]; .ask | not) then add("tool"; .cur; $s)
  elif (.pend | length) > 0 then . else add("model"; .cur; $s) end;

(reduce inputs as $line ({bad: 0, ev: []};
  if ($line | test("^\\s*$")) then . else
    ($line | try fromjson catch null) as $o
    | if ($o | type) != "object" then .bad += 1
      else (try [$o | event] catch null) as $e | if $e == null then .bad += 1 else .ev += $e end end
  end)) as {$bad, $ev}
| reduce ($ev | sort_by(.t) | .[]) as $e (
    {t: null, open: false, msg: null, pend: {}, runs: [], of: {}, last: null, cur: null, ver: null, segs: [], tag: null}
    | if $kind == "sub" and ($ev | length) > 0 then newrun("subagent"; null; ($ev | map(.t) | min)) else . end;
    (if .t == null then 0 else $e.t - .t end) as $s
    | if $e.y == "a" then
        (if $kind == "sub" then (if .tag == null and ($e.tag | optivem) then .tag = $e.tag else . end)
         elif ($e.tag | optivem) then
           (if .of[$e.tag] == null then newrun($e.tag; .ver; $e.t) else .of[$e.tag] as $i | .last = $i | goto($i; $e.t) end)
         elif $e.tag == null then .last as $i | goto($i; $e.t)
         else goto(null; $e.t) end)
        | .cur as $i
        | (if .open or .msg == $e.id then add("model"; $i; $s) else . end)
        | (if .msg == $e.id then . else .pend = {} end)
        | (if $i == null or $e.cost == null then . else .runs[$i].reps[$e.id] |= ([. // 0, $e.cost] | max) end)
        | reduce $e.tools[] as $u (.; .pend[$u.id] = {t: $e.t, ask: $u.ask, cmd: $u.cmd, run: $i})
        | .open = ($e.closes | not) | .msg = $e.id
      elif $e.y == "r" then
        other_gap($s)
        | reduce $e.ids[] as $id (.; .pend[$id] as $p
            | if $p == null then . else
                (if $p.cmd == null or $p.run == null then . else .runs[$p.run].cmds += [[$id, $p.cmd, $e.t - $p.t]] end)
                | del(.pend[$id]) end)
      elif $e.y == "q" then other_gap($s) | .open = true
      else
        # a prompt: the time before it is between turns, unless the harness adds a line while a tool runs
        (if $e.meta and any(.pend[]; .ask | not) then other_gap($s) elif $e.meta then . else .pend = {} end)
        | .open = true
        | if $kind == "sub" or $e.inv == null then . else .ver = ($e.inv.v // .ver) | .ver as $v | newrun($e.inv.skill; $v; $e.t) end
      end
    | .t = $e.t)
| {s: $s, f: $f, kind: $kind, bad: $bad, tag: .tag, segs: .segs, runs: .runs}
JQ

cat > "$work/report.jq" <<'JQ'
def median: sort | length as $n | if $n % 2 == 1 then .[($n - 1) / 2] else (.[$n / 2 - 1] + .[$n / 2]) / 2 end;
def p90: sort | .[(length * 9 / 10 | ceil) - 1];
def tenth: . * 10 | round / 10;
def version: split(".") | map(tonumber);

[inputs] as $files
| (reduce ($files[] | select(.kind == "main")) as $f ({}; .[$f.s] = $f)) as $main
| [ $files[] | . as $f
    | if .kind == "main" then .runs[] | . + {sub: false, from: .start, key: ""}
      else .runs[] | .start as $t
        | ([$main[$f.s].segs // [] | .[] | select(.[0] <= $t)] | last) as $seg
        | (if $seg != null and $seg[1] != null then $main[$f.s].runs[$seg[1]] | {skill, v, start}
           elif $f.tag != null then {skill: $f.tag, v: null, start: $t} else null end) as $parent
        | select($parent != null)
        | . + {sub: true, skill: $parent.skill, v: $parent.v, from: $parent.start, key: ($f.s + "/" + $f.f)}
      end
    | select(.from >= $since) ]
# a forked session starts with a copy of the old one: the same run (same skill, same start) counts once
| group_by([.sub, .key, .skill, .start])
| map(.[0] + {model: (map(.model) | max), tool: (map(.tool) | max),
    reps: (reduce .[].reps as $r ({}; . + $r)), cmds: (map(.cmds) | add | unique_by(.[0]))})
# and a reply that is still in two runs counts to the first of them
| reduce sort_by(.start)[] as $r ({seen: {}, runs: []};
    .seen as $seen | [$r.reps | to_entries[] | select($seen[.key] | not)] as $new
    | if ($new | length) == 0 then .
      else reduce $new[] as $n (.; .seen[$n.key] = true)
        | .runs += [$r | del(.reps) + {req: ($new | length), cost: ($new | map(.value) | add)}] end)
| .runs as $all
| ($all | if $min == "" then . else map(select(.v != null and (.v | version) >= ($min | version))) end) as $runs
| ($runs | map(.cost) | add // 0) as $total
| (["files", ($files | length)], ["bad", ($files | map(.bad) | add // 0)],
   ["unknown", ($all | map(select(.v == null)) | (map(select(.sub | not)) | length), (map(select(.sub)) | length))], ["runs", ($runs | length)],
   ( $runs | group_by([.sub, .skill])
     | map({sub: .[0].sub, skill: .[0].skill, n: length, act: map((.model + .tool) / 60), model: (map(.model) | add / 60),
         tool: (map(.tool) | add / 60), req: (map(.req) | add), cost: (map(.cost) | add)})
     | sort_by(.sub, -.cost)[]
     | [(if .sub then "sub" else "skill" end), .skill, .n, (.act | median | tenth), (.act | p90 | tenth), (.model | tenth),
        (.tool | tenth), .req, (if $total > 0 then .cost * 100 / $total | tenth else 0 end)] ),
   ( [$runs[].cmds[]] | group_by(.[1])
     | map({cmd: .[0][1], n: length, d: map(.[2])}) | sort_by(-(.d | add))[0:15][]
     | ["cmd", .cmd, .n, (.d | add / 60 | tenth), (.d | median | tenth), (.d | p90 | tenth)] ))
| @tsv
JQ

# Files changed since the window began; tool-results folders hold no logs.
if ! find "$logs" -name tool-results -prune -o -type f -name '*.jsonl' -newermt "@$since" -print0 > "$work/files" 2>"$work/find.err"; then
  echo "skill-timings: could not list every log under $logs: $(head -n 1 "$work/find.err")" >&2; exit 1
fi
[ -s "$work/files" ] || { echo "skill-timings: no session log of the last $days days in $logs" >&2; exit 1; }

jobs="$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)"; [ "$jobs" -le 8 ] || jobs=8
xargs -0 -n 25 -P "$jobs" bash "$0" --extract "$work" < "$work/files" \
  || { echo "skill-timings: a log reader failed" >&2; exit 1; }

failed=0
if cat "$work"/failed.* > "$work/failed" 2>/dev/null; then
  failed="$(wc -l < "$work/failed" | tr -d ' ')"
  echo "skill-timings: $failed log files could not be read:" >&2; sed -n '1,5s/^/  /p' "$work/failed" >&2
fi
cat "$work"/part.* > "$work/parts" 2>/dev/null || { echo "skill-timings: none of the log files could be read" >&2; exit 1; }
if ! jq -nr --argjson since "$since" --arg min "$min" -f "$work/report.jq" "$work/parts" > "$work/report" 2>"$work/report.err"; then
  echo "skill-timings: the report failed: $(head -n 1 "$work/report.err")" >&2; exit 1
fi
tr -d '\r' < "$work/report" > "$work/rows"
value() { awk -F'\t' -v k="$1" '$1 == k { print $2 }' "$work/rows"; }

if [ -n "$min" ]; then versions="plugin version $min or newer"; else versions="all plugin versions"; fi
echo "Optivem skill timings: runs of the last $days days, $versions"
echo "Read $(value files) log files; $(value bad) unreadable lines skipped, $failed files not read."
unknown="$(value unknown)"; unknown_sub="$(awk -F'\t' '$1 == "unknown" { print $3 }' "$work/rows")"
if [ -n "$min" ] && [ "$((unknown + unknown_sub))" -gt 0 ]; then echo "Left out: $unknown skill runs and $unknown_sub subagents whose plugin version is not in the log."; fi
if [ "$(value runs)" -eq 0 ]; then
  echo "skill-timings: no optivem skill run matches (last $days days${min:+, version $min or newer})" >&2; exit 1
fi

awk -F'\t' '
  function head(title) { printf "\n%s\n%-28s %5s %10s %10s %10s %10s %9s %7s\n", title, "skill", "runs", "median min", "p90 min", "model min", "tool min", "requests", "cost %" }
  function row() { printf "%-28s %5d %10.1f %10.1f %10.1f %10.1f %9d %7.1f\n", $2, $3, $4, $5, $6, $7, $8, $9 }
  $1 == "skill" { if (!a++) head("Skills (main sessions; median and p90 are active minutes per run, model and tool are totals)"); row() }
  $1 == "sub" { if (!b++) head("Subagents, by the skill that started them (a run is one subagent)"); row() }
  $1 == "cmd" {
    if (!c++) printf "\nSlowest commands (most total time first, at most 15)\n%-40s %6s %10s %10s %10s\n", "command", "count", "total min", "median s", "p90 s"
    printf "%-40s %6d %10.1f %10.1f %10.1f\n", $2, $3, $4, $5, $6
  }' "$work/rows"
cat <<'EOF'

A shell call counts whole under the first script it runs, else under its program, else under (other).
Active minutes leave out the wait for an AskUserQuestion answer and the time between turns.
Permission prompts cannot be told apart from tool time in the logs, so they count as tool time.
Cost % is the share of all weighted tokens above: input 1, cache write 1.25 (5 minutes) or 2 (1 hour), cache read 0.1,
output 5. Every model weighs the same.
EOF
[ "$failed" -eq 0 ]
