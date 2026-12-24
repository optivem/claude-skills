#!/usr/bin/env bash
# Tests for the live warning of scripts/session-log.sh (optivem/claude-skills#641): a failed plugin script whose output
# has its own error line prints a systemMessage for the user, with home paths cleaned; a usage error (exit 2), a GitHub
# 404/422/5xx, a test summary, a refused claim of a taken ticket (optivem/claude-skills#933), a failure without the script's own error line, a non-plugin failure and other events print nothing.
# Run: bash scripts/tests/session-log-warn.test.sh
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
hook="$root/scripts/session-log.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" TMPDIR="$tmp"; unset CLAUDE_CONFIG_DIR OPTIVEM_HEAVY_TOKENS; mkdir -p "$HOME/.claude"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  | $out"; fi; }
pc="bash \"$HOME/.claude/plugins/cache/claude-skills/optivem/2.25.1/scripts/status.sh\" -C $HOME/work/secret-repo"
fails() { # <session> <command> <error output>: the hook's stdout for a failed Bash call
  jq -nc --arg s "$1" --arg c "$2" --arg e "$3" \
    '{hook_event_name: "PostToolUseFailure", session_id: $s, cwd: "/x", tool_name: "Bash", tool_input: {command: $c}, error: $e}' \
    | bash "$hook"; }

out="$(fails s1 "$pc" "$(printf 'Exit code 1\nstatus.sh: no board in %s/work/secret-repo' "$HOME")")"
check "plugin script failing: a systemMessage" '[ "$(jq -r .systemMessage <<<"$out")" = "optivem: plugin script status.sh failed: status.sh: no board in <user>/<path>" ]'
check "the message keeps no home path or repo name" '! grep -q "secret-repo\|$HOME" <<<"$out"'
check "the failure is still logged" 'grep -q "\"kind\":\"fail\"" "$HOME/.claude/optivem-session.log"'
out="$(fails s2 'bash "$S/issue.sh" view a/b#1' "$(printf 'Exit code 1\noptivem: gh is not logged in')")"
check "\$S/<script>.sh with an optivem: line: a systemMessage" '[ "$(jq -r .systemMessage <<<"$out")" = "optivem: plugin script failed: optivem: gh is not logged in" ]'
out="$(fails s3 "$pc" "$(printf 'status.sh: unknown argument: --x\nExit code 2')")"
check "usage error (exit 2): nothing shown" '[ -z "$out" ]'
out="$(fails s4 "$pc" "$(printf 'Exit code 1\nstatus.sh: issue not found (HTTP 404)')")"
check "GitHub 404: nothing shown" '[ -z "$out" ]'
out="$(fails s8 "$pc" "$(printf 'Exit code 1\nstatus.test: 3 passed, 1 failed')")"
check "a test summary: nothing shown" '[ -z "$out" ]'
out="$(fails s9 'bash "$S/issue.sh" claim a/b#1 --run a/b#2' "$(printf 'Exit code 4\noptivem: a/b#1 is taken: run a/b#3 holds it; skip it')")"
check "a taken claim: nothing shown" '[ -z "$out" ]'
out="$(fails s10 "$pc" "$(printf 'Exit code 1\nstatus.sh: gh failed (HTTP 502)')")"
check "GitHub 5xx: nothing shown" '[ -z "$out" ]'
out="$(fails s11 "$pc" "$(printf 'Exit code 1\nstatus.sh: broken\nstatus.test: 3 passed, 1 failed')")"
check "a real error beside a summary line still warns" '[ "$(jq -r .systemMessage <<<"$out")" = "optivem: plugin script status.sh failed: status.sh: broken" ]'
out="$(fails s5 "$pc; diff a b" "$(printf 'Exit code 1\n< a\n> b')")"
check "no error line of the script: nothing shown" '[ -z "$out" ]'
out="$(fails s6 "npm test" "$(printf 'Exit code 1\noptivem: not ours')")"
check "non-plugin command: nothing shown" '[ -z "$out" ]'
out="$(jq -nc '{hook_event_name: "UserPromptSubmit", session_id: "s7", prompt: "no, the other one"}' | bash "$hook")"
check "other events: nothing shown" '[ -z "$out" ]'

echo "session-log-warn: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
