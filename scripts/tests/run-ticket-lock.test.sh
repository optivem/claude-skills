#!/usr/bin/env bash
# Tests for the ticket locks of refine and triage runs (optivem/claude-skills#1032): `run-ticket.sh lock`, `release`,
# `others`, `waiting` and `resumed`, and the release at tick, close and dead. No network.
# Run: bash scripts/tests/run-ticket-lock.test.sh
# Covers: scripts/run-ticket.sh scripts/ticket-lock.sh
# More cases: run-ticket-lock-resume.test.sh; the shared set-up: run-ticket-lock-lib.sh.
# Also named, so that run.sh selects this part for them: ticket-lock-stub.sh.
set -uo pipefail
. "$(dirname "$0")/run-ticket-lock-lib.sh"

case="two runs with overlapping tickets"; runs
run lock o/hq#100 o/r#1 o/r#2
ok "both locked (got $rc: $out $(cat "$tmp/err"))" "$([ "$rc" = 0 ] && [ "$out" = $'locked o/r#1\nlocked o/r#2' ]; echo $?)"
ok "on the run's checklist" "$(jq -r .body "$I/o_hq_100.json" | grep -qx -- '- \[ \] o/r#2'; echo $?)"
run lock o/hq#101 o/r#2 o/r#3
ok "the shared one is held, the other locked (got $rc: $out)" "$([ "$rc" = 0 ] && grep -q '^held o/r#2 by o/hq#100 (me on .*) since 2' <<<"$out" && grep -qx 'locked o/r#3' <<<"$out"; echo $?)"
ok "the holder keeps it" "$([ "$(holder 2)" = o/hq#100 ]; echo $?)"
run others --self o/hq#101 --repos o/r
ok "names the other run, computer and start (got $out)" "$([ "$out" = 'other o/hq#100 refine live 2026-12-09T10:00:00Z pc-a' ]; echo $?)"
run others --self o/hq#100 --repos o/r
ok "a run with no ticket yet is found by its repos (got $out)" "$([[ "$out" == 'other o/hq#101 triage live '* ]]; echo $?)"
run others --self o/hq#100 --repos o/elsewhere; ok "another repo's run is not named (got $out)" "$([ -z "$out" ]; echo $?)"
run tick o/hq#100 o/r#1 "moved to ready"
ok "tick releases the lock (got $rc: $(cat "$tmp/err"))" "$([ "$rc" = 0 ] && [ -z "$(holder 1)" ] && [ "$(holder 2)" = o/hq#100 ]; echo $?)"
run close o/hq#100 --failed "stopped"
ok "a run that stopped releases the rest (got $rc: $(cat "$tmp/err"))" "$([ "$rc" = 0 ] && [ -z "$(holder 2)" ]; echo $?)"
run close o/hq#101 --summary done
ok "a finished run releases them (got $rc: $(cat "$tmp/err"))" "$([ "$rc" = 0 ] && [ -z "$(holder 3)" ]; echo $?)"

case="a dead run holds nothing"; runs
issue o/hq 100 $'Run kind: refine\nComputer: pc-a\n\n## Tickets\n' "$old"; plant 2 o/hq#100
run others --self o/hq#101 --repos o/r; ok "not named (got $out)" "$([ -z "$out" ]; echo $?)"
run lock o/hq#101 o/r#2
ok "its ticket is taken (got $rc: $out)" "$([ "$out" = 'locked o/r#2' ] && [ "$(holder 2)" = o/hq#101 ]; echo $?)"

case="waiting for the user keeps the lock"; runs
issue o/hq 100 $'Run kind: refine\nComputer: pc-a\n\n## Tickets\n- [ ] o/r#2\n' "$old"; plant 2 o/hq#100
STUB_NOW="$old" run waiting o/hq#100
run lock o/hq#101 o/r#2
ok "held past runStaleHours (got $out)" "$([[ "$out" == 'held o/r#2 by o/hq#100 '* ]]; echo $?)"
run dead
ok "dead says it waits (got $out)" "$(grep -q '^paused o/hq#100 .*waits for the user' <<<"$out"; echo $?)"
run dead --run o/hq#100 --abandon --apply
ok "abandoned: closed, lock released (got $rc: $out $(cat "$tmp/err"))" "$([ "$rc" = 0 ] && grep -qx 'closed o/hq#100' <<<"$out" && [ -z "$(holder 2)" ]; echo $?)"
runs; run waiting o/hq#100; run resumed o/hq#100
ok "resumed: no longer paused" "$(jq -r '.comments[-1].body' "$I/o_hq_100.json" | grep -q '^Resumed: '; echo $?)"

case="an unreadable lock is never free"; runs
STUB_LOCK_FAIL=read run lock o/hq#100 o/r#1
ok "exit 1, failed, not locked (got $rc: $out)" "$([ "$rc" = 1 ] && [[ "$out" == 'failed o/r#1 '* ]] && [ -z "$(holder 1)" ]; echo $?)"
case="a closed ticket is not locked"; runs
jq '.state = "closed"' "$I/o_r_1.json" > "$I/x" && mv "$I/x" "$I/o_r_1.json"
run lock o/hq#100 o/r#1; ok "says closed (got $out)" "$([ "$out" = 'closed o/r#1' ] && [ -z "$(holder 1)" ]; echo $?)"
case="run tickets off: a run id that is no ref"; runs
run lock refine-s1 o/r#1; ok "locked (got $rc: $out $(cat "$tmp/err"))" "$([ "$out" = 'locked o/r#1' ]; echo $?)"
run release refine-s1 o/r#1; ok "released (got $rc: $out)" "$([ "$rc" = 0 ] && [ -z "$(holder 1)" ]; echo $?)"

echo "run-ticket-lock: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
