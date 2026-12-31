#!/usr/bin/env bash
# Tests for ux-review-args.sh (optivem/claude-skills#1012) and the skill's frontmatter. No network.
# Run: bash scripts/tests/ux-review-args.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n%s\n' "$1" "${out:-}"; fi; }
run() { out="$(bash "$scripts/ux-review-args.sh" "$@" 2>&1)"; rc=$?; }
gives() { local want="$1"; shift; run "$@"; ok "$*: $want" "$([ "$rc" -eq 0 ] && [ "$(tr '\n' '|' <<<"$out")" = "$want" ]; echo $?)"; }
refuses() { local say="$1"; shift; run "$@"; ok "$*: refused" "$([ "$rc" -eq 2 ] && grep -qF -- "$say" <<<"$out"; echo $?)"; }

gives 'repo .|reviews look reuse|'
gives 'repo o/r|reviews look|' --repo o/r --look
gives 'repo .|reviews reuse|' --reuse
refuses '--workspace is not supported: a UX review covers one repository' --workspace
refuses '--scope is not supported: a UX review covers one repository' --repo o/r --scope
refuses 'one repository only' --repo a --repo b
refuses 'one repository only' --repo a,b
refuses '--repo needs a repository' --repo
refuses '--repo needs a repository' --repo --look
refuses 'leave both out' --look --reuse
refuses "unknown argument 'o/r#1'" 'o/r#1'

f="$scripts/../skills/issues/ux-review/SKILL.md"
out="$(sed -n '1,6p' "$f")"
ok "skill is started by the user only" "$(grep -q '^disable-model-invocation: true' <<<"$out"; echo $?)"
for p in look.md reuse.md; do ok "the skill names $p, which exists" "$([ -f "$(dirname "$f")/$p" ] && grep -qF "($p)" "$f"; echo $?)"; done

echo "ux-review-args: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
