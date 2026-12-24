#!/usr/bin/env bash
# Tests for scripts/ruleset.sh with `gh` stubbed on PATH (no network; a real repo is never touched). Run: bash scripts/tests/ruleset.test.sh
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; mkdir -p "$HOME" "$tmp/bin"; unset CLAUDE_CONFIG_DIR
export STUB_DIR="$tmp"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }

# gh stub: logs "<args>" and the stdin body; STUB_PRIVATE=true|false, STUB_RULESET_ID (an existing ruleset), STUB_FAIL=1.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/gh.log"
case "$*" in
  *"--input -"*) cat > "$STUB_DIR/body.json"; [ -z "${STUB_FAIL:-}" ] || { echo "HTTP 403" >&2; exit 1; } ;;
  "api repos/o/r --jq .private") echo "${STUB_PRIVATE:-false}" ;;
  "api repos/o/r/rulesets --jq"*) [ -z "${STUB_RULESET_ID:-}" ] || echo "$STUB_RULESET_ID" ;;
  *) exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH"

repo="$tmp/repo"; git init -q -b main "$repo"; git -C "$repo" remote add origin https://github.com/o/r.git
run() { : > "$tmp/gh.log"; rm -f "$tmp/body.json"; out="$(bash "$src/scripts/ruleset.sh" "$@" "$repo" 2>&1)"; rc=$?; }

run
check "public, none yet: POST creates it" 'grep -q "^api -X POST repos/o/r/rulesets --input -" "$tmp/gh.log" && grep -qx "ok ruleset o/r: created" <<<"$out" && [ $rc -eq 0 ]'
check "body: all branches except the default" '[ "$(jq -c .conditions.ref_name "$tmp/body.json")" = "{\"include\":[\"~ALL\"],\"exclude\":[\"~DEFAULT_BRANCH\"]}" ]'
check "body: restrict creations, empty bypass list, active" '[ "$(jq -c "[.rules[].type, .bypass_actors, .enforcement, .target]" "$tmp/body.json")" = "[\"creation\",[],\"active\",\"branch\"]" ]'

mkdir -p "$repo/.claude"; printf '{"allowedBranches":["rehearsal/*"]}\n' > "$repo/.claude/optivem.json"
run
check "allowedBranches: pattern joins the exclude list as refs/heads/<pattern>" '[ "$(jq -c .conditions.ref_name "$tmp/body.json")" = "{\"include\":[\"~ALL\"],\"exclude\":[\"~DEFAULT_BRANCH\",\"refs/heads/rehearsal/*\"]}" ]'
STUB_RULESET_ID=42 run
check "allowedBranches, re-run: PUT keeps the pattern" 'grep -q "X PUT repos/o/r/rulesets/42" "$tmp/gh.log" && jq -e ".conditions.ref_name.exclude | index(\"refs/heads/rehearsal/*\")" "$tmp/body.json" >/dev/null'
rm -f "$repo/.claude/optivem.json"

STUB_RULESET_ID=42 run
check "existing ruleset: PUT updates it, no second POST" 'grep -q "^api -X PUT repos/o/r/rulesets/42 --input -" "$tmp/gh.log" && ! grep -q "X POST" "$tmp/gh.log" && grep -qx "ok ruleset o/r: updated (id 42)" <<<"$out"'

STUB_PRIVATE=true run
check "private repo: skipped with one info line saying why, nothing written" '! grep -q -- "--input" "$tmp/gh.log" && [ "$(wc -l <<<"$out")" -eq 1 ] && grep -q "^info ruleset o/r: private repo, skipped (on the GitHub free plan, rulesets work on public repos only" <<<"$out" && [ $rc -eq 0 ]'

run --check
check "--check, none: warn line, nothing written" 'grep -q "^warn ruleset o/r: no branch ruleset" <<<"$out" && ! grep -q -- "--input" "$tmp/gh.log"'
STUB_RULESET_ID=42 run --check
check "--check, present: ok line, nothing written" 'grep -qx "ok ruleset o/r: present (id 42)" <<<"$out" && ! grep -q -- "--input" "$tmp/gh.log"'

out="$(: > "$tmp/gh.log"; bash "$src/scripts/ruleset.sh" "$repo" --check 2>&1)"; rc=$?
check "--check after the clone: read-only, nothing written, exit 0" 'grep -q "^warn ruleset o/r: no branch ruleset" <<<"$out" && ! grep -q -- "--input" "$tmp/gh.log" && [ $rc -eq 0 ]'
run --chek
check "unknown flag: exit 2 with the usage line, no gh call" '[ $rc -eq 2 ] && [ ! -s "$tmp/gh.log" ] && grep -q "unknown option --chek" <<<"$out"'
out="$(: > "$tmp/gh.log"; bash "$src/scripts/ruleset.sh" "$repo" --dry-run 2>&1)"; rc=$?
check "unknown flag after the clone: exit 2, no gh call" '[ $rc -eq 2 ] && [ ! -s "$tmp/gh.log" ]'

STUB_FAIL=1 run
check "write refused: exit 1 with a message naming the repo" '[ $rc -eq 1 ] && grep -q "creating the ruleset on o/r failed" <<<"$out"'

mkdir -p "$repo/.claude"; printf '{"branchingStrategy":"feature-branching"}\n' > "$repo/.claude/optivem.json"
run
check "PR strategy: no ruleset, no gh call" '[ ! -s "$tmp/gh.log" ] && grep -q "^info ruleset o/r: branchingStrategy is feature-branching" <<<"$out"'

echo "ruleset: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
