#!/usr/bin/env bash
# Tests for scripts/in-progress.sh (optivem/claude-skills#429, #430, #650) with `gh` and gh-optivem.sh stubbed: in-progress tickets
# sorted into live (in flight, left to implement), shipped (a pushed commit names it, not verified), stale (back to
# ready or backlog) and other (someone else's).
# Throwaway git clone, no network. Run: bash scripts/tests/in-progress.test.sh
# More cases: in-progress-apply.test.sh, in-progress-returns.test.sh; the shared set-up: in-progress-lib.sh.
# Also named, so that run.sh selects this part for them: run-ticket.sh, ticket-lock-stub.sh, ticket-lock.sh.
set -uo pipefail
. "$(dirname "$0")/in-progress-lib.sh"

case="live and stale"
run
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "held by an open run: live" "$(has 'live o/r#1 - unticked in the open run o/r#40 - T1')"
ok "not held, refined: stale to ready" "$(has 'stale o/r#2 ready - no running implement run holds it - T2')"
ok "unassigned, not refined: stale to backlog" "$(has 'stale o/r#3 backlog - no running implement run holds it - T3')"
ok "someone else's, quiet past the limit: flagged, never moved (#681)" "$(has 'flagged o/r#4 - assigned to bob, no update since 2020-01-01T00:00:00Z (more than 1 hours) - T4')"
ok "someone else's, updated in the limit: other" "$(has 'other o/r#15 - assigned to bob - T15')"
ok "default limit 1 hour (#681): a claim 5 minutes ago is live" "$(has 'live o/r#6 - claimed or updated in the last 1 hours - T6')"
ok "held by a live run: never stale (#681)" "$(grep -q '^stale o/r#1 ' <<<"$out"; [ $? = 1 ]; echo $?)"
ok "a recent commit names it: live" "$(has 'live o/r#5 - a commit names it in the last 1 hours - T5')"
ok "nothing moved without --apply" "$([ ! -f "$STUB_DIR/moves" ]; echo $?)"

case="a dead run holds nothing (optivem/claude-skills#650)"
ok "a run that wrote 5 minutes ago: live" "$(has 'live o/r#1 - unticked in the open run o/r#40 - T1')"
ok "a run quiet past runStaleHours: stale, names the run and its last write" "$(has 'stale o/r#13 backlog - its run o/r#42 is quiet, last write 2020-01-02T00:00:00Z (more than 2 hours ago) - T13')"
ok "a quiet run whose updated_at is recent (a transfer): still stale" "$(has 'stale o/r#14 backlog - its run o/r#43 is quiet, last write 2020-01-02T00:00:00Z (more than 2 hours ago) - T14')"

case="a run still working in its lane clones is not stale (optivem/claude-skills#1091)"
. "$scripts/tests/lane-fixture.sh"
lane_fixture "$tmp/lanes" r-42   # o/r#42, quiet since 2020, holds o/r#13
run
ok "its ticket is live (got: $(grep ' o/r#13 ' <<<"$out") $(cat "$tmp/err"))" "$(has 'live o/r#13 - unticked in the open run o/r#42 - T13')"
echo more > "$lane/file"; git -C "$lane" -c user.name=t -c user.email=t@t commit -q -am "Lane work (o/r#13)"
age_tree "$lane" 2020-01-01T00:00:00Z
run
ok "quiet clone with an unpushed commit: still held (got: $(grep ' o/r#13 ' <<<"$out") $(cat "$tmp/err"))" "$(has 'live o/r#13 - unticked in the open run o/r#42 - T13')"
rm -rf "$OPTIVEM_SCRATCH_ROOT/p"

case="REST only: the run's last write never uses GraphQL, which a cloud session blocks (optivem/claude-skills#753)"
rm -f "$STUB_DIR/gql"
run
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "no GraphQL call" "$([ ! -f "$STUB_DIR/gql" ]; echo $?)"
ok "a run that commented 5 minutes ago: live" "$(has 'live o/r#1 - unticked in the open run o/r#40 - T1')"
ok "a run quiet since its creation: stale" "$(has 'stale o/r#13 backlog - its run o/r#42 is quiet, last write 2020-01-02T00:00:00Z (more than 2 hours ago) - T13')"
run

case="shipped, not verified (#436)"
ok "a pushed commit names it: shipped" "$(has "shipped o/r#7 $s7 - no running implement run holds it, but commit $s7 on origin/main names it - T7")"
ok "unassigned, full ref: shipped" "$(has "shipped o/r#9 $s9 - no running implement run holds it, but commit $s9 on origin/main names it - T9")"
mkdir -p "$tmp/clone/.claude"; echo '{"closeAt":"deploy"}' > "$tmp/clone/.claude/optivem.json"; run --apply
ok "closeAt deploy: a shipped one says In review, and is not moved (optivem/claude-skills#1103)" "$([ "$(has "shipped o/r#7 $s7 - no running implement run holds it, but commit $s7 on origin/main names it; verify it, then move it to In review (closeAt: deploy) - T7")" = 0 ] && ! grep -q "o/r#7 " "$STUB_DIR/moves" 2>/dev/null; echo $?)"
rm -rf "$tmp/clone/.claude"; run
ok "only a WIP commit names it: stale" "$(has 'stale o/r#8 backlog - no running implement run holds it - T8')"

ok "only a partial commit names it: stale" "$(has 'stale o/r#10 ready - no running implement run holds it - T10')"
ok "only a version bump commit names it: stale" "$(has 'stale o/r#11 backlog - no running implement run holds it - T11')"

case="in flight (#430)"
ok "assigned to me, in progress, held: in flight, never stale" "$(grep -q '^stale o/r#1 ' <<<"$out"; [ $? = 1 ]; echo $?)"

case="the run handing back"
run --ending o/r#40
ok "its unticked ticket is stale" "$(has 'stale o/r#1 ready - its implement run o/r#40 is ending - T1')"
ok "a recent claim still live" "$(has 'live o/r#6 - claimed or updated in the last 1 hours - T6')"

case="the run handing back never frees a live run's lock (#1084 review)"
# o/r#1 is on the checklist of the ending run o/r#77 and of the live run o/r#40, which holds its lock.
rm -rf "$LOCK_GIT"; plant 1 o/r#40 "$new"; run --ending o/r#77 --apply
ok "the live run's lock stays (got $(holder 1))" "$([ "$(holder 1)" = o/r#40 ]; echo $?)"
rm -rf "$LOCK_GIT"; plant 1 o/r#77 "$new"; run --ending o/r#77 --apply
ok "the ending run's own lock goes (got $(holder 1))" "$([ -z "$(holder 1)" ]; echo $?)"
rm -rf "$LOCK_GIT"; rm -f "$STUB_DIR/moves" "$STUB_DIR/deletes"

echo "in-progress: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
