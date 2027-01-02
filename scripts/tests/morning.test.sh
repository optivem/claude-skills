#!/usr/bin/env bash
# Tests for the stop notice of scripts/morning.sh (optivem/claude-skills#134) with stubbed `claude` and `gh` on PATH:
# a stop at maxCycles or on no-progress comments on the tracking issue and sends a push; done does neither.
# No network. Run: bash scripts/tests/morning.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0

export HOME="$tmp/home"; mkdir -p "$HOME"   # no user settings
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH"
unset OPTIVEM_BUDGET_CARRY

# claude stub: a cycle prints `optivem-cycle: $STUB_OUTCOME`; the push call is logged to $STUB_DIR/push.
cat > "$tmp/bin/claude" <<'SH'
#!/usr/bin/env bash
case "${1:-} ${2:-}" in
  "plugin list") printf '[{"id":"optivem@claude-skills","enabled":true,"installPath":"%s"}]\n' "${STUB_PLUGIN:-}" ;;
  "--help "*) echo "  --permission-prompts <target>"; echo "  --remote-control [name]" ;;
  "-p /optivem:implement"*) echo "${OPTIVEM_BUDGET_CARRY:-}" >> "$STUB_DIR/carry"; printf '%s|%s
' "$2" "${OPTIVEM_RUN:-}" > "$STUB_DIR/prompt"
    text="$(echo "summary"; [ -z "${STUB_TRACKING:-}" ] || echo "optivem-tracking: $STUB_TRACKING"; echo "optivem-cycle: $STUB_OUTCOME")"
    if [ -n "${STUB_RAW:-}" ] || [[ " $* " != *" --output-format json "* ]]; then printf '%s\n' "$text"
    else jq -cn --arg r "$text" '{type: "result", result: $r, total_cost_usd: 1.23456,
      usage: {input_tokens: 1000, output_tokens: 200, cache_creation_input_tokens: 30, cache_read_input_tokens: 4000}}'; fi ;;
  "-p "*) printf '%s\n' "$2" >> "$STUB_DIR/push" ;;
esac
SH
# gh stub: lists one open tracking issue (o/r#40, one ticked and two unticked lines); a comment is saved to
# $STUB_DIR/comment-<N>.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
args="$*"
case "$*" in *" --jq .visibility") echo private; exit 0 ;; esac   # the public-text check: a private target (#973)
case "$args" in
  "issue view 12 -R o/r --json body -q .body") echo "Not before: x/y 1.11.0" ;;
  *"repos/o/r/issues?state=open"*) echo 40 ;;
  *"repos/o/none/issues?state=open"*) ;;
  *"-X POST repos/o/r/issues/"*"/comments"*)
    n="${args#*repos/o/r/issues/}"; n="${n%%/*}"
    while [ $# -gt 0 ]; do [ "$1" = -f ] && { printf '%s\n' "${2#body=}" > "$STUB_DIR/comment-$n"; printf '%s\n' "${2#body=}" >> "$STUB_DIR/all-$n"; shift; }; shift; done ;;
  *"repos/o/r/issues/"*) printf '%s\n' "Last audit: never" "- [x] o/r#1 Done one" "- [ ] o/r#2 Left two" "  - [ ] o/r#3 Left three" ;;
  *) echo "gh stub: unexpected: $args" >&2; exit 1 ;;
esac
SH
# curl stub: the plugin.json on main says $STUB_LATEST (empty: offline).
cat > "$tmp/bin/curl" <<'SH'
#!/usr/bin/env bash
[ -n "${STUB_LATEST:-}" ] || exit 7
echo "{\"version\":\"$STUB_LATEST\"}"
SH
export TMPDIR="$tmp"
installed_v="$(jq -r .version "$scripts/../.claude-plugin/plugin.json")"
mkdir -p "$HOME/.claude/plugins"
printf '{"plugins":{"optivem@claude-skills":[{"version":"%s"}]}}\n' "$installed_v" > "$HOME/.claude/plugins/installed_plugins.json"
export STUB_LATEST="$installed_v"
chmod +x "$tmp/bin/claude" "$tmp/bin/gh" "$tmp/bin/curl"

repo="$tmp/repo"
mkdir -p "$repo/.claude"
git -C "$repo" init -q
git -C "$repo" remote add origin https://github.com/o/r.git
settings() { printf '{"maxCycles": 2%s}\n' "${1:+, $1}" > "$repo/.claude/optivem.json"; }

ok() {  # $1 description, $2 condition result
  if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi
}
run() {  # $1 outcome, then morning.sh args
  export STUB_OUTCOME="$1"; shift
  rm -f "$STUB_DIR"/comment-* "$STUB_DIR/push" "$STUB_DIR/prompt"
  out="$(bash "$scripts/morning.sh" -C "$repo" --log-dir "$tmp/logs" "$@" 2>&1)"; rc=$?
  ok "exit 0 (got $rc: $out)" "$rc"
}

case="maxCycles, newest Implement run issue"
settings; run continue
ok "two cycles ran" "$(grep -c 'cycle [12] of up to 2 finished' <<<"$out" | grep -qx 2; echo $?)"
ok "comment posted on o/r#40" "$([ -f "$STUB_DIR/comment-40" ]; echo $?)"
ok "comment says why" "$(grep -q 'maxCycles (2)' "$STUB_DIR/comment-40"; echo $?)"
ok "comment lists what is left" "$(grep -qx -- '- o/r#2 Left two' "$STUB_DIR/comment-40" && grep -qx -- '- o/r#3 Left three' "$STUB_DIR/comment-40" && ! grep -q 'Done one' "$STUB_DIR/comment-40"; echo $?)"
ok "push sent" "$(grep -q 'PushNotification' "$STUB_DIR/push" && grep -q 'o/r#40' "$STUB_DIR/push"; echo $?)"

case="the token budget goes on with the run (optivem/claude-skills#1126)"
rm -f "$STUB_DIR/carry"; settings; run continue
ok "the cycle after a continue gets the same carry file" "$([ "$(wc -l < "$STUB_DIR/carry")" -eq 2 ] && [ -n "$(head -n1 "$STUB_DIR/carry")" ] && [ "$(uniq "$STUB_DIR/carry" | wc -l)" -eq 1 ] && [ -f "$(head -n1 "$STUB_DIR/carry")" ]; echo $?)"
rm -f "$STUB_DIR/carry"; OPTIVEM_BUDGET_CARRY="$tmp/handed.tsv" run continue
ok "a carry file the caller set is kept" "$([ "$(uniq "$STUB_DIR/carry")" = "$tmp/handed.tsv" ]; echo $?)"

case="no-progress, --tracking"
settings; run no-progress --tracking o/r#77
ok "one cycle ran" "$(grep -q 'cycle 1 of up to 2 finished' <<<"$out" && ! grep -q 'cycle 2' <<<"$out"; echo $?)"
ok "comment posted on o/r#77" "$([ -f "$STUB_DIR/comment-77" ] && [ ! -f "$STUB_DIR/comment-40" ]; echo $?)"
ok "comment says why" "$(grep -q 'no-progress' "$STUB_DIR/comment-77"; echo $?)"
ok "push sent" "$([ -f "$STUB_DIR/push" ]; echo $?)"

case="optivem-tracking line (optivem/claude-skills#156)"
settings; STUB_TRACKING=o/r#55 run continue
ok "comment posted on o/r#55, not the searched o/r#40" "$([ -f "$STUB_DIR/comment-55" ] && [ ! -f "$STUB_DIR/comment-40" ]; echo $?)"
ok "push names o/r#55" "$(grep -q 'o/r#55' "$STUB_DIR/push"; echo $?)"
settings; STUB_TRACKING=o/r#55 run no-progress --tracking o/r#77
ok "an explicit --tracking wins" "$([ -f "$STUB_DIR/comment-77" ] && [ ! -f "$STUB_DIR/comment-55" ]; echo $?)"

case="token budget (optivem/claude-skills#1101)"
settings; run budget
ok "no further cycle" "$(grep -q 'cycle 1 of up to 2 finished' <<<"$out" && ! grep -q 'cycle 2' <<<"$out"; echo $?)"
ok "said, on the tracking issue too" "$(grep -q "stopped at the run's token budget" <<<"$out" && grep -q 'optivem-cycle: budget' "$STUB_DIR/comment-40"; echo $?)"

case="done"
settings; run done
ok "no comment" "$(! ls "$STUB_DIR"/comment-* >/dev/null 2>&1; echo $?)"
ok "no push" "$([ ! -f "$STUB_DIR/push" ]; echo $?)"

case="--once, continue"
settings; run continue --once
ok "no comment" "$(! ls "$STUB_DIR"/comment-* >/dev/null 2>&1; echo $?)"

case="homeRepo none"
settings '"homeRepo": "none"'; run continue
ok "no comment" "$(! ls "$STUB_DIR"/comment-* >/dev/null 2>&1; echo $?)"
ok "says so" "$(grep -q 'no tracking issue found' <<<"$out"; echo $?)"
ok "push still sent" "$([ -f "$STUB_DIR/push" ]; echo $?)"

case="no Implement run issue in homeRepo"
settings '"homeRepo": "o/none"'; run continue
ok "no comment" "$(! ls "$STUB_DIR"/comment-* >/dev/null 2>&1; echo $?)"
ok "says so" "$(grep -q 'no tracking issue found (homeRepo: o/none)' <<<"$out"; echo $?)"

case="--dry-run"
settings; run continue --dry-run
ok "names the stop notice" "$(grep -q 'comment on the optivem-tracking issue of the cycle, else the newest open Implement run issue' <<<"$out"; echo $?)"
ok "runs no cycle" "$(! grep -q 'finished' <<<"$out"; echo $?)"

case="--dry-run shows remote control (optivem/claude-skills#691)"
settings; run continue --dry-run
ok "flag with a name" "$(grep -q -- '--remote-control optivem-morning-' <<<"$out"; echo $?)"
settings '"remoteControl": false'; run continue --dry-run
ok "setting false switches it off" "$(! grep -q -- '--remote-control' <<<"$out"; echo $?)"

case="script-started run (optivem/claude-skills#328)"
settings; run done --once
ok "prompt has no --unattended" "$(! grep -q -- '--unattended' "$STUB_DIR/prompt"; echo $?)"
ok "OPTIVEM_RUN=script is set" "$(grep -q '|script$' "$STUB_DIR/prompt"; echo $?)"

case="cycles repeat on continue"
settings; run continue
ok "cycles repeat on continue" "$(grep -c 'cycle [12] of up to 2 finished' <<<"$out" | grep -qx 2; echo $?)"

case="plugin version line (optivem/claude-skills#168)"
settings; run done --once
ok "prints installed and latest" "$(grep -qx "optivem plugin: installed $installed_v, latest $installed_v on main" <<<"$out"; echo $?)"
ok "current: no warning" "$(! grep -q 'warning' <<<"$out"; echo $?)"
rm -f "$tmp"/optivem-version-*; STUB_LATEST=99.0.0
settings; run done --once
ok "stale: warns" "$(grep -q "optivem: warning: installed $installed_v is older than 99.0.0 on main" <<<"$out"; echo $?)"
rm -f "$tmp"/optivem-version-*; STUB_LATEST=""
settings; run done --once
ok "offline: says so, no warning" "$(grep -q 'latest unknown (offline) on main' <<<"$out" && ! grep -q warning <<<"$out"; echo $?)"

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

echo "morning: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
