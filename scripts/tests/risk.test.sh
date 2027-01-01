#!/usr/bin/env bash
# Tests for scripts/risk.sh (optivem/claude-skills#1113): the ticket's risk level per kind of change, a missing or unclear
# level, the user's correction, what each level means for the review and the push, and that no second review rule is left
# in the skill text. No network.
# Run: bash scripts/tests/risk.test.sh
# Covers: skills/issues/implement/ skills/issues/refine/SKILL.md agents/ docs/settings.md
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
src="$(cd "$scripts/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  $out"; fi; }
HOME="$tmp/home"; export HOME; mkdir -p "$HOME" "$tmp/clone/.claude"
git -C "$tmp/clone" init -q
git -C "$tmp/clone" config core.autocrlf false
echo x >"$tmp/clone/start"; git -C "$tmp/clone" add start
cfg() { printf '%s\n' "$1" >"$tmp/clone/.claude/optivem.json"; }
body() { printf '%b' "$1" >"$tmp/body.md"; }
level() { out="$(bash "$scripts/risk.sh" level -C "$tmp/clone" "$@" 2>&1)"; rc=$?; }
run() { out="$(bash "$scripts/risk.sh" check -C "$tmp/clone" --body "$tmp/body.md" --staged "$@" 2>&1)"; rc=$?; }
is() { [ $rc -eq 0 ] && [ "$out" = "$1" ]; }
res() { [ $rc -eq 0 ] && grep -q "^level: $1 " <<<"$out" && grep -qx "review: $2" <<<"$out" && grep -qx "look: $3" <<<"$out"; }

cfg '{}'
level --kind texts; check "texts: low" 'is "Risk: low - texts (auto)"'
level --kind texts --kind looks; check "texts and looks: low" 'is "Risk: low - texts, looks (auto)"'
level --kind code; check "code: normal" 'is "Risk: normal - code (auto)"'
level; check "no kind: normal, never low" 'is "Risk: normal - kind of change unknown (auto)"'
for k in mail deletions permissions migrations public-interface money security; do
  level --kind texts --kind "$k"; check "$k: high" 'is "Risk: high - '"$k"' (auto)"'
done
level --kind texts --files "db/migrations/001.sql"; check "a migration file: high" 'is "Risk: high - migration file db/migrations/001.sql (auto)"'
level --kind texts --files "1 2 3 4 5 6 7 8 9 10 11"; check "more files than largeChange.files: at least normal" 'is "Risk: normal - large: 11 files (auto)"'
level --kind nonsense; check "an unknown kind: exit 2" '[ $rc -eq 2 ]'
body 'Risk: low\n'; level --kind deletions --body "$tmp/body.md"; check "the user's correction wins over the kind" 'is "Risk: low"'
body 'Risk: low - texts (auto)\n'; level --kind deletions --body "$tmp/body.md"; check "the script's own line is worked out again" 'is "Risk: high - deletions (auto)"'

# check: what each level means, with the default reviewGate (code)
body 'Risk: low - texts (auto)\n'; run; check "low: no review, no look" 'res low none no'
body 'Risk: normal - code (auto)\n'; run; check "normal: the review" 'res normal code no'
body 'Risk: high - deletions (auto)\n'; run; check "high: the review and the look" 'res high code yes'
body 'Risk: high - security (auto)\n'; run; check "high security: code+security" 'res high code+security yes'
body '## Why\nx\n'; run; check "no level: normal, never low" 'res normal code no'
body 'Risk: tiny\n'; run; check "an unclear level: normal" 'res normal code no'
body 'Risk: low or normal\n'; run; check "two words: unclear, normal" 'res normal code no'
body 'Risk: low\nRisk: high\n'; run; check "two different lines: the higher, at least normal" 'res high code yes'
body '```\nRisk: low\n```\n'; run; check "a line in a code block is not the level" 'res normal code no'
body '**Risk**: Low\n'; run; check "a bold line counts" 'res low none no'
# an approval holds only for the change it was given for
body 'Risk: high - deletions (auto)\n'; run
id="$(sed -n 's/^change: //p' <<<"$out")"; check "high: prints the change's id" '[[ "$id" =~ ^[0-9a-f]{12}$ ]]'
decided() { body "Risk: high - deletions (auto)\n\n## Decisions\n- Push high-risk change $id of this ticket (commit abc1234)?: $1\n"; }
decided 'approve (2027-01-01, the user in /optivem:refine)'; run
check "the user approved this change: no second look" 'res high code no'
decided 'Yes.'; run; check "a bare yes approves" 'res high code no'
for a in 'change the text first (2027-01-01)' 'yes, but change the text first (2027-01-01)' 'approve after you change the text' 'approve (but change the text)'; do
  decided "$a"; run; check "no approval: $a" 'res high code yes'
done
body "Risk: high - deletions (auto)\n\n## Decisions\n- Push high-risk change $id of this ticket (commit abc)?: approve\n- Push high-risk change $id of this ticket (commit abc)?: no\n"; run
check "the last answer for a change counts" 'res high code yes'
body 'Risk: high - deletions (auto)\n\n## Decisions\n- Push the high-risk change of this ticket?: approve (2027-01-01, the user)\n'; run
check "an approval that names no change approves nothing" 'res high code yes'
echo more >>"$tmp/clone/start"; git -C "$tmp/clone" add start
decided 'approve'; run; check "a changed change needs a new look" 'res high code yes'
echo x >"$tmp/clone/start"; git -C "$tmp/clone" add start
body "Risk: high - deletions (auto)\n\n## Open questions\n- [ ] Push high-risk change $id of this ticket (commit abc)? - Recommended: approve\n"; run
check "the open question is no approval" 'res high code yes'

# reviewGate none: high still reviewed, normal only when large, low never
cfg '{"reviewGate":"none"}'
body 'Risk: high - mail (auto)\n'; run; check "none, high: still reviewed, and the look" 'res high code yes'
body 'Risk: normal - code (auto)\n'; run; check "none, normal: no review" 'res normal none no'
body '## Why\n'; run; check "none, no level: normal" 'res normal none no'
run --area deletions; check "a hard-to-undo area is high" 'res high code yes'
body 'Risk: low\n'; run --area deletions; check "the user's low wins over a hard-to-undo area" 'res low none no'

# punctuation after the level word, and the safe side beside a user's high
cfg '{}'
for l in 'Risk: high \xe2\x80\x94 mail to all' 'Risk: high!' 'Risk: high: mail to all' 'Risk: high - x'; do
  body "$l\n"; run; check "read as high: $l" 'res high code yes'
  body "$l\nRisk: low - texts (auto)\n"; run; check "read as high beside an auto line: $l" 'res high code yes'
done
for l in 'Risk: highly likely' 'Risk: probably high' 'Risk: low or high'; do
  body "$l\nRisk: low - texts (auto)\n"; run; check "unclear with high in it: high: $l" 'res high code yes'
done
body 'Risk: tiny\nRisk: high - mail (auto)\n'; run; check "unclear user line beside an auto high: high" 'res high code yes'
cfg '{"reviewGate":"none"}'

# a large change, from the staged diff and from a range
seq 1 301 >"$tmp/clone/big"; git -C "$tmp/clone" add big
body '## Why\n'; run; check "none, large normal: reviewed" 'res normal code no'
body 'Risk: low - texts (auto)\n'; run; check "a large change is at least normal" 'res normal code no'
body 'Risk: low\n'; run; check "the user's low wins over a large change" 'res low none no'
cfg '{"reviewGate":"none","largeChange":null}'
body '## Why\n'; run; check "largeChange null: never large" 'res normal none no'
cfg '{"reviewGate":"none","largeChange":{"lines":1000,"files":2}}'
run; check "under both limits: not large" 'res normal none no'
git -C "$tmp/clone" -c user.name=t -c user.email=t@t commit -qm one
echo y >"$tmp/clone/a"; echo y >"$tmp/clone/b"; git -C "$tmp/clone" add a b
git -C "$tmp/clone" -c user.name=t -c user.email=t@t commit -qm two
cfg '{"reviewGate":"none","largeChange":{"lines":1000,"files":1}}'
out="$(bash "$scripts/risk.sh" check -C "$tmp/clone" --body "$tmp/body.md" --range HEAD~1..HEAD 2>&1)"; rc=$?
check "a range with more files than the setting is large" 'res normal code no'
# a rebased change keeps its id: the same edit on a newer base, by other line numbers
body 'Risk: high - mail (auto)\n'
idof() { sed -n 's/^change: //p' <<<"$out"; }
commit() { git -C "$tmp/clone" add "$1"; git -C "$tmp/clone" -c user.name=t -c user.email=t@t commit -qm "$2"; }
seq 1 20 >"$tmp/clone/f"; commit f base; sed -i 's/^15$/fifteen/' "$tmp/clone/f"; git -C "$tmp/clone" add f; run; id1="$(idof)"
git -C "$tmp/clone" reset -q --hard; sed -i '1i zero' "$tmp/clone/f"; commit f upstream
sed -i 's/^15$/fifteen/' "$tmp/clone/f"; commit f mine
out="$(bash "$scripts/risk.sh" check -C "$tmp/clone" --body "$tmp/body.md" --range HEAD~1..HEAD 2>&1)"; rc=$?
check "a rebased change keeps its id" '[ -n "$id1" ] && [ "$(idof)" = "$id1" ]'
out="$(bash "$scripts/risk.sh" check -C "$tmp/clone" --body "$tmp/body.md" --range nope..HEAD 2>&1)"; rc=$?
check "an unreadable range: exit 1" '[ $rc -eq 1 ]'
out="$(bash "$scripts/risk.sh" check -C "$tmp/clone" --body "$tmp/body.md" 2>&1)"; rc=$?
check "neither --staged nor --range: exit 2" '[ $rc -eq 2 ]'

# an empty diff is an error, and --since adds the commits before the staged change
body 'Risk: normal - code (auto)\n'
run; check "nothing staged: exit 1, never 'not large'" '[ $rc -eq 1 ] && grep -q "empty" <<<"$out"'
out="$(bash "$scripts/risk.sh" check -C "$tmp/clone" --body "$tmp/body.md" --range HEAD..HEAD 2>&1)"; rc=$?
check "an empty range: exit 1" '[ $rc -eq 1 ]'
cfg '{"reviewGate":"none","largeChange":{"lines":1000,"files":1}}'
echo z >"$tmp/clone/c"; git -C "$tmp/clone" add c
run --since HEAD~1; check "--since counts the earlier commit too" 'res normal code no'
git -C "$tmp/clone" -c user.name=t -c user.email=t@t commit -qm three
run --since HEAD~1; check "--since with nothing staged: exit 1" '[ $rc -eq 1 ]'

# an outside author's ticket: said so, the floors stay
mkdir -p "$tmp/bin"
# gh: the issue, or its comments as comments.sh asks for them (--jq is applied there, so one object a line)
printf '#!/usr/bin/env bash\ncase "$*" in *"/comments"*) [ ! -e "%s/cfail" ] || { echo boom >&2; exit 1; }; cat "%s/comments" ;; *) cat "%s" ;; esac\n' "$tmp" "$tmp" "$tmp/issue.json" >"$tmp/bin/gh"; : >"$tmp/comments"; chmod +x "$tmp/bin/gh"
issue() { printf '{"title":"t","body":"%s","author_association":"%s","user":"u"}\n' "$2" "$1" >"$tmp/issue.json"; }
byref() { out="$(PATH="$tmp/bin:$PATH" bash "$scripts/risk.sh" check -C "$tmp/clone" o/r#1 --staged "$@" 2>&1)"; rc=$?; }
echo w >"$tmp/clone/d"; git -C "$tmp/clone" add d
issue OWNER 'Risk: high - mail (auto)'; byref; check "a ref: the body's level is read" 'res high code yes'
issue NONE 'Risk: low'; byref; check "outside author: said so, normal" 'res normal none no && grep -q "^level: normal - .*outside author" <<<"$out"'
byref --area deletions; check "outside author: a hard-to-undo area is high" 'res high code yes'
says() { jq -nc --arg a "$1" --arg b "$2" '{user:"u",assoc:$a,body:$b}' >>"$tmp/comments"; }
says NONE 'Risk: low'; says OWNER 'Risk: high - deletions (auto)'; byref
check "outside author: the level comes from our own people's comments only" 'res high code yes'
oid="$(sed -n 's/^change: //p' <<<"$out")"; says NONE "- Push high-risk change $oid of this ticket (commit abc)?: approve"; byref
check "outside author: an outside approval is none" 'res high code yes'
says MEMBER "- Push high-risk change $oid of this ticket (commit abc)?: approve (2027-01-01, the user)"; byref
check "outside author: our approval counts" 'res high code no'
touch "$tmp/cfail"; byref; check "outside author: unreadable comments stop" '[ "$rc" = 1 ]'; rm "$tmp/cfail"

# one rule: the skill text has no second review rule left
out="$(grep -rnE 'Large-change review|Large change:|Large: yes' "$src/skills" "$src/agents" "$src/docs/settings.md" "$src/docs/how-it-works.md")"
check "no separate large-change rule in the skill text" '[ -z "$out" ]'
out=""
check "implement asks risk.sh" 'grep -qF "risk.sh\" check" "$src/skills/issues/implement/work.md"'
check "the combine step asks risk.sh first" 'grep -F "**Combine** as soon as" "$src/skills/issues/implement/work.md" | grep -qF "risk.sh"'
check "the already-refined shortcut writes a Risk line" 'grep -F "**Already refined**" "$src/skills/issues/refine/SKILL.md" | grep -qF "Risk:"'
check "the subagent returns each Risk line" 'grep -E "^Return \(" "$src/skills/issues/refine/SKILL.md" | grep -qF "Risk:"'
check "the PR strategy says who pushes the branch" 'grep -A3 -F "## PR strategy (Work)" "$src/skills/issues/implement/rare-paths.md" | grep -qF "gh-optivem.sh\" sync <clone>"'
check "refine writes the level with risk.sh" 'grep -qF "risk.sh\" level" "$src/skills/issues/refine/SKILL.md"'

echo "risk: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
