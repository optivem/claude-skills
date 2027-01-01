#!/usr/bin/env bash
# Tests for scripts/prework.sh: blockers (stale and unclear, spikes, blocker kinds, `--blockers`), removed labels after
# the deferred-to-stuck migration, and long or unreadable tickets. `gh` stubbed (prework-lib.sh). No network.
# Run: bash scripts/tests/prework-blockers.test.sh
set -uo pipefail
. "$(dirname "$0")/prework-lib.sh"

# Stale blockers (optivem/claude-skills#613): a Decisions line that says the ticket no longer waits on an open blocker.
run 18 1
ok "#18 stale_blockers: #254 (own repo, #M) and o/other#7 (full ref, backticks), clause after ; not counted (got $(field 1 -c .stale_blockers))" "$([ "$(field 1 '[.stale_blockers[].blocker]|join(",")')" = 'o/r#254,o/other#7' ] && [ "$(field 1 '.stale_blockers[0].line')" = 'No longer waits on #254 (the user, 2026-12-09)' ]; echo $?)"
ok "#18 unclear_blockers: #300 named without saying so; #301 only in a draft line and not #3010: nothing (got $(field 1 -c .unclear_blockers))" "$([ "$(field 1 '[.unclear_blockers[].blocker]|join(",")')" = 'o/r#300' ]; echo $?)"
ok "#1 no Decisions: both empty" "$([ "$(field 2 '[(.stale_blockers|length),(.unclear_blockers|length)]|join("|")')" = '0|0' ]; echo $?)"
run 40
ok "#40 a 'blocks this' / 'waits on' / 'still blocked by' line confirms the wait: only #17 is unclear (got $(field 1 -c .unclear_blockers))" "$([ "$(field 1 '[.unclear_blockers[].blocker]|join(",")')" = 'o/r#17' ]; echo $?)"
# A line that says the ticket is blocked by, waits on or is parked until the blocker confirms the wait (optivem/claude-skills#952).
run 97
ok "#97 'no longer waits on / blocked by' and 'not blocked by' stay stale (got $(field 1 -c .stale_blockers))" "$([ "$(field 1 '[.stale_blockers[].blocker]|join(",")')" = 'o/r#21,o/r#22,o/r#23' ]; echo $?)"
ok "#97 confirmed waits are not unclear; a bare mention, a negation or a question still is (got $(field 1 -c '[.unclear_blockers[].blocker]'))" "$([ "$(field 1 '[.unclear_blockers[].blocker]|join(",")')" = 'o/r#20,o/r#24,o/r#25,o/r#26,o/r#27' ]; echo $?)"
# "maybe with #N" blocks nothing (optivem/claude-skills#1072); the same blocker named again elsewhere still is unclear.
run 98
ok "#98 'maybe (together) with' is not an unclear blocker (got $(field 1 -c '[.unclear_blockers[].blocker]'))" "$([ "$(field 1 '[.unclear_blockers[].blocker]|join(",")')" = 'o/r#17,o/r#19' ]; echo $?)"
# A spike a decision names but nothing links (optivem/claude-skills#919).
run 75 76 77 78 79
ok "#75 'file a spike first' with no link is flagged (got $(field 1 .unlinked_spike))" "$([ "$(field 1 '.unlinked_spike')" = 'which store?: file a spike first (2026-12-22)' ]; echo $?)"
ok "#76 a closed linked spike: not flagged, no open blocker" "$([ "$(field 2 '[.unlinked_spike, (.blockers|length)]|tojson')" = '[null,0]' ]; echo $?)"
ok "#77 a 'no spike' answer: not flagged" "$([ "$(field 3 '.unlinked_spike')" = null ]; echo $?)"
ok "#78 a 'yes' to 'spike first?' is flagged" "$([ "$(field 4 '.unlinked_spike != null')" = true ]; echo $?)"
ok "#79 a spike ticket itself: not flagged" "$([ "$(field 5 '.unlinked_spike')" = null ]; echo $?)"

# Blocker kinds (optivem/claude-skills#812, the shared blocker-kind rule): #41's only open blocker is a live check, so it is
# workable (blocked_kind live-check, which never blocks); #42 waits on a live check, a Ready ticket and a decision: needs you.
run 41 42
ok "#41 only a live-check blocker: workable (got $(field 1 -c '[.blocked_kind, .blocker_kinds]'))" "$([ "$(field 1 '[.blocked_kind, (.blocker_kinds|map("\(.ref)=\(.kind)")|join(","))]|join("|")')" = 'live-check|o/r#60=live-check' ]; echo $?)"
# A blocker read that fails is an error line and exit 1, never "no blockers" (optivem/claude-skills#812).
run 43
ok "#43 failed blocker read: exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
ok "#43 failed blocker read: an error line, no blockers field (got $out)" "$([ "$(jq -r '[.ref, (.error | startswith("could not read its blockers: ") and contains("HTTP 502")), (has("blockers"))] | map(tostring) | join("|")' <<<"$out")" = 'o/r#43|true|false' ]; echo $?)"
run 41 42
ok "#42 a decision blocker needs you, next to a queue wait and a live check (got $(field 2 -c '[.blocked_kind, .blocker_kinds]'))" "$([ "$(field 2 '[.blocked_kind, (.blocker_kinds|map(.kind)|join(","))]|join("|")')" = 'needs-you|live-check,queue-wait,needs-you' ]; echo $?)"

# An empty Done when section (optivem/claude-skills#633): the heading alone is no Done when.
run 19 6
ok "#19 an empty ## Done when section: done_when false (got $(field 1 -c '[.done_when,.done_when_in_decisions]'))" "$([ "$(field 1 '[.done_when,.done_when_in_decisions,.refined]|join("|")')" = 'false|false|false' ]; echo $?)"
ok "#6 text on the bold Done when line itself: done_when true" "$([ "$(field 2 .done_when)" = true ]; echo $?)"

# The deferred-to-stuck migration (optivem/claude-skills#634): its `deferred` removal is not the user's.
run 20 21
ok "#20 deferred removed by the migration (Relabelled comment, same account, seconds apart): not in removed_labels (got $(field 1 -c .removed_labels))" "$([ "$(field 1 '.removed_labels|length')" = 0 ]; echo $?)"
ok "#21 deferred removed with no migration comment: the user's, in removed_labels (got $(field 2 -c .removed_labels))" "$([ "$(field 2 '.removed_labels|join(",")')" = deferred ]; echo $?)"

# --blockers (optivem/claude-skills#893): only the three blocker fields, from the ticket and its blocked-by links.
run o/r#18 o/r#12 o/r#43; full="$out"
: > "$tmp/gh.log"; GH_LOG="$tmp/gh.log" run --blockers o/r#18 o/r#12 o/r#43
ok "--blockers: a failed blocker read is exit 1 with its error line" "$([ "$rc" -eq 1 ] && field 3 '.error' | grep -q 'could not read its blockers'; echo $?)"
ok "--blockers: ref and the three fields only" "$([ "$(field 1 'keys_unsorted | join(",")')" = ref,stale_blockers,unclear_blockers,prose_wait ]; echo $?)"
want="$(jq -c 'if has("error") then . else {ref, stale_blockers, unclear_blockers, prose_wait} end' <<<"$full")"
ok "--blockers: the same values as the full pre-flight (got: $out)" "$([ "$out" = "$want" ] && [ "$(field 1 '.stale_blockers | length')" -gt 0 ] && [ "$(field 2 '.prose_wait')" != null ]; echo $?)"
# An empty line is the free rate_limit read before a batch (gh_pace, optivem/claude-skills#1106).
ok "--blockers: no events, comments or other reads (got: $(tr '\n' ' ' < "$tmp/gh.log"))" "$([ -s "$tmp/gh.log" ] && ! grep -qvE '^(repos/o/r/issues/[0-9]+(/dependencies/blocked_by)?)?$' "$tmp/gh.log"; echo $?)"
export MEET="$tmp/meet"; mkdir -p "$MEET"
run --blockers o/r#70 o/r#71
ok "--blockers: two tickets are read at once, printed in the order given (rc $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$(jq -sr 'map(.ref) | join(",")' <<<"$out")" = o/r#70,o/r#71 ]; echo $?)"
rm -f "$MEET"/*
PREWORK_JOBS=8 run --blockers o/r#80 o/r#81 o/r#82 o/r#83 o/r#84 o/r#85 o/r#86 o/r#87
peak="$(sort -n "$MEET.peak" | tail -n1 | tr -d ' ')"
ok "--blockers: at most 4 tickets at once (peak $peak)" "$([ "$rc" -eq 0 ] && [ "$peak" -le 4 ]; echo $?)"

# Long comments and a ticket that can't be read (optivem/claude-skills#892): nothing unbounded goes on a command line
# (200 KB passes Linux's per-argument limit too), and no ticket ever vanishes.
run o/r#280 o/r#281 o/r#3
ok "200 KB of comments: the ticket still has its line (rc $rc: $(head -c 300 "$tmp/err"))" "$([ "$(jq -r 'select(.ref == "o/r#280") | .refined' <<<"$out" | tr -d '\r')" = true ]; echo $?)"
ok "a ticket that can't be read: an error line, exit 1, the others still read" "$([ "$rc" -eq 1 ] && [ "$(jq -r 'select(.ref == "o/r#281") | has("error")' <<<"$out" | tr -d '\r')" = true ] && [ "$(wc -l <<<"$out")" -eq 3 ]; echo $?)"

finish
