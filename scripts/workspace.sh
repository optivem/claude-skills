#!/usr/bin/env bash
# List the git repos in the workspace: the `workspaceRoot` setting, or (when null) the parent folder of the current repo.
# Usage: workspace.sh [--root] [--code-workspace | --scope] [repo-dir]
#   (default)  one line per direct subfolder that is a git repo: <owner/repo> <path>
#              (<owner/repo> is from the origin remote on github.com; a listed repo with no origin, or an origin that is
#              not a GitHub URL, fails with exit 1 naming the folder and the fix, optivem/claude-skills#659)
#   --root     print only the workspace root
#   --code-workspace  list only the git repos named in the workspace root's *.code-workspace `folders[].path`
#              (relative paths resolve against the root; with no such file, all git subfolders, with a note on stderr)
#   --missing  print only the folders named in that file that are not git clones, one path per line
#   --scope    list the repos of the repos file (`{"repos": [<names>]}` in one direct git subfolder of the root, the home repo;
#              REPOS_FILE below names it) in file order, <owner/repo> <path>; a listed repo with no clone is noted on stderr;
#              fails (exit 1) when there is no repos file or there are two. With --missing: print the names with no clone
#   --source   print `<repos file name> <path>` when the workspace has a repos file (the default scope's list), else nothing
#   --generate-code-workspace  print a .code-workspace JSON generated from the repos file (fails when there is none)
#   --repo <x>  (repeatable) list only the named repos, in the order of the listing: <x> is <owner/repo>, a bare repo name or a path,
#              or a comma-separated list of them; one that matches no repo fails with exit 1 (a several-repo run: `--repo a,b`,
#              the same as `--repo a --repo b`, optivem/claude-skills#470)
# repo-dir picks the repo whose settings are used (default: the current directory).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The one place that names the repos file (tests override it).
REPOS_FILE="${OPTIVEM_REPOS_FILE:-scope.json}"

usage() { echo "Usage: workspace.sh [--root] [--code-workspace | --missing | --source | --scope | --generate-code-workspace] [--repo <x>]... [repo-dir]" >&2; exit 2; }
die() { echo "optivem: $*" >&2; exit 1; }

root_only=false cw=false missing=false source=false scope=false gen=false auto=false withmiss=false want=()
while [ $# -gt 0 ]; do
  case "$1" in
    --source) source=true; shift ;;
    --scope) scope=true; shift ;;
    --auto) scope=true; auto=true; shift ;;
    --with-missing) withmiss=true; shift ;;
    --generate-code-workspace) gen=true; shift ;;
    --root) root_only=true; shift ;;
    --code-workspace) cw=true; shift ;;
    --missing) cw=true; missing=true; shift ;;
    --repo) [ -n "${2:-}" ] || usage
      IFS=, read -ra parts <<<"$2"
      for p in ${parts[@]+"${parts[@]}"}; do [ -z "$p" ] || want+=("$p"); done
      shift 2 ;;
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
# Git Bash can report the same folder in its short 8.3 form (C:/Users/NAME_~1/...) or its long one: compare long forms only.
longpath() { if command -v cygpath >/dev/null 2>&1; then cygpath -m -l "$1" 2>/dev/null || printf '%s\n' "$1"; else printf '%s\n' "$1"; fi; }
root="$(longpath "$root")"

if $root_only; then echo "$root"; exit 0; fi

# The repos file `{"repos": [<names>]}` sits in a direct git subfolder of the root (the home repo); exactly one may exist.
wj=""
wjs=()
for d in "$root"/*/; do
  d="${d%/}"
  [ -e "$d/.git" ] && [ -f "$d/$REPOS_FILE" ] || continue
  jq -e '(.repos | type) == "array"' "$d/$REPOS_FILE" >/dev/null 2>&1 || continue
  wjs+=("$d/$REPOS_FILE")
done
if [ "${#wjs[@]}" -gt 1 ]; then
  die "more than one $REPOS_FILE in $root (${wjs[*]}); keep it in the home repo only"
fi
[ "${#wjs[@]}" -eq 1 ] && wj="${wjs[0]}"

if $gen; then
  [ -n "$wj" ] || die "no $REPOS_FILE in $root; add one to the home repo ({\"repos\": [...]})"
  jq -r '.repos[]' "$wj" | tr -d '\r' | jq -R -s '{folders: (split("\n") | map(select(length > 0) | sub("^.*/"; "") | {name: ., path: .})), settings: {}}'
  exit 0
fi
if $source; then
  [ -z "$wj" ] || echo "$REPOS_FILE $wj"
  exit 0
fi
seen=()
check_want() {
  local w
  for w in ${want[@]+"${want[@]}"}; do
    case " ${seen[*]:-} " in *" ${w%/} "*) ;; *) die "no repo '$w' in $root; list the names with workspace.sh" ;; esac
  done
}
# Sets origin: the origin URL read from <dir>/.git/config with bash builtins, so listing N repos starts no N git processes
# (optivem/claude-skills#688). git itself only when the config can't be read that simply: .git is a file (a worktree)
# or the config rewrites URLs (insteadOf).
origin_url() {
  local f="$1/.git/config" line sect="" rewrite=false
  origin=""
  if [ -f "$f" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      line="${line%$'\r'}"
      if [[ "$line" =~ [iI][nN][sS][tT][eE][aA][dD][oO][fF] ]]; then rewrite=true; break; fi
      if [[ "$line" =~ ^[[:space:]]*\[([^]]*)\] ]]; then sect="${BASH_REMATCH[1]}"; continue; fi
      if [ -z "$origin" ] && [[ "$sect" =~ ^remote[[:space:]]+\"origin\"$ ]] && [[ "$line" =~ ^[[:space:]]*url[[:space:]]*=[[:space:]]*(.*[^[:space:]])[[:space:]]*$ ]]; then
        origin="${BASH_REMATCH[1]}"
      fi
    done <"$f"
    $rewrite || return 0
  fi
  origin="$(git -C "$1" remote get-url origin 2>/dev/null || true)"
}
gh_re='^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)([^/]+/[^/]+)$'
emit() {
  local d="$1" url name="" w hit=false
  origin_url "$d"; url="$origin"
  if [[ "${url%.git}" =~ $gh_re ]]; then name="${BASH_REMATCH[2]}"; fi
  if [ "${#want[@]}" -gt 0 ]; then
    for w in ${want[@]+"${want[@]}"}; do
      w="${w%/}"
      case "$w" in */*) [ -e "$w" ] && w="$(longpath "$w")" ;; esac
      if [ "$w" = "$name" ] || [ "$w" = "${name#*/}" ] || [ "$w" = "${d##*/}" ] || [ "$w" = "${d%/}" ]; then hit=true; seen+=("$w"); fi
    done
    $hit || return 0
  fi
  if [ -z "$name" ]; then
    if [ -z "$url" ]; then die "$d: no origin remote; fix: git -C \"$d\" remote add origin https://github.com/<owner>/<repo>"; fi
    die "$d: origin $url is not a GitHub URL; fix: git -C \"$d\" remote set-url origin https://github.com/<owner>/<repo>"
  fi
  echo "$name $d"
}

if $scope; then
  # --auto: one call for scope.sh (optivem/claude-skills#775): nothing when there is no repos file, else a first line
  # `<repos file name> <path>` (as --source), then the --scope lines; with --with-missing the uncloned repos are
  # `missing <name>` lines on stdout instead of the stderr warning.
  if $auto; then
    [ -n "$wj" ] || exit 0
    echo "$REPOS_FILE $wj"
  fi
  [ -n "$wj" ] || die "no $REPOS_FILE in $root; add one to the home repo ({\"repos\": [...]}) or do not use --scope"
  names="$(jq -r '.repos[]' "$wj" | tr -d '\r')" || die "cannot read $wj"
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    d="$root/${n##*/}"
    if [ -e "$d/.git" ]; then
      $missing || emit "$d"
    elif $missing; then echo "$n"
    elif $withmiss; then echo "missing $n"
    else echo "optivem: '$n' is listed in $wj but is not cloned in $root; clone it or remove it from the file" >&2
    fi
  done <<<"$names"
  check_want; exit 0
fi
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
