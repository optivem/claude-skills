#!/usr/bin/env bash
# Tests for scripts/session-log.sh (optivem/claude-skills#640): feeds hook JSON for each event and checks that a failed
# plugin command, a retry, a refused call, a user correction and a token-heavy result are each logged once per session,
# with home paths cleaned, that ordinary calls and prompts log nothing, and that --log / --session work.
# Run: bash scripts/tests/session-log.test.sh
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
hook="$root/scripts/session-log.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" TMPDIR="$tmp"; unset CLAUDE_CONFIG_DIR OPTIVEM_HEAVY_TOKENS; mkdir -p "$HOME/.claude"
log="$HOME/.claude/optivem-session.log"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; [ -f "$log" ] && sed 's/^/  | /' "$log"; fi; }
n() { local c; c="$(grep -c "\"kind\":\"$1\"" "$log" 2>/dev/null)"; echo "${c:-0}"; }
ev() { # <event> <session> <jq object merged in>
  jq -nc --arg e "$1" --arg s "$2" "{hook_event_name: \$e, session_id: \$s, cwd: \"/x\"} + $3" | bash "$hook"; }

check "--log prints the per-computer log" '[ "$(bash "$hook" --log)" = "$log" ]'

# Ordinary work logs nothing.
ev PostToolUse s1 '{tool_name: "Bash", tool_input: {command: "ls"}, tool_response: {stdout: "a"}}'
ev UserPromptSubmit s1 '{prompt: "now add the tests"}'
ev UserPromptSubmit s1 '{prompt: "nothing else, thanks"}'
check "ordinary calls and prompts: no log" '[ ! -s "$log" ]'

# A failed plugin script, its home path cleaned.
pc="bash \"$HOME/.claude/plugins/cache/claude-skills/optivem/2.25.1/scripts/status.sh\" -C $HOME/work/secret-repo"
ev PostToolUseFailure s1 "{tool_name: \"Bash\", tool_input: {command: $(jq -Rn --arg c "$pc" '$c')}, error: \"Exit code 1\nstatus.sh: no board\"}"
check "failed plugin command: fail logged" '[ "$(n fail)" = 1 ] && [ "$(n retry)" = 0 ]'
check "home paths cleaned" '! grep -q "secret-repo\|$HOME" "$log" && grep -q "<plugin>" "$log" && grep -q "<user>/<path>" "$log"'
check "fail: the script and its own error line are logged (optivem/claude-skills#913)" 'jq -e "select(.kind == \"fail\") | .script == \"status\" and .error == \"status.sh: no board\"" "$log" >/dev/null'
# A failed non-plugin command is not a fail.
ev PostToolUseFailure s1 '{tool_name: "Bash", tool_input: {command: "npm test"}, error: "Exit code 1"}'
check "failed non-plugin command: not a fail" '[ "$(n fail)" = 1 ]'

# Retries: the same command failing again, or run again and passing, once each.
ev PostToolUseFailure s1 '{tool_name: "Bash", tool_input: {command: "npm test"}, error: "Exit code 1"}'
check "same command failing again: retry" '[ "$(n retry)" = 1 ]'
ev PostToolUse s1 '{tool_name: "Bash", tool_input: {command: "npm test"}, tool_response: {stdout: "ok"}}'
check "run again after a failure and passing: retry" '[ "$(n retry)" = 2 ]'
ev PostToolUse s1 '{tool_name: "Bash", tool_input: {command: "npm test"}, tool_response: {stdout: "ok"}}'
check "passing again: no new retry" '[ "$(n retry)" = 2 ]'
ev PostToolUse s2 '{tool_name: "Bash", tool_input: {command: "ls"}, tool_response: {stdout: "a"}}'
ev PostToolUseFailure s2 '{tool_name: "Bash", tool_input: {command: "ls"}, error: "Exit code 2"}'
check "another session: no retry from s1" '[ "$(n retry)" = 2 ]'

# Refused calls: a classifier denial and a blocked or rejected call.
ev PermissionDenied s1 '{tool_name: "Bash", tool_input: {command: "rm -rf build"}, reason: "destructive"}'
ev PostToolUseFailure s1 '{tool_name: "Bash", tool_input: {command: "git push"}, error: "PreToolUse:Bash hook error: blocked by guard-shell.sh"}'
ev PostToolUseFailure s1 '{tool_name: "Edit", tool_input: {file_path: "/x/a.md"}, error: "The user doesn'"'"'t want to proceed with this tool use."}'
check "refused: denial, hook block, rejected prompt" '[ "$(n refused)" = 3 ]'

# User corrections.
for p in "no, use the other file" "No. Stop that" "don't commit yet" "That's not what I asked" "wrong repo"; do
  ev UserPromptSubmit s1 "{prompt: $(jq -Rn --arg p "$p" '$p')}"
done
check "corrections: each logged" '[ "$(n correction)" = 5 ] && grep -q "\"summary\":\"no, use the other file\"" "$log"'

# Token-heavy result: 10000 tokens (40000 characters) and up; the threshold is a setting of the environment.
big="$(head -c 41000 /dev/zero | tr '\0' x)"; printf '%s' "$big" > "$tmp/big"   # a file: too long for one argument on Windows
jq -nc --rawfile r "$tmp/big" --arg f "$HOME/big.log" '{hook_event_name: "PostToolUse", session_id: "s1", tool_name: "Read", tool_input: {file_path: $f}, tool_response: $r}' | bash "$hook"
ev PostToolUse s1 "{tool_name: \"Read\", tool_input: {file_path: \"/x/small\"}, tool_response: \"${big:0:1000}\"}"
check "heavy: one result logged with its tokens" '[ "$(n heavy)" = 1 ] && [ "$(jq -s "map(select(.kind == \"heavy\"))[0].tokens" "$log")" -ge 10000 ]'
OPTIVEM_HEAVY_TOKENS=100 ev PostToolUse s1 "{tool_name: \"Read\", tool_input: {file_path: \"/x/small\"}, tool_response: \"${big:0:1000}\"}"
check "heavy: OPTIVEM_HEAVY_TOKENS lowers the threshold" '[ "$(n heavy)" = 2 ]'

# A heavy result carries the plugin skill that was running (optivem/claude-skills#913): set by a /optivem:<skill> prompt
# or the Skill tool, cleared by another slash command; a name that is not a plugin skill is never logged.
hv() { OPTIVEM_HEAVY_TOKENS=100 ev PostToolUse "$1" "{tool_name: \"Read\", tool_input: {file_path: \"/x/small\"}, tool_response: \"${big:0:1000}\"}"; }
skill_of() { jq -rs --arg s "$1" 'map(select(.session == $s and .kind == "heavy")) | last.skill // "none"' "$log" | tr -d '\r'; }
ev UserPromptSubmit k1 '{prompt: "/optivem:implement 12 13"}'; hv k1
check "heavy: the skill of the slash command" '[ "$(skill_of k1)" = implement ]'
ev UserPromptSubmit k1 '{prompt: "also add the tests"}'; hv k1
check "heavy: a follow-up prompt keeps the skill" '[ "$(skill_of k1)" = implement ]'
ev PostToolUse k1 '{tool_name: "Skill", tool_input: {skill: "optivem:commit"}, tool_response: "ok"}'; hv k1
check "heavy: the Skill tool sets the skill" '[ "$(skill_of k1)" = commit ]'
ev UserPromptSubmit k1 '{prompt: "/my-secret-skill go"}'; hv k1
check "heavy: another slash command clears the skill" '[ "$(skill_of k1)" = none ] && ! grep -q "\"skill\":\"my-secret" "$log"'
ev UserPromptSubmit k2 '{prompt: "/optivem:not-a-skill"}'; hv k2
check "heavy: an unknown skill name is not logged" '[ "$(skill_of k2)" = none ]'
check "hooks.json sends Skill calls to the logger" 'jq -e "[.hooks.PostToolUse[] | select(any(.hooks[]; .command | contains(\"session-log.sh\"))) | .matcher][0] | test(\"(^|[|])Skill([|]|$)\")" "$root/hooks/hooks.json" >/dev/null'

# --session filters one session; bad input never fails the hook.
check "--session: only that session" '[ "$(bash "$hook" --session s2 | grep -c .)" = 0 ] && [ "$(bash "$hook" --session s1 | grep -c .)" -ge 10 ]'
echo 'not json' | bash "$hook"; rc=$?
check "bad input: exit 0" '[ $rc -eq 0 ]'

# --refused (the guards, optivem/claude-skills#653): a PreToolUse input is logged as a refused line, exit 0.
echo '{"hook_event_name":"PreToolUse","session_id":"sr","tool_name":"Bash","tool_input":{"command":"git push"}}' | bash "$hook" --refused; rc=$?
check "--refused logs a refused line" '[ $rc -eq 0 ] && jq -e "select(.session == \"sr\" and .kind == \"refused\")" "$log" >/dev/null'

# Parallel appends (optivem/claude-skills#1066): several writers at once lose and mix no line, also lines too long for one
# write of bash's own printf (about 1024 bytes). Made-up lines in a throwaway config folder.
par="$tmp/par"; mkdir -p "$par"
for w in 1 2 3 4 5 6; do
  long="$(head -c $((w * 40)) /dev/zero | tr '\0' x)"
  in="$(jq -nc --arg c "$long" --arg e "$(printf '\001%.0s' $(seq 300))" --arg w "w$w" '{hook_event_name: "PermissionDenied", session_id: $w, tool_name: "Bash", tool_input: {command: (if $w == "w3" or $w == "w6" then $e else $c end)}}')"
  ( for _ in $(seq 8); do CLAUDE_CONFIG_DIR="$par" bash "$hook" <<<"$in"; done ) &
done
wait
got="$(jq -Rc 'fromjson? | objects | 1' "$par/optivem-session.log" | grep -c .)"; lines="$(grep -c . "$par/optivem-session.log")"
check "parallel appends: 48 whole lines of 48 (got $got valid of $lines)" '[ "$got" = 48 ] && [ "$lines" = 48 ]'

# --session reads past a damaged line.
printf '%s\n' '{"session":"d","kind":"retry"}' 'made-up damaged {"session' '{"session":"d","kind":"fail"}' >"$par/optivem-session.log"
check "--session: a damaged line is skipped" '[ "$(CLAUDE_CONFIG_DIR="$par" bash "$hook" --session d | grep -c .)" = 2 ]'

echo "session-log: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
