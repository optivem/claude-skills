#!/usr/bin/env bash
# Tests for scripts/session-summary.sh (optivem/claude-skills#642): groups the session log into proposed tickets (a fail
# from one signal, the rest from --min), keeps prompts, paths and command lines out of the proposals, follows the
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

out="$(bash "$sum")"
check "no log: no proposals" '[ "$(jq -c "[.entries, (.proposals | length)]" <<<"$out")" = "[0,0]" ] && [ "$(bash "$sum" --count)" = "0 0" ]'
check "no log: not due" '[ "$(bash "$sum" --due)" = no ]'

line 10 a fail Bash 'bash "<plugin>/scripts/board.sh" -C <user>/<path>'
line 3 b fail Bash 'bash "$S/issue.sh" view secret-org/secret-repo#1'
line 3 b retry Bash 'npm test'
line 2 c retry Bash 'CI=1 npm test --grep secret'
line 2 c retry Bash './deploy-secret.sh'
line 2 c refused Bash 'rm -rf build'
line 2 b correction null 'no, the secret-file'
line 1 c correction null "that's not it"
line 1 c heavy Read '<user>/<path>'
out="$(bash "$sum")"
kinds() { jq -r '[.proposals[] | "\(.kind):\(.what // .tool // "-"):\(.count)"] | sort | join(" ")' <<<"$out"; }
check "groups: fail per script (one is enough), retry by first word, corrections together; singles under --min dropped" \
  '[ "$(kinds)" = "correction:-:2 fail:board.sh:1 fail:issue.sh:1 retry:npm:2" ]'
check "titles and bodies" '[ "$(jq -r ".proposals[] | select(.what == \"board.sh\") | .title" <<<"$out")" = "Plugin script board.sh failed 1 times in 1 session" ] && jq -e "all(.proposals[]; (.body | contains(\"## Why\") and contains(\"## Done when\")))" <<<"$out" >/dev/null'
check "nothing private in the proposals" '! grep -qi "secret\|<user>\|deploy\|that.s not it" <<<"$out"'
check "--count: entries and proposals" '[ "$(bash "$sum" --count)" = "9 4" ]'
out="$(bash "$sum" --min 1)"
check "--min 1: single signals proposed too" '[ "$(jq ".proposals | length" <<<"$out")" = 7 ]'
out="$(bash "$sum" --since 5)"
check "--since 5: older entries left out" '[ "$(jq ".entries" <<<"$out")" = 8 ] && ! jq -e "any(.proposals[]; .what == \"board.sh\")" <<<"$out" >/dev/null'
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
printf "%s\n" "$(t 1)" >"$HOME/.claude/optivem-session-summary.last"; line 0 d fail Bash 'bash "$S/board.sh"'
check "after --done: only the new entry" '[ "$(bash "$sum" --count)" = "1 1" ]'
check "never writes the log" '[ "$(grep -c . "$log")" = 10 ]'

echo "session-summary: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
