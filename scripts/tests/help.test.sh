#!/usr/bin/env bash
# Tests for scripts/help.sh (optivem/claude-skills#265): one line per skill folder of this plugin (a folder without a
# line fails here), the text and flags taken from the frontmatter, every command named under "Which one when" exists,
# --markdown rows, and a folder without a SKILL.md or a description fails. No network. Run: bash scripts/tests/help.test.sh
# Covers: skills/ .claude-plugin/plugin.json README.md
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }

# The real plugin: every skill folder has exactly one line, in both modes.
out="$(bash "$src/scripts/help.sh" 2>&1)"; rc=$?
check "real plugin: exit 0" '[ "$rc" -eq 0 ]'
md="$(bash "$src/scripts/help.sh" --markdown 2>&1)"
for dir in "$src"/skills/*/*/; do
  n="$(basename "$dir")"
  check "line for skills/.../$n" '[ "$(grep -c "^/optivem:$n " <<<"$out")" -eq 1 ]'
  check "markdown row for skills/.../$n" '[ "$(grep -cF "| \`/optivem:$n\` |" <<<"$md")" -eq 1 ]'
done
# The README's commands table is help.sh --markdown, verbatim (regenerate it with: bash scripts/help.sh --markdown).
readme_table="$(sed -n '/^| Command | What it does |$/,/^$/p' "$src/README.md" | sed '/^$/d')"
check "README commands table matches help.sh --markdown" '[ "$readme_table" = "$md" ]'
when="$(sed -n '/^Which one when:/,$p' <<<"$out")"
check "which-one-when section present" '[ -n "$when" ]'
for c in $(grep -oE '/optivem:[a-z-]+' <<<"$when" | sort -u); do
  check "which-one-when names an existing command: $c" 'ls -d "$src"/skills/*/"${c#/optivem:}"/SKILL.md >/dev/null 2>&1'
done
check "which-one-when lists /optivem:create --ideas (optivem/claude-skills#1090)" 'grep -q "/optivem:create --ideas$" <<<"$when"'
check "create points to ideas.md for --ideas" 'grep -qF "[ideas.md](ideas.md)" "$src/skills/issues/create/SKILL.md" && [ -f "$src/skills/issues/create/ideas.md" ]'
c="$src/skills/issues/create"
check "create SKILL.md and ideas.md under the heavy-read size" '[ "$(wc -c <"$c/SKILL.md")" -lt 40000 ] && [ "$(wc -c <"$c/ideas.md")" -lt 40000 ]'
check "which-one-when lists /optivem:setup --loops (optivem/claude-skills#561)" 'grep -q "/optivem:setup --loops \[list | remove\]" <<<"$when"'
check "which-one-when lists /optivem:sync [--all] (optivem/claude-skills#557)" 'grep -q "/optivem:sync \[--all\]" <<<"$when"'
check "no gh or curl call in help.sh" '! grep -Eq "(^|[^a-z-])(gh|curl|wget) " "$src/scripts/help.sh"'

# A fixture plugin: area order from plugin.json, text and flag rules.
p="$tmp/p"; mkdir -p "$p/.claude-plugin" "$p/skills/b/one" "$p/skills/a/two" "$p/skills/a/three"
printf '{"skills": ["./skills/b/", "./skills/a/"]}\n' > "$p/.claude-plugin/plugin.json"
printf -- '---\nname: one\ndescription: Do one thing - and more detail. Second sentence.\nargument-hint: "[--repo <x>] [--top <N>] [--repo <y>]"\n---\nbody\n' > "$p/skills/b/one/SKILL.md"
printf -- '---\nname: two\ndescription: "Do two things. Then more."\ndisable-model-invocation: true\n---\n' > "$p/skills/a/two/SKILL.md"
printf -- '---\ndescription: Three has a | pipe.\n---\n' > "$p/skills/a/three/SKILL.md"
out="$(bash "$src/scripts/help.sh" --root "$p" 2>&1)"
check "fixture: text before ' - ', flags de-duplicated" 'grep -qx "/optivem:one *Do one thing  (--repo --top)" <<<"$out"'
check "fixture: quoted description, first sentence, user-started skill listed" 'grep -qx "/optivem:two *Do two things" <<<"$out"'
check "fixture: no name: the folder name" 'grep -qx "/optivem:three *Three has a | pipe" <<<"$out"'
check "fixture: plugin.json area order (b before a)" '[ "$(grep -m1 -o "^/optivem:[a-z]*" <<<"$out")" = "/optivem:one" ]'
out="$(bash "$src/scripts/help.sh" --root "$p" --markdown 2>&1)"
check "markdown: header" '[ "$(head -1 <<<"$out")" = "| Command | What it does |" ]'
check "markdown: flags as code, pipe escaped" 'grep -qxF "| \`/optivem:one\` | Do one thing; \`--repo\`, \`--top\` |" <<<"$out" && grep -qxF "| \`/optivem:three\` | Three has a \| pipe |" <<<"$out"'

mkdir -p "$p/skills/a/four"
out="$(bash "$src/scripts/help.sh" --root "$p" 2>&1)"; rc=$?
check "folder without SKILL.md: exit 1, named" '[ "$rc" -eq 1 ] && grep -q "skills/a/four has no SKILL.md" <<<"$out"'
printf -- '---\nname: four\n---\n' > "$p/skills/a/four/SKILL.md"
out="$(bash "$src/scripts/help.sh" --root "$p" 2>&1)"; rc=$?
check "SKILL.md without description: exit 1, named" '[ "$rc" -eq 1 ] && grep -q "skills/a/four/SKILL.md has no description" <<<"$out"'
out="$(bash "$src/scripts/help.sh" --bogus 2>&1)"; rc=$?
check "bad argument: exit 2" '[ "$rc" -eq 2 ]'

echo "help: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
