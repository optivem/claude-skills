#!/usr/bin/env bash
# Tests for scripts/loop-jobs.sh (optivem/claude-skills#560) with schtasks and crontab stubbed (OPTIVEM_SCHTASKS,
# OPTIVEM_CRONTAB) and the OS forced (OPTIVEM_LOOP_OS): the generated Task Scheduler and cron entries, the intervals
# from the loopMinutes setting, idempotent install, list and remove. Nothing is registered for real; no network.
# Run: bash scripts/tests/loop-jobs.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export HOME="$tmp/home"; mkdir -p "$HOME"
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export OPTIVEM_LOOP_BIN="$tmp/launch"
export OPTIVEM_CRONTAB="$tmp/bin/crontab"
cat > "$OPTIVEM_CRONTAB" <<'SH'
#!/usr/bin/env bash
case "$1" in
  -l) [ -f "$STUB_DIR/crontab" ] || { echo "no crontab for user" >&2; exit 1; }; cat "$STUB_DIR/crontab" ;;
  -r) rm -f "$STUB_DIR/crontab" ;;
  -) cat > "$STUB_DIR/crontab" ;;
esac
SH
export OPTIVEM_SCHTASKS="$tmp/bin/schtasks"
cat > "$OPTIVEM_SCHTASKS" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_DIR/schtasks.calls"
case "$1" in
  /Query) [ "${2:-}" = /TN ] && exit "${STUB_QUERY_RC:-0}"
    printf '"\\optivem\\refine-api","12/9/2026 10:00:00 AM","Ready"\r\n"\\Other\\x","N/A","Ready"\r\n' ;;
esac
SH
chmod +x "$tmp/bin/"*
export OPTIVEM_BASH_EXE='C:\Git\usr\bin\bash.exe'
repo="$tmp/api"; mkdir -p "$repo"; git -C "$repo" init -q
other="$tmp/web"; mkdir -p "$other"; git -C "$other" init -q
clone="$(cd "$repo" && git rev-parse --show-toplevel)"

run() { out="$(bash "$scripts/loop-jobs.sh" "$@" 2>"$tmp/err")"; rc=$?; }
rc_is() { if [ "$rc" -eq "$1" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s: exit %s, want %s (out: %s, err: %s)\n' "$2" "$rc" "$1" "$out" "$(cat "$tmp/err")"; fi; }
ok() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s (out: %s)\n' "$1" "$out"; fi; }
cron_jobs() { grep -c " # optivem-loop " "$STUB_DIR/crontab"; }

# cron: the generated lines
export OPTIVEM_LOOP_OS=unix
run install -C "$repo" --print; rc_is 0 "cron --print"
ok "cron: triage daily at 06:00" 'grep -q "^0 6 \* \* \* .*optivem-loop'"'"' triage -C .* # optivem-loop triage " <<<"$out"'
ok "cron: refine hourly" 'grep -q "^0 \* \* \* \* .* refine -C .* # optivem-loop refine " <<<"$out"'
ok "cron: implement every 15 minutes" 'grep -q "^\*/15 \* \* \* \* .* implement -C .* # optivem-loop implement " <<<"$out"'
ok "cron: the PATH and a log" 'grep -q "PATH=.*cron.log" <<<"$out"'
ok "cron --print: nothing written" '[ ! -f "$STUB_DIR/crontab" ] && [ ! -e "$OPTIVEM_LOOP_BIN/optivem-loop" ]'

# cron: install keeps other lines, twice gives no duplicates, remove takes only this clone's jobs
printf '%s\n' "0 1 * * * backup" > "$STUB_DIR/crontab"
run install -C "$other"; rc_is 0 "cron install (other clone)"
run install -C "$repo"; rc_is 0 "cron install"
ok "the launcher installed" '[ -x "$OPTIVEM_LOOP_BIN/optivem-loop" ]'
run install -C "$repo"; rc_is 0 "cron install again"
ok "no duplicates: 6 jobs for two clones" '[ "$(cron_jobs)" -eq 6 ]'
ok "an unrelated cron line is kept" 'grep -qx "0 1 \* \* \* backup" "$STUB_DIR/crontab"'
run list; rc_is 0 "cron list"
ok "list shows the jobs" '[ "$(grep -c "# optivem-loop" <<<"$out")" -eq 6 ]'
run remove -C "$repo"; rc_is 0 "cron remove"
ok "remove: only the other clone's jobs left" '[ "$(cron_jobs)" -eq 3 ] && ! grep -q "optivem-loop [a-z]* $clone\$" "$STUB_DIR/crontab"'
ok "remove: unrelated line kept" 'grep -qx "0 1 \* \* \* backup" "$STUB_DIR/crontab"'

# intervals from the loopMinutes setting (the repo's own settings file)
mkdir -p "$repo/.claude"; echo '{"loopMinutes":{"triage":2880,"refine":120,"implement":5}}' > "$repo/.claude/optivem.json"
run install -C "$repo" --print; rc_is 0 "setting intervals"
ok "triage every 2 days" 'grep -q "^0 6 \*/2 \* \* .* triage -C" <<<"$out"'
ok "refine every 2 hours" 'grep -q "^0 \*/2 \* \* \* .* refine -C" <<<"$out"'
ok "implement every 5 minutes" 'grep -q "^\*/5 \* \* \* \* .* implement -C" <<<"$out"'
echo '{"loopMinutes":{"implement":"often"}}' > "$repo/.claude/optivem.json"
run install -C "$repo" --print; rc_is 1 "a bad interval fails"
ok "a bad interval names the setting" 'grep -q "loopMinutes.implement" "$tmp/err"'
rm -rf "$repo/.claude"

# Task Scheduler
export OPTIVEM_LOOP_OS=windows
run install -C "$repo" --print; rc_is 0 "schtasks --print"
ok "schtasks: triage daily" 'grep -q "/TN \"optivem\\\\triage-api\" /SC DAILY /MO 1 /ST 06:00" <<<"$out"'
ok "schtasks: refine hourly" 'grep -q "/TN \"optivem\\\\refine-api\" /SC HOURLY /MO 1" <<<"$out"'
ok "schtasks: implement every 15 minutes" 'grep -q "/TN \"optivem\\\\implement-api\" /SC MINUTE /MO 15" <<<"$out"'
ok "schtasks: replaces (/F), no window (conhost --headless)" '[ "$(grep -c "/Create /F .*conhost.exe --headless \"C:.Git.usr.bin.bash.exe\" -lc" <<<"$out")" -eq 3 ]'
ok "schtasks: runs the launcher in the clone" 'grep -q "optivem-loop'"'"' refine -C '"'"'.*api'"'"'" <<<"$out"'
ok "schtasks --print: nothing registered" '[ ! -f "$STUB_DIR/schtasks.calls" ]'
run install -C "$repo"; rc_is 0 "schtasks install"
ok "three tasks created with /F" '[ "$(grep -c "^/Create /F /TN optivem.[a-z]*-api /SC" "$STUB_DIR/schtasks.calls")" -eq 3 ]'
run list; rc_is 0 "schtasks list"
ok "list: only the optivem tasks" 'grep -q "optivem.refine-api  next run: 12/9/2026" <<<"$out" && ! grep -q Other <<<"$out"'
: > "$STUB_DIR/schtasks.calls"
run remove -C "$repo"; rc_is 0 "schtasks remove"
ok "three tasks deleted" '[ "$(grep -c "^/Delete /F /TN optivem.[a-z]*-api$" "$STUB_DIR/schtasks.calls")" -eq 3 ]'
: > "$STUB_DIR/schtasks.calls"
STUB_QUERY_RC=1 run remove -C "$repo"; rc_is 0 "remove when not registered"
ok "not registered: nothing deleted" '! grep -q "^/Delete" "$STUB_DIR/schtasks.calls" && grep -q "not registered" <<<"$out"'

run; rc_is 2 "no command"
run start; rc_is 2 "unknown command"
run install -C "$tmp/nope"; rc_is 1 "not a clone"

printf '%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
