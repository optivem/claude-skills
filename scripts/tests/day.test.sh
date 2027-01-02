#!/usr/bin/env bash
# Tests for scripts/day.sh and the autonomous window of scripts/morning.sh (--job, --jobs; optivem/claude-skills#1083),
# with claude, sleep, gate.sh, topics.sh and the window opener stubbed: no window opens, no Claude starts, nothing is
# scheduled. No network. Run: bash scripts/tests/day.test.sh
# The restart on a new plugin version (optivem/claude-skills#1162) runs copies of this plugin as the "new version",
# listed in the temporary HOME's installed_plugins.json.
# Covers: scripts/day.sh scripts/morning.sh scripts/loop-lock.sh
# More cases: day-jobs.test.sh, day-version.test.sh; the shared set-up: day-lib.sh.
set -uo pipefail
. "$(dirname "$0")/day-lib.sh"

# status (optivem/claude-skills#1161) before the first start.
reset; day status
ok "status: first start, nothing runs, nothing written" '[ "$rc" = 0 ] && grep -q "first start on this computer" <<<"$out" && grep -q "not running" <<<"$out" && [ ! -e "$HOME/.claude/optivem-day/config.json" ] && [ ! -f "$STUB_DIR/wt" ]'

# Start and the remembered choice.
reset; day start -C "$repo"
ok "start opens two windows" '[ "$rc" = 0 ] && [ "$(grep -c "new-tab" "$STUB_DIR/wt")" = 2 ]'
ok "autonomous and human windows" 'grep -q "day.sh run --hold" "$STUB_DIR/wt" && grep -q "day.sh human" "$STUB_DIR/wt"'
ok "all three jobs by default" 'jq -e ".jobs == \"triage,prepare,implement\"" "$HOME/.claude/optivem-day/config.json" >/dev/null'
day start --jobs implement; day start
ok "the choice is remembered" '[ "$rc" = 0 ] && grep -q "runs: implement, in " <<<"$out"'
reset; OPTIVEM_WT="$tmp/bin/no-wt" day start
ok "no Windows Terminal: says so and prints both commands" '[ "$rc" = 0 ] && grep -q "wt.exe) is not here" <<<"$out" && grep -q "day.sh\" run" <<<"$out" && grep -q "day.sh\" human" <<<"$out"'

# A broken remembered choice stops start: no default, no overwrite.
cfg="$HOME/.claude/optivem-day/config.json"
cp "$cfg" "$tmp/config.good"
for broken in '{"clone": "x", "jobs": "impl' '' '{"jobs": "implement"}'; do
  reset; printf '%s' "$broken" > "$cfg"; day start -C "$repo"
  sout="$(bash "$DAY" status 2>&1)"; src=$?
  ok "broken config '$broken': status fails and names it" '[ "$src" = 1 ] && grep -q "optivem-day/config.json.*delete it" <<<"$sout" && ! grep -q "first start" <<<"$sout"'
  ok "broken config '$broken': named, kept, nothing opened" '[ "$rc" = 1 ] && grep -q "optivem-day/config.json.*delete it" <<<"$out" && [ "$(cat "$cfg")" = "$broken" ] && [ ! -f "$STUB_DIR/wt" ]'
done
cp "$tmp/config.good" "$cfg"

reset; day status
ok "status: stopped, with the remembered choice" '[ "$rc" = 0 ] && grep -q "remembered: implement, in " <<<"$out" && grep -q "not running" <<<"$out"'
reset; echo "$$" > "$HOME/.claude/optivem-day/window.pid"; echo "o/r" > "$HOME/.claude/optivem-day/window.repos"; day status
ok "status: running, with its repos" '[ "$rc" = 0 ] && grep -q "running: the autonomous window (pid $$), covering o/r" <<<"$out" && ! grep -q "told to stop" <<<"$out"'
day stop; day status
ok "status: running but told to stop" '[ "$rc" = 0 ] && grep -q "told to stop" <<<"$out"'
rm -f "${HOME:?}/.claude/optivem-day/window.pid" "${HOME:?}/.claude/optivem-day/window.repos"

# A second autonomous window is refused (a live pid: this test's shell).
reset; echo "$$" > "$HOME/.claude/optivem-day/window.pid"
day start; ok "second start refused" '[ "$rc" = 1 ] && grep -q "already running" <<<"$out" && [ ! -f "$STUB_DIR/wt" ]'
watch --jobs triage; ok "second autonomous window refused" '[ "$rc" = 1 ] && grep -q "only one per computer" <<<"$out" && [ ! -f "$STUB_DIR/rounds" ]'
rm -f "${HOME:?}/.claude/optivem-day/window.pid"
reset; echo "$$" > "$repo/.git/optivem-loop-implement.pid"
watch --job implement; ok "a second implement loop of the repo is refused" '[ "$rc" = 1 ] && grep -q "already runs" <<<"$out" && [ ! -f "$STUB_DIR/rounds" ]'
rm -f "${repo:?}/.git/optivem-loop-implement.pid"

# The windows are their own sessions: a window opened from /optivem:start does not pass on that session's marks.
cp "$tmp/bin/claude" "$tmp/claude.good"; printf '#!/usr/bin/env bash\necho "${CLAUDECODE:-}${CLAUDE_CODE_SESSION_ID:-}" > "$STUB_DIR/marks"\n' > "$tmp/bin/claude"
reset; printf '1\nq\n' | CLAUDECODE=1 CLAUDE_CODE_SESSION_ID=abc bash "$DAY" human >/dev/null 2>&1; rc=$?
ok "no marks of the calling session" '[ "$rc" = 0 ] && [ -f "$STUB_DIR/marks" ] && [ -z "$(tr -d "\n" < "$STUB_DIR/marks")" ]'
cp "$tmp/claude.good" "$tmp/bin/claude"

# The human window: two modes.
reset; out="$(printf '1\n2\nq\n' | bash "$DAY" human 2>&1)"; rc=$?
ok "ideas and answers" '[ "$rc" = 0 ] && [ "$(tr "\n" "|" < "$STUB_DIR/interactive")" = "/optivem:create --ideas|/optivem:refine|" ]'

# An empty queue starts no Claude; stop ends the wait.
reset; STUB_GATE_RC=1 watch --job triage
ok "no work: no Claude" '[ "$rc" = 0 ] && [ ! -f "$STUB_DIR/rounds" ] && grep -q "waiting: no work" <<<"$out"'
ok "stop ends a waiting loop without a push" 'grep -q "stopped: optivem-day stop was run" <<<"$out" && [ ! -f "$STUB_DIR/push" ]'

# A round going finishes first, then the loop stops; an unchanged queue is not worked again.
reset; STUB_STOP_IN_ROUND="$DAY" watch --job triage
ok "stop after the round" '[ "$rc" = 0 ] && [ "$(grep -c . "$STUB_DIR/rounds")" = 1 ] && grep -q "round 1 finished" <<<"$out"'
reset; STUB_SLEEPS=9 watch --job prepare
ok "same work left: one round only" '[ "$(grep -c . "$STUB_DIR/rounds")" = 1 ] && grep -q "left the same work" <<<"$out"'
ok "questions announced with number and command" 'grep -q "2 question(s) wait for you.*/optivem:refine" <<<"$out" && grep -q "2 question(s)" "$STUB_DIR/push"'
rm -f "${HOME:?}/.claude/optivem-day/stop" "${STUB_DIR:?}/rounds" "${STUB_DIR:?}/push" "${STUB_DIR:?}/sleep"
watch --job prepare; ok "questions announced once" 'grep -q "round 1 finished" <<<"$out" && ! grep -q "wait for you" <<<"$out"'

# A ticket the last round did not see starts a round at the next check, even with the same count; fewer do not.
reset; echo "#1" > "$STUB_DIR/refs"; STUB_REFS_AT=2 STUB_REFS_NEXT="#2" STUB_SLEEPS=10 watch --job triage
ok "a new ticket starts a round" '[ "$(grep -c . "$STUB_DIR/rounds")" = 2 ]'
reset; STUB_REFS_AT=2 STUB_REFS_NEXT="#2" STUB_SLEEPS=10 watch --job triage
ok "only settled tickets gone: no new round" '[ "$(grep -c . "$STUB_DIR/rounds")" = 1 ]'

# A failing job says so, pushes and ends.
reset; STUB_FAIL="/optivem:triage --unattended" watch --job triage
ok "failing job: exit 1, message and push" '[ "$rc" = 1 ] && grep -q "round 1 failed" <<<"$out" && grep -q "triage loop stopped" "$STUB_DIR/push"'

printf '%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
