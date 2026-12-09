#!/usr/bin/env bash
# Resolve a skill's repo scope from its flags, so the Scope flags order (shared-rules.md) is applied by code, not by reading.
# Usage: scope.sh [-C <dir>] [--workspace] [--repo <x>]...
#   First match wins: --repo (repeatable, or a comma list `--repo a,b`): those repos; with --workspace too, --repo wins and one
#   FYI line on stderr says so (optivem/claude-skills#470); --workspace: the .code-workspace folders (workspace.sh --code-workspace);
#   nothing: the repos of the repos file (scope.json) when the workspace has one, in its order; else the current repo.
#   (Issue refs come before all of these; the skill handles them and does not call this script.)
# Prints a first line `scope <repo|workspace|scope.json|current> <count>[ <repos file path>]`, then one `<owner/repo> <path>` line per repo.
#   The preflight/status flag for the scope: scope.json → --scope, workspace → --workspace, otherwise per clone dir.
# Exit 1: an unknown --repo, a broken repos file, or not in a git repo (workspace.sh's message on stderr).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

dir=. ws=false repos=()
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || { echo "Usage: scope.sh [-C <dir>] [--workspace] [--repo <x>]..." >&2; exit 2; }; dir="$2"; shift 2 ;;
    --workspace) ws=true; shift ;;
    --repo) [ -n "${2:-}" ] || { echo "Usage: scope.sh [-C <dir>] [--workspace] [--repo <x>]..." >&2; exit 2; }; repos+=(--repo "$2"); shift 2 ;;
    *) echo "Usage: scope.sh [-C <dir>] [--workspace] [--repo <x>]..." >&2; exit 2 ;;
  esac
done

extra=""
if [ "${#repos[@]}" -gt 0 ] && $ws; then
  echo "optivem: FYI: --repo and --workspace both given; the --repo list wins" >&2
fi
if [ "${#repos[@]}" -gt 0 ]; then
  kind=repo; list="$(bash "$here/workspace.sh" "${repos[@]}" "$dir")"
elif $ws; then
  kind=workspace; list="$(bash "$here/workspace.sh" --code-workspace "$dir")"
else
  src="$(bash "$here/workspace.sh" --source "$dir")"
  if [ -n "$src" ]; then
    kind=scope.json; extra=" ${src#* }"; list="$(bash "$here/workspace.sh" --scope "$dir")"
  else
    kind=current
    top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || { echo "optivem: '$dir' is not in a git repo" >&2; exit 1; }
    list="$(bash "$here/workspace.sh" --repo "$top" "$dir")"
  fi
fi
n="$(grep -c . <<<"$list" || true)"
echo "scope $kind $n$extra"
[ -z "$list" ] || printf '%s\n' "$list"
