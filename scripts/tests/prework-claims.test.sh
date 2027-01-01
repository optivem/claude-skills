#!/usr/bin/env bash
# Tests for scripts/prework.sh: who works a ticket (stale claims, kind, shipped commits, ATDD autonomous) and the order
# of the parallel reads. `gh` stubbed (prework-lib.sh, with ticket-lock-stub.sh for the claim-rule.sh locks). No network.
# Run: bash scripts/tests/prework-claims.test.sh
set -uo pipefail
. "$(dirname "$0")/prework-lib.sh"

# Stale claims (optivem/claude-skills#703): an assigned ticket whose newest `In run <ref>` comment names a closed or dead run.
printf '#!/usr/bin/env bash\n[ "$3" = alive ] || exit 1\ncase "$4" in o/r#90) echo "dead $4 2020-01-01T00:00:00Z" ;; o/r#91) echo "live $4 2026-01-01T00:00:00Z" ;; o/r#92) echo "closed $4" ;; *) exit 1 ;; esac\n' > "$tmp/bin/stub-run-ticket.sh"
export OPTIVEM_RUN_TICKET_SH="$tmp/bin/stub-run-ticket.sh"
run 30 31 32 33 1
ok "#30 newest claim names a dead run: stale_claim o/r#90 (got $(field 1 .stale_claim))" "$([ "$(field 1 .stale_claim)" = 'o/r#90' ]; echo $?)"
ok "#31 claim names a live run: null" "$([ "$(field 2 '.stale_claim == null')" = true ]; echo $?)"
ok "#32 assigned, no run claim (the user's): null, still a skip" "$([ "$(field 3 '.stale_claim == null')" = true ]; echo $?)"
ok "#33 claim names a closed run: stale_claim o/r#92" "$([ "$(field 4 .stale_claim)" = 'o/r#92' ]; echo $?)"
ok "#1 assigned, no comments: null" "$([ "$(field 5 '.stale_claim == null')" = true ]; echo $?)"
run 2
ok "#2 unassigned: stale_claim null" "$([ "$(field 1 '.stale_claim == null')" = true ]; echo $?)"

# Kind (optivem/claude-skills#635): the native type, else the enhancement / bug label.
run 1 22 23 2
ok "#1 native type Bug: kind Bug from type" "$([ "$(field 1 '[.kind,.kind_from]|join("|")')" = 'Bug|type' ]; echo $?)"
ok "#22 no type, enhancement label: Feature from label" "$([ "$(field 2 '[.kind,.kind_from]|join("|")')" = 'Feature|label' ]; echo $?)"
ok "#23 no type, bug label: Bug from label" "$([ "$(field 3 '[.kind,.kind_from]|join("|")')" = 'Bug|label' ]; echo $?)"
ok "#2 no type, no label: none" "$([ "$(field 4 '[.kind,.kind_from]|join("|")')" = '|none' ]; echo $?)"

# Shipped (optivem/claude-skills#637): commits on the upstream default branch naming the ref.
for m in "Add export (o/r#3)" "More export (#3)" "Plan REL #3 done" "Other repo (x/other#3)" "Prefixed (xo/r#3)" "WIP: import (o/r#2)" "Part one (partial, o/r#5)" "Fix #30 only"; do
  git -C "$tmp/clone" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "$m"
done
git -C "$tmp/clone" update-ref refs/remotes/origin/main HEAD
git -C "$tmp/clone" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "Local only (o/r#5)"
s3="$(git -C "$tmp/clone" log --format=%h --grep='Add export' | tr -d '\r' | jq -R -s -c 'split("\n") | map(select(length > 0))')"
run 3 2 5 14
ok "#3 only the commit naming o/r#3 counts; a bare #3, REL #3, x/other#3 and xo/r#3 don't (optivem/claude-skills#756) (got $(field 1 '.shipped|tojson'))" "$([ "$(field 1 '.shipped|tojson')" = "$s3" ] && [ "$(field 1 '.shipped|length')" = 1 ]; echo $?)"
ok "#2 only a WIP commit: none" "$([ "$(field 2 '.shipped|tojson')" = '[]' ]; echo $?)"
ok "#5 a partial commit and an unpushed one: none (#30 is not #3 or #5)" "$([ "$(field 3 '.shipped|tojson')" = '[]' ]; echo $?)"

# optivem/claude-skills#854: a commit that names the ticket but only parks it is shipped_uncertain.
for m in "Park the jobs until the fix lands (o/r#14)" "Restore the jobs (o/r#14)"; do
  git -C "$tmp/clone" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "$m"
done
git -C "$tmp/clone" update-ref refs/remotes/origin/main HEAD
sp="$(git -C "$tmp/clone" log --format=%h --grep='Park the jobs' | tr -d '\r')"
run 14 3
ok "#14 a parking commit and a fix commit: both in shipped, only the parking one in shipped_uncertain (got $(field 1 '.shipped_uncertain|tojson'))" "$([ "$(field 1 '.shipped|length')" = 2 ] && [ "$(field 1 '.shipped_uncertain|tojson')" = "[\"$sp\"]" ]; echo $?)"
ok "#3 a plain fix commit: shipped_uncertain empty" "$([ "$(field 2 '.shipped_uncertain|tojson')" = '[]' ]; echo $?)"

run 1 2 3 4 5 6 7 8
ok "parallel read keeps the argument order though #1 is slowest (got $(jq -r .ref <<<"$out" | tr -d '\r' | tr '\n' ' '))" "$([ "$(jq -r .ref <<<"$out" | tr -d '\r' | tr '\n' ' ')" = 'o/r#1 o/r#2 o/r#3 o/r#4 o/r#5 o/r#6 o/r#7 o/r#8 ' ]; echo $?)"
PREWORK_JOBS=2 run 1 2 3 4 5
ok "bounded to 2 jobs: five lines in order (got $rc)" "$([ "$rc" -eq 0 ] && [ "$(jq -r .ref <<<"$out" | tr -d '\r' | tr '\n' ' ')" = 'o/r#1 o/r#2 o/r#3 o/r#4 o/r#5 ' ]; echo $?)"
run 2 o/r#99 3
ok "an unreadable ticket in the middle keeps its place, exit 1 (got $rc)" "$([ "$rc" -eq 1 ] && [ "$(field 2 .ref)" = 'o/r#99' ] && [ "$(field 3 .ref)" = 'o/r#3' ]; echo $?)"

# autonomous (optivem/claude-skills#839): an `atdd: true` repo hands its Feature and Bug tickets to `gh optivem orchestrate`.
run o/r#22 o/r#23 o/r#3
ok "non-ATDD repo: autonomous null for a Feature, a Bug and a Task" "$([ "$(jq -sr 'map(.autonomous) | map(. == null) | all' <<<"$out")" = true ]; echo $?)"
mkdir -p "$tmp/clone/.claude"; echo '{"atdd": true}' > "$tmp/clone/.claude/optivem.json"
run o/r#22 o/r#23 o/r#3 o/r#7
reason='handled by gh optivem orchestrate (ATDD repo): a story/bug'
ok "ATDD repo: a Feature (label) is skipped with the reason" "$([ "$(field 1 '.autonomous')" = "$reason" ]; echo $?)"
ok "ATDD repo: a Bug (label) is skipped with the reason" "$([ "$(field 2 '.autonomous')" = "$reason" ]; echo $?)"
ok "ATDD repo: a Task is taken" "$([ "$(field 3 '.autonomous')" = null ]; echo $?)"
ok "ATDD repo: an untyped ticket is taken" "$([ "$(field 4 '.autonomous')" = null ]; echo $?)"
run o/r#1
ok "ATDD repo: a Bug by native type is skipped" "$([ "$(field 1 '.autonomous')" = "$reason" ]; echo $?)"
rm -rf "$tmp/clone/.claude"

finish
