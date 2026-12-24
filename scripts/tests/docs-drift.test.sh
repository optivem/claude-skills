#!/usr/bin/env bash
# Drift checks for the docs that list parts of the plugin (optivem/claude-skills#474): CONTRIBUTING.md's skills list
# names every skill folder under skills/ with the right count, and the Hooks intro in docs/how-it-works.md names every
# hook event in hooks/hooks.json. No network. Run: bash scripts/tests/docs-drift.test.sh
# Covers: scripts/ skills/ hooks/hooks.json CONTRIBUTING.md docs/how-it-works.md
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
pass=0; fail=0; out=""
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; [ -z "$out" ] || printf '%s\n' "$out" | sed 's/^/  | /'; fi; }

# The skills list: the Layout row of skills/<area>/<name>/SKILL.md, from "<Count> skills:" to the next sentence.
row="$(grep -F '| `skills/<area>/<name>/SKILL.md` |' "$src/CONTRIBUTING.md" | tr -d '\r')"
check "CONTRIBUTING has the skills Layout row" '[ -n "$row" ]'
list="$(sed -n 's/.* \([A-Z][a-z-]*\) skills: \(.*\)/\1|\2/p' <<<"$row")"
word="${list%%|*}"; names="${list#*|}"; names="${names%%. Each area folder*}"
count=0
for dir in "$src"/skills/*/*/; do
  [ -f "$dir/SKILL.md" ] || continue
  area="$(basename "$(dirname "$dir")")"; n="$(basename "$dir")"; count=$((count + 1))
  check "skills list names $area/$n" 'grep -qF "\`$area/$n\`" <<<"$names"'
done
for ref in $(grep -oE '`[a-z-]+/[a-z-]+`' <<<"$names" | tr -d '`'); do
  check "skills list entry $ref is a skill folder" '[ -f "$src/skills/$ref/SKILL.md" ]'
done
words=(zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen
  eighteen nineteen twenty twenty-one twenty-two twenty-three twenty-four twenty-five twenty-six twenty-seven
  twenty-eight twenty-nine thirty)
want="${words[$count]:-$count}"
out="CONTRIBUTING says: $word skills; skills/ has $count"
check "skills count matches ($count)" '[ "$(tr "[:upper:]" "[:lower:]" <<<"$word")" = "$want" ]'
out=""

# The Hooks intro: the paragraph after "## Hooks" names every event in hooks/hooks.json.
intro="$(awk '/^## Hooks/{f=1; next} f && NF {print; exit}' "$src/docs/how-it-works.md")"
check "how-it-works has a Hooks intro" '[ -n "$intro" ]'
for ev in $(jq -r '.hooks | keys[]' "$src/hooks/hooks.json" | tr -d '\r'); do
  out="$intro"
  check "Hooks intro names $ev" 'grep -qF "\`$ev\`" <<<"$intro"'
  out=""
done

# Every scripts/*.sh (not under tests/) is named in a CONTRIBUTING.md Layout row (optivem/claude-skills#567).
rows="$(grep -E '^\| ' "$src/CONTRIBUTING.md" | tr -d '\r')"
for f in "$src"/scripts/*.sh; do
  b="$(basename "$f")"
  check "CONTRIBUTING Layout has a row for scripts/$b" 'grep -qF "$b" <<<"$rows"'
done

# No plugin script or skill combines grep's case-insensitive and fixed-string flags (optivem/claude-skills#840): GNU
# grep 3.0 of an old Git for Windows aborts (exit 134) on that mix. Compare lowercased text with -xF instead. Flag
# clusters, separate flags and the long options are all caught; this file is skipped, as it names the pattern.
mixed="$(cd "$src" && grep -rnE --exclude=docs-drift.test.sh --exclude-dir=.git -I \
  -e 'grep +([^|;&<>]* )?-[a-zA-Z]*(i[a-zA-Z]*F|F[a-zA-Z]*i)' \
  -e 'grep +[^|;&<>]*( -[a-zA-Z]*i[a-zA-Z]*| --ignore-case)( [^|;&<>]*)? (-[a-zA-Z]*F|--fixed-strings)' \
  -e 'grep +[^|;&<>]*( -[a-zA-Z]*F[a-zA-Z]*| --fixed-strings)( [^|;&<>]*)? (-[a-zA-Z]*i|--ignore-case)' \
  scripts skills hooks agents 2>/dev/null || true)"
out="$mixed"
check "no grep call combines -i with -F" '[ -z "$mixed" ]'
out=""

# The stale-plugin warning is repeated at the end of the long skills only (optivem/claude-skills#934): the rule is
# stated once, in version-first.md, and the two long skills' hand-backs point at it.
vf="$(tr -d '\r' < "$src/skills/maintenance/version/version-first.md")"
check "version-first states the long-skills rule once, naming them and the last line" '[ "$(grep -c "\*\*Long skills\*\* (implement, refine" <<<"$vf")" -eq 1 ] && grep -q "last line of the final summary" <<<"$vf"'
check "version-first: script runs are left out" 'grep -q "Never in a script-started run" <<<"$vf"'
for f in issues/implement/end-of-run.md issues/refine/SKILL.md; do
  check "$f ends a stale run with the warning line" 'grep -q "version-first.md) → \*\*Long skills\*\*" "$src/skills/$f"'
done

echo "docs-drift: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
