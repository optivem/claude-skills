#!/usr/bin/env bash
# Tests for scripts/brief.sh commit-cmd (optivem/claude-skills#452): the resolved commit command, --no-push, --files-only,
# --repo for a custom command, the fallback to commit.sh when a custom command lacks a needed flag, the review line and the localStackGate line. No network.
# Run: bash scripts/tests/brief.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }
mkdir -p "$tmp/clone/.claude"; git -C "$tmp/clone" init -q
HOME="$tmp/home"; export HOME; mkdir -p "$HOME"
b() { out="$(bash "$scripts/brief.sh" commit-cmd -C "$tmp/clone" --lanes "$1" 2>"$tmp/err")"; rc=$?; }
cfg() { printf '%s\n' "$1" >"$tmp/clone/.claude/optivem.json"; }

cfg '{}'; b 1
check "default: commit.sh with --no-push (reviewGate code)" 'grep -q "^commit: bash \".*commit.sh\" --no-push$" <<<"$out" && grep -q "^review: yes" <<<"$out"'
check "default: local stack skipped" 'grep -q "^gate: skip every local system-test stack" <<<"$out"'
check "one lane: no lanes line" '! grep -q "^lanes:" <<<"$out"'
cfg '{"reviewGate":"none"}'; b 1
check "reviewGate none, one lane: plain commit.sh, pushed" 'grep -q "^commit: bash \".*commit.sh\"$" <<<"$out" && grep -q "^review: no" <<<"$out" && grep -q "^local: the commit is pushed" <<<"$out"'
b 2
check "two lanes: --no-push --files-only even with reviewGate none" 'grep -q "commit.sh\" --no-push --files-only$" <<<"$out" && grep -q "^lanes:" <<<"$out"'
# Fake custom commit commands: one whose --help lists --no-push and --files-only, one that lists neither
# (gh-optivem v1.7.1 rejected --no-push, optivem/claude-skills#573).
printf '#!/usr/bin/env bash\necho "usage: full [--repo r] [--no-push] [--files-only] [--yes]"\n' >"$tmp/full.sh"
printf '#!/usr/bin/env bash\necho "usage: bare [--repo r] [--yes]"\n' >"$tmp/bare.sh"
cfg "{\"commitCommand\":\"bash $tmp/full.sh\",\"localStackGate\":\"run\"}"; b 1
check "custom command gets --no-push, no --repo with one lane" '[ "$(grep ^commit: <<<"$out")" = "commit: bash $tmp/full.sh --no-push" ] && ! grep -q "^note:" <<<"$out"'
check "localStackGate run" 'grep -q "^gate: run the full gate" <<<"$out"'
b 3
check "custom command, 2+ lanes: --no-push --files-only --repo <clone>" '[ "$(grep ^commit: <<<"$out")" = "commit: bash $tmp/full.sh --no-push --files-only --repo $tmp/clone" ]'
cfg "{\"commitCommand\":\"bash $tmp/bare.sh\"}"; b 1
check "custom command without --no-push: falls back to commit.sh --no-push, says so" 'grep -q "^commit: bash \".*commit.sh\" --no-push$" <<<"$out" && grep -q "^note: .*bare.sh.*--no-push" <<<"$out"'
b 2
check "custom command without --files-only, 2+ lanes: commit.sh --no-push --files-only" 'grep -q "^commit: bash \".*commit.sh\" --no-push --files-only$" <<<"$out" && grep -q "^note: " <<<"$out"'
cfg "{\"commitCommand\":\"bash $tmp/bare.sh\",\"reviewGate\":\"none\"}"; b 1
check "custom command, no flag needed: kept as is, no probe note" '[ "$(grep ^commit: <<<"$out")" = "commit: bash $tmp/bare.sh" ] && ! grep -q "^note:" <<<"$out"'
bash "$scripts/brief.sh" commit-cmd -C "$tmp/clone" --lanes x >/dev/null 2>&1
check "bad --lanes: exit 2" '[ $? -eq 2 ]'
bash "$scripts/brief.sh" nope >/dev/null 2>&1
check "unknown subcommand: exit 2" '[ $? -eq 2 ]'

echo "brief.test.sh: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
