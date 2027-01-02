#!/usr/bin/env bash
# Tests for scripts/morning.sh: watch mode, what a cycle left behind, resume, --after-release and the installed launcher
# (the other cases: morning.test.sh). Run: bash scripts/tests/morning-watch.test.sh
set -uo pipefail
. "$(dirname "$0")/morning-lib.sh"

# Watch mode (optivem/claude-skills#417): a sleep stub logs each wait; a gate stub reads the queue from
# $STUB_DIR/gate (one exit code per line, consumed in order; none left: 1, empty).
cat > "$tmp/bin/sleep" <<'SH'
#!/usr/bin/env bash
echo "$1" >> "$STUB_DIR/sleep"
SH
cat > "$tmp/bin/gate" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/gate-calls"
code="$(head -n1 "$STUB_DIR/gate" 2>/dev/null)"; sed -i '1d' "$STUB_DIR/gate" 2>/dev/null
[ -n "$code" ] || code=1
if [ "$code" = over ]; then echo "no work: o/r: no new ticket, 3 tickets wait for you, more than implement.waitingLimit 2: in review 3 (#1, #2, #3)"; exit 1; fi
[ "$code" -eq 0 ] && echo "work: o/r#9" || echo "no ready ticket"
exit "$code"
SH
chmod +x "$tmp/bin/sleep" "$tmp/bin/gate"
export OPTIVEM_GATE_SH="$tmp/bin/gate"
watch_reset() { rm -f "$STUB_DIR/sleep" "$STUB_DIR/gate-calls"; printf '%s\n' "$@" > "$STUB_DIR/gate"; }

case="--watch: waits on an empty queue, re-checks, stops at the daily cap"
settings '"dailyBudgetUsd": 50, "watchWaitMinutes": 3'; watch_reset 1 3 0; STUB_RAW=1 run done --watch
ok "two cycles ran (cap 50, no cost given: 25 a cycle)" "$(grep -c 'cycle [12] (watch) finished' <<<"$out" | grep -qx 2 && ! grep -q 'cycle 3' <<<"$out"; echo $?)"
ok "waited 3 times, 180 s each" "$(grep -c '^180$' "$STUB_DIR/sleep" | grep -qx 3; echo $?)"
ok "queue checked by the script, not claude" "$(grep -c '^implement -C \. --round$' "$STUB_DIR/gate-calls" | grep -qx 3; echo $?)"
ok "a queue it can't read is not read as empty or ready" "$(grep -q 'could not read the ready queue (exit 3' <<<"$out"; echo $?)"
ok "stops on the cap" "$(grep -q 'optivem: stopped: it reached the daily cap (spent 50.00 of 50 USD' <<<"$out"; echo $?)"
ok "stop notice posted with the reason" "$(grep -q 'daily cap' "$STUB_DIR/comment-40"; echo $?)"
ok "maxCycles (2) does not stop it" "$(! grep -q 'maxCycles' <<<"$out"; echo $?)"

case="--watch: over implement.waitingLimit it says why once, and goes on by itself (optivem/claude-skills#1112)"
settings '"dailyBudgetUsd": 50, "watchWaitMinutes": 3'; watch_reset over over 0; STUB_RAW=1 run done --watch
ok "the count is said once" "$(grep -c '3 tickets wait for you, more than implement.waitingLimit 2' <<<"$out" | grep -qx 1; echo $?)"
ok "the queue is not called empty" "$(! grep -q 'queue is empty' <<<"$out"; echo $?)"
ok "the next round starts when fewer wait" "$(grep -q 'cycle 2 (watch) finished' <<<"$out"; echo $?)"

case="--watch --until: stops at the end time"
settings; watch_reset; OPTIVEM_MORNING_NOW=07:00:00 run done --watch --until 07:00
ok "no cycle ran" "$(! grep -q 'finished' <<<"$out"; echo $?)"
ok "stops at the end time" "$(grep -q 'optivem: stopped: it reached the end time (07:00)' <<<"$out"; echo $?)"
ok "stop notice posted with the reason" "$(grep -q 'end time (07:00)' "$STUB_DIR/comment-40"; echo $?)"
settings; watch_reset; OPTIVEM_MORNING_NOW=06:30:00 run no-progress --watch --until 07:00
ok "before the end time: a cycle runs" "$(grep -q 'cycle 1 (watch) finished' <<<"$out"; echo $?)"
ok "no-progress still stops it" "$(grep -q 'stopped on no-progress' <<<"$out" && grep -q 'no-progress' "$STUB_DIR/comment-40"; echo $?)"

case="--watch argument checks"
out="$(bash "$scripts/morning.sh" -C "$repo" --watch --once 2>&1)"; ok "--watch --once refused" "$([ $? -eq 2 ]; echo $?)"
out="$(bash "$scripts/morning.sh" -C "$repo" --until 07:00 2>&1)"; ok "--until without --watch refused" "$([ $? -eq 2 ]; echo $?)"
settings; run done --watch --dry-run
ok "dry run names the watch loop" "$(grep -q '^# watch: cycles until the daily cap (100 USD)' <<<"$out"; echo $?)"

case="cycle cost (optivem/claude-skills#412)"
unset OPTIVEM_GATE_SH
rm -f "$STUB_DIR"/all-*; settings; STUB_TRACKING=o/r#55 run continue
ok "cost and tokens on the cycle line" "$(grep -q 'cycle 1 of up to 2 finished (exit 0, outcome continue, cost \$1.23, 5230 tokens)' <<<"$out"; echo $?)"
log1="$(sed -n 's/.*cycle 1 of up to 2 finished.*; log: //p' <<<"$out")"
ok "cost in the log" "$(grep -q 'outcome continue, cost \$1.23, 5230 tokens' "$log1"; echo $?)"
ok "the log keeps the result text" "$(grep -qx 'optivem-cycle: continue' "$log1"; echo $?)"
ok "each cycle's cost commented on the tracking issue" "$(grep -c '^Cycle [12]: outcome continue, exit 0, cost \$1.23, 5230 tokens' "$STUB_DIR/all-55" | grep -qx 2; echo $?)"
ok "running total in the comment" "$(grep -q 'run so far: \$2.46 over 2 costed' "$STUB_DIR/all-55"; echo $?)"
ok "run total and per ticket (1 ticked line)" "$(grep -qx 'optivem: run cost: \$2.46 over 2 cycle(s), ~\$2.46 per ticket (1 done on o/r#55)' <<<"$out"; echo $?)"
settings; STUB_RAW=1 run done --once
ok "no JSON (an old claude): cost unknown" "$(grep -q 'outcome done, cost unknown)' <<<"$out" && grep -qx 'optivem: run cost: \$0 over 1 cycle(s); 1 cycle(s) gave no cost' <<<"$out"; echo $?)"
settings '"dailyBudgetUsd": 2'; export OPTIVEM_GATE_SH="$tmp/bin/gate"; watch_reset 0; run done --watch
ok "watch: the daily cap counts the actual cost" "$(grep -c 'cycle [12] (watch) finished' <<<"$out" | grep -qx 2 && grep -q 'daily cap (spent 2.46 of 2 USD' <<<"$out"; echo $?)"

case="outcome none: says what the cycle left behind (optivem/claude-skills#419)"
# A clone with an upstream, one unpushed commit and one dirty file; an in-progress.sh stub names a stale ticket.
git init -q --bare "$tmp/remote.git"
git clone -q "$tmp/remote.git" "$tmp/r2" 2>/dev/null
mkdir -p "$tmp/r2/.claude"; printf '{"maxCycles": 2, "homeRepo": "o/r"}\n' > "$tmp/r2/.claude/optivem.json"
git -C "$tmp/r2" add .claude && git -C "$tmp/r2" -c user.name=t -c user.email=t@t commit -qm init && git -C "$tmp/r2" push -q origin HEAD 2>/dev/null
echo x > "$tmp/r2/done.txt"; git -C "$tmp/r2" add done.txt && git -C "$tmp/r2" -c user.name=t -c user.email=t@t commit -qm "Finished lane work (o/r#6)"
echo y > "$tmp/r2/wip.txt"
cat > "$tmp/bin/inprog" <<'SH'
#!/usr/bin/env bash
echo "$*" > "$STUB_DIR/inprog-args"
echo "stale o/r#5 - no running implement run holds it - T5"
SH
chmod +x "$tmp/bin/inprog"; export OPTIVEM_IN_PROGRESS_SH="$tmp/bin/inprog"
cat > "$tmp/bin/syncstub" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/sync-args"
echo "r2: pushed"
SH
chmod +x "$tmp/bin/syncstub"; export OPTIVEM_SYNC_SH="$tmp/bin/syncstub"
rm -f "$STUB_DIR"/comment-*; export STUB_OUTCOME=none
out="$(bash "$scripts/morning.sh" -C "$tmp/r2" --log-dir "$tmp/logs" 2>&1)"
ok "one cycle, outcome none" "$(grep -q 'cycle 1 of up to 2 finished (exit 0, outcome none' <<<"$out" && ! grep -q 'cycle 2' <<<"$out"; echo $?)"
ok "names the unpushed commit" "$(grep -q 'left behind: 1 unpushed commit' <<<"$out" && grep -q 'Finished lane work (o/r#6)' <<<"$out"; echo $?)"
ok "names the dirty file" "$(grep -q 'wip.txt' <<<"$out"; echo $?)"
ok "names the in-progress ticket" "$(grep -q 'stale o/r#5' <<<"$out"; echo $?)"
ok "the stop notice says it too" "$(grep -q 'no outcome' "$STUB_DIR/comment-40" && grep -q 'Finished lane work' "$STUB_DIR/comment-40" && grep -q 'wip.txt' "$STUB_DIR/comment-40" && grep -q 'stale o/r#5' "$STUB_DIR/comment-40"; echo $?)"
git -C "$tmp/r2" push -q origin HEAD 2>/dev/null; rm -f "$tmp/r2/wip.txt"
cat > "$tmp/bin/inprog" <<'SH'
#!/usr/bin/env bash
SH
out="$(bash "$scripts/morning.sh" -C "$tmp/r2" --log-dir "$tmp/logs" 2>&1)"
ok "nothing left: says so" "$(grep -q 'left behind: nothing' <<<"$out"; echo $?)"


case="resume after a cut-off cycle (optivem/claude-skills#675)"
cat > "$tmp/bin/inprog" <<'SH'
#!/usr/bin/env bash
echo "$*" > "$STUB_DIR/inprog-args"
echo "stale o/r#5 ready - no running implement run holds it - T5"
echo "moved o/r#5 ready"
SH
mkdir -p "$tmp/logs2"; printf '# cycle 1\nsummary\n' > "$tmp/logs2/implement-2026-12-09-010101-c1.log"
rm -f "$STUB_DIR/sync-args"; export STUB_OUTCOME=done
echo z > "$tmp/r2/more.txt"; git -C "$tmp/r2" add more.txt && git -C "$tmp/r2" -c user.name=t -c user.email=t@t commit -qm "More (o/r#7)"; git -C "$tmp/r2" checkout -q -- . 2>/dev/null
out="$(bash "$scripts/morning.sh" -C "$tmp/r2" --log-dir "$tmp/logs2" --once 2>&1)"
ok "says the last cycle was cut off" "$(grep -q 'ended with no outcome (cut off or crashed): resuming' <<<"$out"; echo $?)"
ok "pushes the unpushed commit through the sync" "$(grep -q 'resume: pushed 1 reviewed commit' <<<"$out" && [ -s "$STUB_DIR/sync-args" ]; echo $?)"
ok "re-reads the in-progress tickets with --apply" "$(grep -q -- '--apply' "$STUB_DIR/inprog-args" && grep -q 'resume: in-progress tickets re-read: 1 returned' <<<"$out" && grep -q 'moved o/r#5 ready' <<<"$out"; echo $?)"
ok "then runs its cycle" "$(grep -q "cycle 1 .* finished" <<<"$out"; echo $?)"
out="$(bash "$scripts/morning.sh" -C "$tmp/r2" --log-dir "$tmp/logs2" --once 2>&1)"
ok "a log with an outcome: no resume" "$(! grep -q 'resuming' <<<"$out"; echo $?)"
# A held clone: its unpushed commits are unreviewed and stay.
rm -f "$tmp/logs2"/*; printf 'x\n' > "$tmp/logs2/implement-2026-12-09-020202-c1.log"; rm -f "$STUB_DIR/sync-args"
echo z2 > "$tmp/r2/more2.txt"; git -C "$tmp/r2" add more2.txt && git -C "$tmp/r2" -c user.name=t -c user.email=t@t commit -qm "More 2 (o/r#8)"
echo "implement run o/r#9" > "$tmp/r2/.git/optivem-push-hold"
out="$(bash "$scripts/morning.sh" -C "$tmp/r2" --log-dir "$tmp/logs2" --once 2>&1)"
ok "push hold set: not pushed, says why" "$(grep -q 'not pushed: the clone.s push hold is set' <<<"$out" && [ ! -f "$STUB_DIR/sync-args" ]; echo $?)"
# A linked worktree of the held clone (optivem/claude-skills#823): the hold lives in the common git dir, not the worktree's.
git -C "$tmp/r2" worktree add -q "$tmp/wt" -b wt-823 2>/dev/null
git -C "$tmp/wt" branch -q --set-upstream-to="$(git -C "$tmp/r2" rev-parse --abbrev-ref "@{u}")"
rm -f "$tmp/logs2"/*; printf 'x\n' > "$tmp/logs2/implement-2026-12-09-030303-c1.log"; rm -f "$STUB_DIR/sync-args"
out="$(bash "$scripts/morning.sh" -C "$tmp/wt" --log-dir "$tmp/logs2" --once 2>&1)"
ok "linked worktree: the clone's push hold is read from the common git dir" "$(grep -q 'not pushed: the clone.s push hold is set' <<<"$out" && [ ! -f "$STUB_DIR/sync-args" ]; echo $?)"

case="--after-release (optivem/claude-skills#829)"
git -C "$tmp/r2" worktree remove --force "$tmp/wt" 2>/dev/null
rm -f "$tmp/r2/.git/optivem-push-hold"
cat > "$tmp/bin/nb" <<'SH'
#!/usr/bin/env bash
echo "$* | $(cat)" >> "$STUB_DIR/nb-args"
[ -z "${STUB_NB_FAIL:-}" ] || { echo "optivem: the release-stage run for 1.11.0 failed: u9 (x/y)" >&2; exit 3; }
echo "released 1.11.0 (latest 1.11.0)"
SH
chmod +x "$tmp/bin/nb"; export OPTIVEM_NOT_BEFORE_SH="$tmp/bin/nb"; rm -f "$STUB_DIR/nb-args" "$STUB_DIR/prompt"
out="$(bash "$scripts/morning.sh" -C "$tmp/r2" --log-dir "$tmp/logs3" --once --after-release o/r#12 2>&1)"
ok "waits on the ticket's Not before: line, then starts implement" "$(grep -q -- '--wait | Not before: x/y 1.11.0' "$STUB_DIR/nb-args" && grep -q 'after-release: o/r#12: released 1.11.0' <<<"$out" && grep -q '^/optivem:implement o/r#12|' "$STUB_DIR/prompt"; echo $?)"
rm -f "$STUB_DIR/prompt"
out="$(STUB_NB_FAIL=1 bash "$scripts/morning.sh" -C "$tmp/r2" --log-dir "$tmp/logs3" --once --after-release o/r#12 2>&1)"; rc=$?
ok "a failed release stops it with the error, no cycle" "$([ "$rc" -eq 3 ] && grep -q 'release-stage run for 1.11.0 failed' <<<"$out" && [ ! -f "$STUB_DIR/prompt" ]; echo $?)"
out="$(bash "$scripts/morning.sh" -C "$tmp/r2" --log-dir "$tmp/logs3" --once --after-release --workspace 2>&1)"; rc=$?
ok "no ticket ref: exit 2" "$([ "$rc" -eq 2 ] && grep -q 'needs ticket refs' <<<"$out"; echo $?)"

case="the installed launcher is a lone copy of morning.sh (optivem/claude-skills#1106)"
bash "$scripts/morning.sh" --install "$tmp/lone" >/dev/null 2>&1
export STUB_PLUGIN="$(cd "$scripts/.." && pwd)"
out="$(bash "$tmp/lone/optivem-morning" --help 2>&1)"; rc=$?
ok "it runs the installed plugin's morning.sh (got $rc: $out)" "$([ "$rc" -eq 2 ] && grep -q 'Usage: morning.sh' <<<"$out" && ! grep -q 'lib.sh' <<<"$out"; echo $?)"
out="$(bash "$tmp/lone/optivem-morning" --install "$tmp/lone2" 2>&1)"; rc=$?
ok "--install from it installs again (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ -x "$tmp/lone2/optivem-morning" ]; echo $?)"
unset STUB_PLUGIN

echo "morning-watch: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
