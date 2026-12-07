#!/usr/bin/env bash
# List the git repos in the workspace: the `workspaceRoot` setting, or (when null) the parent folder of the current repo.
# Usage: workspace.sh [--root] [--code-workspace] [repo-dir]
#   (default)  one line per direct subfolder that is a git repo: <owner/repo> <path>
#              (<owner/repo> is from the origin remote on github.com, or - when there is none)
#   --root     print only the workspace root
#   --code-workspace  list only the git repos named in the workspace root's *.code-workspace `folders[].path`
#              (relative paths resolve against the root; with no such file, all git subfolders, with a note on stderr)
#   --missing  print only the folders named in that file that are not git clones, one path per line
#   --repo <x>  (repeatable) list only the named repos, in the order of the listing: <x> is <owner/repo>, a bare repo name or a path;
#              one that matches no repo fails with exit 1 (a several-repo run: `--repo a --repo b`)
# repo-dir picks the repo whose settings are used (default: the current directory).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { echo "Usage: workspace.sh [--root] [--code-workspace | --missing] [--repo <x>]... [repo-dir]" >&2; exit 2; }
die() { echo "optivem: $*" >&2; exit 1; }

root_only=false cw=false missing=false want=()
while [ $# -gt 0 ]; do
  case "$1" in
    --root) root_only=true; shift ;;
    --code-workspace) cw=true; shift ;;
    --missing) cw=true; missing=true; shift ;;
    --repo) [ -n "${2:-}" ] || usage; want+=("$2"); shift 2 ;;
    *) break ;;
  esac
done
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
seen=()
check_want() {
  local w
  for w in ${want[@]+"${want[@]}"}; do
    case " ${seen[*]:-} " in *" ${w%/} "*) ;; *) die "no repo '$w' in $root; list the names with workspace.sh" ;; esac
  done
}
emit() {
  local d="$1" url name w hit=false
  url="$(git -C "$d" remote get-url origin 2>/dev/null || true)"
  name="$(sed -nE 's#^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)([^/]+/[^/]+)$#\2#p' <<<"${url%.git}")"
  if [ "${#want[@]}" -gt 0 ]; then
    for w in ${want[@]+"${want[@]}"}; do
      w="${w%/}"
      if [ "$w" = "$name" ] || [ "$w" = "${name#*/}" ] || [ "$w" = "${d##*/}" ] || [ "$w" = "${d%/}" ]; then hit=true; seen+=("$w"); fi
    done
    $hit || return 0
  fi
  echo "${name:--} $d"
}

if $cw; then
  shopt -s nullglob
  files=("$root"/*.code-workspace)
  shopt -u nullglob
  if [ "${#files[@]}" -gt 1 ]; then
    die "more than one .code-workspace file in $root (${files[*]##*/}); keep one, or move the others out of the workspace root"
  fi
  if [ "${#files[@]}" -eq 1 ]; then
    # .code-workspace is JSON with comments and trailing commas: strip both before jq.
    paths="$(sed -E 's#^[[:space:]]*//.*$##; s#[[:space:]]//.*$##' "${files[0]}" | sed -z -E 's#,([[:space:]]*[]}])#\1#g' | jq -r '.folders[]?.path // empty' | tr -d '\r')" \
      || die "cannot parse ${files[0]}; remove unusual comments or trailing commas from it, or run without --code-workspace"
    while IFS= read -r p; do
      [ -n "$p" ] || continue
      case "$p" in /*|[A-Za-z]:*) ;; *) p="$root/$p" ;; esac
      d="$(cd "$p" 2>/dev/null && { pwd -W 2>/dev/null || pwd; })" && [ -e "$d/.git" ] \
        || { if $missing; then echo "$p"; fi; continue; }
      $missing || emit "$d"
    done <<<"$paths"
    check_want; exit 0
  fi
  $missing && { check_want; exit 0; }
  echo "optivem: no .code-workspace file in $root; listing all git subfolders" >&2
fi

for d in "$root"/*/; do
  d="${d%/}"
  [ -e "$d/.git" ] || continue
  emit "$d"
done
check_want
