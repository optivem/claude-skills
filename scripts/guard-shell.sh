#!/usr/bin/env bash
# PreToolUse hook for the Bash and PowerShell tools. Reads the hook JSON on stdin and blocks (exit 2,
# reason on stderr) when the command line runs:
#   - raw `git commit` / `git push` / `git pull`  -> use /optivem:commit or /optivem:commit --sync
#   - `gh api` on a `/contents/` path             -> clone the repo locally instead
# A command line that starts with OPTIVEM_ALLOW_RAW_GIT=1 (bash) or $env:OPTIVEM_ALLOW_RAW_GIT=1
# (PowerShell) is allowed raw git for the whole line. The gh api rule has no override.
set -euo pipefail
set -f  # no globbing while splitting words

cmd="$(jq -r '.tool_input.command // empty' | tr -d '\r')"
[ -n "$cmd" ] || exit 0

allow_git=0
if printf '%s' "$cmd" | head -n 1 | grep -Eq '^[[:space:]]*(\$env:)?OPTIVEM_ALLOW_RAW_GIT=["'"'"']?1'; then
  allow_git=1
fi

block() { echo "optivem: $1" >&2; exit 2; }

# Split into simple commands on ; & | ( ) { } ` and newlines, then inspect each one's words.
while IFS= read -r seg; do
  read -r -a w <<<"$seg" || true
  i=0; n=${#w[@]}
  # Skip env assignments, the PowerShell call operator and command wrappers.
  while [ "$i" -lt "$n" ]; do
    case "${w[$i]}" in
      *=*|'$env:'*|env|command|exec|time|nohup|sudo) i=$((i + 1)) ;;
      *) break ;;
    esac
  done
  [ "$i" -lt "$n" ] || continue
  prog="${w[$i]//[\"\']/}"; prog="${prog##*[/\]}"; prog="${prog%.exe}"
  case "$prog" in
    git)
      [ "$allow_git" -eq 1 ] && continue
      i=$((i + 1))
      # Skip git's global options (and the argument of those that take one).
      while [ "$i" -lt "$n" ]; do
        case "${w[$i]}" in
          -C|-c|--git-dir|--work-tree|--namespace|--exec-path|--super-prefix|--config-env) i=$((i + 2)) ;;
          -*) i=$((i + 1)) ;;
          *) break ;;
        esac
      done
      [ "$i" -lt "$n" ] || continue
      case "${w[$i]}" in
        commit|push|pull)
          block "raw \`git ${w[$i]}\` is blocked. Use /optivem:commit (commit + pull + push) or /optivem:commit --sync (pull + push). Only if the user explicitly asked for this single git operation, prefix the command line with OPTIVEM_ALLOW_RAW_GIT=1." ;;
      esac
      ;;
    gh)
      [ "${w[$((i + 1))]:-}" = api ] || continue
      for ((j = i + 2; j < n; j++)); do
        if printf '%s' "${w[$j]}" | grep -Eq '/contents([/?"'"'"']|$)'; then
          block "\`gh api\` on a /contents/ path is blocked. Clone the repo locally (gh repo clone into a temp dir, with the user's permission), read the files there, then delete the clone."
        fi
      done
      ;;
  esac
done < <(printf '%s\n' "$cmd" | sed -E 's/[;&|(){}`]/\n/g')
exit 0
