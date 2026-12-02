#!/usr/bin/env bash
# List the git repos in the workspace: the `workspaceRoot` setting, or (when null) the parent folder of the current repo.
# Usage: workspace.sh [--root] [repo-dir]
#   (default)  one line per direct subfolder that is a git repo: <owner/repo> <path>
#              (<owner/repo> is from the origin remote on github.com, or - when there is none)
#   --root     print only the workspace root
# repo-dir picks the repo whose settings are used (default: the current directory).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { echo "Usage: workspace.sh [--root] [repo-dir]" >&2; exit 2; }
die() { echo "optivem: $*" >&2; exit 1; }

root_only=false
if [ "${1:-}" = --root ]; then root_only=true; shift; fi
case "${1:-}" in -*) usage ;; esac
[ $# -le 1 ] || usage
dir="${1:-.}"

root="$(bash "$here/config.sh" "$dir" | jq -r '.workspaceRoot // empty' | tr -d '\r')"
if [ -n "$root" ]; then
  case "$root" in "~"|"~/"*) root="$HOME${root#\~}" ;; esac
  [ -d "$root" ] || die "workspaceRoot '$root' is not a folder; fix workspaceRoot in ~/.claude/optivem.json (/optivem:setup)"
else
  top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" \
    || die "'$dir' is not in a git repo and workspaceRoot is null; run it inside a repo, or set workspaceRoot in ~/.claude/optivem.json (/optivem:setup)"
  root="$(dirname "$top")"
fi
# Windows (Git Bash): print C:/... paths, which the file tools accept.
root="$(cd "$root" && { pwd -W 2>/dev/null || pwd; })"

if $root_only; then echo "$root"; exit 0; fi
for d in "$root"/*/; do
  d="${d%/}"
  [ -e "$d/.git" ] || continue
  url="$(git -C "$d" remote get-url origin 2>/dev/null || true)"
  name="$(sed -nE 's#^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)([^/]+/[^/]+)$#\2#p' <<<"${url%.git}")"
  echo "${name:--} $d"
done
