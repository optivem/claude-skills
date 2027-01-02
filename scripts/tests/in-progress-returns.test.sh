#!/usr/bin/env bash
# Tests for scripts/in-progress.sh: arguments, upstreams, what is never returned to ready, and stalled reads
# (the other cases: in-progress.test.sh). Run: bash scripts/tests/in-progress-returns.test.sh
# Also named, so that run.sh selects this part for them: gh-optivem.sh, lane-fixture.sh, ticket-lock-stub.sh, ticket-lock.sh.
set -uo pipefail
. "$(dirname "$0")/in-progress-lib.sh"

printf '#!/usr/bin/env bash\n[ "$3" = alive ] || exit 1\ncase "$4" in o/r#90) echo "dead $4 2020-01-01T00:00:00Z" ;; o/r#91) echo "live $4 2026-01-01T00:00:00Z" ;; o/r#92) echo "closed $4" ;; *) exit 1 ;; esac\n' > "$tmp/bin/run-ticket.sh"
chmod +x "$tmp/bin/run-ticket.sh"; export OPTIVEM_RUN_TICKET_SH="$tmp/bin/run-ticket.sh"
case="the current branch's upstream is tried (optivem/claude-skills#685)"
# o/r#16 is named only by an old commit on origin/feat, the upstream of the current branch (not origin/HEAD, main or master).
git -C "$tmp/clone" checkout -q -b feat
GIT_COMMITTER_DATE="2020-01-01T00:00:00Z" git -C "$tmp/clone" -c user.name=t -c user.email=t@t commit -q --allow-empty --date=2020-01-01T00:00:00Z -m "Work on a branch (o/r#16)"
git -C "$tmp/clone" update-ref refs/remotes/origin/feat HEAD
git -C "$tmp/clone" config branch.feat.remote origin; git -C "$tmp/clone" config branch.feat.merge refs/heads/feat
s16="$(git -C "$tmp/clone" log --format=%h -n1 --grep='#16')"
line 16 '["me"]' "$old" >> "$STUB_DIR/list"
run
ok "shipped through the upstream branch" "$(has "shipped o/r#16 $s16 - no running implement run holds it, but commit $s16 on origin/feat names it - T16")"
ok "no literal n branch is tried" "$(! grep -q 'on n names' <<<"$out"; echo $?)"

case="an epic is never returned, a deferred ticket goes to backlog (optivem/claude-skills#838)"
{ printf '{"ref":"o/r#60","title":"T60","assignees":["me"],"updated_at":"%s","labels":["epic"]}\n' "$old"
  printf '{"ref":"o/r#10","title":"T10","assignees":["me"],"updated_at":"%s","labels":["deferred"]}\n' "$old"
  printf '{"ref":"o/r#62","title":"T62","assignees":["me"],"updated_at":"%s","labels":["Epic","deferred"]}\n' "$old"; } > "$STUB_DIR/list"
rm -f "$STUB_DIR/moves" "$STUB_DIR/deletes"
run --apply
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "an epic is skipped and says so" "$(has 'epic o/r#60 - an epic follows its sub-issues, never returned itself: judged by their own lines - T60')"
ok "a deferred epic is still an epic" "$(has 'epic o/r#62 - an epic follows its sub-issues, never returned itself: judged by their own lines - T62')"
ok "a stale deferred ticket goes to backlog, never ready" "$(has 'stale o/r#10 backlog - no running implement run holds it; it is deferred - T10')"
ok "no epic line says stale" "$(! grep -qE '^stale o/r#(60|62) ' <<<"$out"; echo $?)"
ok "only the deferred ticket moved and unassigned" "$([ "$(cat "$STUB_DIR/moves")" = 'o/r#10 backlog' ] && [ "$(cat "$STUB_DIR/deletes")" = 'repos/o/r/issues/10/assignees' ]; echo $?)"

case="a stuck ticket goes back to backlog, never ready (optivem/claude-skills#1095)"
printf '{"ref":"o/r#10","title":"T10","assignees":["me"],"updated_at":"%s","labels":["Stuck"]}\n' "$old" > "$STUB_DIR/list"
printf '{"ref":"o/r#%s","title":"T%s","assignees":["me"],"updated_at":"%s","labels":["stuck"]}\n' 50 50 "$old" 51 51 "$old" > "$STUB_DIR/ready"
rm -f "$STUB_DIR/moves" "$STUB_DIR/deletes"
run
ok "in progress with a Done when: backlog" "$(has 'stale o/r#10 backlog - no running implement run holds it; it is stuck - T10')"
ok "nothing moved without --apply" "$([ ! -f "$STUB_DIR/moves" ]; echo $?)"
run --apply
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "in progress and stale ready both moved to backlog, the live run's not (got $(cat "$STUB_DIR/moves"))" "$([ "$(cat "$STUB_DIR/moves")" = "$(printf '%s\n' 'o/r#10 backlog' 'o/r#50 backlog')" ]; echo $?)"
ok "the ready one says so and is unassigned" "$([ "$(has 'moved o/r#50 backlog')" = 0 ] && [ "$(has 'unassigned o/r#50')" = 0 ]; echo $?)"
ok "the label is not removed" "$(! grep -q 'labels' "$STUB_DIR/deletes"; echo $?)"
: > "$STUB_DIR/list"; rm -f "$STUB_DIR/moves" "$STUB_DIR/deletes"; : > "$STUB_DIR/movefail"
run --apply
ok "a failed move: reported, exit 1 (got $rc)" "$([ "$rc" = 1 ] && has 'failed o/r#50 HTTP 500: move refused' >/dev/null; echo $?)"
ok "and it stays assigned, for the next run to retry" "$([ ! -f "$STUB_DIR/deletes" ]; echo $?)"
rm -f "$STUB_DIR/movefail" "$STUB_DIR/ready"

case="a ticket that waits for a person goes back to backlog, never ready (optivem/claude-skills#1103)"
printf '{"ref":"o/r#10","title":"T10","assignees":["me"],"updated_at":"%s","labels":["human"]}\n' "$old" > "$STUB_DIR/list"
run
ok "human: backlog" "$(has 'stale o/r#10 backlog - no running implement run holds it; it waits for a person - T10')"
printf '{"ref":"o/r#10","title":"T10","assignees":["me","sam"],"updated_at":"%s","labels":[]}\n' "$old" > "$STUB_DIR/list"
run
ok "also assigned to another person: backlog" "$(has 'stale o/r#10 backlog - no running implement run holds it; it is also assigned to sam - T10')"

case="a stalled gh call fails within the limit, never a silent hang (optivem/claude-skills#861)"
mkdir -p "$tmp/stall"; printf '#!/usr/bin/env bash\nexec sleep 30\n' > "$tmp/stall/gh"; chmod +x "$tmp/stall/gh"
line 3 '[]' "$old" > "$STUB_DIR/list"; rm -f "$STUB_DIR/moves"
t0="$(date +%s)"
out="$(PATH="$tmp/stall:$PATH" OPTIVEM_GH_TIMEOUT=2 timeout 20 bash "$scripts/in-progress.sh" -C "$tmp/clone" --tracking o/r --me me --apply 2>"$tmp/err" | tr -d '\r')"; rc=${PIPESTATUS[0]}
took=$(( $(date +%s) - t0 ))
ok "fails within the limit, not after the outer 20 s (rc $rc, ${took}s)" "$([ "$rc" -ne 0 ] && [ "$took" -lt 15 ]; echo $?)"
ok "names the repo and the call (got: $(cat "$tmp/err"))" "$(grep -q 'gh timed out after 2s (o/r): gh api repos/o/r/issues?state=open' "$tmp/err"; echo $?)"
ok "nothing returned or moved" "$([ -z "$out" ] && [ ! -s "$STUB_DIR/moves" ]; echo $?)"
case="a stalled Ready read stops the run, never skipped as empty (optivem/claude-skills#861)"
: > "$STUB_DIR/list"; rm -f "$STUB_DIR/moves"
cat > "$tmp/stall/gho.sh" <<'SH'
#!/usr/bin/env bash
case "$*" in *"list ready"*) echo "optivem: gh timed out after 2s (o/r): gh api repos/o/r/issues" >&2; exit 124 ;; esac
exit 0
SH
OPTIVEM_GHO_SH="$tmp/stall/gho.sh" run --me me
ok "exits 124 (got $rc)" "$([ "$rc" -eq 124 ]; echo $?)"
ok "the timeout message is shown (got: $(cat "$tmp/err"))" "$(grep -q 'gh timed out after 2s (o/r)' "$tmp/err"; echo $?)"

echo "in-progress-returns: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
