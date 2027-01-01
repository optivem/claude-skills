#!/usr/bin/env bash
# Tests for scripts/day.sh and the autonomous window of scripts/morning.sh (--job, --jobs; optivem/claude-skills#1083),
# with claude, sleep, gate.sh, topics.sh and the window opener stubbed: no window opens, no Claude starts, nothing is
# scheduled. No network. Run: bash scripts/tests/day.test.sh
# Covers: scripts/day.sh scripts/morning.sh scripts/loop-lock.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "${tmp:?}"' EXIT
pass=0; fail=0
export HOME="$tmp/home"; mkdir -p "$HOME"
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH" TMPDIR="$tmp"
unset OPTIVEM_ROUND OPTIVEM_SPEND_FILE OPTIVEM_STARTED

# claude: a round is logged with its prompt; a push is logged apart. STUB_FAIL: the prompt that fails.
cat > "$tmp/bin/claude" <<'SH'
#!/usr/bin/env bash
case "${1:-} ${2:-}" in
  "--help "*) echo "  --permission-prompts <target>" ;;
  "-p Send exactly"*) printf '%s\n' "$2" >> "$STUB_DIR/push" ;;
  "-p "*) printf '%s\n' "$2" >> "$STUB_DIR/rounds"
    [ -z "${STUB_STOP_IN_ROUND:-}" ] || bash "$STUB_STOP_IN_ROUND" stop >/dev/null
    rc=0; [ "$2" != "${STUB_FAIL:-none}" ] || rc=1
    echo '{"result":"optivem-cycle: done","total_cost_usd":1}'; exit "$rc" ;;
  *) printf '%s\n' "${1:-}" >> "$STUB_DIR/interactive" ;;
esac
SH
# sleep: after STUB_SLEEPS calls it runs `day.sh stop`, so a waiting loop ends.
cat > "$tmp/bin/sleep" <<'SH'
#!/usr/bin/env bash
echo "$1" >> "$STUB_DIR/sleep"
[ "$(wc -l < "$STUB_DIR/sleep")" -lt "${STUB_SLEEPS:-3}" ] || bash "$DAY" stop >/dev/null
SH
cat > "$tmp/bin/gate" <<'SH'
#!/usr/bin/env bash
if [ "${STUB_GATE_RC:-0}" = 0 ]; then echo "work: 2 tickets"; else echo "no work: nothing"; fi
exit "${STUB_GATE_RC:-0}"
SH
cat > "$tmp/bin/topics" <<'SH'
#!/usr/bin/env bash
printf 'o/r#7\tquestions\tT\t%s\n' "${STUB_QUESTIONS:-2}"
SH
cat > "$tmp/bin/wt" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_DIR/wt"
SH
chmod +x "$tmp/bin/"*
export DAY="$scripts/day.sh" OPTIVEM_GATE_SH="$tmp/bin/gate" OPTIVEM_TOPICS_SH="$tmp/bin/topics" OPTIVEM_WT="$tmp/bin/wt"
repo="$tmp/repo"; mkdir -p "$repo/.claude"; git -C "$repo" init -q
echo '{"watchWaitMinutes": 1, "remoteControl": false}' > "$repo/.claude/optivem.json"

ok() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s (rc %s, out: %s)\n' "$1" "${rc:-}" "${out:-}"; fi; }
reset() { rm -rf "${STUB_DIR:?}"/* "${HOME:?}/.claude/optivem-day/stop" "${repo:?}/.git/optivem-announced-questions"; }
day() { out="$(cd "$tmp" && bash "$DAY" "$@" 2>&1)"; rc=$?; }
watch() { out="$(bash "$scripts/morning.sh" -C "$repo" --watch --log-dir "$tmp/logs" "$@" 2>&1)"; rc=$?; }

# Start and the remembered choice.
reset; day start -C "$repo"
ok "start opens two windows" '[ "$rc" = 0 ] && [ "$(grep -c "new-tab" "$STUB_DIR/wt")" = 2 ]'
ok "autonomous and human windows" 'grep -q "day.sh run --hold" "$STUB_DIR/wt" && grep -q "day.sh human" "$STUB_DIR/wt"'
ok "all three jobs by default" 'jq -e ".jobs == \"triage,prepare,implement\"" "$HOME/.claude/optivem-day/config.json" >/dev/null'
day start --jobs implement; day start
ok "the choice is remembered" '[ "$rc" = 0 ] && grep -q "runs: implement, in " <<<"$out"'
reset; OPTIVEM_WT="$tmp/bin/no-wt" day start
ok "no Windows Terminal: says so and prints both commands" '[ "$rc" = 0 ] && grep -q "wt.exe) is not here" <<<"$out" && grep -q "day.sh\" run" <<<"$out" && grep -q "day.sh\" human" <<<"$out"'

# A second autonomous window is refused (a live pid: this test's shell).
reset; echo "$$" > "$HOME/.claude/optivem-day/window.pid"
day start; ok "second start refused" '[ "$rc" = 1 ] && grep -q "already running" <<<"$out" && [ ! -f "$STUB_DIR/wt" ]'
watch --jobs triage; ok "second autonomous window refused" '[ "$rc" = 1 ] && grep -q "only one per computer" <<<"$out" && [ ! -f "$STUB_DIR/rounds" ]'
rm -f "${HOME:?}/.claude/optivem-day/window.pid"
reset; echo "$$" > "$repo/.git/optivem-loop-implement.pid"
watch --job implement; ok "a second implement loop of the repo is refused" '[ "$rc" = 1 ] && grep -q "already runs" <<<"$out" && [ ! -f "$STUB_DIR/rounds" ]'
rm -f "${repo:?}/.git/optivem-loop-implement.pid"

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

# A failing job says so, pushes and ends.
reset; STUB_FAIL="/optivem:triage --unattended" watch --job triage
ok "failing job: exit 1, message and push" '[ "$rc" = 1 ] && grep -q "round 1 failed" <<<"$out" && grep -q "triage loop stopped" "$STUB_DIR/push"'

# The autonomous window runs the jobs side by side; one failing does not stop the others.
reset; STUB_FAIL="/optivem:triage --unattended" STUB_SLEEPS=12 watch --jobs triage,implement
ok "both jobs ran, prefixed" '[ "$rc" = 0 ] && grep -q "^\[triage\] .*round 1 failed" <<<"$out" && grep -q "^\[implement\] .*cycle 1" <<<"$out"'
ok "each ends and says so" 'grep -q "^\[triage\] the triage job ended (exit 1)" <<<"$out" && grep -q "the implement job ended (exit 0)" <<<"$out"'
ok "the locks are released" '[ ! -f "$HOME/.claude/optivem-day/window.pid" ] && [ -z "$(ls "$repo/.git"/optivem-loop-*.pid 2>/dev/null)" ]'

printf '%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
