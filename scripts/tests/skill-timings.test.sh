#!/usr/bin/env bash
# Tests for scripts/skill-timings.sh (optivem/claude-skills#907) on fixture logs in a temp folder: active time without
# the user's answers and the time between turns, untagged replies, subagents apart, a reply on several lines, forked
# sessions, versions, commands by name only, unreadable lines and files, and the empty cases. No network, no real logs.
# Run: bash scripts/tests/skill-timings.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; unset CLAUDE_CONFIG_DIR SKILL_TIMINGS_LOGS
pass=0; fail=0
ok() { if [ "$2" = 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }
is() { if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (want: $2, got: $3)"; fi; }
has() { if grep -qF -- "$2" <<<"$3"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (lacks: $2)"; printf '%s\n' "$3" | sed 's/^/  | /'; fi; }
hasnt() { if grep -qF -- "$2" <<<"$3"; then fail=$((fail + 1)); echo "FAIL: $1 (has: $2)"; else pass=$((pass + 1)); fi; }

# The clock: t0 is an hour ago, so no fixture goes stale. Lines are built in one jq call per log from short rows.
now="$(date +%s)"; t0=$((now - 3600))
log() { # <file>: rows on stdin, JSON arrays: [second, kind, ...]
  mkdir -p "$(dirname "$1")"
  jq -c --argjson t0 "$t0" '
    def at: ($t0 + .) | (floor | todate | rtrimstr("Z")) + ".500Z";
    def usage($n): {input_tokens: $n, output_tokens: 0, cache_read_input_tokens: 0, cache_creation_input_tokens: 0};
    . as [$s, $k, $a, $b, $c, $d]
    | {timestamp: ($s | at)} +
      if $k == "invoke" then {type: "user", isMeta: true, invokedSkill: {name: ("optivem:" + $a)}, message: {content: [{type: "text",
          text: ("Base directory for this skill: C:\\Users\\x\\cache\\claude-skills\\optivem\\" + $b + "\\skills\\issues\\" + $a + "\n\nSECRETPROMPT")}]}}
      elif $k == "human" then {type: "user", message: {content: "SECRETPROMPT"}}
      elif $k == "result" then {type: "user", message: {content: [{type: "tool_result", tool_use_id: $a, content: "SECRETRESULT"}]}}
      # reply: id, skill tag or null, input tokens (or a usage object), a tool [id, name, input] or null for the last line
      elif $k == "reply" then {type: "assistant", message: {id: $a, model: "m", stop_reason: (if $d == null then "end_turn" else "tool_use" end),
          usage: ($c | if type == "object" then . else usage(.) end),
          content: [if $d == null then {type: "text", text: "SECRETREPLY"} else {type: "tool_use", id: $d[0], name: $d[1], input: $d[2]} end]}}
          + (if $b == null then {} else {attributionSkill: $b} end)
      else error("unknown row") end' | tr -d '\r' > "$1"
}
st() { bash "$scripts/skill-timings.sh" "$@" 2>&1; }
# row <output> <table: Skills|Subagents|Slowest> <name>: the row's fields, one space apart
row() { awk -v t="$2" -v n="$3" '/^(Skills|Subagents|Slowest)/ { on = index($0, t) == 1 } on && $1 == n { $1 = ""; sub(/^ /, ""); print }' <<<"$1"; }

# --- bad arguments and no logs
st --days x >/dev/null; is "a bad --days exits 2" 2 $?
st --days 0 >/dev/null; is "--days 0 exits 2" 2 $?
st --min-version two >/dev/null; is "a bad --min-version exits 2" 2 $?
st --nope >/dev/null; is "an unknown option exits 2" 2 $?
out="$(st)"; is "no log folder exits 1" 1 $?
has "no log folder is a clear message" "no log folder at $HOME/.claude/projects" "$out"
logs="$HOME/.claude/projects"; mkdir -p "$logs/p"
out="$(st)"; is "no log exits 1" 1 $?
has "no log is a clear message" "no session log of the last 14 days" "$out"
log "$logs/p/none.jsonl" <<'EOF'
[0,"human"]
[5,"reply","n1",null,100,null]
EOF
out="$(st)"; is "no optivem run exits 1" 1 $?
has "no optivem run is a clear message" "no optivem skill run matches" "$out"
hasnt "and no empty table" "requests" "$out"

# --- one session: model 60 s, tool 120 s (two side by side), an answer awaited 600 s, a turn 900 s later, untagged
log "$logs/p/s1.jsonl" <<'EOF'
[0,"human"]
[0,"invoke","refine","2.50.0"]
[30,"reply","a1","optivem:refine",100,["t1","Bash",{"command":"cd /x && TOKEN=SECRETTOKEN bash \"/p/scripts/quiet-run.sh\" --log l -- bash /p/scripts/slow.sh --key SECRETARG"}]]
[30,"reply","a1","optivem:refine",100,["t2","Bash",{"command":"git commit -m SECRETARG"}]]
[90,"result","t2"]
[150,"result","t1"]
[160,"reply","a2","optivem:refine",100,["q1","AskUserQuestion",{}]]
[760,"result","q1"]
[770,"reply","a3","optivem:refine",100,null]
[1670,"human"]
[1680,"reply","a4",null,100,null]
EOF
# its subagent: 60 s of model time, 100 weighted tokens, started while refine was the skill
log "$logs/p/s1/subagents/agent-1.jsonl" <<'EOF'
[40,"human"]
[100,"reply","b1",null,100,null]
EOF
out="$(st)"; is "a report exits 0" 0 $?
is "refine: 1 run, 3.0 min active, 1.0 model, 2.0 tool, 4 requests, 80%" "1 3.0 3.0 1.0 2.0 4 80.0" "$(row "$out" Skills optivem:refine)"
is "its subagent is counted apart" "1 1.0 1.0 1.0 0.0 1 20.0" "$(row "$out" Subagents optivem:refine)"
is "a command goes under its script, through quiet-run.sh" "1 2.0 120.0 120.0" "$(row "$out" Slowest slow.sh)"
is "a command without a script goes under its program" "1 1.0 60.0 60.0" "$(row "$out" Slowest git)"
hasnt "no prompt, message, token or argument is printed" "SECRET" "$out"
has "the weights are printed" "input 1, cache write 1.25 (5 minutes) or 2 (1 hour), cache read 0.1" "$out"
has "the permission prompts are named" "Permission prompts cannot be told apart from tool time" "$out"
has "nothing unreadable" "0 unreadable lines skipped, 0 files not read" "$out"

# --- a script that is only named (in quotes, a heredoc or a comment) did not run
log "$tmp/named/p/n.jsonl" <<'EOF'
[0,"invoke","refine","2.50.0"]
[1,"reply","m1","optivem:refine",1,["g1","Bash",{"command":"grep -E 'foo|named1.sh' x"}]]
[2,"result","g1"]
[3,"reply","m2","optivem:refine",1,["g2","Bash",{"command":"git commit -m \"$(cat <<'MSG'\nIt's a fix (named2.sh)\nnamed3.sh\nMSG\n)\""}]]
[4,"result","g2"]
[5,"reply","m3","optivem:refine",1,["g3","Bash",{"command":"# named4.sh; named5.sh\ngh issue comment 1 --body \"see; named6.sh\nnamed7.sh\""}]]
[6,"result","g3"]
[7,"reply","m4","optivem:refine",1,["g4","Bash",{"command":"out=\"$(bash \"$S/ran1.sh\" x)\"; echo \"$out\""}]]
[8,"result","g4"]
[9,"reply","m5","optivem:refine",1,["g5","Bash",{"command":"cat > f <<EOF2\nnamed8.sh\nEOF2\nbash \"$S/ran2.sh\""}]]
[10,"result","g5"]
[11,"reply","m6","optivem:refine",1,["g6","Bash",{"command":"x=\"$(cd \"$dir\" && bash ran3.sh)\""}]]
[12,"result","g6"]
[13,"reply","m7","optivem:refine",1,["g7","Bash",{"command":"x=\"$(echo \"$y; named9.sh\" | bash ran4.sh)\""}]]
[14,"result","g7"]
[15,"reply","m8","optivem:refine",1,["g8","Bash",{"command":"git log --grep \"a\n# b\" 'c\\'; bash ran5.sh"}]]
[16,"result","g8"]
[17,"reply","m9","optivem:refine",1,null]
EOF
out="$(SKILL_TIMINGS_LOGS="$tmp/named" st)"
hasnt "a script only named is not a command" "named" "$out"
for c in grep git gh ran1.sh ran2.sh ran3.sh ran4.sh ran5.sh; do is "the command that ran is listed: $c" 1 "$(row "$out" Slowest "$c" | cut -d' ' -f1)"; done

# --- a forked session repeats the old one's lines: nothing counts twice
cp "$logs/p/s1.jsonl" "$logs/p/fork.jsonl"
is "a fork counts once" "1 3.0 3.0 1.0 2.0 4 80.0" "$(row "$(st)" Skills optivem:refine)"
rm "$logs/p/fork.jsonl"

# --- median and p90, a second skill, another plugin's skill, weights, versions
for i in 1 2 3; do # commit runs of 1, 2 and 6 minutes
  case $i in 1) s=60 ;; 2) s=120 ;; 3) s=360 ;; esac # the starts differ, or they would be one forked run
  printf '[%s,"invoke","commit","2.52.0"]\n[%s,"reply","c%s","optivem:commit",0,null]\n' "$i" "$((i + s))" "$i" | log "$logs/p/c$i.jsonl"
done
log "$logs/p/w.jsonl" <<'EOF'
[1,"invoke","triage","2.9.1"]
[2,"reply","w1","optivem:triage",{"input_tokens":10,"output_tokens":20,"cache_read_input_tokens":100,"cache_creation_input_tokens":60,"cache_creation":{"ephemeral_1h_input_tokens":20,"ephemeral_5m_input_tokens":40}},null]
[3,"human"]
[4,"reply","w2","other:skill",9999,null]
EOF
log "$logs/p/unknown.jsonl" <<'EOF'
[5,"human"]
[6,"reply","u1","optivem:board",0,null]
EOF
out="$(st)"
is "median and nearest-rank p90" "3 2.0 6.0 9.0 0.0 3 0.0" "$(row "$out" Skills optivem:commit)"
# 10 + 5*20 + 0.1*100 + 1.25*40 + 2*20 = 210 of 710; another plugin's reply is not counted
is "the weights, and no other plugin's skill" "1 0.0 0.0 0.0 0.0 1 29.6" "$(row "$out" Skills optivem:triage)"
is "a run of unknown version is in the full report" 1 "$(row "$out" Skills optivem:board | cut -d' ' -f1)"
log "$logs/p/unknown/subagents/agent-2.jsonl" <<'EOF'
[7,"human"]
[8,"reply","u2",null,0,null]
EOF
out="$(st --min-version 2.50)"; is "--min-version exits 0" 0 $?
is "--min-version keeps newer runs" 3 "$(row "$out" Skills optivem:commit | cut -d' ' -f1)"
is "--min-version keeps the version itself" 1 "$(row "$out" Skills optivem:refine | cut -d' ' -f1)"
is "--min-version compares numbers (2.9 is older)" "" "$(row "$out" Skills optivem:triage)"
is "--min-version leaves unknown versions out" "" "$(row "$out" Skills optivem:board)"
has "and says so" "Left out: 1 skill runs and 1 subagents whose plugin version is not in the log" "$out"
is "a subagent has its run's version" 1 "$(row "$out" Subagents optivem:refine | cut -d' ' -f1)"
out="$(st --min-version 9.0)"; is "no run of that version exits 1" 1 $?
has "no run of that version is a clear message" "version 9.0 or newer" "$out"

# a skill started without its base-directory line has the session's last known version
log "$tmp/ver/p/v.jsonl" <<'EOF'
[0,"invoke","refine","2.50.0"]
[1,"reply","v1","optivem:refine",1,null]
EOF
printf '{"timestamp":"%s","type":"user","isMeta":true,"invokedSkill":{"name":"optivem:sync"},"message":{"content":"x"}}\n' "$(jq -nr --argjson t "$((t0 + 5))" '$t | todate')" >> "$tmp/ver/p/v.jsonl"
printf '[9,"reply","v2","optivem:sync",1,null]\n' | log "$tmp/ver-tail"; cat "$tmp/ver-tail" >> "$tmp/ver/p/v.jsonl"
is "the last known version holds" 1 "$(row "$(SKILL_TIMINGS_LOGS="$tmp/ver" st --min-version 2.50)" Skills optivem:sync | cut -d' ' -f1)"

# --- the window: an old run in a file that changed today
printf '[-259200,"invoke","sync","2.52.0"]\n[-259190,"reply","o1","optivem:sync",0,null]\n' | log "$logs/p/old.jsonl"
is "--days leaves an older run out" "" "$(row "$(st --days 2)" Skills optivem:sync)"
is "a longer window has it" 1 "$(row "$(st --days 4)" Skills optivem:sync | cut -d' ' -f1)"

# --- unreadable lines and files
printf '{"type":"assistant","SECRET\n[1]\n\n' >> "$logs/p/s1.jsonl"
out="$(st)"; is "unreadable lines are no failure" 0 $?
has "unreadable lines are counted" "2 unreadable lines skipped" "$out"
is "and the rest still counts" 1 "$(row "$out" Skills optivem:refine | cut -d' ' -f1)"
# a jq that fails on one file: that file is named, the others are still reported
mkdir -p "$tmp/bin"; real="$(command -v jq)"
printf '#!/usr/bin/env bash\ncase "$*" in *w.jsonl*) echo "jq: no access" >&2; exit 2 ;; esac\nexec "%s" "$@"\n' "$real" > "$tmp/bin/jq"; chmod +x "$tmp/bin/jq"
out="$(PATH="$tmp/bin:$PATH" st)"; is "an unreadable file exits 1" 1 $?
has "an unreadable file is named" "w.jsonl: jq: no access" "$out"
has "and counted" "1 files not read" "$out"
is "the others are still reported" 3 "$(row "$out" Skills optivem:commit | cut -d' ' -f1)"
has "SKILL_TIMINGS_LOGS names the folder" "no log folder at $tmp/nowhere" "$(SKILL_TIMINGS_LOGS="$tmp/nowhere" st)"

echo "skill-timings.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
