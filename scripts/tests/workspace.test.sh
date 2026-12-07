#!/usr/bin/env bash
# Tests for scripts/workspace.sh --repo (repeatable): names, bare names and paths pick repos, order follows the listing,
# an unknown name fails. No network. Run: bash scripts/tests/workspace.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export HOME="$tmp/home"; mkdir -p "$HOME"
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi; }

ws="$tmp/ws"; mkdir -p "$ws"
for r in alpha beta gamma; do mkdir -p "$ws/$r"; git -C "$ws/$r" init -q; git -C "$ws/$r" remote add origin "https://github.com/o/$r.git"; done
run() { out="$(bash "$scripts/workspace.sh" "$@" "$ws/alpha" 2>"$tmp/err")"; rc=$?; }

case=none; run
ok "lists all three" "$([ "$(wc -l <<<"$out")" -eq 3 ]; echo $?)"

case=two-repeated; run --repo gamma --repo o/alpha
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "two lines" "$([ "$(wc -l <<<"$out")" -eq 2 ]; echo $?)"
ok "alpha first (listing order)" "$(head -1 <<<"$out" | grep -q '^o/alpha '; echo $?)"
ok "gamma second" "$(tail -1 <<<"$out" | grep -q '^o/gamma '; echo $?)"
ok "beta left out" "$(! grep -q beta <<<"$out"; echo $?)"

case=path; run --repo "$(cd "$ws/beta" && { pwd -W 2>/dev/null || pwd; })"
ok "a path picks the repo" "$(grep -q '^o/beta ' <<<"$out"; echo $?)"

case=path-trailing-slash; run --repo "$(cd "$ws/beta" && { pwd -W 2>/dev/null || pwd; })/"
ok "a path with a trailing slash picks the repo" "$(grep -q '^o/beta ' <<<"$out"; echo $?)"

case=unknown; run --repo beta --repo nope
ok "exit 1" "$([ "$rc" -eq 1 ]; echo $?)"
ok "names the unknown repo" "$(grep -q "no repo 'nope'" "$tmp/err"; echo $?)"

echo "workspace: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
