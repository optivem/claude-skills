#!/usr/bin/env bash
# Tests for scripts/session-summary.sh (optivem/claude-skills#642): groups the session log into proposed tickets (a fail
# from one signal, the rest from --min; one proposal a signal, at most --max), keeps prompts, paths and command lines out of the proposals, follows the
# improvementFiling setting (off: no proposals), and --count, --due, --done and --since work. No network.
# Run: bash scripts/tests/session-summary.test.sh
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
sum="$root/scripts/session-summary.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; unset CLAUDE_CONFIG_DIR; mkdir -p "$HOME/.claude" "$tmp/work"; cd "$tmp/work" || exit 1
log="$HOME/.claude/optivem-session.log"
pass=0; fail=0; out=""
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "$out" | sed 's/^/  | /'; fi; }
t() { date -u -d "@$(( $(date -u +%s) - $1 * 86400 ))" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$(( $(date -u +%s) - $1 * 86400 ))" +%Y-%m-%dT%H:%M:%SZ; }
line() { # <days ago> <session> <kind> <tool|null> <summary>
  jq -nc --arg t "$(t "$1")" --arg s "$2" --arg k "$3" --arg tool "$4" --arg m "$5" \
    '{time: $t, session: $s, kind: $k, tool: (if $tool == "null" then null else $tool end), summary: $m}' >>"$log"; }
failed() { # <days ago> <session> <script> <error> <summary>: a fail line with the script and its error
  line "$1" "$2" fail Bash "$5"
  tail -n 1 "$log" | jq -c --arg n "$3" --arg e "$4" '. + {script: $n, error: $e}' >"$tmp/l"
  sed -i '$d' "$log"; cat "$tmp/l" >>"$log"; }

out="$(bash "$sum")"
check "no log: no proposals" '[ "$(jq -c "[.entries, (.proposals | length)]" <<<"$out")" = "[0,0]" ] && [ "$(bash "$sum" --count)" = "0 0" ]'
check "no log: not due" '[ "$(bash "$sum" --due)" = no ]'

failed 10 a status 'status.sh: no board' 'bash "<plugin>/scripts/status.sh" -C <user>/<path>'
failed 3 b issue 'optivem: could not read secret-org/secret-repo#1' 'bash "$S/issue.sh" view secret-org/secret-repo#1'
line 3 b retry Bash 'git pull'
line 2 c retry Bash 'CI=1 git push secret'
line 2 c retry Bash './deploy-secret.sh'
line 2 c refused Bash 'rm -rf build'
line 2 b correction null 'no, the secret-file'
line 1 c correction null "that's not it"
line 1 c heavy Read '<user>/<path>'
out="$(bash "$sum" --min 2)"
kinds() { jq -r '[.proposals[] | "\(.kind):\(.what // .tool // "-"):\(.count)"] | sort | join(" ")' <<<"$out"; }
check "groups: fail per script (one is enough), retry per tool, corrections together; singles under --min dropped" \
  '[ "$(kinds)" = "correction:-:2 fail:issue.sh:1 fail:status.sh:1 retry:Bash:3" ]'
check "titles and bodies" '[ "$(jq -r ".proposals[] | select(.what == \"status.sh\") | .title" <<<"$out")" = "Plugin script status.sh failed 1 times in 1 session" ] && jq -e "all(.proposals[]; (.body | contains(\"## Why\") and contains(\"## Done when\")))" <<<"$out" >/dev/null'
check "nothing private in the proposals" '! grep -qi "secret\|<user>\|deploy\|that.s not it" <<<"$out"'
check "the body splits by command" 'jq -e "any(.proposals[]; .kind == \"retry\" and (.body | contains(\"By command: git 2, other 1.\")))" <<<"$out" >/dev/null'
check "--count: the smallest count is 5 by default" '[ "$(bash "$sum" --count)" = "9 2" ]'
out="$(bash "$sum" --min 1)"
check "--min 1: single signals proposed too" '[ "$(jq ".proposals | length" <<<"$out")" = 6 ]'
out="$(bash "$sum" --min 1 --max 3)"
check "--max: the heaviest, and how many were left out" '[ "$(jq -c "[(.proposals | length), .leftOut, .proposals[0].count]" <<<"$out" | tr -d "\r")" = "[3,3,3]" ]'
out="$(bash "$sum" --since 5)"
check "--since 5: older entries left out" '[ "$(jq ".entries" <<<"$out")" = 8 ] && ! jq -e "any(.proposals[]; .what == \"status.sh\")" <<<"$out" >/dev/null'
check "filing defaults to the plugin default" '[ "$(jq -r .filing <<<"$out")" = "$(jq -r .improvementFiling "$root/config/defaults.json")" ]'
echo '{"improvementFiling": "auto"}' >"$HOME/.claude/optivem.json"
check "filing auto from the setting" '[ "$(bash "$sum" | jq -r .filing)" = auto ]'
echo '{"improvementFiling": "off"}' >"$HOME/.claude/optivem.json"
out="$(bash "$sum")"
check "filing off: no proposals" '[ "$(jq -c "[.filing, (.proposals | length)]" <<<"$out")" = "[\"off\",0]" ]'
rm -f "$HOME/.claude/optivem.json"

# Periodic: due with new entries and no summary yet; --done marks it; the next window starts there.
check "due: never summarized" '[ "$(bash "$sum" --due)" = yes ]'
bash "$sum" --done
check "--done: not due, empty window" '[ "$(bash "$sum" --due)" = no ] && [ "$(bash "$sum" --count)" = "0 0" ]'
printf '%s\n' "$(t 8)" >"$HOME/.claude/optivem-session-summary.last"
check "a week since the last summary and new entries: due" '[ "$(bash "$sum" --due)" = yes ]'
check "--due 30: not due yet" '[ "$(bash "$sum" --due 30)" = no ]'
bash "$sum" --since x 2>/dev/null; rc=$?
check "bad --since: exit 2" '[ $rc -eq 2 ]'
printf "%s\n" "$(t 1)" >"$HOME/.claude/optivem-session-summary.last"; failed 0 d status 'status.sh: no board' 'bash "$S/status.sh"'
check "after --done: only the new entry" '[ "$(bash "$sum" --count)" = "1 1" ]'
check "never writes the log" '[ "$(grep -c . "$log")" = 10 ]'

# What a proposal may name (optivem/claude-skills#913).
rm -f "$HOME/.claude/optivem-session-summary.last"; : >"$log"
failed 1 a '' 'optivem: brief: no commit command set' 'cd <user>/<path> && bash "$S/brief.sh" commit-cmd .'
failed 1 a build 'optivem: nope' 'bash scripts/build.sh'
line 1 a fail Bash 'cd <user>/<path> && git rev-parse HEAD'
line 1 a fail Bash 'bash "$S/status.sh"'
line 1 b fail Bash 'run bash "$S/sync.sh"'
out="$(bash "$sum")"
check "fail: only a plugin script with its error line; a leading cd is skipped; old lines parse" \
  '[ "$(kinds)" = "fail:brief.sh:1" ] && [ "$(jq .entries <<<"$out")" = 5 ]'
check "fail: the body carries the error line" 'jq -e ".proposals[0].body | contains(\"optivem: brief: no commit command set\")" <<<"$out" >/dev/null'
: >"$log"
line 1 a refused Bash 'cd <user>/<path> && rm -rf build'
line 1 b refused Bash 'cd "<user>/<path>"; rm -rf dist'
line 1 a refused Bash 'for x in a b; do made-up-word; done'
line 1 a refused Bash 'do something'
line 1 a retry Bash 'cd <user>/<path>'
line 1 a retry Bash 'bash scripts/private-name.sh'
out="$(bash "$sum" --min 2)"
check "one proposal a signal, whatever the commands" '[ "$(kinds)" = "refused:Bash:4 retry:Bash:2" ]'
check "only a program or a plugin script is named" 'jq -e "any(.proposals[]; .body | contains(\"By command: other 2, rm 2.\"))" <<<"$out" >/dev/null && ! grep -q "private-name\|made-up-word\|By command: .*do " <<<"$out"'
: >"$log"
for s in a b; do
  line 1 "$s" heavy Read '<user>/<path>'
  tail -n 1 "$log" | jq -c '. + {skill: "implement"}' >"$tmp/l"; sed -i '$d' "$log"; cat "$tmp/l" >>"$log"
done
line 1 c heavy Read '<user>/<path>'
out="$(bash "$sum" --min 2)"
check "heavy: one proposal a tool, the skills in its body" \
  '[ "$(jq -r "[.proposals[].title] | join(\"; \")" <<<"$out" | tr -d "\r")" = "Token-heavy Read results (3 times)" ] && jq -e ".proposals[0].body | contains(\"By skill: implement 2, no skill 1.\")" <<<"$out" >/dev/null'

# A damaged line (optivem/claude-skills#1066): the valid lines are read, the damaged ones counted, never printed.
: >"$log"; rm -f "$HOME/.claude/optivem-session-summary.last"
line 1 a retry Bash 'git pull'
printf '%s\n' 'made-up-private-tail" "kind": "retry"}' >>"$log"
printf '%s\n' '{"time":"made-up-private-cut' '' >>"$log"
line 1 b retry Bash 'git pull'
err="$tmp/err"
out="$(bash "$sum" --min 2 2>"$err")"; rc=$?
check "damaged lines: the valid ones are read" '[ $rc -eq 0 ] && [ "$(kinds)" = "retry:Bash:2" ] && [ "$(jq .entries <<<"$out")" = 2 ]'
out="$(cat "$err")"
check "damaged lines: their count and numbers, never their content" 'grep -q "skipped 2 damaged lines (2, 3)" "$err" && ! grep -q made-up-private "$err"'
out="$(bash "$sum" --min 2 --count 2>"$err")"
check "--count: same line on stdout, the skips on stderr" '[ "$out" = "2 1" ] && grep -q "skipped 2 damaged" "$err"'
out="$(bash "$sum" --due 2>"$err")"
check "--due: a damaged line does not answer no" '[ "$out" = yes ] && grep -q "skipped 2 damaged" "$err"'

# A real read failure shows jq's own message: a jq that cannot read the log.
mkdir -p "$tmp/bin"; real="$(command -v jq)"
printf '%s\n' '#!/usr/bin/env bash' 'case "$*" in *optivem-session.log*) echo "jq: error: made-up read failure" >&2; exit 2 ;; esac' "exec \"$real\" \"\$@\"" >"$tmp/bin/jq"
chmod +x "$tmp/bin/jq"
for a in "" --count --due; do
  out="$(PATH="$tmp/bin:$PATH" bash "$sum" $a 2>&1)"; rc=$?
  check "read failure ${a:-report}: exit 1 with jq's message" '[ $rc -eq 1 ] && grep -q "made-up read failure" <<<"$out" && grep -q "could not read" <<<"$out"'
done

echo "session-summary: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
