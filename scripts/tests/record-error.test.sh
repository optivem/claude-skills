#!/usr/bin/env bash
# Tests for scripts/record-error.sh: feeds PostToolUseFailure hook JSON and checks that a failed call of a plugin
# script is logged with home paths cleaned and the script's own error line as its error, an unrelated failure or one
# whose failing part is not a plugin script (a diff, a usage error, a GitHub 404) is not, the improvementFiling "off"
# setting stops logging, and --count / --report / --clear work. Run: bash scripts/tests/record-error.test.sh
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
hook="$root/scripts/record-error.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; mkdir -p "$HOME/.claude" "$tmp/cwd"
log="$HOME/.claude/optivem-errors.log"
pass=0; fail=0
ok() { pass=$((pass + 1)); }
no() { fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; }

feed() {  # $1 command, $2 error text
  jq -n --arg c "$1" --arg e "$2" --arg cwd "$tmp/cwd" \
    '{hook_event_name:"PostToolUseFailure", cwd:$cwd, tool_name:"Bash", tool_input:{command:$c}, error:$e}' | bash "$hook"
}
lines() { local n; n="$(grep -c . "$log" 2>/dev/null)"; echo "${n:-0}"; }

[ "$(bash "$hook" --log)" = "$log" ] && ok || no "--log prints $log"
[ "$(bash "$hook" --count)" = "0 0" ] && ok || no "--count without a log is 0 0"

# A plugin script from the install cache, with home paths in the command and the error.
feed 'bash "/c/Users/bob/.claude/plugins/cache/claude-skills/optivem/2.12.1/scripts/status.sh" -C /c/Users/bob/work/private-repo' \
     $'Exit code 1\nstatus.sh: no board in C:\\Users\\bob\\work\\private-repo\\x.md'
[ "$(lines)" = 1 ] && ok || no "a plugin cache script failure is logged"
e="$(tail -n 1 "$log")"
[ "$(jq -r .script <<<"$e")" = status ] && ok || no "script is status: $e"
[ "$(jq -r .exit <<<"$e")" = 1 ] && ok || no "exit code 1: $e"
[ "$(jq -r .error <<<"$e")" = 'status.sh: no board in <user>/<path>' ] && ok || no "error line cleaned: $e"
if grep -qi 'bob\|private-repo' <<<"$e"; then no "the user name or a private repo name is kept: $e"; else ok; fi
[ "$(jq -r .version <<<"$e")" = "$(jq -r .version "$root/.claude-plugin/plugin.json")" ] && ok || no "plugin version: $e"

# The skill convention: S="<plugin>/skills/<group>/<skill>/../../../scripts"; bash "$S/<script>.sh".
feed "S=\"$root/skills/issues/implement/../../../scripts\"; bash \"\$S/sync.sh\" --release $HOME/repo" $'Exit code 7
optivem: the push was refused'
[ "$(lines)" = 2 ] && ok || no "a \$S/<script>.sh failure is logged"
e="$(tail -n 1 "$log")"
[ "$(jq -r .skill <<<"$e")" = implement ] && ok || no "skill is implement: $e"
[ "$(jq -r .script <<<"$e")" = sync ] && ok || no "script is sync: $e"
if grep -qF "$tmp" <<<"$e"; then no "the home path is kept: $e"; else ok; fi
case "$(jq -r .command <<<"$e")" in *'<plugin>/skills/issues/implement'*'--release <user>/<path>'*) ok ;; *) no "command cleaned: $e" ;; esac

# Unrelated failures are ignored: the user's build, an ad-hoc ls, an unknown $S script.
feed 'npm test' $'Exit code 1\n3 failing'
feed 'ls /c/Users/bob/work/*.log' $'Exit code 2\nNo such file'
feed 'bash "$S/not-a-plugin-script.sh"' 'Exit code 1'
feed 'bash scripts/build.sh' 'Exit code 1'
# A failure whose failing part is not a plugin script (optivem/claude-skills#528): a diff of two plugin files, a chain
# where git or gh failed, a usage error (exit 2), a wrong ref Claude passed (GitHub 404 / 422).
feed 'diff "/c/Users/bob/.claude/plugins/cache/claude-skills/optivem/2.15.0/skills/issues/refine/SKILL.md" "/c/Users/bob/.claude/plugins/cache/claude-skills/optivem/2.16.0/skills/issues/refine/SKILL.md"'      $'Exit code 1
30c30
< old
---
> new'
feed 'bash "$S/workspace.sh" | grep x; git remote get-url origin && bash "$S/issue.sh" visibility bob/private-repo'      $'Exit code 1
https://github.com/bob/private-repo.git
gh: Not Found (HTTP 404)'
feed 'bash "$S/issue.sh" visibility bob/private-repo' $'Exit code 1
optivem: could not read bob/private-repo
gh: Not Found (HTTP 404)'
feed 'bash "$S/issue.sh" search bob/private-repo' $'Exit code 1
optivem: search failed: Validation Failed (HTTP 422)'
feed 'bash "$S/issue.sh" view nope' $'Exit code 2
optivem: 'nope' is not an issue ref (owner/repo#N)'
[ "$(lines)" = 2 ] && ok || no "unrelated failures are not logged ($(lines) lines)"
# A gate or test run through quiet-run.sh, a 404 for an issue read, and a later call's error in a compound command are
# not plugin errors (optivem/claude-skills#750).
feed 'bash "$S/quiet-run.sh" --log /tmp/x.log -- bash scripts/tests/prework.test.sh' $'Exit code 1\nquiet-run: exit 1; full log: /tmp/x.log (9 lines)\nFAIL: a test'
feed 'bash "$S/quiet-run.sh" --log /tmp/x.log -- false; bash "$S/sync.sh" .' $'Exit code 1\nquiet-run: exit 1; full log: /tmp/x.log (0 lines)'
feed 'bash "$S/issue.sh" view bob/repo#999999' $'Exit code 1\noptivem: could not read bob/repo#999999\nGraphQL: Could not resolve to an issue or pull request with the number of 999999.'
feed 'bash "$S/version.sh" read bob/repo#999999' $'Exit code 1\nversion.sh: HTTP 404: no such issue'
feed 'bash "$S/brief.sh" commit-cmd . | head -3; gh issue view 1 --json nope' $'Exit code 1\noptivem: brief: no commit command set\nUnknown JSON field: "nope"'
[ "$(lines)" = 2 ] && ok || no "gate, 404 and other-call failures are not logged ($(lines) lines)"
# quiet-run's own failure is still logged, and so is a plugin script that fails last in a compound command.
feed 'bash "$S/quiet-run.sh" --log /nodir/x.log -- true' $'Exit code 1\nquiet-run.sh: cannot write the log'
feed 'git status; bash "$S/sync.sh" .' $'Exit code 1\noptivem: sync: pull failed'
[ "$(lines)" = 4 ] && ok || no "quiet-run's own failure and a last plugin failure are logged ($(lines) lines)"
# restore the log to its earlier two lines for the counts below
head -n 2 "$log" > "$log.tmp" && mv "$log.tmp" "$log"

# Same error twice groups into one entry.
feed 'bash "/c/Users/bob/.claude/plugins/cache/claude-skills/optivem/2.12.1/scripts/status.sh"' \
     $'Exit code 1\nstatus.sh: no board in C:\\Users\\bob\\work\\other\\y.md'
[ "$(bash "$hook" --count)" = "3 2" ] && ok || no "--count is '3 2': $(bash "$hook" --count)"
r="$(bash "$hook" --report)"
[ "$(jq -r '.[0] | "\(.count) \(.script)"' <<<"$r" | tr -d '\r')" = "2 status" ] && ok || no "--report groups the status errors first: $r"

# improvementFiling "off" stops logging.
echo '{"improvementFiling":"off"}' > "$HOME/.claude/optivem.json"
feed 'bash "$S/status.sh"' $'Exit code 1
status.sh: no board'
[ "$(lines)" = 3 ] && ok || no "improvementFiling off logs nothing"
rm -f "$HOME/.claude/optivem.json"

# The error is the script's own last error line, not the first line of the combined output; its script names it.
feed 'git remote get-url origin && bash "$S/sync.sh" --repo x && bash "$S/status.sh"'      $'Exit code 1
https://github.com/bob/private-repo.git
Already up to date.
status.sh: no repo board
done'
e="$(tail -n 1 "$log")"
[ "$(lines)" = 4 ] && ok || no "a plugin script's own error line is logged ($(lines) lines)"
[ "$(jq -r .error <<<"$e")" = 'status.sh: no repo board' ] && ok || no "error is the script's own line: $e"
[ "$(jq -r .script <<<"$e")" = status ] && ok || no "script is the one whose line it is: $e"

# Not plugin errors (optivem/claude-skills#912): a test's own summary line, a claim refused because the ticket is
# taken, GitHub answering 5xx, and a unit test run in the same command as a plugin script (its output, meant to fail).
bash "$hook" --clear
feed 'bash "$S/sync.sh" . && bash scripts/tests/sync.test.sh' $'Exit code 1\nsync: 19 passed, 0 failed'
[ "$(lines)" = 0 ] && ok || no "a test summary line is not logged ($(lines) lines)"
feed 'bash "$S/issue.sh" claim bob/repo#1 --run bob/repo#2 --verify' $'Exit code 4\noptivem: bob/repo#1 is taken: claimed by run bob/repo#3 at 2026-12-20; skip it'
[ "$(lines)" = 0 ] && ok || no "a taken claim is not logged ($(lines) lines)"
feed 'bash "$S/issue.sh" view bob/repo#1' $'Exit code 1\noptivem: could not read bob/repo#1\nHTTP 503: No server is currently available to service your request. (https://api.github.com/repos/bob/repo/issues/1)'
feed 'bash "$S/issue.sh" view bob/repo#1' $'Exit code 1\noptivem: could not read bob/repo#1\ngh: Server Error (HTTP 502)'
[ "$(lines)" = 0 ] && ok || no "a GitHub 5xx answer is not logged ($(lines) lines)"
feed 'bash "$S/issue-body.sh" bob/repo#1 --append-section d.md && bash scripts/tests/record-error.test.sh' $'Exit code 1\noptivem: bob/repo#1: section appended\nFAIL: a taken claim is not logged (1 lines)\nrecord-error: 40 passed, 1 failed'
feed 'bash "$S/issue-body.sh" bob/repo#1 --append-section d.md; npm test' $'Exit code 1\nrecord-error: 40 passed, 1 failed'
[ "$(lines)" = 0 ] && ok || no "a unit test's output after a plugin script is not logged ($(lines) lines)"
# A real plugin script error is still logged, also next to a test summary or a claim of its own.
feed 'bash "$S/sync.sh" .' $'Exit code 1\nsync.sh: pull failed\nsync: 19 passed, 0 failed'
[ "$(lines)" = 1 ] && [ "$(tail -n 1 "$log" | jq -r .error)" = 'sync.sh: pull failed' ] && ok || no "a real error beside a test summary is logged"
feed 'bash "$S/issue.sh" claim bob/repo#1' $'Exit code 1\noptivem: could not read the comments of bob/repo#1'
[ "$(lines)" = 2 ] && ok || no "a failed claim that is not 'taken' is logged ($(lines) lines)"

# The script an entry names (optivem/claude-skills#1064): the one its error line names, else the command's only plugin
# script, else none; never a script picked by its place in the command, and never one the plugin does not have.
logged() { bash "$hook" --clear; feed "$1" "$2"; tail -n 1 "$log" | jq -r .script | tr -d '\r'; }
s="$(logged 'bash "$S/run-log.sh" start gate; bash "$S/lane-clone.sh" delete x' $'Exit code 3\noptivem: lane-clone.sh: x has a stash, so it is not deleted')"
[ "$s" = lane-clone ] && ok || no "'optivem: <script>.sh:' names the script: $s"
s="$(logged 'bash "$S/run-log.sh" start gate; bash "$S/review-record.sh" x' $'Exit code 1\noptivem: no review is recorded')"
[ "$s" = null ] && ok || no "no script named, two in the command: none: $s"
s="$(logged 'bash scripts/commit-stage-local.sh; bash "$S/review-record.sh" x' $'Exit code 1\noptivem: no review is recorded')"
[ "$s" = review-record ] && ok || no "a script of the user's repo is not picked: $s"
s="$(logged 'bash scripts/status.sh; bash "$S/review-record.sh" x' $'Exit code 1\noptivem: no review is recorded')"
[ "$s" = review-record ] && ok || no "nor a user's script with a plugin script's name: $s"
s="$(logged "bash \"$root/scripts/sync.sh\" . && bash \"\$S/sync.sh\" ." $'Exit code 1\noptivem: the push was refused')"
[ "$s" = sync ] && ok || no "one plugin script, named twice: $s"
s="$(logged 'bash "$S/sync.sh" .' $'Exit code 1\noptivem: commit-stage-local.sh: failed')"
[ "$s" = null ] && ok || no "a script the plugin does not have is never logged: $s"

# A log that cannot be read is not "no errors".
echo 'damaged' > "$log"
out="$(bash "$hook" --count 2>"$tmp/count.err")"; rc=$?
[ "$rc" -ne 0 ] && [ -z "$out" ] && grep -q 'record-error.sh: cannot read' "$tmp/count.err" && ok || no "--count on a damaged log fails with a message: rc=$rc out=$out"
out="$(bash "$hook" --report 2>"$tmp/report.err")"; rc=$?
[ "$rc" -ne 0 ] && [ -z "$out" ] && grep -qF "record-error.sh: cannot read $log (see above): fix it, or empty it with --clear" "$tmp/report.err" && ok || no "--report on a damaged log fails with a message: rc=$rc out=$out"

bash "$hook" --clear
[ "$(bash "$hook" --count)" = "0 0" ] && [ ! -s "$log" ] && ok || no "--clear empties the log"

# Not JSON or no command: nothing logged, exit 0.
echo 'not json' | bash "$hook" && ok || no "bad input exits 0"
[ ! -s "$log" ] && ok || no "bad input logs nothing"

# hooks.json routes failed Bash and PowerShell calls to the logger.
m="$(jq -r '.hooks.PostToolUseFailure[]? | select(any(.hooks[]; .command | contains("record-error.sh"))) | .matcher' "$root/hooks/hooks.json")"
for t in Bash PowerShell; do
  if [ -n "$m" ] && printf '%s' "$t" | grep -Eq "^(${m})\$"; then ok; else no "hooks.json PostToolUseFailure matcher '$m' misses $t"; fi
done

echo "record-error: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
