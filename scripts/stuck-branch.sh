#!/usr/bin/env bash
# A stuck ticket's work, kept on origin as a branch `stuck/<repo>-<N>` so it outlives the session (a cloud session's
# scratchpad is deleted with its container; optivem/claude-skills#715). /optivem:implement saves it when a ticket goes
# stuck after a blocked tool call or a commit conflict, and resumes from it when the ticket is worked again.
#
# Usage: stuck-branch.sh save   -C <clone> <owner/repo>#<N> [--commit <sha>]... [--paths "<file> <file>"] [--patch-dir <dir>]
#          Builds the branch on the clone's upstream (origin/<default branch>): each --commit (the ticket's own unpushed
#          commits, oldest first) is replayed with its author and message, then the uncommitted changes to --paths
#          become one more commit. The working tree, index and current branch are never touched (restore the files
#          yourself). Pushes it (replacing an older stuck branch of the ticket). Prints:
#            branch <name> <sha>              pushed
#            apply <command>                  how to resume it
#          A refused push writes the work as a patch to <patch-dir>/<repo>-<N>.patch (default: a temp dir), prints
#            patch <file>                     attach it to the ticket as a comment and say so in the report
#          and exits 3. Nothing to save (no commit, no change): prints `none`, exit 0. A commit that does not replay
#          onto the upstream: prints `conflict <sha>`, exit 6.
#        stuck-branch.sh resume -C <clone> <owner/repo>#<N>
#          When origin has the ticket's stuck branch: fetches it and replays its work onto the clone's HEAD as
#          uncommitted changes (gate and commit them as usual). Prints `applied <branch> <file>...`; `none` when there
#          is no branch (exit 0); `conflict <branch> <file>...` when it does not rebase cleanly or a file it touches has
#          local changes: nothing is applied, the branch is kept, exit 6 (mark the ticket stuck again).
#        stuck-branch.sh drop   -C <clone> <owner/repo>#<N>
#          Deletes the ticket's stuck branch on origin once its work is committed and pushed. Prints `dropped <branch>`
#          or `none`.
#        stuck-branch.sh name <owner/repo>#<N>          print the branch name
# Exit: 0 ok, 2 usage, 3 push refused (patch written), 6 conflict, 1 other git failure.
set -uo pipefail
usage() { sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//' >&2; exit "${1:-2}"; }
die() { echo "stuck-branch.sh: $*" >&2; exit "${2:-1}"; }

cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in -h|--help) usage 0 ;; save|resume|drop|name) ;; *) usage ;; esac
clone="" ref="" paths="" patch_dir="" commits=()
while [ $# -gt 0 ]; do
  case "$1" in
    -C) clone="${2:-}"; shift 2 || usage ;;
    --commit) commits+=("${2:-}"); shift 2 || usage ;;
    --paths) paths="${2:-}"; shift 2 || usage ;;
    --patch-dir) patch_dir="${2:-}"; shift 2 || usage ;;
    -h|--help) usage 0 ;;
    -*) usage ;;
    *) [ -z "$ref" ] || usage; ref="$1"; shift ;;
  esac
done
case "$ref" in */*#[0-9]*) ;; *) echo "stuck-branch.sh: need <owner/repo>#<N>" >&2; usage ;; esac
num="${ref##*#}"; repo="${ref%#*}"; repo="${repo##*/}"
[ -n "$num" ] && [ -z "${num//[0-9]/}" ] || usage
branch="stuck/$repo-$num"
[ "$cmd" = name ] && { echo "$branch"; exit 0; }
[ -n "$clone" ] || usage
g() { git -C "$clone" "$@"; }
g rev-parse --git-dir >/dev/null 2>&1 || die "not a git clone: $clone" 2

remote_has() { g ls-remote --exit-code --heads origin "refs/heads/$branch" >/dev/null 2>&1; }

if [ "$cmd" = drop ]; then
  remote_has || { echo none; exit 0; }
  g push -q origin --delete "$branch" >/dev/null 2>&1 || die "could not delete $branch on origin"
  echo "dropped $branch"; exit 0
fi

if [ "$cmd" = resume ]; then
  remote_has || { echo none; exit 0; }
  g fetch -q origin "+refs/heads/$branch:refs/remotes/origin/$branch" 2>/dev/null || die "could not fetch $branch"
  tip="$(g rev-parse "refs/remotes/origin/$branch")"
  base="$(g merge-base HEAD "$tip")" || die "no common history with $branch"
  mapfile -t files < <(g diff --name-only "$base" "$tip")
  if tree="$(g merge-tree --write-tree --merge-base "$base" HEAD "$tip" 2>/dev/null | head -n1)" \
     && [ -n "$tree" ] && g cat-file -e "$tree^{tree}" 2>/dev/null \
     && [ -z "$(g status --porcelain -- "${files[@]}")" ]; then
    if g diff --binary HEAD "$tree" | g apply --whitespace=nowarn - 2>/dev/null; then
      echo "applied $branch ${files[*]}"; exit 0
    fi
  fi
  echo "conflict $branch ${files[*]}"; exit 6
fi

# save
up="$(g rev-parse --verify -q '@{u}')" || up="$(g rev-parse --verify -q origin/HEAD)" \
  || die "no upstream for the clone's branch"
read -r -a plist <<<"$paths"
[ ${#commits[@]} -eq 0 ] && { [ ${#plist[@]} -eq 0 ] || [ -z "$(g status --porcelain -- "${plist[@]}")" ]; } \
  && { echo none; exit 0; }
tip="$up"
for c in "${commits[@]}"; do
  sha="$(g rev-parse --verify -q "$c^{commit}")" || die "not a commit: $c"
  parent="$(g rev-parse --verify -q "$sha^")" || die "a root commit can't be replayed: $c"
  tree="$(g merge-tree --write-tree --merge-base "$parent" "$tip" "$sha" 2>/dev/null | head -n1)" \
    && g cat-file -e "$tree^{tree}" 2>/dev/null || { echo "conflict $sha"; exit 6; }
  fmt() { g log -1 --format="$1" "$sha"; }
  tip="$(fmt %B | GIT_AUTHOR_NAME="$(fmt %an)" GIT_AUTHOR_EMAIL="$(fmt %ae)" GIT_AUTHOR_DATE="$(fmt %aI)" \
    g commit-tree "$tree" -p "$tip")" || die "could not replay $sha"
done
if [ ${#plist[@]} -gt 0 ] && [ -n "$(g status --porcelain -- "${plist[@]}")" ]; then
  idx="$(mktemp)"; rm -f "$idx"
  top="$(g rev-parse --show-toplevel)"
  (cd "$top" && export GIT_INDEX_FILE="$idx" && git read-tree "$tip" && git add -A -- "${plist[@]}") \
    || { rm -f "$idx"; die "could not stage the uncommitted work"; }
  tree="$(GIT_INDEX_FILE="$idx" g write-tree)"; rm -f "$idx"
  tip="$(printf 'Uncommitted work of %s, saved when it went stuck\n' "$ref" | g commit-tree "$tree" -p "$tip")" \
    || die "could not save the uncommitted work"
fi
[ "$tip" = "$up" ] && { echo none; exit 0; }
if g push -q origin "+$tip:refs/heads/$branch" >/dev/null 2>&1; then
  echo "branch $branch $tip"
  echo "apply bash \"\$S/stuck-branch.sh\" resume -C <clone> $ref   (plain git: git fetch origin $branch && git cherry-pick ..FETCH_HEAD)"
  exit 0
fi
[ -n "$patch_dir" ] || patch_dir="$(mktemp -d)"
mkdir -p "$patch_dir" || die "could not create $patch_dir"
out="$patch_dir/$repo-$num.patch"
g format-patch --stdout --binary "$up..$tip" > "$out" || die "could not write $out"
echo "patch $out"
exit 3
