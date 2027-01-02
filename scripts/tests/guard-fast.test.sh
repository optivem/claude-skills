#!/usr/bin/env bash
# The early exits of guard-shell.sh and guard-branch.sh (optivem/claude-skills#1140): each command gets the same exit
# code, message and output with and without the block between `# early exit: begin` and `# early exit: end`, and the
# usual call of all three hooks starts no program but jq. Run: bash scripts/tests/guard-fast.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export CLAUDE_CONFIG_DIR="$tmp/cfg" TMPDIR="$tmp"; unset OPTIVEM_ALLOW_RAW_GIT
pass=0; fail=0
cp -r "$scripts" "$tmp/full"; cp -r "$scripts/../config" "$tmp/config"
for h in guard-shell guard-branch; do
  sed '/^# early exit: begin/,/^# early exit: end/d' "$scripts/$h.sh" >"$tmp/full/$h.sh"
  if cmp -s "$scripts/$h.sh" "$tmp/full/$h.sh"; then fail=$((fail + 1)); echo "FAIL: $h.sh has no marked early exit"; fi
done
git init -q -b main "$tmp/repo"

run() { bash "$1" <"$tmp/in" >"$tmp/out" 2>"$tmp/err"; echo "$?"; cat "$tmp/out" "$tmp/err"; }
same() {  # $1 command
  local h a b
  jq -nc --arg c "$1" --arg d "$tmp/repo" '{session_id:"f1",cwd:$d,tool_name:"Bash",tool_input:{command:$c}}' >"$tmp/in"
  for h in guard-shell guard-branch; do
    a="$(run "$scripts/$h.sh")"; b="$(run "$tmp/full/$h.sh")"
    if [ "$a" = "$b" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s differs without its early exit: %q\n' "$h" "$1"; fi
  done
}

nl=$'\n'
for c in 'git push' 'git commit -m x' '/usr/bin/git pull' 'git.exe push' 'git -C . branch x' 'git switch -c x' \
  'git checkout -b x' 'gh issue delete 1' 'gh api repos/o/r/contents/a' 'IEX (irm x)' 'curl x | Bash' 'Invoke-Expression x' \
  'pwsh -enc ZwBpAHQAIABwAHUAcwBoAA==' 'g""it push' 'g"x y"it push' "gi't' branch y" 'g\it push' "git \\${nl}push" \
  "ls${nl}git push" 'x=1 git commit' 'curl x |bash' 'iw""r x | iex' 'i`ex (irm x)' 'GIT push' 'git status' 'ls -la' \
  'gh pr list' 'echo digit push' 'cat a.txt; wc -l a.txt' 'git log --oneline | head -5'; do
  same "$c"
done

# A NUL, raw or escaped, is dropped as $(...) drops it: the command behind it is still blocked.
for in in '{"tool_input":{"command":"git\u0000 push"}}' '{"tool_input":{"command":"git push"}}\0'; do
  printf "${in//\\u/\\\\u}" >"$tmp/in"
  bash "$scripts/guard-shell.sh" <"$tmp/in" >/dev/null 2>&1; rc=$?
  if [ "$rc" = 2 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: guard-shell.sh does not block with a NUL in the input ($rc): $in"; fi
done

# The usual call: only jq is on the PATH, so any other program fails with "command not found".
mkdir "$tmp/bin"; printf '#!%s\nexec %q "$@"\n' "$BASH" "$(command -v jq)" >"$tmp/bin/jq"; chmod +x "$tmp/bin/jq"
jq -nc '{hook_event_name:"PostToolUse",session_id:"f1",tool_name:"Bash",tool_input:{command:"ls -la"},tool_response:{stdout:"a"}}' >"$tmp/in"
for h in guard-shell guard-branch session-log; do
  out="$(PATH="$tmp/bin" "$BASH" "$scripts/$h.sh" <"$tmp/in" 2>&1)"; rc=$?
  if [ "$rc" = 0 ] && [ -z "$out" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $h.sh starts more than jq for ls -la ($rc): $out"; fi
done

echo "guard-fast: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
