#!/usr/bin/env bash
# Tests for scripts/in-progress.sh: a run ending, --apply, settings and stale claims on Ready tickets
# (the other cases: in-progress.test.sh). Run: bash scripts/tests/in-progress-apply.test.sh
# Also named, so that run.sh selects this part for them: gh-optivem.sh, lane-fixture.sh, ticket-lock-stub.sh, ticket-lock.sh.
set -uo pipefail
. "$(dirname "$0")/in-progress-lib.sh"

case="pushed seconds ago, run ending (#463)"
# o/r#12: its commit was pushed just now (origin/main moved to it), the ending run still holds it unticked: never moved.
line 12 '["me"]' "$new" >> "$STUB_DIR/list"
git -C "$tmp/clone" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "Add export retry (o/r#12)"
git -C "$tmp/clone" update-ref refs/remotes/origin/main HEAD
s12="$(git -C "$tmp/clone" log --format=%h -n1 --grep='#12')"
run --ending o/r#40
ok "just pushed, commit on origin/main: shipped, not stale" "$(has "shipped o/r#12 $s12 - its implement run o/r#40 is ending, but commit $s12 on origin/main names it - T12")"
rm -f "$STUB_DIR/moves" "$STUB_DIR/deletes"
run --ending o/r#40 --apply
ok "just pushed: never moved by --apply" "$(! grep -q '^o/r#12 ' "$STUB_DIR/moves" 2>/dev/null; echo $?)"
rm -f "$STUB_DIR/moves" "$STUB_DIR/deletes"

case="apply"
# o/r#13 is held by the quiet run o/r#42 (its lock goes with it); o/r#14 carries a lock of a run that was not judged.
rm -rf "$LOCK_GIT"; plant 13 o/r#42 "$old"; plant 14 o/r#99 "$old"
run --apply
ok "exit 0" "$rc"
ok "moves only the stale ones, never a shipped one" "$([ "$(cat "$STUB_DIR/moves")" = "$(printf '%s\n' 'o/r#2 ready' 'o/r#3 backlog' 'o/r#8 backlog' 'o/r#10 ready' 'o/r#11 backlog' 'o/r#13 backlog' 'o/r#14 backlog')" ]; echo $?)"
ok "prints moved lines" "$(has 'moved o/r#3 backlog')"
ok "unassigns me only where assigned and moved" "$([ "$(cat "$STUB_DIR/deletes")" = "$(printf '%s\n' repos/o/r/issues/2/assignees repos/o/r/issues/8/assignees repos/o/r/issues/10/assignees repos/o/r/issues/11/assignees repos/o/r/issues/13/assignees repos/o/r/issues/14/assignees)" ]; echo $?)"

case="no tracking issues"
out="$(bash "$scripts/in-progress.sh" -C "$tmp/clone" --tracking none --me me 2>&1 | tr -d '\r')"
ok "an unheld ticket is stale" "$(has 'stale o/r#1 ready - no running implement run holds it - T1')"

case="repo not attached"
echo 5 > "$STUB_DIR/rc"; run
ok "board exit passed on" "$([ "$rc" = 5 ]; echo $?)"
rm -f "$STUB_DIR/rc"

case="staleInProgressHours setting (optivem/claude-skills#548)"
mkdir -p "$tmp/clone/.claude"; echo '{"triage":{"staleInProgressHours":6}}' > "$tmp/clone/.claude/optivem.json"
run
ok "the setting is the window (6 hours)" "$(has 'live o/r#5 - a commit names it in the last 6 hours - T5')"
run --recent 3
ok "--recent wins over the setting" "$(has 'live o/r#5 - a commit names it in the last 3 hours - T5')"
echo '{"triage":{"staleInProgressHours":"soon"}}' > "$tmp/clone/.claude/optivem.json"
run
ok "a bad setting is an error naming it (rc $rc)" "$([ "$rc" = 1 ] && grep -q 'staleInProgressHours' "$tmp/err"; echo $?)"
rm "$tmp/clone/.claude/optivem.json"

case="stale claims on Ready tickets (optivem/claude-skills#703)"
printf '#!/usr/bin/env bash\n[ "$3" = alive ] || exit 1\ncase "$4" in o/r#90) echo "dead $4 2020-01-01T00:00:00Z" ;; o/r#91) echo "live $4 2026-01-01T00:00:00Z" ;; o/r#92) echo "closed $4" ;; *) exit 1 ;; esac\n' > "$tmp/bin/run-ticket.sh"
chmod +x "$tmp/bin/run-ticket.sh"; export OPTIVEM_RUN_TICKET_SH="$tmp/bin/run-ticket.sh"
{ line 50 '["me"]' "$old"; line 51 '["me"]' "$old"; line 52 '["me"]' "$old"; line 53 '["me"]' "$old"; line 54 '[]' "$old"; line 55 '["bob"]' "$old"; } > "$STUB_DIR/ready"
rm -f "$STUB_DIR/moves" "$STUB_DIR/deletes"
run
ok "dead run named by the newest claim: stale-ready" "$(has 'stale-ready o/r#50 o/r#90 - its claim names the run o/r#90, which is dead: nothing holds it - T50')"
ok "closed run: stale-ready" "$(has 'stale-ready o/r#53 o/r#92 - its claim names the run o/r#92, which is closed: nothing holds it - T53')"
ok "live run, no run claim, unassigned, someone else's: not listed" "$(! grep -qE '^stale-ready o/r#(51|52|54|55) ' <<<"$out"; echo $?)"
ok "nothing unassigned without --apply" "$([ ! -f "$STUB_DIR/deletes" ]; echo $?)"
# #53: the lock of the closed run judged stale; #50: a lock of another run than the one judged stale (#1084 review).
plant 53 o/r#92 "$old"; plant 50 o/r#92 "$old"
run
ok "no lock released without --apply" "$([ "$(holder 53)" = o/r#92 ]; echo $?)"
run --apply
ok "the returned ticket's lock is released (got $(holder 53))" "$([ -z "$(holder 53)" ]; echo $?)"
ok "another run's lock stays" "$([ "$(holder 50)" = o/r#92 ]; echo $?)"
ok "--apply unassigns the stale-ready ones only, no move" "$(grep -q '^unassigned o/r#50$' <<<"$out" && [ "$(grep -c 'issues/5[0-9]/assignees' "$STUB_DIR/deletes")" = 2 ] && ! grep -q '^o/r#5' "$STUB_DIR/moves"; echo $?)"
: > "$STUB_DIR/list"; rm -f "$STUB_DIR/deletes"
run
ok "no in-progress tickets: stale-ready still listed (got rc $rc)" "$([ "$rc" = 0 ] && has 'stale-ready o/r#50 o/r#90 - its claim names the run o/r#90, which is dead: nothing holds it - T50' >/dev/null; echo $?)"
rm -f "$STUB_DIR/ready"

case="a claim of a live run keeps a Ready ticket, whatever its older In run comment (optivem/claude-skills#1092)"
# All four: an In run comment of the closed o/r#92, then a claim. #56 by the live o/r#91; #57 by the closed o/r#92;
# #58 unreadable (its events fail); #59 by o/r#99, which run-ticket.sh alive can't answer for.
{ line 56 '["me"]' "$old"; line 57 '["me"]' "$old"; line 58 '["me"]' "$old"; line 59 '["me"]' "$old"; } > "$STUB_DIR/ready"
rm -f "$STUB_DIR/deletes"
run --apply
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "a live claim: neither reported nor unassigned" "$(! grep -q 'o/r#56' <<<"$out" && ! grep -q 'issues/56/' "$STUB_DIR/deletes"; echo $?)"
ok "all runs closed: still reported and unassigned (#703)" "$(has 'stale-ready o/r#57 o/r#92 - its claim names the run o/r#92, which is closed: nothing holds it - T57' >/dev/null && has 'unassigned o/r#57' >/dev/null; echo $?)"
ok "a claim that can't be read, or whose run can't be asked: never unassigned (got: $(cat "$STUB_DIR/deletes"))" "$([ "$(cat "$STUB_DIR/deletes")" = 'repos/o/r/issues/57/assignees' ]; echo $?)"
ok "and it says so, naming the ticket (got: $(cat "$tmp/err"))" "$(grep -q 'o/r#58: its claim could not be read, left assigned' "$tmp/err" && grep -q 'o/r#59: its claim could not be read, left assigned' "$tmp/err"; echo $?)"
rm -f "$STUB_DIR/ready" "$STUB_DIR/deletes"

case="bad arguments"
run --recent x
ok "exit 2" "$([ "$rc" = 2 ]; echo $?)"

echo "in-progress-apply: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
