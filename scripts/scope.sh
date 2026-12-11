#!/usr/bin/env bash
# Resolve a skill's repo scope from its flags, so the Scope flags order (shared-rules.md) is applied by code, not by reading.
# Usage: scope.sh [-C <dir>] [--workspace] [--repo <x>]... [--missing]
#   First match wins: --repo (repeatable, or a comma list `--repo a,b`): those repos; with --workspace too, --repo wins and one
#   FYI line on stderr says so (optivem/claude-skills#470); --workspace: the .code-workspace folders (workspace.sh --code-workspace);
#   nothing: the repos of the repos file (scope.json) when the workspace has one, in its order; else the current repo.
#   (Issue refs come before all of these; the skill handles them and does not call this script.)
# Prints a first line `scope <repo|workspace|scope.json|current> <count>[ <repos file path>]`, then one `<owner/repo> <path>` line per repo.
#   --missing (scope.json only): then one `missing <owner/repo> <expected path>` line per listed repo with no clone, instead of
#   its stderr warning, so a skill can clone it before Pull first (optivem/claude-skills#709) and report "N of M repos"
#   (optivem/claude-skills#710). A bare name takes its owner from the home repo's origin (the repo holding the repos file);
#   the path is the workspace root plus the name. Without --missing the output is unchanged.
#   The preflight/status flag for the scope: scope.json → --scope, workspace → --workspace, otherwise per clone dir.
# Exit 1: an unknown --repo, a broken repos file, or not in a git repo (workspace.sh's message on stderr).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

dir=. ws=false miss=false repos=()
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || { echo "Usage: scope.sh [-C <dir>] [--workspace] [--repo <x>]... [--missing]" >&2; exit 2; }; dir="$2"; shift 2 ;;
    --workspace) ws=true; shift ;;
    --missing) miss=true; shift ;;
    --repo) [ -n "${2:-}" ] || { echo "Usage: scope.sh [-C <dir>] [--workspace] [--repo <x>]... [--missing]" >&2; exit 2; }; repos+=(--repo "$2"); shift 2 ;;
    *) echo "Usage: scope.sh [-C <dir>] [--workspace] [--repo <x>]... [--missing]" >&2; exit 2 ;;
  esac
done

extra="" missing=""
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
    kind=scope.json; extra=" ${src#* }"; if $miss; then
      # The missing repos become `missing` lines below, so their stderr warnings are dropped; any other message passes on.
      list="$(bash "$here/workspace.sh" --scope "$dir" 2> >(grep -v 'but is not cloned in' >&2))"
      missing="$(bash "$here/workspace.sh" --scope --missing "$dir")"
    else
      list="$(bash "$here/workspace.sh" --scope "$dir")"
    fi
  else
    kind=current
    top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || { echo "optivem: '$dir' is not in a git repo" >&2; exit 1; }
    list="$(bash "$here/workspace.sh" --repo "$top" "$dir")"
  fi
fi
n="$(grep -c . <<<"$list" || true)"
echo "scope $kind $n$extra"
[ -z "$list" ] || printf '%s\n' "$list"
[ -n "$missing" ] || exit 0
root="$(bash "$here/workspace.sh" --root "$dir")"
home="$(dirname "${extra# }")"
url="$(git -C "$home" remote get-url origin 2>/dev/null || true)"
owner="$(sed -E 's#^.*github\.com[:/]+##; s#\.git$##; s#/.*$##' <<<"$url")"
while IFS= read -r m; do
  m="${m%$'\r'}"; [ -n "$m" ] || continue
  case "$m" in */*) slug="$m" ;; *) slug="${owner:+$owner/}$m" ;; esac
  echo "missing $slug $root/${m##*/}"
done <<<"$missing"
