#!/usr/bin/env bash
# Resolve a skill's repo scope from its flags, so the Scope flags order (shared-rules.md) is applied by code, not by reading.
# Usage: scope.sh [-C <dir>] [--workspace] [--scope] [--repo <x>]... [--missing]
#   First match wins: --repo (repeatable, or a comma list `--repo a,b`): those repos; with --workspace too, --repo wins and one
#   FYI line on stderr says so (optivem/claude-skills#470); --workspace: the .code-workspace folders (workspace.sh --code-workspace);
#   --scope: the repos of the repos file (scope.json), in its order (else the current repo when the workspace has none); when the
#   current repo is not listed in it, one FYI line on stderr names it as not in scope (optivem/claude-skills#810);
#   nothing: the repos file's repos when the current clone has its own repos file (scope.json) at its root, as --scope;
#   else the current repo only: a repos file found only in another repo (e.g. home's) is not used (optivem/claude-skills#833,
#   keeping #810's case: a plain run in a repo without its own file never sweeps another repo's list).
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

dir=. ws=false sc=false miss=false repos=()
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || { echo "Usage: scope.sh [-C <dir>] [--workspace] [--scope] [--repo <x>]... [--missing]" >&2; exit 2; }; dir="$2"; shift 2 ;;
    --workspace) ws=true; shift ;;
    --scope) sc=true; shift ;;
    --missing) miss=true; shift ;;
    --repo) [ -n "${2:-}" ] || { echo "Usage: scope.sh [-C <dir>] [--workspace] [--scope] [--repo <x>]... [--missing]" >&2; exit 2; }; repos+=(--repo "$2"); shift 2 ;;
    *) echo "Usage: scope.sh [-C <dir>] [--workspace] [--scope] [--repo <x>]... [--missing]" >&2; exit 2 ;;
  esac
done

extra="" missing=""
# No scope flag: the current clone's own repos file, if any, gives the scope (optivem/claude-skills#833).
if [ "${#repos[@]}" -eq 0 ] && ! $ws && ! $sc; then
  own="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || { echo "optivem: '$dir' is not in a git repo" >&2; exit 1; }
  [ -f "$own/${OPTIVEM_REPOS_FILE:-scope.json}" ] && sc=true
fi
if [ "${#repos[@]}" -gt 0 ] && $ws; then
  echo "optivem: FYI: --repo and --workspace both given; the --repo list wins" >&2
fi
if [ "${#repos[@]}" -gt 0 ]; then
  kind=repo; list="$(bash "$here/workspace.sh" "${repos[@]}" "$dir")"
elif $ws; then
  kind=workspace; list="$(bash "$here/workspace.sh" --code-workspace "$dir")"
elif $sc; then
  # One workspace.sh call for the source and the list (optivem/claude-skills#775).
  auto="$(bash "$here/workspace.sh" --auto $([ "$miss" = true ] && echo --with-missing) "$dir")"
  src="$(head -1 <<<"$auto")"
  if [ -n "$src" ]; then
    kind=scope.json; extra=" ${src#* }"
    list="$(tail -n +2 <<<"$auto" | grep -v '^missing ' || true)"
    $miss && missing="$(tail -n +2 <<<"$auto" | sed -n 's/^missing //p')"
  else
    kind=current
    top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || { echo "optivem: '$dir' is not in a git repo" >&2; exit 1; }
    list="$(bash "$here/workspace.sh" --repo "$top" "$dir")"
  fi
  if [ "$kind" = scope.json ]; then
    cur="$(git -C "$dir" remote get-url origin 2>/dev/null | tr -d '\r' | sed -E 's#^.*github\.com[:/]+##; s#\.git$##' || true)"
    if [ -n "$cur" ] && ! awk '{print $1}' <<<"$(tr -d '\r' <<<"$list")" | grep -qxF "$cur"; then
      echo "optivem: FYI: the current repo $cur is not in scope.json; --scope does not cover it" >&2
    fi
  fi
else
  kind=current
  top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || { echo "optivem: '$dir' is not in a git repo" >&2; exit 1; }
  list="$(bash "$here/workspace.sh" --repo "$top" "$dir")"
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
