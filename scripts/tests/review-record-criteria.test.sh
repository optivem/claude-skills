#!/usr/bin/env bash
# Tests for scripts/review-record.sh: which Done-when lines and findings count (a wrong close must not be possible)
# (the other cases: review-record.test.sh). Run: bash scripts/tests/review-record-criteria.test.sh
set -uo pipefail
. "$(dirname "$0")/review-record-lib.sh"

# Review of #946: a wrong close must not be possible.
# try <N> <body> <review>: a new ticket with one reviewed commit, its record posted; the check's output in $out
try() { printf '%b' "$2" > "$tmp/body-$1"; local s; s="$(commit "f$1" x "Work (o/r#$1)")"; fetched; rm -f "$tmp/comment.md" "$tmp/comments-$1"
  printf '%b' "$3" > "$tmp/review.md"; write "o/r#$1" --commits "$s"; wrc=$rc; [ "$wrc" -ne 0 ] || post "$1" OWNER; issues "$1"; check; }
has() { grep -qxF -- "$1" <<<"$out"; echo $?; }
unrev() { [ "$rc" -eq 0 ] && [[ "$out" == "unreviewed #$1 "*"$2"* ]]; echo $?; }
one='Done when:\n- met: A | evidence: f:1\nFindings: none\n'
try 20 '## Done when\n- A\n\n### API\n- B\n' "$one"; ok "criteria under a sub-heading are read" "$(has "open #20 B | not in the review")"
try 21 '## Done when\n- A\n\n**Tests**\n- B\n\n**Also:** C\n' "$one"
ok "criteria after a bold label are read" "$([ "$(has "open #21 B | not in the review")" = 0 ] && grep -q '^open #21 .*C' <<<"$out"; echo $?)"
try 22 '## Done when\n- A\n\n## Notes\nx\n\n## Done when (round 2)\n- B\n' "$one"; ok "a second Done when section is read" "$(has "open #22 B | not in the review")"
try 23 '**Done when**\n- A\n**The CLI**\n- B\n**Steps**\n- not a criterion\n' "$one"
ok "a bold Done when: read past a bold label, up to a section it knows" "$([ "$(has "open #23 B | not in the review")" = 0 ] && ! grep -q 'not a criterion' <<<"$out"; echo $?)"
try 24 '## Done when\n- A\n```\nB\n```\n' "$one"; ok "text in a code block of the section is not dropped" "$(grep -q '^open #24 .*B' <<<"$out"; echo $?)"
try 25 '## Done when\n- A\n\n## Decisions\n- Done when: also B\n' "$one"; ok "a Done when stated elsewhere: unreviewed" "$(unrev 25 "outside its Done when section")"
try 26 '## Done when\n- A\n' 'Done when:\n- met: A | evidence: f:1\n- not met: B | evidence: no code\nFindings: none\n'
ok "a line not met that matches no Done-when line: unreviewed" "$(unrev 26 "B")"
try 27 '## Done when\n- A\n' 'Done when:\n- not met: A | evidence: no\n- met: A | evidence: f:1\nFindings: none\n'
ok "the same line met and not met: open" "$([ "$(grep -c '^met' <<<"$out")" -eq 0 ] && grep -q '^open #27 A' <<<"$out"; echo $?)"
for f in '  important f:1 x - y' '- **important** f:1 x - y' 'Important f:1 x - y' '* important: f:1 x - y'; do
  try 28 '## Done when\n- A\n' "Done when:\\n- met: A | evidence: f:1\\nFindings:\\n$f\\n"
  ok "an important finding is counted however it is written: $f" "$([ "$wrc" -eq 0 ] && [ "$(unrev 28 "1 important")" = 0 ]; echo $?)"
done
# badly <what> <review>: write fails and writes nothing
badly() { printf '%b' "$2" > "$tmp/review.md"; rm -f "$tmp/comment.md"; write o/r#28 --commits HEAD; ok "write fails: $1" "$([ "$rc" -eq 1 ] && [ ! -f "$tmp/comment.md" ] && [ -s "$tmp/err" ]; echo $?)"; }
m='Done when:\n- met: A | evidence: f:1\n'
badly "a finding that does not parse" "${m}Findings:\\nf:1 swallows an error\\n"
badly "text on the Findings line that is not none" "${m}Findings: 1 important, see above\\n"
badly "none, then a finding" "${m}Findings: none\\nimportant f:1 x - y\\n"
badly "two findings on one line" "${m}Findings:\\nminor f:1 x - y; important g:2 z - w\\n"
badly "an empty Findings" "${m}Findings:\\n"
badly "a Done-when line that does not parse" "Done when:\\n- met: A | evidence: f:1\\n- **not met**: B\\nFindings: none\\n"
badly "the count line names an important finding the list lacks" "o/r#28 review: 1 important, 0 minor, x\\n${m}Findings: none\\n"
printf 'no criteria\n' > "$tmp/body-28"; printf '%b' "$one" > "$tmp/review.md"; write o/r#28 --commits HEAD
ok "write: a ticket without a Done when: exit 1, says to post the plain summary" "$([ "$rc" -eq 1 ] && grep -q 'plain' "$tmp/err"; echo $?)"
try 29 '## Done when\n- A\n\nTouches: o/other#3\n' "$one"; ok "a ticket naming another repo: unreviewed" "$(unrev 29 "o/other")"
touch "$tmp/offline"; cp "$tmp/body-29" "$tmp/body-30"; issues 9 30; check; rm "$tmp/offline"
ok "a failed fetch: no record is used, a ticket no known commit names is said too, exit 1" "$([ "$rc" -eq 1 ] && [ "$(grep -c '^unreviewed ' <<<"$out")" -eq 2 ] && ! grep -q '^reviewed\|^met' <<<"$out"; echo $?)"

# A trailing related-tickets paragraph is not a condition (optivem/claude-skills#951).
n=30
for r in 'Повезано: #757.' 'Related: #757.' '**Related:** #757, o/r#758 and #759' 'See also:\n#757' '#757.'; do
  n=$((n + 1)); try $n "## Done when\n\n- A\n\n$r\n" "$one"; ok "a related-tickets paragraph after bullets is left out: $r" "$(is 0 "reviewed #$n $(git -C "$c" rev-parse --short=7 HEAD) 1/1"$'\n'"met #$n A | evidence: f:1")"
done
for r in 'It logs each retry.' 'Related: #757 is closed.' 'Also fix: #757.' 'Related: the export of #757.' '- Related: #757.'; do
  n=$((n + 1)); try $n "## Done when\n\n- A\n\n$r\n" "$one"; ok "anything else after bullets is still checked: $r" "$(has "open #$n ${r#- } | not in the review")"
done
try 50 '## Done when\nA\n\nRelated: #757.\n' "$one"; ok "no bullets: every paragraph is checked" "$(has "open #50 Related: #757. | not in the review")"

# Lines behind the Done-when list are no items (optivem/claude-skills#1039).
meta='Skill: implement. Plugin version: 1.0.0. Fallback taken: none.\n\nLayer: script - parsing\nof the ticket\n\nTouches: scripts/a.sh\n'
try 51 "## Done when\n\n- [ ] A\n\n$meta" "$one"; ok "metadata paragraphs after the list are no items" "$(is 0 "reviewed #51 $(git -C "$c" rev-parse --short=7 HEAD) 1/1"$'\n'"met #51 A | evidence: f:1")"
try 52 '## Done when\n- A\nTouches: scripts/a.sh\n**Source:** a run\n' "$one"; ok "a metadata line right under the list is not joined to it" "$(is 0 "reviewed #52 $(git -C "$c" rev-parse --short=7 HEAD) 1/1"$'\n'"met #52 A | evidence: f:1")"
try 53 '## Done when\n- A\n\nTouches: x\n\n- B\n' "$one"; ok "a bullet behind a metadata line is still an item" "$(has "open #53 B | not in the review")"

printf 'review-record-criteria.test.sh: %d passed, %d failed\n' "$pass" "$fail"; [ "$fail" -eq 0 ]
