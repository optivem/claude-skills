#!/usr/bin/env bash
# Tests for scripts/prework.sh: what a ticket body says (prose waits, other and archived repos, another repo's version,
# the pipeline-bug marker, duplicate_of, design, mockup, a prose `Not before`) and a ref
# with a trailing CR. `gh` stubbed (prework-lib.sh). No network.
# Run: bash scripts/tests/prework-body.test.sh
set -uo pipefail
. "$(dirname "$0")/prework-lib.sh"

# optivem/claude-skills#853: a `Blocks <ref>` line, or a line whose subject is another ticket, is not this ticket waiting.
run 50 51
ok "#50 a Blocks <ref> line and a line about another ticket's wait: no prose_wait (#853) (got $(field 1 .prose_wait))" "$([ "$(field 1 '.prose_wait == null')" = true ]; echo $?)"
ok "#51 another ticket waits until this one ships: no prose_wait (#853)" "$([ "$(field 2 '.prose_wait == null')" = true ]; echo $?)"

# optivem/claude-skills#855: other_repos and archived_repos.
run 52 1
ok "#52 other_repos: the repos named outside o/r, own repo left out (got $(field 1 '.other_repos|join(",")'))" "$([ "$(field 1 '.other_repos|sort|join(",")')" = 'o/gone,o/live,o/old' ]; echo $?)"
ok "#52 archived_repos: only the archived ones (got $(field 1 '.archived_repos|join(",")'))" "$([ "$(field 1 '.archived_repos|sort|join(",")')" = 'o/gone,o/old' ]; echo $?)"
ok "#1 names no other repo: both empty" "$([ "$(field 2 '[.other_repos,.archived_repos]|tojson')" = '[[],[]]' ]; echo $?)"

# Another repo's version (optivem/claude-skills#595): compared with that repo's release, not o/r's v2.0.0.
run 14 15 2
ok "#14 Not before: x/y 1.7.0: released by x/y (got $(field 1 .not_before))" "$([ "$(field 1 '[.not_before.version,.not_before.repo,.not_before.verdict]|join("|")')" = '1.7.0|x/y|released' ]; echo $?)"
ok "#15 bold repo form 1.8.0: waiting on x/y" "$([ "$(field 2 '[.not_before.version,.not_before.repo,.not_before.verdict]|join("|")')" = '1.8.0|x/y|waiting' ]; echo $?)"
ok "#2 own repo's version: repo null" "$([ "$(field 3 '.not_before.repo == null')" = true ]; echo $?)"

# A pipeline Bug (optivem/claude-skills#596): github-actions[bot] and the pipeline-bug marker: trusted and refined.
run 16 17
ok "#16 pipeline Bug: outside false, refined true (got $(field 1 '[.outside,.refined]|join("|")'))" "$([ "$(field 1 '[.outside,.refined]|join("|")')" = 'false|true' ]; echo $?)"
ok "#17 the marker from another account: outside, not refined" "$([ "$(field 2 '[.outside,.refined]|join("|")')" = 'true|false' ]; echo $?)"

# duplicate_of (optivem/claude-skills#877): same Touches and a shared Done-when line, within one call.
run o/r#60 o/r#61 o/r#62
ok "#60 names its twin #61 as duplicate_of" "$([ "$(field 1 '.duplicate_of')" = o/r#61 ]; echo $?)"
ok "#61 names #60" "$([ "$(field 2 '.duplicate_of')" = o/r#60 ]; echo $?)"
ok "#62 same Touches but another Done when: not a duplicate" "$([ "$(field 3 '.duplicate_of')" = null ]; echo $?)"
# Sub-issues of one epic share their template: never duplicates of each other (optivem/claude-skills#921).
run o/r#93 o/r#94
ok "siblings of one parent: duplicate_of null" "$([ "$(field 1 '.duplicate_of')|$(field 2 '.duplicate_of')" = 'null|null' ]; echo $?)"
ok "internal par field not printed" "$([ "$(field 1 'has("par")')" = false ]; echo $?)"
run o/r#93 o/r#95
ok "the same body under different parents is still a duplicate" "$([ "$(field 1 '.duplicate_of')" = o/r#95 ]; echo $?)"
ok "internal dwt field not printed" "$([ "$(field 1 'has("dwt")')" = false ]; echo $?)"
run o/r#60
ok "a lone ticket: duplicate_of null" "$([ "$(field 1 '.duplicate_of')" = null ]; echo $?)"

# design (optivem/claude-skills#909): only the exact approved line counts, and a draft is not refined.
run 260 261 262 263 264 265 266 267 268
want=approved,draft,draft,unmarked,cleared,null,null,draft,unmarked
got="$(jq -sr 'map(.design // "null") | join(",")' <<<"$out")"
ok "design: the status of the ## Design section (got: $got)" "$([ "$got" = "$want" ]; echo $?)"
got="$(jq -sr 'map(select(.refined | not) | .ref) | join(",")' <<<"$out")"
ok "a draft design is not refined, every other one is (not refined: $got)" "$([ "$got" = o/r#261,o/r#262,o/r#267 ]; echo $?)"

# mockup (optivem/claude-skills#1009): the same rule on the ## Mockup section; only approved or cleared lets it be refined.
run 269 270 271 272 260
got="$(jq -sr 'map(.mockup // "null") | join(",")' <<<"$out")"
ok "mockup: the status of the ## Mockup section (got: $got)" "$([ "$got" = draft,approved,cleared,draft,null ]; echo $?)"
got="$(jq -sr 'map(select(.refined | not) | .ref) | join(",")' <<<"$out")"
ok "a ticket without its accepted mockup is not refined (not refined: $got)" "$([ "$got" = o/r#269,o/r#272 ]; echo $?)"

# A prose 'Not before' line with no version: verdict unknown, never none (optivem/claude-skills#878).
run o/r#63 o/r#24
ok "#63 'Not before that release.' gives verdict unknown" "$([ "$(field 1 '.not_before.verdict')" = unknown ]; echo $?)"
ok "#24 a backticked mention of the mechanism stays none" "$([ "$(field 2 '.not_before.verdict')" = none ]; echo $?)"

# A ref ending in CR (jq -r on Windows) is accepted (optivem/claude-skills#882).
run $'o/r#60\r'
ok "a ref with a trailing CR is accepted (rc $rc: $(cat "$tmp/err"))" "$([ "$rc" -eq 0 ] && [ "$(field 1 .ref)" = o/r#60 ]; echo $?)"

# Translated headings (optivem/claude-skills#1071): unread without the `headings` setting, read like English with it.
facts() { field "$1" '[.done_when,.open_questions,.decisions]|join("|")'; }
run 300 301
ok "no headings setting: the translated headings are not read (got $(facts 1), $(facts 2))" "$([ "$(facts 1) $(facts 2)" = 'false|0|false false|0|false' ]; echo $?)"
mkdir -p "$tmp/clone/.claude"
echo '{"headings":{"doneWhen":["završeno kada","Fertig, wenn (DoD)"],"openQuestions":["Otvorena pitanja"],"decisions":["Odluke"]}}' > "$tmp/clone/.claude/optivem.json"
run 300 301
ok "headings: Done when, the unanswered question and Decisions are read (got $(facts 1), $(cat "$tmp/err"))" "$([ "$(facts 1)" = 'true|1|true' ]; echo $?)"
ok "headings: a bold line with its text on it, regex characters in the name (got $(field 2 .done_when))" "$([ "$(field 2 .done_when)" = true ]; echo $?)"
# From a folder that is no clone, a full ref is still read (the setting is then the user's).
mkdir -p "$tmp/plain"; out="$(bash "$scripts/prework.sh" -C "$tmp/plain" o/r#14 2>"$tmp/err")"; rc=$?
ok "-C outside a clone: the ticket is read, and it is said (rc $rc, $(field 1 '[.ref,.error]|tostring'), $(cat "$tmp/err"))" "$([ "$rc" -eq 0 ] && [ "$(field 1 '.error // "none"')" = none ] && [ "$(field 1 .ref)" = o/r#14 ] && grep -q '^note: ' "$tmp/err"; echo $?)"
# A ticket of another repo: its own clone's setting, also under a path with a space, never the setting of -C's repo.
sp="$tmp/spaced clone"; mkdir -p "$sp/.claude"; git -C "$sp" init -q; git -C "$sp" remote add origin https://github.com/o/spaced.git
mv "$tmp/clone/.claude/optivem.json" "$sp/.claude/"
run o/spaced#300
ok "headings: another repo's clone, with a space in its path (got $(facts 1), $(cat "$tmp/err"))" "$([ "$(facts 1)" = 'true|1|true' ]; echo $?)"
mkdir "$tmp/zz-no-origin"; git -C "$tmp/zz-no-origin" init -q   # workspace.sh fails here, after it listed the clone
run o/spaced#300
ok "headings: a later folder workspace.sh cannot name does not hide the clone (got $(facts 1), $(cat "$tmp/err"))" "$([ "$(facts 1)" = 'true|1|true' ] && grep -q 'workspace.sh failed' "$tmp/err"; echo $?)"
rm -r "${tmp:?}/zz-no-origin"
mv "$sp/.claude/optivem.json" "$tmp/clone/.claude/"
run o/gone#300
ok "headings: no clone of its repo: said, and not read from -C's repo (got $(facts 1), $(cat "$tmp/err"))" "$([ "$(facts 1)" = 'false|0|false' ] && grep -q 'no clone of o/gone found' "$tmp/err"; echo $?)"
rm "$tmp/clone/.claude/optivem.json"

# Unticked boxes outside Steps, Done when and Open questions (optivem/claude-skills#1072).
run 302 16 17 1
got="$(field 1 '[(.unticked_elsewhere // [])[] | "\(.heading)=\(.line)"] | join("|")')"
ok "unticked_elsewhere: other headings only, not Steps, Done when, Open questions or code (got: $got)" "$([ "$got" = '=no heading|Before the work=which host? - Recommended: a|Steps to reproduce=c|Prerequisites=get a key' ]; echo $?)"
ok "unticked_elsewhere: the Open question is still counted once (got $(field 1 .open_questions))" "$([ "$(field 1 .open_questions)" = 1 ]; echo $?)"
got="$(jq -sc 'map([(.unticked_elsewhere // null)[]?.line] )' <<<"$out" | tr -d '\r')"
ok "unticked_elsewhere: empty with no such box, and never an outside account's text (got: $got)" "$([ "$(field 3 '.unticked_elsewhere | tojson')" = '[]' ] && [ "$(field 4 '.unticked_elsewhere | tojson')" = '[]' ] && [ "$(field 2 '.unticked_elsewhere[0].line')" = secret ]; echo $?)"

# An approval covers only its own high-risk change: another change of the ticket is a new question (optivem/claude-skills#1113).
run 303
ok "a new high-risk change is asked although an earlier one was approved (got $(field 1 .open_questions))" "$([ "$(field 1 .open_questions)" = 1 ]; echo $?)"

# A box in a fenced code block is an example, not an open question (optivem/claude-skills#1130).
run 310 311
ok "#310 only a fenced box: no open question, refined (got $(field 1 '[.open_questions,.refined]|join("|")'))" "$([ "$(field 1 '[.open_questions,.refined]|join("|")')" = '0|true' ]; echo $?)"
ok "#311 the question after a fenced block with a heading is counted (got $(field 2 .open_questions))" "$([ "$(field 2 .open_questions)" = 1 ]; echo $?)"

finish
