#!/usr/bin/env bash
# PreToolUse hook for the shell tools (optivem/claude-skills#277). Reads the hook JSON on stdin and blocks
# (exit 2, reason on stderr) branch creation in a repo whose `branchingStrategy` is trunk-based:
#   `git checkout -b/-B`, `git switch -c/-C`, `git branch <name>` (creating; listing, deleting, renaming and
#   `--show-current` pass), and `git push` to a branch other than the default one (tags and deletions pass).
# Other branching strategies pass. The repo is the hook's `cwd`, or the command's `git -C <dir>`. Simple command
# splitting on ; & | and newlines, words taken as typed with quotes dropped; heredoc bodies are data and skipped.
# Setting `allowedBranches` (globs like "rehearsal/*", matched with shell `case` patterns; the same list ruleset.sh writes into
# the ruleset's exclude list) lets creating and pushing a matching branch through (optivem/claude-skills#426). Tests: scripts/tests/guard-branch.test.sh.
set -euo pipefail
set -f
# One jq call reads both fields and passes the input on (optivem/claude-skills#1140); anything unusual takes slow=1.
fields="$(jq -r -Rs 'def nonul: split("\u0000") | join("");  # $(...) drops a NUL; @sh would turn it into the text \0
  nonul as $raw
  | try ($raw | fromjson | [.tool_input.command // "", .cwd // ""]
      | if all(.[]; type == "string") then map(nonul) | "slow=0 cmd=\(.[0] | @sh) cwd=\(.[1] | @sh) input=\($raw | @sh)" else error("not a string") end)
    catch "slow=1 input=\($raw | @sh)"')"
eval "$fields"  # every value is quoted by jq's @sh
if [ "$slow" = 1 ]; then
  cmd="$(jq -r '.tool_input.command // empty' <<<"$input" | tr -d '\r')"
else
  cmd="${cmd//$'\r'/}"
  while [[ "$cmd" == *$'\n' ]]; do cmd="${cmd%$'\n'}"; done
fi
[ -n "$cmd" ] || exit 0
# early exit: begin (scripts/tests/guard-fast.test.sh compares with and without it)
# A block needs the word git and one of the four subcommands. check_seg's words are pieces of the command with its
# quotes removed, so a command without them can't be blocked.
unquoted="${cmd//[\"\']/}"
[[ "$unquoted" == *git* && ( "$unquoted" == *checkout* || "$unquoted" == *switch* || "$unquoted" == *branch* || "$unquoted" == *push* ) ]] || exit 0
# early exit: end
if [ "$slow" = 1 ]; then cwd="$(jq -r '.cwd // empty' <<<"$input" | tr -d '\r')"; else cwd="${cwd//$'\r'/}"; fi
[ -n "$cwd" ] || cwd="$PWD"
here="${BASH_SOURCE[0]}"; case "$here" in */*) here="${here%/*}" ;; *) here=. ;; esac
here="$(cd "$here" && pwd)"

block() { printf '%s' "$input" | bash "$here/session-log.sh" --refused >/dev/null 2>&1 || true; echo "optivem: $1 The branching strategy is trunk-based (setting branchingStrategy): all work goes on the default branch ($2), so no other branch is created or pushed." >&2; exit 2; }

is_allowed() {  # $1 a branch name: does it match an allowedBranches pattern (set by check_seg)?
  local p
  [ -n "${1:-}" ] || return 1
  for p in ${pats[@]+"${pats[@]}"}; do [ -n "$p" ] || continue; case "$1" in $p) return 0 ;; esac; done
  return 1
}

check_seg() {
  local -a w args=() pos=() pats=()
  local j i n dir="$cwd" sub a top strategy main cur dest
  read -r -a w <<<"${1//[\"\']/}" || true
  n=${#w[@]}; i=0
  while [ "$i" -lt "$n" ] && [ "${w[$i]}" != git ] && [ "${w[$i]}" != git.exe ] && [[ "${w[$i]}" != */git ]]; do
    case "${w[$i]}" in *=*|env|command|exec|time|nohup|sudo|'$env:'*|'&') i=$((i + 1)) ;; *) return 0 ;; esac
  done
  [ "$i" -lt "$n" ] || return 0
  i=$((i + 1))
  while [ "$i" -lt "$n" ]; do
    case "${w[$i]}" in
      -C) dir="${w[$((i + 1))]:-.}"; [ "${dir#/}" != "$dir" ] || [[ "$dir" =~ ^[A-Za-z]: ]] || dir="$cwd/$dir"; i=$((i + 2)) ;;
      -c|--git-dir|--work-tree|--namespace|--exec-path|--super-prefix|--config-env) i=$((i + 2)) ;;
      -*) i=$((i + 1)) ;;
      *) break ;;
    esac
  done
  [ "$i" -lt "$n" ] || return 0
  sub="${w[$i]}"; args=("${w[@]:$((i + 1))}")
  case "$sub" in checkout|switch|branch|push) ;; *) return 0 ;; esac
  top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || return 0
  strategy="$(bash "$here/config.sh" --get branchingStrategy "$top" 2>/dev/null | tr -d '\r' || true)"
  [ "${strategy:-trunk-based}" = trunk-based ] || return 0
  main="$(git -C "$top" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || true)"; main="${main#origin/}"
  [ -n "$main" ] || { git -C "$top" rev-parse -q --verify refs/remotes/origin/master >/dev/null 2>&1 \
    && ! git -C "$top" rev-parse -q --verify refs/remotes/origin/main >/dev/null 2>&1 && main=master || main=main; }
  mapfile -t pats < <(bash "$here/config.sh" --get allowedBranches "$top" 2>/dev/null | tr -d '\r' | jq -r '.[]? // empty' 2>/dev/null | tr -d '\r' || true)
  case "$sub" in
    checkout) for ((j = 0; j < ${#args[@]}; j++)); do a="${args[$j]}"
      case "$a" in
        -b|-B) is_allowed "${args[$((j + 1))]:-}" || block "\`git checkout $a ${args[$((j + 1))]:-}\` creates a branch." "$main" ;;
        -b?*|-B?*) is_allowed "${a:2}" || block "\`git checkout $a\` creates a branch." "$main" ;;
      esac; done ;;
    switch)   for ((j = 0; j < ${#args[@]}; j++)); do a="${args[$j]}"
      case "$a" in
        -c|-C|--create|--force-create) is_allowed "${args[$((j + 1))]:-}" || block "\`git switch $a ${args[$((j + 1))]:-}\` creates a branch." "$main" ;;
        --create=*) is_allowed "${a#--create=}" || block "\`git switch $a\` creates a branch." "$main" ;;
        -c?*|-C?*) is_allowed "${a:2}" || block "\`git switch $a\` creates a branch." "$main" ;;
      esac; done ;;
    branch)
      for a in "${args[@]}"; do
        case "$a" in
          -c|-C|--copy) block "\`git branch $a\` creates a branch." "$main" ;;
          -*) [[ "$a" =~ ^(-d|-D|--delete|-m|-M|--move|-l|--list|-a|--all|-r|--remotes|-v|-vv|--verbose|--show-current|--contains|--no-contains|--merged|--no-merged|--points-at|--sort|--format|--column|--no-column|-u|--set-upstream-to|--unset-upstream|--edit-description|-h|--help|-q|--quiet|-i|--ignore-case)([=].*)?$ ]] && return 0 ;;
          *) pos+=("$a") ;;
        esac
      done
      [ "${#pos[@]}" -eq 0 ] || is_allowed "${pos[0]}" || block "\`git branch ${pos[0]}\` creates a branch." "$main" ;;
    push)
      cur="$(git -C "$top" branch --show-current 2>/dev/null || true)"
      for a in "${args[@]}"; do
        case "$a" in
          --delete|-d|--tags|--mirror|--all|--follow-tags) return 0 ;;
          -*) ;;
          *) pos+=("$a") ;;
        esac
      done
      if [ "${#pos[@]}" -le 1 ]; then  # `git push` / `git push <remote>`: the current branch
        [ -z "$cur" ] || [ "$cur" = "$main" ] || is_allowed "$cur" || block "\`git push\` from branch $cur would create or update it on the remote." "$main"
        return 0
      fi
      for a in "${pos[@]:1}"; do
        case "$a" in :*|refs/tags/*) continue ;; esac
        dest="${a#+}"; dest="${dest##*:}"; [ "$dest" != HEAD ] || dest="$cur"
        dest="${dest#refs/heads/}"
        [ -z "$dest" ] || [ "$dest" = "$main" ] || is_allowed "$dest" || block "\`git push\` to branch $dest." "$main"
      done ;;
  esac
}

while IFS= read -r seg; do
  [ -n "${seg//[[:space:]]/}" ] || continue
  check_seg "$seg"
done < <(printf '%s\n' "$cmd" | awk '
  skip != "" { t = $0; if (dash) sub(/^[ \t]+/, "", t); sub(/[ \t\r]+$/, "", t); if (t == skip) skip = ""; next }
  { print
    if (match($0, /(^|[^<])<<-?[ \t]*["\047]?[A-Za-z_][A-Za-z0-9_]*/)) {
      t = substr($0, RSTART, RLENGTH); dash = (t ~ /<<-/); sub(/^[^<]*<<-?[ \t]*["\047]?/, "", t); skip = t } }' | sed -E 's/[;&|(){}`]/\n/g')
exit 0
