#!/usr/bin/env bash
# Tests for scripts/actions-status.sh (optivem/claude-skills#269) against a copy of scripts/ with a stub actions.sh:
# no custom command -> actions.sh; a custom command gets `--repo <repo>` in single-repo mode and as configured
# otherwise; a command that outlives --timeout, or exits non-zero, gives one line on stderr and actions.sh's output. No network.
# Run: bash scripts/tests/actions-status.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; mkdir -p "$HOME/.claude" "$tmp/s"
cp "$scripts"/*.sh "$tmp/s/"; cp -r "$scripts/../config" "$tmp/config" 2>/dev/null
printf '#!/usr/bin/env bash\necho "builtin $*"\n' >"$tmp/s/actions.sh"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }
setcmd() { printf '{"actionsStatusCommand": %s}\n' "$1" >"$HOME/.claude/optivem.json"; }
run() { bash "$tmp/s/actions-status.sh" "$@" 2>"$tmp/err"; }

rm -f "$HOME/.claude/optivem.json"
out="$(run --repo o/r)"
check "no custom command: actions.sh for the repo" '[ "$out" = "builtin --repo o/r" ] && [ ! -s "$tmp/err" ]'

setcmd '"echo custom"'
out="$(run --repo o/r)"
check "single-repo mode appends --repo to the custom command" '[ "$out" = "custom --repo o/r" ]'
out="$(run)"
check "workspace mode runs the command as configured" '[ "$out" = "custom" ]'

setcmd '"sleep 5; echo late"'
start=$SECONDS; out="$(run --repo o/r --timeout 1)"
check "a slow command times out and falls back to actions.sh" '[ "$out" = "builtin --repo o/r" ] && grep -q "timed out after 1s; using actions.sh for o/r" "$tmp/err"'
check "the timeout is enforced (well under the command's 5 s)" '[ $((SECONDS - start)) -lt 5 ]'

setcmd '"false"'
out="$(run --repo o/r)"
check "a failing command falls back with one line" '[ "$out" = "builtin --repo o/r" ] && grep -q "failed (exit 1); using actions.sh" "$tmp/err"'

echo "actions-status.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
