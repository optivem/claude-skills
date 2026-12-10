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

# claude stub: a cycle prints `optivem-cycle: $STUB_OUTCOME`; the push call is logged to $STUB_DIR/push.
cat > "$tmp/bin/claude" <<'SH'
#!/usr/bin/env bash
case "${1:-} ${2:-}" in
  "--help "*) echo "  --permission-prompts <target>" ;;
  "-p /optivem:implement"*) printf '%s|%s
' "$2" "${OPTIVEM_RUN:-}" > "$STUB_DIR/prompt"; echo "summary"; [ -z "${STUB_TRACKING:-}" ] || echo "optivem-tracking: $STUB_TRACKING"; echo "optivem-cycle: $STUB_OUTCOME" ;;
  "-p "*) printf '%s\n' "$2" >> "$STUB_DIR/push" ;;
esac
SH
# gh stub: lists one open tracking issue (o/r#40, one ticked and two unticked lines); a comment is saved to
# $STUB_DIR/comment-<N>.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
args="$*"
case "$args" in
  *"repos/o/r/issues?state=open"*) echo 40 ;;
  *"repos/o/none/issues?state=open"*) ;;
  *"-X POST repos/o/r/issues/"*"/comments"*)
    n="${args#*repos/o/r/issues/}"; n="${n%%/*}"
    while [ $# -gt 0 ]; do [ "$1" = -f ] && { printf '%s\n' "${2#body=}" > "$STUB_DIR/comment-$n"; shift; }; shift; done ;;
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
[ "$code" -eq 0 ] && echo "work: o/r#9" || echo "no ready ticket"
exit "$code"
SH
chmod +x "$tmp/bin/sleep" "$tmp/bin/gate"
export OPTIVEM_GATE_SH="$tmp/bin/gate"
watch_reset() { rm -f "$STUB_DIR/sleep" "$STUB_DIR/gate-calls"; printf '%s\n' "$@" > "$STUB_DIR/gate"; }

case="--watch: waits on an empty queue, re-checks, stops at the daily cap"
settings '"dailyBudgetUsd": 50, "watchWaitMinutes": 3'; watch_reset 1 3 0; run done --watch
ok "two cycles ran (cap 50, 25 a cycle)" "$(grep -c 'cycle [12] (watch) finished' <<<"$out" | grep -qx 2 && ! grep -q 'cycle 3' <<<"$out"; echo $?)"
ok "waited 3 times, 180 s each" "$(grep -c '^180$' "$STUB_DIR/sleep" | grep -qx 3; echo $?)"
ok "queue checked by the script, not claude" "$(grep -c '^implement -C \.$' "$STUB_DIR/gate-calls" | grep -qx 3; echo $?)"
ok "a queue it can't read is not read as empty or ready" "$(grep -q 'could not read the ready queue (exit 3' <<<"$out"; echo $?)"
ok "stops on the cap" "$(grep -q 'optivem: stopped: it reached the daily cap (spent 50.00 of 50 USD' <<<"$out"; echo $?)"
ok "stop notice posted with the reason" "$(grep -q 'daily cap' "$STUB_DIR/comment-40"; echo $?)"
ok "maxCycles (2) does not stop it" "$(! grep -q 'maxCycles' <<<"$out"; echo $?)"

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

echo "morning: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
