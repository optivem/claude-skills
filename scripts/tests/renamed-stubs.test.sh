#!/usr/bin/env bash
# Old command names (optivem/claude-skills#184): a thin stub skill per real old name, which only says it was renamed and
# names the new command (no auto-run, no scripts), with a one-line deprecated description. No stubs for guessed names.
# Run: bash scripts/tests/renamed-stubs.test.sh
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }

stub() { # <path under skills/> <old name> <new command>
  local f="$src/skills/$1/SKILL.md" old="$2" new="$3" fm body
  check "$old: stub exists" '[ -f "$f" ]'
  [ -f "$f" ] || return 0
  fm="$(awk '/^---$/{n++; next} n==1' "$f")"; body="$(awk '/^---$/{n++; next} n>=2' "$f")"
  check "$old: name" 'grep -qx "name: $old" <<<"$fm"'
  check "$old: one-line deprecated description naming $new" '[ "$(grep -c "^description:" <<<"$fm")" -eq 1 ] && grep -qF "description: \"Deprecated: renamed to $new" <<<"$fm"'
  check "$old: user-only (no description loaded into sessions)" 'grep -qx "disable-model-invocation: true" <<<"$fm"'
  check "$old: body says renamed and names $new" 'grep -qF "\`/optivem:$old\` was renamed to \`$new\`" <<<"$body"'
  check "$old: body runs nothing" '! grep -qE "\\\$S|bash |ARGUMENTS|follow .*SKILL.md" <<<"$body"'
}
stub issues/implement-issues implement-issues /optivem:implement
stub issues/create-issues create-issues /optivem:create
stub maintenance/update update "/optivem:setup --update"

out="$(find "$src/skills" -name SKILL.md -path '*implement-tickets*')"
check "no stub for a guessed name (implement-tickets)" '[ -z "$out" ]'

echo "renamed-stubs: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
