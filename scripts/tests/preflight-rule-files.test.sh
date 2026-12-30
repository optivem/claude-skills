#!/usr/bin/env bash
# Tests for scripts/preflight.sh --rule-files (optivem/claude-skills#1047): the sizes of the always-loaded CLAUDE.md files,
# their @imports and the ruleFileTokens limit. No network. Run: bash scripts/tests/preflight-rule-files.test.sh
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0; out=""; rc=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }

export HOME="$tmp/home"; unset CLAUDE_CONFIG_DIR; mkdir -p "$HOME/.claude"
repo="$tmp/repo"; git init -q -b main "$repo"
top="$(git -C "$repo" rev-parse --show-toplevel)"
run() { rc=0; out="$(bash "$src/scripts/preflight.sh" --rule-files "$@" 2>&1)" || rc=$?; }
chars() { head -c "$1" /dev/zero | tr '\0' x; }
advice='^info rule-files: advice: keep a short list of rules, and move details into files read only when needed$'

run "$repo"
check "both missing: said as such, no size, no advice, exit 0" '[ "$rc" = 0 ] && grep -q "^info rule-file $HOME/.claude/CLAUDE.md: no CLAUDE.md" <<<"$out" && grep -q "^info rule-file $top/CLAUDE.md: no CLAUDE.md" <<<"$out" && ! grep -qE "characters|advice" <<<"$out"'

printf 'rule\r\nrule\r\n' > "$repo/CLAUDE.md"
run "$repo"
check "short file: ok line, carriage returns not counted, no advice" 'grep -q "^ok rule-file $top/CLAUDE.md: 10 characters, about 3 tokens$" <<<"$out" && ! grep -q advice <<<"$out"'

chars 12000 > "$repo/CLAUDE.md"; chars 11000 > "$HOME/.claude/CLAUDE.md"
run "$repo" "$repo"
check "long files: each over the default limit, one advice line" 'grep -q "^info rule-file $top/CLAUDE.md: 12000 characters, about 3000 tokens; over ruleFileTokens (2500)$" <<<"$out" && grep -q "CLAUDE.md: 11000 characters.*over ruleFileTokens" <<<"$out" && [ "$(grep -c "$advice" <<<"$out")" = 1 ]'
check "the same repo twice and the user file: each measured once" '[ "$(grep -c "characters" <<<"$out")" = 2 ]'
check "no file changed" '[ "$(wc -c < "$repo/CLAUDE.md" | tr -d " ")" = 12000 ]'

printf '{"ruleFileTokens":3000}\n' > "$HOME/.claude/optivem.json"
run "$repo"
check "limit setting: at the limit is not above it" '! grep -qE "over|advice" <<<"$out"'
mkdir -p "$repo/.claude"; printf '{"ruleFileTokens":100}\n' > "$repo/.claude/optivem.json"
run "$repo"
check "limit setting: the repo's applies to its file only" 'grep -q "$top/CLAUDE.md:.*over ruleFileTokens (100)" <<<"$out" && grep -q "^ok rule-file $HOME/.claude/CLAUDE.md" <<<"$out"'
rm "$repo/.claude/optivem.json"; printf '{"ruleFileTokens":null}\n' > "$HOME/.claude/optivem.json"
run "$repo"
check "limit null: sizes, never advice" 'grep -q "12000 characters" <<<"$out" && ! grep -qE "over|advice" <<<"$out"'
rm "$HOME/.claude/optivem.json" "$HOME/.claude/CLAUDE.md"

# Imports: ~, relative to the importing file, a cycle; not inside code; a missing one is named.
mkdir -p "$HOME/shared" "$repo/docs"
printf '@~/shared/CLAUDE.md\n' > "$HOME/.claude/CLAUDE.md"
chars 12000 > "$HOME/shared/CLAUDE.md"
run "$repo"
check "a one-line import: the imported file is counted" 'grep -q "^info rule-file $HOME/.claude/CLAUDE.md: 12020 characters.*with its imports: ~/shared/CLAUDE.md); over" <<<"$out"'
printf 'See @docs/a.md.\n`@docs/code.md` and ``@docs/code.md``\n```\n@docs/code.md\n```\n\n    @docs/code.md\n\nAsk @someone\n@docs/gone.md\n' > "$repo/CLAUDE.md"
printf '@b.md\n' > "$repo/docs/a.md"; printf '@../CLAUDE.md\n@a.md\n' > "$repo/docs/b.md"; chars 12000 > "$repo/docs/code.md"
run "$repo"
check "nested and cyclic imports counted once, code and mentions left out" 'grep -q "^ok rule-file $top/CLAUDE.md:.*(with its imports: docs/a.md, b.md)$" <<<"$out"'
check "a missing import is named" 'grep -q "^warn rule-file $top/CLAUDE.md: import @docs/gone.md .*not found" <<<"$out" && ! grep -qE "@someone|code.md" <<<"$out"'

printf '@d1.md\n' > "$repo/CLAUDE.md"; for i in 1 2 3 4; do printf '@d%s.md\n' $((i + 1)) > "$repo/d$i.md"; done; chars 12000 > "$repo/d5.md"
run "$repo"
check "imports stop 4 levels deep, the next one named" 'grep -q "d4.md)$" <<<"$out" && grep -q "import @d5.md .*more than 4 levels deep" <<<"$out"'

rm "$repo/CLAUDE.md"; echo rule > "$repo/.claude/CLAUDE.md"
run "$repo"
check ".claude/CLAUDE.md is measured" 'grep -q "^ok rule-file $top/.claude/CLAUDE.md: 5 characters" <<<"$out" && ! grep -q "$top/CLAUDE.md" <<<"$out"'

printf 'not json' > "$HOME/.claude/optivem.json"
run "$repo"
check "unreadable settings: fail line, exit 1" '[ "$rc" = 1 ] && grep -q "^fail rule-files" <<<"$out"'

echo "preflight-rule-files: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
