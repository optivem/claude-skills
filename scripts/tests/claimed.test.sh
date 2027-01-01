#!/usr/bin/env bash
# Tests for scripts/claimed.sh (optivem/claude-skills#253) in throwaway git repos: a diff that names the ticket, a
# dirty clone that does not name it (fyi), a clean clone, and a longer number
# (#2530) that must not match #253. No network.
# Run: bash scripts/tests/claimed.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }
g() { git -C "$tmp/r" -c user.email=t@t -c user.name=t "$@"; }
mkdir "$tmp/r"; g init -q; g config core.autocrlf false; echo base >"$tmp/r/a.txt"; g add a.txt; g commit -qm base
run() { bash "$scripts/claimed.sh" "$1" -C "$tmp/r" 2>&1; }

out="$(run o/r#253)"
check "clean clone is free" '[ "$out" = free ]'

echo "other work" >>"$tmp/r/a.txt"
out="$(run o/r#253)"
check "dirty clone without the ref is an FYI, not a claim" '[[ "$out" == fyi* ]]'

echo "fix for #253" >>"$tmp/r/a.txt"
out="$(run o/r#253)"
check "a tracked diff naming #253 is taken, with the file's age" '[[ "$out" == taken*a.txt*min\ ago* ]]'
out="$(run o/r#25)"
check "#25 does not match #253" '[[ "$out" == fyi* ]]'
out="$(run o/r#2530)"
check "#2530 does not match #253" '[[ "$out" == fyi* ]]'

g checkout -q -- a.txt; echo "see o/r#7 for context" >"$tmp/r/new.txt"
out="$(run o/r#7)"
check "an untracked file naming the full ref is taken" '[[ "$out" == taken*new.txt* ]]'

rm "$tmp/r/new.txt"; mkdir "$tmp/r/plans"
printf '# Plan\n> Picked up by agent — host at 2026-12-07T10:00:00Z\n' >"$tmp/r/plans/9-thing.md"
out="$(run o/r#9)"
check "a legacy plan's Picked-up marker is no claim (only an untracked file: free, optivem/claude-skills#487)" '[ "$out" = free ]'
echo "crash dump" >"$tmp/r/bash.exe.stackdump"
out="$(run o/r#8)"
check "an untracked file that does not name the ticket: free, no FYI (optivem/claude-skills#359)" '[ "$out" = free ]'
echo "other work" >>"$tmp/r/a.txt"
out="$(run o/r#8)"
check "a tracked change next to the untracked file: still an FYI" '[[ "$out" == fyi* ]]'
g checkout -q -- a.txt

# The clone's owner marker (optivem/claude-skills#587): --own, --owner, --release, and a stale marker (gh-optivem prints the note).
export HOME="$tmp/home"; mkdir -p "$HOME"   # runStaleHours from the plugin defaults (2), not the real settings
# run-ticket.sh stub: ALIVE names the run's state (default live), `unreadable` fails like a GitHub error.
cat >"$tmp/alive.sh" <<'EOS'
[ "${ALIVE:-live}" != unreadable ] || { echo "optivem: could not read the run ticket o/hq#1" >&2; exit 1; }
echo "${ALIVE:-live} o/hq#1 2026-01-01T00:00:00Z"
EOS
export OPTIVEM_RUN_TICKET_SH="$tmp/alive.sh"
own() { bash "$scripts/claimed.sh" "$@" -C "$tmp/r" 2>&1; }
out="$(own --owner)"; check "no marker is free" '[ "$out" = free ]'
out="$(own --own "implement run o/hq#1")"; rc=$?
check "--own marks the clone" '[ "$rc" -eq 0 ] && [ "$out" = "owned implement run o/hq#1" ] && [ -f "$tmp/r/.git/optivem-owner" ]'
out="$(own --owner)"; check "--owner names the run" '[[ "$out" == "owner implement run o/hq#1 ("* ]]'
out="$(own --own "implement run o/hq#2")"; rc=$?
check "another run can't take a live marker (exit 3, names the owner)" '[ "$rc" -eq 3 ] && [[ "$out" == "taken implement run o/hq#1"* ]]'
out="$(own --release "implement run o/hq#2")"; rc=$?
check "another run can't release it" '[ "$rc" -eq 3 ] && [ -f "$tmp/r/.git/optivem-owner" ]'
out="$(own --release "implement run o/hq#1")"; check "the owner releases it" '[ "$out" = released ] && [ ! -f "$tmp/r/.git/optivem-owner" ]'
old_mark() { printf '%s\n%s\n' "$1" "$(( $(date +%s) - 7 * 3600 ))" > "$tmp/r/.git/optivem-owner"; }
old_mark "session on the laptop"
out="$(own --owner)"; check "a marker of no run ticket older than runStaleHours is stale" '[[ "$out" == "stale session on the laptop"* ]]'
out="$(own --own "implement run o/hq#2")"; rc=$?
check "a stale marker is taken over" '[ "$rc" -eq 0 ] && [[ "$out" == *"took over a stale marker of session on the laptop"* ]]'
# A run's marker is judged by whether the run is alive, not by its age (optivem/claude-skills#1067).
for state in live paused; do
  old_mark "implement run o/hq#1"
  out="$(ALIVE=$state own --owner)"; check "the old marker of a $state run is not stale" '[[ "$out" == "owner implement run o/hq#1 ("* ]]'
  out="$(ALIVE=$state own --own "implement run o/hq#2")"; rc=$?
  check "the old marker of a $state run is not taken over" '[ "$rc" -eq 3 ] && [[ "$out" == "taken implement run o/hq#1"* ]]'
done
for state in dead closed; do
  old_mark "implement run o/hq#1"
  out="$(ALIVE=$state own --owner)"; check "the marker of a $state run is stale" '[[ "$out" == "stale implement run o/hq#1"* ]]'
  out="$(ALIVE=$state own --own "implement run o/hq#2")"; rc=$?
  check "the marker of a $state run is taken over" '[ "$rc" -eq 0 ] && [[ "$out" == *"took over a stale marker of implement run o/hq#1"* ]]'
done
printf 'implement run o/hq#1\n%s\n' "$(date +%s)" > "$tmp/r/.git/optivem-owner"
out="$(ALIVE=closed own --owner)"; check "a closed run's young marker is stale too" '[[ "$out" == "stale implement run o/hq#1"* ]]'
old_mark "implement run o/hq#1"
out="$(ALIVE=unreadable own --owner)"
check "an unreadable run state is never stale, and is named" '[[ "$out" == *"could not read whether the run o/hq#1 is alive"* && "$out" == *$'\''\n'\''"owner implement run o/hq#1 ("* ]]'
out="$(ALIVE=unreadable own --own "implement run o/hq#2")"; rc=$?
check "an unreadable run state: the marker is not taken over" '[ "$rc" -eq 3 ] && [[ "$out" == *"taken implement run o/hq#1"* ]] && [ "$(sed -n 1p "$tmp/r/.git/optivem-owner")" = "implement run o/hq#1" ]'
rm -f "$tmp/r/.git/optivem-owner"
out="$(own --own)"; rc=$?; check "--own without who is a usage error" '[ "$rc" -eq 2 ]'
out="$(own --owner o/r#1)"; rc=$?; check "--owner with a ref is a usage error" '[ "$rc" -eq 2 ]'

# --wait-owner (optivem/claude-skills#979): held then free, stale or dead holder, failed checks, the time limit.
marker="$tmp/r/.git/optivem-owner" hold="$tmp/r/.git/optivem-push-hold"
mark() { printf '%s\n%s\n' "$1" "$(( $(date +%s) - ${2:-0} * 3600 ))" > "$marker"; }
cat >"$tmp/flaky.sh" <<'EOS'
n=$(( $(cat "$FLAKY_COUNT" 2>/dev/null || echo 0) + 1 )); echo "$n" >"$FLAKY_COUNT"
[ "$n" -gt "$FLAKY_FAILS" ] || { echo "fork: Resource temporarily unavailable" >&2; exit 254; }
echo "$FLAKY_THEN"
EOS
export OPTIVEM_WAIT_POLL=1 OPTIVEM_WAIT_MAX_SECONDS=20
wait_() { own --wait-owner "implement run o/hq#2" "$@"; }

rm -f "$marker"; out="$(wait_)"; rc=$?
check "wait: a free clone returns at once" '[ "$rc" -eq 0 ] && [[ "$out" == free* ]]'
mark "implement run o/hq#1" 7; echo "implement run o/hq#1" >"$hold"
( sleep 1; rm -f "$marker"; sleep 2; rm -f "$hold" ) & out="$(wait_)"; rc=$?
check "wait: held then free; a live run's old marker is not stale, and the push hold is waited out too" '[ "$rc" -eq 0 ] && [[ "$out" == free* ]] && [ ! -e "$hold" ]'
wait
mark "implement run o/hq#2"; echo "implement run o/hq#2" >"$hold"
out="$(wait_)"; rc=$?; check "wait: the waiting run's own marker and hold are free" '[ "$rc" -eq 0 ]'
rm -f "$hold"; mark "implement run o/hq#1"
out="$(ALIVE=dead wait_)"; rc=$?
check "wait: a dead run ends the wait, names finish and abandon" '[ "$rc" -eq 5 ] && [[ "$out" == dead*"--finish o/hq#1"*"--abandon o/hq#1"* ]]'
check "wait: the dead run's marker is left as it is" '[ "$(sed -n 1p "$marker")" = "implement run o/hq#1" ]'
mark "session on the laptop" 7
out="$(wait_)"; rc=$?; check "wait: a stale marker of no run ticket ends the wait" '[ "$rc" -eq 5 ] && [[ "$out" == *"older than runStaleHours"* ]]'
mark "implement run o/hq#1"
out="$(OPTIVEM_WAIT_MAX_SECONDS=2 wait_)"; rc=$?
check "wait: the time limit names the holder" '[ "$rc" -eq 4 ] && [[ "$out" == "timeout implement run o/hq#1 still holds"* ]]'
export OPTIVEM_CLAIMED_OWNER_SH="$tmp/flaky.sh" FLAKY_COUNT="$tmp/count" FLAKY_THEN="owner session x (1 min ago)"
out="$(FLAKY_FAILS=1 OPTIVEM_WAIT_MAX_SECONDS=3 wait_)"; rc=$?
check "wait: one failed check does not end the wait" '[ "$rc" -eq 4 ] && [ "$(cat "$tmp/count")" -ge 2 ]'
rm -f "$tmp/count"; out="$(FLAKY_FAILS=99 OPTIVEM_WAIT_FAILS=3 wait_)"; rc=$?
check "wait: repeated failed checks end it with the error, never free" '[ "$rc" -eq 6 ] && [[ "$out" == "failed 3 checks"*"Resource temporarily unavailable"* ]]'
unset OPTIVEM_CLAIMED_OWNER_SH OPTIVEM_RUN_TICKET_SH OPTIVEM_WAIT_POLL OPTIVEM_WAIT_MAX_SECONDS
rm -f "$marker"
mkdir "$tmp/plain"; out="$(bash "$scripts/claimed.sh" --owner -C "$tmp/plain" 2>&1)"; rc=$?
check "a failed git lookup is an error, never free" '[ "$rc" -eq 1 ] && [[ "$out" == *"not a git clone"* ]]'
out="$(own --max-hours 2 --owner)"; rc=$?; check "--max-hours without --wait-owner is a usage error" '[ "$rc" -eq 2 ]'

echo "claimed.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
