#!/usr/bin/env bash
# Tests for scripts/guard-shell.sh: feeds hook JSON ({"tool_input":{"command":...}}) for each case and
# checks allow (exit 0) or block (exit 2). Run: bash scripts/tests/guard-shell.test.sh
set -uo pipefail
hook="$(cd "$(dirname "$0")/.." && pwd)/guard-shell.sh"
nl=$'\n'
pass=0; fail=0

expect() {  # $1 allow|block, $2 command
  local got rc
  jq -n --arg c "$2" '{tool_name:"Bash",tool_input:{command:$c}}' | bash "$hook" 2>/dev/null
  rc=$?
  case "$rc" in 0) got=allow ;; 2) got=block ;; *) got="exit $rc" ;; esac
  if [ "$got" = "$1" ]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1)); printf 'FAIL: expected %s, got %s: %s\n' "$1" "$got" "$2"
  fi
}

# Blocked: git in command position.
expect block 'git commit -m x'
expect block 'cd x && git push'
expect block 'git pull'
expect block 'git -C repo commit -qm msg'
expect block 'git "commit" -m x'
expect block "echo hi${nl}git push origin main"
expect block "bash -c 'git commit -m x'"
expect block 'sh -c "cd x; git push"'
expect block "bash -lc 'echo a && git pull'"
expect block 'echo $(git commit -m x)'
expect block 'echo "$(git push)"'
expect block 'echo `git pull`'
expect block 'echo "`git commit -m x`"'
expect block "eval 'git push'"
expect block "bash <<'EOF'${nl}git commit -m x${nl}EOF"
expect block "cat <<EOF | bash${nl}git push${nl}EOF"
expect block "cat > f <<'EOF'${nl}data${nl}EOF${nl}git push"
expect block "# note${nl}git push"
expect block "echo a # note${nl}git commit -m x"
expect block 'echo $# && git push'
expect block 'pwsh -Command "git push"'
expect block "powershell -c 'git commit -m x'"
expect block 'pwsh.exe -NoProfile -ExecutionPolicy Bypass -Command "cd x; git pull"'
expect block 'powershell -COMMAND "Set-Location x; git push"'
expect block 'pwsh -Command git push'
expect block 'pwsh -NoProfile -c git -C repo commit -m x'

# Allowed: git words only as data.
expect allow "cat > f <<'EOF'${nl}git commit -qm init${nl}EOF"
expect allow "cat > f <<EOF${nl}cd x && git push${nl}EOF"
expect allow "cat > f <<\"EOF\"${nl}git pull${nl}EOF"
expect allow "cat > f <<-EOF${nl}	git commit -m x${nl}	EOF${nl}echo done"
expect allow 'echo "a; git commit"'
expect allow "echo 'x && git push'"
expect allow "python3 -c 'print(\"git commit -m x\")'"
expect allow 'gh api repos/o/r/issues -f body="run git push later"'
expect allow 'git status && git log --oneline'
expect allow 'grep -n "git commit" scripts/*.sh'
expect allow 'echo hi # git push'
expect allow 'echo hi # do this; git push'
expect allow 'ls # then: cd x && git push'
expect allow 'echo a  # (git commit) `git pull` $(git push)'
expect allow "# git commit -m x${nl}echo done"
expect allow 'pwsh -Command "Write-Output done"'
expect allow "pwsh -c 'echo \"git push\"'"
expect allow 'pwsh -File build.ps1'

# OPTIVEM_ALLOW_RAW_GIT=1 keeps working.
expect allow 'OPTIVEM_ALLOW_RAW_GIT=1 git -C repo add -- f && git -C repo commit -m x && git -C repo push'
expect allow '$env:OPTIVEM_ALLOW_RAW_GIT=1; git push'

# gh api /contents/ stays blocked, quoted or not, with or without the override.
expect block 'gh api repos/o/r/contents/README.md'
expect block 'gh api "repos/o/r/contents/README.md"'
expect block 'OPTIVEM_ALLOW_RAW_GIT=1 gh api repos/o/r/contents/x'
expect allow 'gh api repos/o/r/issues/1'
expect block 'gh api "repos/$R/contents/x"'
expect block "gh api 'repos/o/r/contents/x?ref=main'"
expect block "bash <<'EOF'${nl}gh api repos/o/r/contents/x${nl}EOF"
expect block "cat <<EOF | sh${nl}gh api repos/o/r/contents/x${nl}EOF"
expect block "python3 - <<'PY'${nl}print(1)${nl}PY${nl}gh api repos/o/r/contents/x"

# Creating an issue in the improvementRepo (default optivem/claude-skills) goes through improve.sh (#159).
expect block 'gh api repos/optivem/claude-skills/issues -f title=x -F body=@b.md'
expect block 'gh api -X POST repos/optivem/claude-skills/issues -f title=x'
expect block 'gh api --method POST "/repos/Optivem/Claude-Skills/issues" --input b.json'
expect block "cd x && gh api repos/optivem/claude-skills/issues -f title='a b'"
expect allow 'gh api repos/optivem/claude-skills/issues --jq ".[].title"'
expect allow 'gh api -X GET search/issues -f q=repo:optivem/claude-skills'
expect allow 'gh api repos/optivem/claude-skills/issues/12/comments -f body=x'
expect allow 'gh api -X PATCH repos/optivem/claude-skills/issues/12 -f state=closed'
expect allow 'gh api repos/o/r/issues -f title=x'
expect allow 'bash scripts/improve.sh file --type Bug "x: y" b.md'

# Heredoc bodies fed to a non-shell interpreter or a file are data for both rules.
expect allow "python3 - <<'PY'${nl}print('gh api repos/o/r/contents/x')${nl}PY"
expect allow "python3 - <<'PY'${nl}import subprocess${nl}subprocess.run(['gh', 'api', 'repos/o/r/contents/x'])${nl}PY"
expect allow "python3 - <<'PY'${nl}import subprocess${nl}subprocess.run(['git', 'commit', '-m', 'x'])${nl}os.system(\"git push\")${nl}PY"
expect allow "cd x && python3 - <<'PY' 2>&1 | tail -5${nl}s = \"don't (git commit); gh api repos/o/r/contents/x\"${nl}PY"
expect allow "node <<'JS'${nl}console.log('a'); git push; gh api repos/o/r/contents/x${nl}JS"
expect allow "cat > notes.md <<'EOF'${nl}Run git commit, then gh api repos/o/r/contents/x${nl}EOF"
expect allow "python3 - <<'PY' # git push${nl}x = 1${nl}PY"
expect allow "cat > a <<'A'; cat > b <<'B'${nl}git push${nl}A${nl}git pull${nl}B${nl}echo ok"
expect block "cat > a <<'A'; cat > b <<'B'${nl}git push${nl}A${nl}git pull${nl}B${nl}git commit -m x"
expect block "cat > a <<'A'${nl}A${nl}git push"

echo "guard-shell: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
