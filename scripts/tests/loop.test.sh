#!/usr/bin/env bash
# Tests for scripts/loop.sh (optivem/claude-skills#491) with gate.sh (OPTIVEM_GATE_SH) and claude (on PATH) stubbed:
# Claude starts only when the gate says work, a gate error is passed on, the prompt per loop, the cycle log
# (optivem/claude-skills#559), and the lock (a live
# run blocks the next start, a dead one's lock is taken over). No network. Run: bash scripts/tests/loop.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export HOME="$tmp/home"; mkdir -p "$HOME"
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export OPTIVEM_GATE_SH="$tmp/bin/gate.sh"
cat > "$OPTIVEM_GATE_SH" <<'SH'
#!/usr/bin/env bash
echo "$*" > "$STUB_DIR/gate.args"
echo "${STUB_GATE_MSG:-work: 2 tickets}"
exit "${STUB_GATE_RC:-0}"
SH
cat > "$tmp/bin/claude" <<'SH'
#!/usr/bin/env bash
[ "${1:-}" = --help ] && { echo "--permission-mode"; echo "--remote-control [name]"; exit 0; }
echo "$*" > "$STUB_DIR/claude.args"; echo "OPTIVEM_RUN=$OPTIVEM_RUN" >> "$STUB_DIR/claude.args"
exit "${STUB_CLAUDE_RC:-0}"
SH
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH"
repo="$tmp/repo"; mkdir -p "$repo"; git -C "$repo" init -q
lockf="$repo/.git/optivem-loop-refine.pid"

run() { rm -f "$STUB_DIR/claude.args"; out="$(bash "$scripts/loop.sh" "$@" --log-dir "$tmp/logs" 2>"$tmp/err")"; rc=$?; }
rc_is() { if [ "$rc" -eq "$1" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s: exit %s, want %s (out: %s, err: %s)\n' "$2" "$rc" "$1" "$out" "$(cat "$tmp/err")"; fi; }
ok() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; fi; }

run refine -C "$repo"; rc_is 0 "work: claude runs"
ok "refine prompt" 'grep -q -- "-p /optivem:refine --unattended --permission-mode auto" "$STUB_DIR/claude.args"'
ok "OPTIVEM_RUN=script" 'grep -qx "OPTIVEM_RUN=script" "$STUB_DIR/claude.args"'
ok "gate asked for the loop" 'grep -q "^refine -C" "$STUB_DIR/gate.args"'
ok "a log per run" '[ -n "$(ls "$tmp/logs"/refine-*.log 2>/dev/null)" ]'
ok "lock released" '[ ! -f "$lockf" ]'
ok "cycle log: a run line with exit code and duration" 'awk -F"\t" "\$3==\"refine\" && \$4==\"run\" && \$5==\"0\" && \$6 ~ /^[0-9]+s\$/ && \$7 ~ /^work: 2 tickets/" "$tmp/logs/loops.log" | grep -q .'
run refine -C "$repo" --dry-run; ok "remote control by default (optivem/claude-skills#691)" 'grep -q -- "--remote-control optivem-refine-" <<<"$out"'
mkdir -p "$repo/.claude"; echo '{"remoteControl": false}' > "$repo/.claude/optivem.json"
run refine -C "$repo" --dry-run; ok "remoteControl false: no flag" '! grep -q -- "--remote-control" <<<"$out"'
rm -f "$repo/.claude/optivem.json"
run implement -C "$repo"; ok "implement prompt has no --unattended" 'grep -q -- "-p /optivem:implement --permission-mode" "$STUB_DIR/claude.args"'
ok "an implement loop is an all-day round (optivem/claude-skills#1085)" 'grep -q "^implement -C . --round" "$STUB_DIR/gate.args"'
run triage -C "$repo"; ok "triage prompt" 'grep -q -- "-p /optivem:triage --unattended" "$STUB_DIR/claude.args"'
STUB_CLAUDE_RC=4 run refine -C "$repo"; rc_is 4 "the claude exit code is passed on"
STUB_GATE_RC=1 STUB_GATE_MSG="no work: ready queue full (5 of 5)" run refine -C "$repo"; rc_is 0 "no work: exit 0"
ok "no work: claude not started" '[ ! -f "$STUB_DIR/claude.args" ]'
ok "no work: says why" 'grep -q "ready queue full" <<<"$out"'
ok "cycle log: a skipped line with the reason" 'tail -n 1 "$tmp/logs/loops.log" | awk -F"\t" "\$3==\"refine\" && \$4==\"skipped\" && \$5==\"0\" && \$7 ~ /ready queue full/" | grep -q .'
STUB_GATE_RC=3 run refine -C "$repo"; rc_is 3 "gate error passed on"
ok "gate error: claude not started" '[ ! -f "$STUB_DIR/claude.args" ]'
ok "cycle log: a gate-error line" 'tail -n 1 "$tmp/logs/loops.log" | awk -F"\t" "\$4==\"gate-error\" && \$5==\"3\"" | grep -q .'
run refine -C "$repo" --dry-run; rc_is 0 "--dry-run"
ok "--dry-run prints, runs nothing" '[ ! -f "$STUB_DIR/claude.args" ] && grep -q "claude -p" <<<"$out"'

# Lock: a live run (this test's own shell) blocks; a dead pid's lock is taken over.
echo "$$" > "$lockf"
run refine -C "$repo"; rc_is 0 "still running: exit 0"
ok "still running: claude not started, lock kept" '[ ! -f "$STUB_DIR/claude.args" ] && [ -f "$lockf" ] && grep -q "still running" <<<"$out"'
ok "another loop is not blocked" 'run implement -C "$repo"; [ -f "$STUB_DIR/claude.args" ]'
echo 999999 > "$lockf"
run refine -C "$repo"; rc_is 0 "stale lock taken over"
ok "stale lock: claude ran" '[ -f "$STUB_DIR/claude.args" ] && [ ! -f "$lockf" ]'

run; rc_is 2 "no loop"
run deploy; rc_is 2 "unknown loop"
run refine -C "$tmp/nope"; rc_is 1 "missing clone"

printf '%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
