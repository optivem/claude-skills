#!/usr/bin/env bash
# Tests for scripts/review-record.sh (optivem/claude-skills#946) with `gh` stubbed: a ticket implement reviewed is taken from
# its recorded review, one with no record or with a later commit naming it is not; only the repo's own people's comments
# count, a rebased commit is recognised, a changed Done when leaves its line open. No network.
# Run: bash scripts/tests/review-record.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0; out="" rc=0
export HOME="$tmp/home" STUB="$tmp" PATH="$tmp/bin:$PATH"; mkdir -p "$HOME" "$tmp/bin"
# gh stub: an issue's comments are $STUB/comments-<N> (none: []), its body $STUB/body-<N>; every call is logged.
cat > "$tmp/bin/gh" <<'SH2'
#!/usr/bin/env bash
filter="" path=""
while [ $# -gt 0 ]; do case "$1" in --jq) filter="$2"; shift 2 ;; api|--paginate) shift ;; *) path="$1"; shift ;; esac; done
echo "$path" >> "$STUB/calls"
case "$path" in
  repos/o/r/issues/*/comments) n="${path%/comments}"; n="${n##*/}"; [ ! -f "$STUB/down-$n" ] || { echo "HTTP 500" >&2; exit 1; }
    jq -c "$filter" <<<"$(cat "$STUB/comments-$n" 2>/dev/null || echo '[]')" ;;
  repos/o/r/issues/*) jq -r "$filter" <<<"$(jq -n --rawfile b "$STUB/body-${path##*/}" '{body: $b}')" ;;
  *) echo "gh stub: unexpected: $path" >&2; exit 1 ;;
esac
SH2
chmod +x "$tmp/bin/gh"
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s (exit %s, out: %s, err: %s)\n' "$1" "$rc" "$out" "$(cat "$tmp/err")"; fi; }

# A clone whose origin is a local bare repo behind a github.com URL.
git init -q --bare "$tmp/origin.git"; git -C "$tmp/origin.git" symbolic-ref HEAD refs/heads/main
c="$tmp/clone"; git init -q "$c"; git -C "$c" checkout -q -b main
git -C "$c" config user.name t; git -C "$c" config user.email t@t; git -C "$c" config commit.gpgsign false
git -C "$c" remote add origin https://github.com/o/r.git
fetched() { git -C "$c" push -q "$tmp/origin.git" +main:main; }   # pushed: the script's own fetch gets it
# That fetch reads the local bare repo, through a git wrapper, so `git remote get-url` still gives the github.com URL.
# $STUB/offline: it fails.
export REAL_GIT="$(command -v git)" ORIGIN="$tmp/origin.git" GIT_ALLOW_PROTOCOL=file
cat > "$tmp/bin/git" <<'SH2'
#!/usr/bin/env bash
if [[ " $* " == *" fetch "* ]]; then
  [ ! -f "$STUB/offline" ] || { echo "fatal: unable to access origin" >&2; exit 128; }
  exec "$REAL_GIT" -c "url.$ORIGIN.insteadOf=https://github.com/o/r.git" "$@"
fi
exec "$REAL_GIT" "$@"
SH2
chmod +x "$tmp/bin/git"
commit() { printf '%s\n' "$2" >> "$c/$1"; git -C "$c" add -A; git -C "$c" commit -q -m "$3"; git -C "$c" rev-parse HEAD; }

commit base.txt base "base" >/dev/null
s9="$(commit a.sh one "Add retry (o/r#9)")"
printf '## Why\n\n- not this\n\n## Done when\n\n- [ ] The export retries\n  3 times.\n- A test covers it | both ways.\n\n## Decisions\n- none\n' > "$tmp/body-9"
review() { cat > "$tmp/review.md"; }
write() { out="$(bash "$scripts/review-record.sh" write -C "$c" "$@" --review "$tmp/review.md" --out "$tmp/comment.md" 2>"$tmp/err")"; rc=$?; }
# post <N> <association> [<file>]: add the comment to the ticket
post() { local f="$tmp/comments-$1"; [ -f "$f" ] || echo '[]' > "$f"
  jq --arg a "$2" --rawfile b "${3:-$tmp/comment.md}" '. + [{user: {login: "u"}, author_association: $a, body: $b}]' "$f" > "$f.new" && mv "$f.new" "$f"; }
issues() { : > "$tmp/list"; for n in "$@"; do jq -nc --argjson n "$n" --rawfile b "$tmp/body-$n" \
  --argjson k "$(jq length "$tmp/comments-$n" 2>/dev/null || echo 0)" '{number: $n, body: $b, comments: $k, outside: false}' >> "$tmp/list"; done; }
check() { : > "$tmp/calls"; out="$(bash "$scripts/review-record.sh" check -C "$c" --list "$tmp/list" "$@" 2>"$tmp/err")"; rc=$?; }
is() { [ "$rc" -eq "$1" ] && [ "$out" = "$2" ]; echo $?; }

review <<'R'
o/r#9 review: 0 important, 1 minor, x/o-r-9.review.md
Done when:
- met: The export retries 3 times. | evidence: a.sh:1
- met: A test covers it | both ways. | evidence: tests/a.test.sh
Findings:
minor a.sh:1 a detail - it matters little
R
write o/r#9 --commits "$s9"
ok "write: every line recorded" "$(is 0 "recorded o/r#9: 2 of 2 Done-when lines met")"
ok "write: the comment names the commit and the count, not the local review path" "$(grep -qx "Review: 0 important, 1 minor. Reviewed: ${s9:0:7}" "$tmp/comment.md" && ! grep -q 'review.md' "$tmp/comment.md"; echo $?)"
cp "$tmp/comment.md" "$tmp/good.md"

want="reviewed #9 ${s9:0:7} 2/2
met #9 The export retries 3 times. | evidence: a.sh:1
met #9 A test covers it | both ways. | evidence: tests/a.test.sh"
fetched; post 9 MEMBER; issues 9; check
ok "a recorded review: every line from the record" "$(is 0 "$want")"
check --only "8"; ok "--only: another ticket is not read" "$([ "$rc" -eq 0 ] && [ -z "$out" ] && [ ! -s "$tmp/calls" ]; echo $?)"

# The pull before the push rebased the commit: another SHA, the same change.
git -C "$c" reset -q --hard HEAD~1; commit other.txt x "Other work" >/dev/null; printf 'one\n' > "$c/a.sh"; git -C "$c" add -A
git -C "$c" commit -q -m "Add retry (o/r#9)"; r9="$(git -C "$c" rev-parse HEAD)"; fetched; check
ok "a rebased commit is the reviewed one" "$([ "$r9" != "$s9" ] && [ "$(is 0 "${want/${s9:0:7}/${r9:0:7}}")" = 0 ]; echo $?)"

# The Done when changed since: the new line is open.
printf -- '\n## Done when\n\n- The export retries 3 times.\n- It logs each retry.\n' > "$tmp/body-9"; issues 9; check
ok "a Done-when line the review did not have is open" "$(is 0 "reviewed #9 ${r9:0:7} 1/2
met #9 The export retries 3 times. | evidence: a.sh:1
open #9 It logs each retry. | not in the review")"

# No record: no comment, an outside account's record, someone quoting one.
printf '**Done when**: it works\n' > "$tmp/body-10"; commit b.sh b "Add b (o/r#10)" >/dev/null; fetched; issues 10; check
ok "no review: unreviewed, no comment read" "$([ "$(is 0 "unreviewed #10 no review record")" = 0 ] && [ ! -s "$tmp/calls" ]; echo $?)"
sb="$(git -C "$c" rev-parse HEAD)"
printf 'Done when:\n- met: it works | evidence: b.sh:1\nFindings: none\n' > "$tmp/review.md"; write o/r#10 --commits "$sb"
post 10 NONE; issues 10; check; ok "a record by an outside account does not count" "$(is 0 "unreviewed #10 no review record")"
{ echo "look:"; cat "$tmp/comment.md"; } > "$tmp/quoted"; post 10 OWNER "$tmp/quoted"; issues 10; check
ok "a record quoted inside another comment does not count" "$(is 0 "unreviewed #10 no review record")"
post 10 COLLABORATOR; issues 10; check
ok "a collaborator's record counts (bold Done when)" "$(is 0 "reviewed #10 ${sb:0:7} 1/1"$'\n'"met #10 it works | evidence: b.sh:1")"

# The bar: a line without evidence or not met is open; an important finding left makes the record unusable.
printf 'Done when:\n- met: it works | evidence: none\nFindings: none\n' > "$tmp/review.md"; write o/r#10 --commits "$sb"
ok "write says which line stays open" "$(is 0 "recorded o/r#10: 0 of 1 Done-when lines met"$'\n'"open it works | the review gives no evidence")"
post 10 OWNER; issues 10; check
ok "the newest record counts; met without evidence is open" "$(is 0 "reviewed #10 ${sb:0:7} 0/1"$'\n'"open #10 it works | the review gives no evidence")"
printf 'Done when:\n- met: it works | evidence: b.sh:1\nFindings:\nimportant b.sh:1 it swallows an error - silent failure\n' > "$tmp/review.md"; write o/r#10 --commits "$sb"
post 10 OWNER; issues 10; check
ok "an important finding left: unreviewed, with the finding" "$(is 0 "unreviewed #10 its last review has 1 important findings
finding #10 b.sh:1 it swallows an error - silent failure")"
printf 'Done when:\n- met: it works | evidence: b.sh:1\nFindings:\nimportant b.sh:1 runs `$(touch %s/ran10)`\tlate - why\nminor b.sh:2 a detail - small\n- **important** b.sh:3 second - why\n' "$tmp" > "$tmp/review.md"; write o/r#10 --commits "$sb"
post 10 OWNER; issues 10; check
ok "one line per important finding, no minor one, printed as text" "$([ "$(is 0 "unreviewed #10 its last review has 2 important findings
finding #10 b.sh:1 runs \`\$(touch $tmp/ran10)\` late - why
finding #10 b.sh:3 second - why")" = 0 ] && [ ! -e "$tmp/ran10" ]; echo $?)"

# A later commit that names the ticket, and one that does not.
cp "$tmp/good.md" "$tmp/comment.md"; commit z.sh z "Unrelated" >/dev/null; fetched; issues 9; check
ok "a later commit that does not name it changes nothing" "$([ "$rc" -eq 0 ] && [[ "$out" == "reviewed #9 "* ]]; echo $?)"
l9="$(commit a.sh later "Retry less (o/r#9)")"; fetched; check
ok "a later commit naming it: unreviewed" "$(is 0 "unreviewed #9 a commit naming it was not reviewed: ${l9:0:7}")"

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

# save: the reviewer's hand-back as one review file per ticket (optivem/claude-skills#956).
r="$tmp/results"
save() { printf '%b' "$1" > "$tmp/back.md"; shift; out="$(bash "$scripts/review-record.sh" save --handback "$tmp/back.md" --results "$r" "$@" 2>"$tmp/err")"; rc=$?; }
a='o/r#60 review: 1 important, 1 minor, x/o-r-60.review.md\nimportant f:1 x - y\n\nDone when:\n- met: A | evidence: f:1\nFindings:\nimportant f:1 x - y\n- **minor** g:2 z - w\n'
b='**o/r#61 review: 0 important, 0 minor, x/o-r-61.review.md**\n\n```\nDone when:\n- met: B | evidence: f:2\nFindings: none\n```\n'
save "Here are both.\\n\\n$a\\nI also looked at the tests.\\n\\n$b\\nLet me know if you want more.\\n" o/r#60 o/r#61
ok "save: one file per ticket" "$(is 0 "saved o/r#60: 1 important, 1 minor, $r/o-r-60.review.md"$'\n'"saved o/r#61: 0 important, 0 minor, $r/o-r-61.review.md")"
ok "save: the file holds the review, free text left out" "$([ "$(cat "$r/o-r-60.review.md")" = "$(printf 'o/r#60 review: 1 important, 1 minor, x/o-r-60.review.md\nDone when:\n- met: A | evidence: f:1\nFindings:\nimportant f:1 x - y\n- **minor** g:2 z - w')" ] && [ "$(tail -n1 "$r/o-r-61.review.md")" = "Findings: none" ]; echo $?)"
printf '## Done when\n- A\n' > "$tmp/body-60"; rm -f "$tmp/comment.md"
out="$(bash "$scripts/review-record.sh" write -C "$c" o/r#60 --review "$r/o-r-60.review.md" --commits HEAD --out "$tmp/comment.md" 2>"$tmp/err")"; rc=$?
ok "save: write takes the saved file" "$(is 0 "recorded o/r#60: 1 of 1 Done-when lines met")"
# unsaved <what> <error text> <hand-back>: exit 1, names it, and no review file of the named tickets is left
unsaved() { save "$3" o/r#60 o/r#61
  ok "save fails: $1" "$([ "$rc" -eq 1 ] && grep -qF -- "$2" "$tmp/err" && [ ! -e "$r/o-r-60.review.md" ] && [ ! -e "$r/o-r-61.review.md" ]; echo $?)"; }
h='o/r#61 review: 0 important, 0 minor, x\nDone when:\n- met: B | evidence: f:2\n'
unsaved "a named ticket has no review" "o/r#61: no review" "$a"
unsaved "a Done-when line that does not parse" "line 4: o/r#61" "o/r#61 review: 0 important, 0 minor, x\\nDone when:\\n- met: B | evidence: f:2\\nB2 is fine too\\nFindings: none\\n$a"
unsaved "no Findings line" "o/r#61" "$a$h"
unsaved "an empty Findings" "o/r#61" "$a${h}Findings:\\n"
unsaved "a finding that does not parse" "o/r#61" "$a${h}Findings:\\nf:1 swallows an error\\n"
unsaved "two findings on one line" "o/r#61" "${a}o/r#61 review: 0 important, 1 minor, x\\nDone when:\\n- met: B | evidence: f:2\\nFindings:\\nminor f:1 x - y; important g:2 z - w\\n"
unsaved "none, then a finding" "o/r#61" "$a${h}Findings: none\\n\\nimportant f:1 x - y\\n"
unsaved "a finding behind free text" "o/r#60" "${h}Findings: none\\n${a}Also:\\nminor h:3 more - x\\n"
unsaved "fewer findings listed than counted" "o/r#61" "${a}o/r#61 review: 0 important, 2 minor, x\\nDone when:\\n- met: B | evidence: f:2\\nFindings:\\nminor f:1 x - y\\n\\nf:2 and another\\n"
unsaved "a header without the counts" "o/r#61" "${a}o/r#61 review: fine\\n"
unsaved "a review for a ticket not named" "o/r#62" "$a${h}Findings: none\\n${h//61/62}Findings: none\\n"
unsaved "a Done when with no review line above it" "line 1" "Done when:\\n- met: B | evidence: f:2\\nFindings: none\\n$a"

# The format's own words copied onto the Findings line (optivem/claude-skills#1061), as three reviews did.
h2='o/r#61 review: 0 important, 2 minor, x\nDone when:\n- met: B | evidence: f:2\n'
two='\nminor f:1 x - y\nminor g:2 z - w\n'
for lead in 'one per line below it:' 'one per line below' '2, one per line below'; do
  save "${a}${h2}Findings: $lead$two" o/r#60 o/r#61
  ok "save: the lead-in '$lead' is left out" "$([ "$rc" -eq 0 ] && [ "$(sed -n '/^Findings:/,$p' "$r/o-r-61.review.md")" = "$(printf 'Findings:\nminor f:1 x - y\nminor g:2 z - w')" ]; echo $?)"
  rm -f "$r"/*.review.md
done
unsaved "the lead-in with no finding" "empty Findings" "$a${h}Findings: one per line below it:\\n"
unsaved "the lead-in, then none" "not none and not a finding" "$a${h}Findings: one per line below it:\\nnone\\n"
unsaved "the lead-in with another count" "says 3" "${a}${h2}Findings: 3, one per line below$two"
unsaved "the lead-in with more words" "o/r#61" "${a}${h2}Findings: one per line below, and see above$two"
unsaved "other text before findings" "o/r#61" "${a}${h2}Findings: see below:$two"
unsaved "the lead-in, fewer findings than the review line counts" "o/r#61" "${a}${h2}Findings: one per line below it:\\nminor f:1 x - y\\n"

# save --agent: the hand-back read from the reviewer's own transcript (optivem/claude-skills#1011).
export OPTIVEM_TRANSCRIPTS="$tmp/logs"; t="$tmp/logs/p/s/subagents"; mkdir -p "$t"; unset CLAUDE_CODE_SESSION_ID
hb() { jq -nc --arg m "$1" '{type:"assistant",message:{content:[{type:"tool_use",name:"SubagentHandback",input:{message:$m}}]}}'; }
txt() { jq -nc --arg m "$1" '{type:"assistant",message:{content:[{type:"text",text:$m}]}}'; }
asked='{"type":"user","origin":{"kind":"coordinator"},"message":{"content":"Re-check the fix"}}'
agent() { out="$(bash "$scripts/review-record.sh" save --agent "$1" --results "$r" "${@:2}" 2>"$tmp/err")"; rc=$?; }
rev() { printf 'o/r#60 review: 0 important, 0 minor, x\nDone when:\n- met: %s | evidence: f:1 `$(touch %s/ran)`\nFindings: none' "$1" "$tmp"; }
saidv() { [ "$rc" -eq 0 ] && grep -qF -- "- met: $1 |" "$r/o-r-60.review.md"; echo $?; }
{ echo '{"type":"api-request"}'; echo 'not json'; hb "$(rev first)"; txt "Sent."; echo "$asked"; hb "$(rev second)"; txt "Sent."; } >"$t/agent-a1.jsonl"
agent a1 o/r#60; ok "agent: the last hand-back is saved" "$(saidv second)"
ok "agent: the text is data, never run" "$([ ! -e "$tmp/ran" ] && grep -qF '$(touch' "$r/o-r-60.review.md"; echo $?)"
{ hb "$(rev first)"; echo "$asked"; txt "$(printf 'Refused a second hand-back, so here:\n\n%s' "$(rev later)")"; } >"$t/agent-a2.jsonl"
agent a2 o/r#60; ok "agent: a later review returned as text wins" "$(saidv later)"
# failed <what> <error text> <id>
failed() { agent "$3" o/r#60; ok "agent fails: $1" "$([ "$rc" -eq 1 ] && grep -qF -- "$2" "$tmp/err" && grep -qF -- '--handback' "$tmp/err" && [ ! -e "$r/o-r-60.review.md" ]; echo $?)"; }
{ hb "$(rev first)"; echo "$asked"; txt "Looking."; } >"$t/agent-a3.jsonl"
failed "asked again, no newer review" "asked again" a3
txt "Looking." >"$t/agent-a4.jsonl"; failed "no hand-back" "no review" a4
failed "no transcript" "no transcript" a9
mkdir -p "$tmp/logs/q/s/subagents"; cp "$t/agent-a1.jsonl" "$tmp/logs/q/s/subagents/"
failed "two transcripts" "2 transcripts" a1
agent ../x o/r#60; ok "agent: a bad id is bad arguments" "$([ "$rc" -eq 2 ]; echo $?)"
out="$(bash "$scripts/review-record.sh" save --agent a2 --handback "$tmp/back.md" --results "$r" o/r#60 2>"$tmp/err")"; rc=$?
ok "save: --agent and --handback together are bad arguments" "$([ "$rc" -eq 2 ]; echo $?)"
out="$(bash "$scripts/review-record.sh" save --handback "$tmp/none.md" --results "$r" o/r#60 2>"$tmp/err")"; rc=$?
ok "a missing hand-back: the error says how to create it" "$([ "$rc" -eq 1 ] && grep -qF -- '--agent <agent id>' "$tmp/err"; echo $?)"

# Only the commits the reviewer was given count as reviewed (optivem/claude-skills#1039).
printf '## Done when\n- A\n' > "$tmp/body-70"
k1="$(commit k1 x "One (o/r#70)")"; k2="$(commit k2 x "Two (o/r#70)")"; k3="$(commit k3 x "Three (o/r#70)")"
brief() { jq -nc --arg m "$1" '{type:"user",message:{content:$m}}'; }
back() { hb "$(printf 'o/r#70 review: 0 important, 0 minor, x\nDone when:\n- met: A | evidence: f:1\nFindings: none')"; }
written() { rm -f "$tmp/comment.md"; out="$(bash "$scripts/review-record.sh" write -C "$c" o/r#70 --review "$r/o-r-70.review.md" --commits "$*" --out "$tmp/comment.md" 2>"$tmp/err")"; rc=$?; }
line() { grep -qxF -- "Review: 0 important, 0 minor. $1" "$tmp/comment.md"; echo $?; }
{ brief "Read git -C x diff ${k1:0:9}~1 ${k1:0:9}"; back; } >"$t/agent-b1.jsonl"
agent b1 o/r#70; written "$k1" "$k2"
ok "a commit the reviewer never saw is named as not reviewed" "$([ "$rc" -eq 0 ] && [ "$(line "Reviewed: ${k1:0:7}. Not reviewed: ${k2:0:7}")" = 0 ] && grep -qx "not reviewed ${k2:0:7}" <<<"$out" && ! head -n1 "$tmp/comment.md" | grep -q "$k2"; echo $?)"
# A fresh re-reviewer of a fix sees only the fix: what the first one saw still counts.
{ brief "Fix: git -C x show ${k3:0:8}"; back; } >"$t/agent-b2.jsonl"
agent b2 o/r#70; written "$k1" "$k2" "$k3"
ok "a later review adds its commits to the earlier ones" "$([ "$(line "Reviewed: ${k1:0:7}, ${k3:0:7}. Not reviewed: ${k2:0:7}")" = 0 ]; echo $?)"
rm -f "$r"/o-r-70.*
{ brief "Review"; jq -nc --arg c "git -C x diff ${k1:0:9}~1..${k2:0:9}" '{type:"assistant",message:{content:[{type:"tool_use",name:"Bash",input:{command:$c}}]}}'; back; } >"$t/agent-b3.jsonl"
agent b3 o/r#70
# The reviewed commit was picked onto another base: the same change under a new SHA.
git -C "$c" checkout -q -b picked "$k1~1"; commit p p "Other base" >/dev/null; git -C "$c" cherry-pick "$k1" >/dev/null; p1="$(git -C "$c" rev-parse HEAD)"; git -C "$c" checkout -q main
written "$p1" "$k2" "$k3"
ok "a range covers its commits, and a picked commit is recognised" "$([ "$(line "Reviewed: ${p1:0:7}, ${k2:0:7}. Not reviewed: ${k3:0:7}")" = 0 ]; echo $?)"
rm -f "$r"/o-r-70.*
{ brief "Review the uncommitted change: git diff -- a.sh"; back; } >"$t/agent-b4.jsonl"
agent b4 o/r#70; written "$k1"
ok "a review that names no commit (uncommitted change): listed, and said" "$([ "$rc" -eq 0 ] && [ "$(line "Reviewed: ${k1:0:7}")" = 0 ] && grep -q 'an uncommitted change was reviewed' "$tmp/err"; echo $?)"

# This session's transcript without the other sessions' folders, and a search that ends (optivem/claude-skills#1107).
mkdir -p "$tmp/logs/p/mine/subagents" "$tmp/logs/q/old/subagents"
{ hb "$(rev mine)"; } >"$tmp/logs/p/mine/subagents/agent-c1.jsonl"; { hb "$(rev old)"; } >"$tmp/logs/q/old/subagents/agent-c1.jsonl"
export CLAUDE_CODE_SESSION_ID=mine
agent c1 o/r#60; ok "agent: this session's transcript is taken, other sessions are not searched" "$(saidv mine)"
export CLAUDE_CODE_SESSION_ID=gone
agent a2 o/r#60; ok "agent: not in this session's folder: found in another's" "$(saidv later)"
# A search that takes too long, as `timeout` reports it.
printf '#!/usr/bin/env bash\nexit 124\n' >"$tmp/bin/timeout"; chmod +x "$tmp/bin/timeout"
OPTIVEM_TRANSCRIPT_TIMEOUT=7 failed "the search takes too long" "not found within 7s" a2
export CLAUDE_CODE_SESSION_ID=mine
failed "reading takes too long" "within 60s" c1
rm "$tmp/bin/timeout"; unset CLAUDE_CODE_SESSION_ID

# Errors and edges.
printf '## Done when\n- x\n' > "$tmp/body-11"; echo '[]' > "$tmp/comments-11"; issues 11; check
ok "a ticket no commit names: no line" "$(is 0 "")"
issues 9; touch "$tmp/down-9"; check
ok "comments that can't be read: unreviewed, exit 1" "$([ "$rc" -eq 1 ] && [[ "$out" == "unreviewed #9 its comments could not be read"* ]]; echo $?)"
rm "$tmp/down-9"
echo "o/r#9 review: looks good" > "$tmp/review.md"; rm -f "$tmp/comment.md"; write o/r#9 --commits "$l9"
ok "write: a review without the per-line format is an error, nothing written" "$([ "$rc" -eq 1 ] && [ ! -f "$tmp/comment.md" ]; echo $?)"
write o/r#9 --commits deadbeef; ok "write: an unknown commit is an error" "$([ "$rc" -eq 1 ]; echo $?)"

printf 'review-record.test.sh: %d passed, %d failed\n' "$pass" "$fail"; [ "$fail" -eq 0 ]
