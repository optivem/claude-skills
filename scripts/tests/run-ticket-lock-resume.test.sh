#!/usr/bin/env bash
# Tests for scripts/run-ticket.sh: a resumed session, a 4-byte title and a note that fails
# (the other cases: run-ticket-lock.test.sh). Run: bash scripts/tests/run-ticket-lock-resume.test.sh
# Covers: scripts/run-ticket.sh scripts/ticket-lock.sh
# Also named, so that run.sh selects this part for them: ticket-lock-stub.sh.
set -uo pipefail
. "$(dirname "$0")/run-ticket-lock-lib.sh"

body() { jq -r .body "$I/o_hq_$1.json"; }
case="a resumed session takes its run over"; runs
issue o/hq 100 $'Run kind: refine\nSession: s1\nComputer: pc-a\n\n## Tickets\n'
run lock o/hq#100 o/r#1 o/r#2
run lock o/hq#101 o/r#1
ok "held, with the command that takes it over (got $out)" "$([[ "$out" == 'held o/r#1 by o/hq#100 '*'/optivem:triage --run o/hq#100'* ]] && [ "$(holder 1)" = o/hq#100 ]; echo $?)"
run takeover o/hq#100 --session s2 --computer pc-b
ok "taken over, its open tickets listed (got $rc: $out $(cat "$tmp/err"))" "$([ "$rc" = 0 ] && grep -qx 'ticket o/r#2' <<<"$out"; echo $?)"
ok "this session leads it" "$(body 100 | grep -qx 'Session: s2' && body 100 | grep -qx 'Computer: pc-b'; echo $?)"
run lock o/hq#100 o/r#1; ok "its tickets are its own again (got $out)" "$([ "$out" = 'locked o/r#1' ]; echo $?)"
run lock o/hq#101 o/r#2; ok "another session stays locked out (got $out)" "$([[ "$out" == 'held o/r#2 by o/hq#100 '* ]]; echo $?)"
run waiting o/hq#100
ok "the paused note names the command" "$(jq -r '.comments[-1].body' "$I/o_hq_100.json" | grep -q '/optivem:refine --run o/hq#100'; echo $?)"
run close o/hq#100 --summary done; run takeover o/hq#100
ok "a closed run is not taken over (got $rc)" "$([ "$rc" = 4 ] && grep -q 'is closed' "$tmp/err"; echo $?)"
issue o/hq 102 $'Run kind: implement\n\n## Tickets\n'
run takeover o/hq#102; ok "an implement run is not (got $rc)" "$([ "$rc" = 1 ] && grep -q 'not a refine or triage run' "$tmp/err"; echo $?)"
plant 3 o/hq#102; run lock o/hq#101 o/r#3
ok "no command for an implement run's lock (got $out)" "$([[ "$out" == 'held o/r#3 by o/hq#102 '* && "$out" != *--run* ]]; echo $?)"

case="a 4-byte character in a title (optivem/claude-skills#1078)"
export LC_ALL=C.UTF-8
titled() { issue o/hq 100 $'Run kind: refine\nSession: s1\nComputer: pc-a\n\n## Tickets\n- [ ] o/r#1 \xf0\x9f\x93\x85 Date\n- [ ] o/r#2 Due \xf0\x9f\x93\x85\n'; }
runs; titled; plant 1 o/hq#100; plant 2 o/hq#100
run takeover o/hq#100 --session s2 --computer pc-b
ok "takeover lists the refs alone (got $rc: $out $(cat "$tmp/err"))" "$([ "$rc" = 0 ] && [ "$(grep '^ticket ' <<<"$out")" = $'ticket o/r#1\nticket o/r#2' ]; echo $?)"
run release o/hq#100
ok "release frees every lock (got $rc: $out $(cat "$tmp/err"))" "$([ "$rc" = 0 ] && [ -z "$(holder 1)" ] && [ -z "$(holder 2)" ]; echo $?)"
runs; titled; plant 1 o/hq#100; plant 2 o/hq#100
run close o/hq#100 --summary done
ok "close frees every lock (got $rc: $out $(cat "$tmp/err"))" "$([ "$rc" = 0 ] && [ -z "$(holder 1)" ] && [ -z "$(holder 2)" ]; echo $?)"
unset LC_ALL

case="a note that fails frees the lock"; runs
STUB_NOTE_FAIL=1 run lock o/hq#100 o/r#1
ok "failed, not held (got $rc: $out)" "$([ "$rc" = 1 ] && [[ "$out" == 'failed o/r#1 '* ]] && [ -z "$(holder 1)" ]; echo $?)"
STUB_PATCH_FAIL=1 run lock o/hq#100 o/r#2
ok "a failed add too (got $rc: $out)" "$([ "$rc" = 1 ] && [[ "$out" == 'failed o/r#2 '* ]] && [ -z "$(holder 2)" ]; echo $?)"
printf 'case "$1" in release) echo "optivem: no release" >&2; exit 1 ;; esac\nexec bash "%s" "$@"\n' "$scripts/ticket-lock.sh" > "$tmp/lock.sh"
STUB_NOTE_FAIL=1 OPTIVEM_TICKET_LOCK_SH="$tmp/lock.sh" run lock o/hq#100 o/r#3
ok "a release that fails is named (got $out)" "$(grep -q '^failed o/r#3 .*its lock stays.*release o/hq#100 o/r#3' <<<"$out"; echo $?)"
rm -f "$HOME/.claude/optivem.json"

echo "run-ticket-lock-resume: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
