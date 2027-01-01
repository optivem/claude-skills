#!/usr/bin/env bash
# Tests for scripts/prework.sh (optivem/claude-skills#345) with `gh` stubbed: one JSON line per ticket with state,
# assignees, labels, type, open blockers, the not_before verdict and the refined fields, and bad refs. No network.
# The other cases: prework-blockers, prework-body, prework-claims and prework-start.test.sh.
# Run: bash scripts/tests/prework.test.sh
set -uo pipefail
. "$(dirname "$0")/prework-lib.sh"

run o/r#1 '#2' 3 4
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$([ "$rc" -eq 0 ]; echo $?)"
ok "four lines" "$([ "$(wc -l <<<"$out")" -eq 4 ]; echo $?)"
ok "#1 state, assignees, labels, type" "$([ "$(field 1 '[.ref,.state,(.assignees|join(",")),(.labels|join(",")),.type]|join("|")')" = 'o/r#1|open|me|deferred|Bug' ]; echo $?)"
ok "#1 only the open blocker" "$([ "$(field 1 '.blockers|join(",")')" = 'o/other#7' ]; echo $?)"
ok "#1 a blocker with no status needs refining" "$([ "$(field 1 '[.blocked_kind, (.blocker_kinds|map("\(.ref)=\(.kind)")|join(","))]|join("|")')" = 'needs-refining|o/other#7=needs-refining' ]; echo $?)"
ok "#4 no blockers: blocked_kind none" "$([ "$(field 4 '.blocked_kind')" = 'none' ]; echo $?)"
ok "#1 refined, no marker" "$([ "$(field 1 '[.done_when,.refined,.not_before.verdict]|join("|")')" = 'true|true|none' ]; echo $?)"
ok "#2 not refined: no Done when, one unticked question, Decisions present" "$([ "$(field 2 '[.done_when,.open_questions,.decisions,.refined]|join("|")')" = 'false|1|true|false' ]; echo $?)"
ok "#2 waiting on 9.0.0" "$([ "$(field 2 '[.not_before.version,.not_before.verdict]|join("|")')" = '9.0.0|waiting' ]; echo $?)"
ok "#3 CRLF body: refined, released marker, no type issue" "$([ "$(field 3 '[.refined,.not_before.verdict,.type]|join("|")')" = 'true|released|Task' ]; echo $?)"
ok "#1 touches: the Touches: line, trimmed" "$([ "$(field 1 .touches)" = 'scripts/a.sh, skills/b/SKILL.md' ]; echo $?)"
ok "#2 a parent: two open sub-issues (#708)" "$([ "$(field 2 '[.parent,.open_sub_issues]|join("|")')" = 'true|2' ]; echo $?)"
ok "#1 not a parent: no sub-issues" "$([ "$(field 1 '[.parent,.open_sub_issues]|join("|")')" = 'false|0' ]; echo $?)"
ok "#2 no Touches: line: null" "$([ "$(field 2 '.touches == null')" = true ]; echo $?)"
ok "#4 closed" "$([ "$(field 4 .state)" = closed ]; echo $?)"
ok "#4 no blockers, outside false" "$([ "$(field 4 '[(.blockers|length),.outside]|join("|")')" = '0|false' ]; echo $?)"

run 5 6
ok "bold headings: #5 done_when, 1 open question, decisions" "$([ "$(field 1 '[.done_when,.open_questions,.decisions,.refined]|join("|")')" = 'true|1|true|false' ]; echo $?)"
ok "bold headings: #6 **Touches**: line" "$([ "$(field 2 .touches)" = 'lib/ (one Go package)' ]; echo $?)"
ok "bold headings: #6 refined, Steps checkbox not counted" "$([ "$(field 2 '[.done_when,.open_questions,.refined]|join("|")')" = 'true|0|true' ]; echo $?)"

# bare (optivem/claude-skills#891): empty or only images; text beside an image is not bare.
run 250 251 252 3
ok "bare: images only and empty are bare, text beside an image is not (got $(jq -r .bare <<<"$out" | tr '\n' ' '))" "$([ "$(jq -r .bare <<<"$out" | tr -d '\r' | paste -sd, -)" = true,true,false,false ]; echo $?)"

run 7 8 9 1
ok "restuck: #7 stuck comment, never edited" "$([ "$(field 1 .restuck)" = true ]; echo $?)"
ok "not restuck: #8 body edited after the stuck comment" "$([ "$(field 2 .restuck)" = false ]; echo $?)"
ok "not restuck: #9 latest comment is not a stuck one; #1 has no comments" "$([ "$(field 3 .restuck)|$(field 4 .restuck)" = 'false|false' ]; echo $?)"
ok "no deferred fields: the run never calls its own stuck tickets deferred (optivem/claude-skills#624)" "$([ "$(field 1 '[has("redeferred"), has("undeferred")]|join("|")')" = 'false|false' ]; echo $?)"

run 10 11
ok "unstuck, not restuck: #10 stuck label removed after the stuck comment (got $out)" "$([ "$(field 1 '[.unstuck,.restuck]|join("|")')" = 'true|false' ]; echo $?)"
ok "restuck: #11 an older run's deferred label removed before the comment" "$([ "$(field 2 '[.unstuck,.restuck]|join("|")')" = 'false|true' ]; echo $?)"
ok "removed_labels: #11 decision and deferred removed, P1 re-added" "$([ "$(field 2 '.removed_labels|join(",")')" = 'decision,deferred' ]; echo $?)"
ok "removed_labels: #1 none" "$(run 1; [ "$(field 1 '.removed_labels|length')" = 0 ]; echo $?)"

run 12 13 2
ok "title (got $(field 1 .title))" "$([ "$(field 1 .title)" = T12 ]; echo $?)"
ok "#12 questions answered under Decisions (also in other case and backticks) not counted; draft and unanswered counted; Steps not counted" "$([ "$(field 1 .open_questions)" = 2 ]; echo $?)"
ok "#12 a Done when: line only under Decisions: done_when false, done_when_in_decisions true (#633)" "$([ "$(field 1 '[.done_when,.done_when_in_decisions,.type]|join("|")')" = 'false|true|Feature' ]; echo $?)"
ok "#2 no Done when anywhere: both false" "$([ "$(field 3 '[.done_when,.done_when_in_decisions]|join("|")')" = 'false|false' ]; echo $?)"
ok "#12 prose release wait flagged" "$([ "$(field 1 .prose_wait)" = 'Waits on the optivem-testing 1.1.10 release.' ]; echo $?)"
run 24
ok "#24 a body that only mentions the Not before mechanism (#601's wording): no prose_wait (#609)" "$([ "$(field 1 '.prose_wait == null')" = true ]; echo $?)"
run 12 13 2
ok "#13 a Not before: line: no prose_wait" "$([ "$(field 2 '.prose_wait == null')" = true ]; echo $?)"
ok "#2 no release wait in prose: null" "$([ "$(field 3 '.prose_wait == null')" = true ]; echo $?)"
run o/r#99
ok "unreadable ticket: error line, exit 1 (got $rc: $out)" "$([ "$rc" -eq 1 ] && [ "$(field 1 '.error|startswith("could not read")')" = true ]; echo $?)"
run
ok "no refs: exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"
run nonsense
ok "bad ref: exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"

finish
