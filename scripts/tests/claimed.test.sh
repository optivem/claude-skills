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

# The clone's owner marker (optivem/claude-skills#587): --own, --owner, --release, a stale marker, and lock.sh's note.
export HOME="$tmp/home"; mkdir -p "$HOME"   # runStaleHours from the plugin defaults (6), not the real settings
own() { bash "$scripts/claimed.sh" "$@" -C "$tmp/r" 2>&1; }
out="$(own --owner)"; check "no marker is free" '[ "$out" = free ]'
out="$(own --own "implement run o/hq#1")"; rc=$?
check "--own marks the clone" '[ "$rc" -eq 0 ] && [ "$out" = "owned implement run o/hq#1" ] && [ -f "$tmp/r/.git/optivem-owner" ]'
out="$(own --owner)"; check "--owner names the run" '[[ "$out" == "owner implement run o/hq#1 ("* ]]'
out="$(own --own "implement run o/hq#2")"; rc=$?
check "another run can't take a live marker (exit 3, names the owner)" '[ "$rc" -eq 3 ] && [[ "$out" == "taken implement run o/hq#1"* ]]'
out="$(own --release "implement run o/hq#2")"; rc=$?
check "another run can't release it" '[ "$rc" -eq 3 ] && [ -f "$tmp/r/.git/optivem-owner" ]'
out="$( (d="$tmp/r"; . "$scripts/lock.sh"; owner_note) 2>&1)"
check "lock.sh tells another session which run owns the clone" '[[ "$out" == *"owned by implement run o/hq#1"* ]]'
out="$( (d="$tmp/r"; . "$scripts/lock.sh"; OPTIVEM_OWNER="implement run o/hq#1" owner_note) 2>&1)"
check "lock.sh says nothing to the owning run" '[ -z "$out" ]'
out="$(own --release "implement run o/hq#1")"; check "the owner releases it" '[ "$out" = released ] && [ ! -f "$tmp/r/.git/optivem-owner" ]'
out="$( (d="$tmp/r"; . "$scripts/lock.sh"; owner_note) 2>&1)"; check "no note without a marker" '[ -z "$out" ]'
printf 'implement run o/hq#1\n%s\n' "$(( $(date +%s) - 7 * 3600 ))" > "$tmp/r/.git/optivem-owner"
out="$(own --owner)"; check "a marker older than runStaleHours is stale" '[[ "$out" == "stale implement run o/hq#1"* ]]'
out="$(own --own "implement run o/hq#2")"; rc=$?
check "a stale marker is taken over" '[ "$rc" -eq 0 ] && [[ "$out" == *"took over a stale marker of implement run o/hq#1"* ]]'
out="$(own --own)"; rc=$?; check "--own without who is a usage error" '[ "$rc" -eq 2 ]'
out="$(own --owner o/r#1)"; rc=$?; check "--owner with a ref is a usage error" '[ "$rc" -eq 2 ]'

echo "claimed.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
