#!/usr/bin/env bash
# Tests for scripts/smoke-test.sh (optivem/claude-skills#1114) with a stub command: green, red, stopped halfway or
# otherwise not run, none named; and the rules that call it. No network. Run: bash scripts/tests/smoke-test.test.sh
# Covers: scripts/smoke-test.sh config/defaults.json config/schema.json skills/issues/implement/end-of-run.md skills/issues/implement/schedule.md skills/issues/fix-pipelines/SKILL.md skills/issues/unblock/SKILL.md skills/maintenance/setup/SKILL.md agents/implementer.md
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export HOME="$tmp/home"; mkdir -p "$HOME"
repo="$tmp/repo"; mkdir -p "$repo/.claude" "$repo/sub"; git -C "$repo" init -q

ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; }
name() { printf '%s' "$1" | jq -Rs '{smokeTest: .}' > "$repo/.claude/optivem.json"; }
# check <name> <exit> <answer prefix> [args...]
check() {
  local what="$1" want="$2" answer="$3"; shift 3
  [ $# -gt 0 ] || set -- -C "$repo"
  out="$(bash "$src/scripts/smoke-test.sh" "$@" 2>"$tmp/err")"; rc=$?
  if [ "$rc" -eq "$want" ] && [[ "$out" == "$answer"* ]] && [ "$(wc -l <<<"$out")" -eq 1 ]; then ok
  else bad "$what: exit $rc (want $want), answer '$out' (want '$answer...'), err: $(cat "$tmp/err")"; fi
}

check "none named: no settings file" 0 "none:"
echo '{"smokeTest": null}' > "$repo/.claude/optivem.json"
check "none named: null" 0 "none:"

name 'echo flows; true'
check "green" 0 "green:"
grep -qx flows "$tmp/err" && ok || bad "the command's output goes to stderr"
name 'test -d sub'
check "green: runs from the clone's root, also when called from a subfolder" 0 "green:" -C "$repo/sub"

name 'exit 1'
check "red" 1 "red: exit 1"
name 'false | true; exit 7'
check "red: any other failing exit" 1 "red: exit 7"

name 'echo flow 1; kill -TERM $$; echo flow 2'
check "stopped halfway by a signal: not run" 3 "not run:"
name 'exit 124'
check "timed out: not run" 3 "not run: timed out"
name 'no-such-smoke-command-1114'
check "command not found: not run" 3 "not run:"
name '   '
check "blank command: not run" 3 "not run:"
echo '{broken' > "$repo/.claude/optivem.json"
check "unreadable settings: not run, never none" 3 "not run:"
mkdir "$tmp/plain"
check "not a clone: not run, never none" 3 "not run:" -C "$tmp/plain"
out="$(bash "$src/scripts/smoke-test.sh" --nope 2>/dev/null)"; [ $? -eq 2 ] && ok || bad "bad arguments exit 2"

jq -e '.smokeTest == null and has("smokeTest")' "$src/config/defaults.json" >/dev/null && ok || bad "default is null"
echo '{"smokeTest": "npm run smoke"}' > "$tmp/good.json"
bash "$src/scripts/config.sh" --validate "$tmp/good.json" >/dev/null 2>&1 && ok || bad "schema accepts a command"
echo '{"smokeTest": ""}' > "$tmp/bad.json"
bash "$src/scripts/config.sh" --validate "$tmp/bad.json" >/dev/null 2>&1 && bad "schema refuses an empty command" || ok

has() { grep -qF -- "$2" "$src/$3" && ok || bad "$1: '$2' not in $3"; }
has "deploy rule calls the script" 'smoke-test.sh" -C <clone dir>' skills/issues/implement/end-of-run.md
has "deploy rule: only green or none deploys" 'Deploy only on `green` or `none`' skills/issues/implement/end-of-run.md
has "mid-run workflow runs point to the deploy rule" '**Smoke test before every deploy**' skills/issues/implement/schedule.md
has "workers run it before a deploy" 'smoke-test.sh" -C <repo>' agents/implementer.md
has "setup offers a smoke test" '**Smoke test** (`smokeTest`' skills/maintenance/setup/SKILL.md
has "fix-pipelines points to the deploy rule" "**Smoke test before every deploy**" skills/issues/fix-pipelines/SKILL.md
has "unblock points to the deploy rule" "**Smoke test before every deploy**" skills/issues/unblock/SKILL.md

echo "smoke-test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
