#!/usr/bin/env bash
# Tests for scripts/protected-paths.sh (optivem/claude-skills#510): the protectedPaths setting off, a commit range
# with and without a hit, a hit the Done when names, uncommitted and untracked changes, bad arguments and a bad
# setting (exit 3, never a pass). Real git in a temp repo, HOME in the temp dir, no network.
# Run: bash scripts/tests/protected-paths.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; mkdir -p "$HOME"; unset CLAUDE_CONFIG_DIR
pass=0; fail=0
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n  | %s\n' "$case" "$1" "$out"; fi; }
run() { out="$(bash "$scripts/protected-paths.sh" -C "$r" "$@" 2>&1)"; rc=$?; }
r="$tmp/repo"; mkdir -p "$r/.github/workflows" "$r/src" "$r/.claude"
git -C "$r" init -q; git -C "$r" config user.email t@t; git -C "$r" config user.name t; git -C "$r" config core.autocrlf false
echo a > "$r/src/a.txt"; echo ci > "$r/.github/workflows/ci.yml"; echo rules > "$r/CLAUDE.md"
git -C "$r" add -A; git -C "$r" commit -q -m init
base="$(git -C "$r" rev-parse HEAD)"

case="setting empty"
echo b >> "$r/src/a.txt"; git -C "$r" commit -qam "src only"; run --range "$base..HEAD"
ok "exit 0, off line (got $rc)" "$([ "$rc" -eq 0 ] && grep -qx 'off protectedPaths is empty' <<<"$out"; echo $?)"

printf '{"protectedPaths":[".github/workflows/**","CLAUDE.md"]}\n' > "$r/.claude/optivem.json"
case="no protected file changed"
run --range "$base..HEAD"
ok "exit 0, no output (got $rc)" "$([ "$rc" -eq 0 ] && [ -z "$out" ]; echo $?)"

case="a protected file changed"
echo more >> "$r/.github/workflows/ci.yml"; git -C "$r" commit -qam "ci edit"; run --range "$base..HEAD"
ok "exit 1, hit line (got $rc)" "$([ "$rc" -eq 1 ] && grep -qx 'hit .github/workflows/ci.yml' <<<"$out"; echo $?)"

case="the Done when names it"
printf -- '- .github/workflows/ci.yml runs the new job\n' > "$tmp/dw.md"; run --range "$base..HEAD" --done-when "$tmp/dw.md"
ok "exit 0, named line (got $rc)" "$([ "$rc" -eq 0 ] && grep -qx 'named .github/workflows/ci.yml' <<<"$out"; echo $?)"

case="uncommitted and untracked"
head="$(git -C "$r" rev-parse HEAD)"; echo x >> "$r/CLAUDE.md"; echo new > "$r/.github/workflows/new.yml"; run --uncommitted
ok "exit 1, both hit (got $rc)" "$([ "$rc" -eq 1 ] && grep -qx 'hit CLAUDE.md' <<<"$out" && grep -qx 'hit .github/workflows/new.yml' <<<"$out"; echo $?)"
git -C "$r" checkout -q -- CLAUDE.md; rm "$r/.github/workflows/new.yml"
run --uncommitted
ok "clean tree: exit 0 (got $rc)" "$([ "$rc" -eq 0 ] && [ -z "$out" ]; echo $?)"

case="bad arguments"
run; ok "no mode: exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"
run --range "$head" --uncommitted; ok "both modes: exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"

case="errors are loud"
run --range "nosuchref..HEAD"; ok "unknown ref: exit 3 (got $rc)" "$([ "$rc" -eq 3 ]; echo $?)"
out="$(bash "$scripts/protected-paths.sh" -C "$tmp" --uncommitted 2>&1)"; rc=$?
ok "not a clone: exit 3 (got $rc)" "$([ "$rc" -eq 3 ]; echo $?)"
run --range "$base..HEAD" --done-when "$tmp/missing.md"; ok "missing Done-when file: exit 3 (got $rc)" "$([ "$rc" -eq 3 ]; echo $?)"

echo "protected-paths: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
