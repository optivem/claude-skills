#!/usr/bin/env bash
# Tests for scripts/deploy-errors.sh (no network, no real waiting). Run: bash scripts/tests/deploy-errors.test.sh
# Covers: scripts/config.sh config/defaults.json
# A new kind, a doubled kind, no rise, and every way the errors can be unknown (optivem/claude-skills#1115).
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf 'rc=%s\n%s\n' "$rc" "$out" | sed 's/^/  | /'; fi; }

export HOME="$tmp/home"; mkdir -p "$HOME" "$tmp/bin"
# The stubbed sleep records the seconds asked for and returns at once.
printf '#!/usr/bin/env bash\necho "$1" >> "%s/slept"\n' "$tmp" > "$tmp/bin/sleep"; chmod +x "$tmp/bin/sleep"
PATH="$tmp/bin:$PATH"
repo="$tmp/repo"; mkdir -p "$repo/.claude"; git -C "$repo" init -q
saved="$repo/.git/optivem-deploy-errors-before.tsv"
# The product's command prints errors.txt; a test writes that file.
settings() { printf '%s\n' "$1" > "$repo/.claude/optivem.json"; }
settings '{"errorsCommand": "cat errors.txt"}'
errors() { : > "$repo/errors.txt"; [ $# -eq 0 ] || printf '%s\n' "$@" > "$repo/errors.txt"; }
row() { printf '%s\t%s\t%s' "$1" "$2" "${3:-2027-01-01T10:00:00Z}"; }
run() { rc=0; out="$(bash "$src/scripts/deploy-errors.sh" "$@" -C "$repo" 2>"$tmp/err")" || rc=$?; }
compare() { # <before rows as one text> <after rows as one text>
  errors "$1"; run before; errors "$2"; : > "$tmp/slept"; run after
}

errors "$(row TimeoutError 3)" "$(row NullRef 1)"; run before
check "before: saves the list" '[ "$rc" = 0 ] && [[ "$out" == "saved: 2 kinds"* ]] && [ -f "$saved" ]'

# A copy that fails part-way (a full disk) leaves no list: an empty one would make every kind look new.
printf '#!/usr/bin/env bash\n: > "${@: -1}"; exit 1\n' > "$tmp/bin/cp"; chmod +x "$tmp/bin/cp"; hash -r
run before
check "before: a list that could not be saved is unknown and leaves no list" '[ "$rc" = 3 ] && [[ "$out" == "unknown: could not save"* ]] && [ ! -e "$saved" ]'
rm -f "$tmp/bin/cp"; hash -r

compare "$(row TimeoutError 3)" "$(row TimeoutError 3)"$'\n'"$(row PaymentFailed 1 11:15)"
check "after: a new kind is a warning that lists it" '[ "$rc" = 1 ] && [[ "$out" == "warning: 1 kinds"* ]] && grep -qx "  new: PaymentFailed (1, last 11:15)" <<<"$out" && ! grep -q TimeoutError <<<"$out"'
check "after: waits 15 minutes by default" '[ "$(cat "$tmp/slept")" = 900 ]'
check "after: the compared list is gone" '[ ! -f "$saved" ]'

compare "$(row TimeoutError 3)" "$(row TimeoutError 6 12:00)"
check "after: a doubled kind is a warning" '[ "$rc" = 1 ] && grep -qx "  doubled: TimeoutError (3 before, 6 now, last 12:00)" <<<"$out"'

compare "$(row A 10)"$'\n'"$(row B 10)"$'\n'"$(row Gone 4)" "$(row A 19)"$'\n'"$(row B 19)"$'\n'"$(row Zero 0)"
check "after: a rise in the total alone, an expired kind and a count of 0 are no warning" '[ "$rc" = 0 ] && [[ "$out" == "ok: "* ]] && [ "$(wc -l <<<"$out")" -eq 1 ]'
compare "$(row A 10)" "$(row A 4)"
check "after: a count that went down is no rise" '[ "$rc" = 0 ] && [[ "$out" == "ok: "* ]]'

compare none "$(row Boom 2)"
check "after: no errors before (none), then one: new" '[ "$rc" = 1 ] && grep -q "^  new: Boom (2," <<<"$out"'
compare "$(row Boom 2)" none
check "after: no errors after is ok" '[ "$rc" = 0 ]'

compare "$(row '$(touch PWNED) `id` ; x' 1)" "$(row '$(touch PWNED) `id` ; x' 5)"$'\n'"$(row $'Red\e[31m\r::error::x' 1)"
check "after: error texts are printed as data, one line each, without control characters" '[ "$rc" = 1 ] && [ ! -e "$repo/PWNED" ] && grep -qF "  doubled: \$(touch PWNED) \`id\` ; x (1 before, 5 now" <<<"$out" && grep -qF "  new: Red[31m::error::x (1," <<<"$out" && [ "$(wc -l <<<"$out")" -eq 3 ]'

settings '{"errorsCommand": "cat errors.txt", "errorsWaitMinutes": 2}'
compare none none
check "after: errorsWaitMinutes sets the wait" '[ "$rc" = 0 ] && [ "$(cat "$tmp/slept")" = 120 ]'
settings '{"errorsCommand": "cat errors.txt", "errorsWaitMinutes": 0}'
compare none none
check "after: 0 minutes does not wait" '[ "$rc" = 0 ] && [ ! -s "$tmp/slept" ]'
settings '{"errorsCommand": "cat errors.txt", "errorsWaitMinutes": "soon"}'
run before; run after
check "after: a wait that is no number is unknown" '[ "$rc" = 3 ] && [[ "$out" == "unknown: errorsWaitMinutes"* ]]'

# Unknown: each reason, never "ok" or "no errors".
settings '{"errorsCommand": "cat errors.txt", "errorsWaitMinutes": 0}'
for bad in "" "Boom 3 times" "$(row Boom many)" "$(printf 'Boom\t3')" "$(row Boom 3)"$'\n'"none"; do
  errors "$bad"; run before
  check "before: unreadable output is unknown: '$bad'" '[ "$rc" = 3 ] && [[ "$out" == "unknown: unreadable output"* ]] && [ ! -f "$saved" ]'
done
errors none; run before; errors "<html>502</html>"; run after
check "after: unreadable output is unknown, and the before list stays" '[ "$rc" = 3 ] && [[ "$out" == "unknown: unreadable output"* ]] && [ -f "$saved" ]'
settings '{"errorsCommand": "echo cannot reach monitoring >&2; exit 7", "errorsWaitMinutes": 0}'
run after
check "after: a failing command is unknown, with its exit code and its stderr" '[ "$rc" = 3 ] && [[ "$out" == "unknown: errorsCommand failed (exit 7)"* ]] && grep -q "cannot reach monitoring" "$tmp/err"'
run before
check "before: a failing command removes the earlier list" '[ "$rc" = 3 ] && [ ! -f "$saved" ]'
run after
check "after: no before list is unknown" '[ "$rc" = 3 ] && [[ "$out" == "unknown: no list from before the deploy"* ]]'
if command -v timeout >/dev/null 2>&1; then
  # A command that outlives the limit: /usr/bin/sleep, as `sleep` on the PATH is the stub.
  settings '{"errorsCommand": "/usr/bin/sleep 20; echo none"}'
  export OPTIVEM_ERRORS_TIMEOUT_SECONDS=1; run before; unset OPTIVEM_ERRORS_TIMEOUT_SECONDS
  check "before: a command that times out is unknown" '[ "$rc" = 3 ] && [[ "$out" == "unknown: errorsCommand timed out after 1 seconds"* ]]'
fi
errors none; settings '{"errorsCommand": "cat errors.txt"}'; run before
settings '{}'; : > "$tmp/slept"; run after
check "after: no command set is unknown, without waiting" '[ "$rc" = 3 ] && [[ "$out" == "unknown: no errorsCommand"* ]] && [ ! -s "$tmp/slept" ]'
run before
check "before: no command set is unknown" '[ "$rc" = 3 ] && [[ "$out" == "unknown: no errorsCommand"* ]]'
settings '{"errorsCommand": "  "}'; run before
check "before: a blank command is unknown" '[ "$rc" = 3 ] && [[ "$out" == "unknown: no errorsCommand"* ]]'
settings 'not json'; run before
check "before: unreadable settings are unknown" '[ "$rc" = 3 ] && [[ "$out" == "unknown: could not read the errorsCommand setting"* ]]'
rc=0; out="$(bash "$src/scripts/deploy-errors.sh" before -C "$tmp/home" 2>&1)" || rc=$?
check "not a clone is unknown" '[ "$rc" = 3 ] && [[ "$out" == "unknown: "*"is not a git clone" ]]'

settings '{"errorsCommand": "cat errors.txt", "errorsWaitMinutes": 0}'
errors "$(row A 1)"; rc=0; (cd "$tmp" && bash "$src/scripts/deploy-errors.sh" before -C "$repo" --file a=b.tsv >/dev/null) || rc=$?
errors "$(row A 2)"; out="$(cd "$tmp" && bash "$src/scripts/deploy-errors.sh" after -C "$repo" --file a=b.tsv 2>&1)" && rc=0 || rc=$?
check "--file: the list is kept there, a name with = included" '[ "$rc" = 1 ] && grep -q "^  doubled: A" <<<"$out"'
rc=0; out="$(bash "$src/scripts/deploy-errors.sh" 2>&1)" || rc=$?
check "no mode: exit 2" '[ "$rc" = 2 ]'
run during
check "an unknown mode: exit 2" '[ "$rc" = 2 ]'

echo "deploy-errors.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
