#!/usr/bin/env bash
# Tests for scripts/guard-branch.sh: feeds hook JSON ({"tool_input":{"command":...},"cwd":...}) per case and checks allow
# (exit 0) or block (exit 2, naming branchingStrategy). Run: bash scripts/tests/guard-branch.test.sh
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
hook="$root/scripts/guard-branch.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; mkdir -p "$HOME"
unset CLAUDE_CONFIG_DIR
pass=0; fail=0
repo="$tmp/repo"; git init -q -b main "$repo"
pr="$tmp/pr"; git init -q -b main "$pr"; mkdir -p "$pr/.claude"; printf '{"branchingStrategy":"scaled-trunk-based"}\n' > "$pr/.claude/optivem.json"

expect() {  # $1 allow|block, $2 command, $3 cwd (default: the trunk-based repo)
  local got rc err
  err="$(jq -n --arg c "$2" --arg d "${3:-$repo}" '{tool_name:"Bash",tool_input:{command:$c},cwd:$d}' | bash "$hook" 2>&1 >/dev/null)"
  rc=$?
  case "$rc" in 0) got=allow ;; 2) got=block ;; *) got="exit $rc" ;; esac
  if [ "$got" = block ] && ! grep -q 'branchingStrategy' <<<"$err"; then got="block without the setting named"; fi
  if [ "$got" = "$1" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: expected %s, got %s: %s (%s)\n' "$1" "$got" "$2" "${3:-trunk}"; fi
}

# Trunk-based: creating a branch is blocked.
expect block 'git checkout -b feature/x'
expect block 'git checkout -B feature/x origin/main'
expect block 'git switch -c feature/x'
expect block 'git switch --create feature/x'
expect block 'git branch feature/x'
expect block 'git branch feature/x main'
expect block 'cd x && git switch -c y'
expect block 'git -C . checkout -b y'
expect block 'git push origin feature/x'
expect block 'git push -u origin feature/x'
expect block 'git push origin HEAD:feature/x'
expect block 'git push origin main:other'
expect block 'git push origin +feature/x'

# Trunk-based: reading, switching, deleting and pushing the default branch pass.
expect allow 'git branch'
expect allow 'git branch -a'
expect allow 'git branch -r'
expect allow 'git branch -vv'
expect allow 'git branch --show-current'
expect allow 'git branch --list "feature/*"'
expect allow 'git branch -d old'
expect allow 'git branch -D old'
expect allow 'git branch --merged main'
expect allow 'git switch main'
expect allow 'git checkout main'
expect allow 'git checkout -- file.txt'
expect allow 'git push origin main'
expect allow 'git push origin HEAD:main'
expect allow 'git push'
expect allow 'git push origin --delete stray'
expect allow 'git push origin :stray'
expect allow 'git push --tags'
expect allow 'git push origin refs/tags/v1'
expect allow 'git status'
expect allow 'git log --oneline'
expect allow 'echo git checkout -b x'
expect allow 'ls'

# Pushing from a non-default branch (no refspec) is blocked; HEAD resolves to it.
git -C "$repo" symbolic-ref HEAD refs/heads/session-x
expect block 'git push'
expect block 'git push origin'
expect block 'git push origin HEAD'
git -C "$repo" symbolic-ref HEAD refs/heads/main

# Other branching strategies: everything passes.
expect allow 'git checkout -b feature/x' "$pr"
expect allow 'git switch -c feature/x' "$pr"
expect allow 'git branch feature/x' "$pr"
expect allow 'git push origin feature/x' "$pr"
expect allow 'git -C "'"$pr"'" switch -c y'
# A directory that is no repo passes.
expect allow 'git switch -c y' "$tmp"

# allowedBranches (optivem/claude-skills#426): a matching name passes, a non-matching one still blocks.
ab="$tmp/ab"; git init -q -b main "$ab"; mkdir -p "$ab/.claude"; printf '{"allowedBranches":["rehearsal/*","demo-?"]}\n' > "$ab/.claude/optivem.json"
expect allow 'git checkout -b rehearsal/2026-12' "$ab"
expect allow 'git switch -c rehearsal/x' "$ab"
expect allow 'git switch --create=rehearsal/x' "$ab"
expect allow 'git branch rehearsal/x' "$ab"
expect allow 'git push -u origin rehearsal/x' "$ab"
expect allow 'git push origin HEAD:rehearsal/x' "$ab"
expect allow 'git checkout -b demo-1' "$ab"
expect block 'git checkout -b feature/x' "$ab"
expect block 'git switch -c rehearsals/x' "$ab"
expect block 'git branch other' "$ab"
expect block 'git push origin feature/x' "$ab"
expect block 'git checkout -b feature/x && git checkout -b rehearsal/y' "$ab"
expect block 'git checkout -b rehearsal/x' "$repo"

# Heredoc bodies are data: a body that only mentions the command passes; the command line itself is still checked.
expect allow "$(printf 'cat > f.md <<'"'"'EOF'"'"'\ngit checkout -b feature/x\ngit push origin feature/x\nEOF')"
expect allow "$(printf 'cat <<-EOF\n\tgit switch -c y\n\tEOF')"
expect block "$(printf 'cat > f <<EOF\nhi\nEOF\ngit switch -c y')"
expect block "$(printf 'git checkout -b y <<<x')"

# hooks.json routes the shell tools to the guard.
m="$(jq -r '.hooks.PreToolUse[] | select(any(.hooks[]; .command | contains("guard-branch.sh"))) | .matcher' "$root/hooks/hooks.json")"
if printf 'Bash' | grep -Eq "^(${m})\$" && printf 'PowerShell' | grep -Eq "^(${m})\$"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: hooks.json matcher '$m' misses Bash or PowerShell"; fi

# A block is appended to the session log as a refused line (optivem/claude-skills#653).
jq -n --arg d "$repo" '{hook_event_name:"PreToolUse",session_id:"s653",tool_name:"Bash",tool_input:{command:"git checkout -b x"},cwd:$d}' | bash "$hook" >/dev/null 2>&1
if jq -e 'select(.kind == "refused" and .session == "s653")' "$HOME/.claude/optivem-session.log" >/dev/null 2>&1; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: guard-branch block not logged as refused"; fi

echo "guard-branch: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
