#!/usr/bin/env bash
# Tests for scripts/inline-commands.sh (optivem/claude-skills#442) on a small fixture: raw gh/jq/git spans, chains and bash
# blocks are listed with file:line, plugin script calls are skipped, counts and total are printed. No network.
# Run: bash scripts/tests/inline-commands.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }
cat >"$tmp/a.md" <<'MD'
# Title
Run `gh api repos/o/r/issues/1 --jq .title` then `bash "$S/comments.sh" o/r#1 --long --args`.
Prose with `a file name` and `jq -r .x`.
A chain: `cat f | grep x` and a script chain `bash "$S/x.sh" | head`.

```bash
S="$X/scripts"
bash "$S/only.sh" a b
```

```bash
git -C . status
gh run list
```

```json
{"gh": "not a command"}
```
MD
printf 'No commands here, only `plain` words.\n' >"$tmp/b.md"
out="$(bash "$scripts/inline-commands.sh" "$tmp/a.md" "$tmp/b.md")"; rc=$?
check "exit 0" '[ $rc -eq 0 ]'
check "gh span listed with its line" 'grep -q "a.md:2 gh gh api repos/o/r/issues/1" <<<"$out"'
check "jq span listed" 'grep -q "a.md:3 jq jq -r .x" <<<"$out"'
check "chain listed" 'grep -q "a.md:4 chain cat f | grep x" <<<"$out"'
check "plugin script calls are skipped" '! grep -q "comments.sh\|x.sh\|only.sh" <<<"$out"'
check "a bash block with raw commands is listed once, at its fence" '[ "$(grep -c " block " <<<"$out")" -eq 1 ] && grep -q "a.md:11 block git -C . status" <<<"$out"'
check "a json block is not a command" '! grep -q "not a command" <<<"$out"'
check "per-file count and total" 'grep -q "^count $tmp/a.md 4$" <<<"$out" && grep -q "^total 4$" <<<"$out" && ! grep -q "b.md" <<<"$out"'
out="$(bash "$scripts/inline-commands.sh" "$tmp/b.md")"
check "nothing found: total 0" '[ "$out" = "total 0" ]'
bash "$scripts/inline-commands.sh" "$tmp/missing" >/dev/null 2>&1; rc=$?
check "missing path: exit 2" '[ $rc -eq 2 ]'
bash "$scripts/inline-commands.sh" >/dev/null 2>&1; rc=$?
check "no arguments: exit 2" '[ $rc -eq 2 ]'
echo "inline-commands.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
