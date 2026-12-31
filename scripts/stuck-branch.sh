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
#        stuck-branch.sh drop-commit -C <clone> <owner/repo>#<N> [--who "<who>"]
#          Drops the ticket's unpushed commits (those in @{u}..HEAD whose subject names the ref and no other ticket,
#          and their exact reverts) from the history and replays the other commits, their message and author unchanged,
#          without touching the working tree or index (optivem/claude-skills#1002). A commit that names the ref only in
#          its body is not the ticket's and stays.
#          Prints `dropped <sha> <subject>` per commit, `head <old> <new>` and `backup <ref>` (holds the old HEAD);
#          `none` when no unpushed commit names the ref (exit 0). Nothing is changed and the reason is printed to
#          stderr, exit 4: a push hold that is not --who's; an unpushed commit whose subject names the ref together with
#          another ticket (never dropped); the files at HEAD would change (revert the commit first);
#          uncommitted changes in a file the dropped commits touch; a merge among the commits. A commit that does not
#          replay: prints `conflict <sha>`, exit 6.
#        stuck-branch.sh name <owner/repo>#<N>          print the branch name
# Exit: 0 ok, 2 usage, 3 push refused (patch written), 4 drop-commit refused, 6 conflict, 1 other git failure.
set -uo pipefail
# Before die below, which replaces lib.sh's.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
usage() { sed -n '2,38p' "$0" | sed 's/^# \{0,1\}//' >&2; exit "${1:-2}"; }
die() { echo "stuck-branch.sh: $*" >&2; exit "${2:-1}"; }

cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in -h|--help) usage 0 ;; save|resume|drop|drop-commit|name) ;; *) usage ;; esac
clone="" ref="" paths="" patch_dir="" who="" commits=()
while [ $# -gt 0 ]; do
  case "$1" in
    -C) clone="${2:-}"; shift 2 || usage ;;
    --who) who="${2:-}"; shift 2 || usage ;;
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

# replay <sha> <onto>: <sha>'s change on <onto> with its author and message; prints the new commit. Plumbing only.
# Returns 6 when it does not replay, 1 when the commit can't be written.
replay() {
  local sha="$1" parent tree name email date
  parent="$(g rev-parse --verify -q "$sha^")" || die "a root commit can't be replayed: $sha"
  tree="$(g merge-tree --write-tree --merge-base "$parent" "$2" "$sha" 2>/dev/null | head -n1)" \
    && g cat-file -e "$tree^{tree}" 2>/dev/null || return 6
  fmt() { g log -1 --date=raw --format="$1" "$sha"; }
  name="$(fmt %an)" && email="$(fmt %ae)" && date="$(fmt %ad)" || return 1
  # format:%B adds no newline of its own, unlike %B, so the message stays byte for byte.
  fmt format:%B | GIT_AUTHOR_NAME="$name" GIT_AUTHOR_EMAIL="$email" GIT_AUTHOR_DATE="@$date" \
    g commit-tree "$tree" -p "$2" || return 1
}

if [ "$cmd" = drop-commit ]; then
  no() { echo "stuck-branch.sh: refused, nothing changed: $*" >&2; exit 4; }
  hold="$(cd "$clone" && cd "$(git rev-parse --git-common-dir)" && pwd)/optivem-push-hold" || die "can't find the clone's git dir"
  if [ -f "$hold" ]; then
    holder="$(head -n1 "$hold" | tr -d '\r')" || die "can't read the push hold, so whether another run holds the clone is unknown: $hold"
    [ -z "$holder" ] || [ "$holder" = "$who" ] || no "the clone is held by $holder ($hold)"
  fi
  head="$(g rev-parse --verify -q HEAD)" || die "no commit in $clone"
  g rev-parse --verify -q '@{u}' >/dev/null || no "no upstream for the clone's branch, so which commits are unpushed is unknown"
  list="$(g rev-list --reverse --topo-order '@{u}..HEAD')" || die "can't list the unpushed commits"
  drop=" " first="" rest=() files=()
  for sha in $list; do
    kind="$(ticket_commit "$clone" "$sha" "$ref" "$drop")" || die "can't read $sha"
    if [ "$kind" = multi ]; then
      line="$(g log -1 --format='%h %s' "$sha")" || die "can't read $sha"
      no "$line names $ref together with other tickets, so it is never dropped: lift with sync.sh --release --no-push, the commits stay local"
    fi
    hit=false; [ "$kind" != own ] || hit=true
    [ -n "$first" ] || { ! $hit || first="$sha"; }
    [ -n "$first" ] || continue
    ! g rev-parse --verify -q "$sha^2" >/dev/null || no "$sha is a merge commit"
    if $hit; then
      drop+="$sha "
      names="$(g -c core.quotepath=false diff-tree -r --root --no-commit-id --name-only "$sha")" \
        || die "can't list the files of $sha, so uncommitted changes can't be checked"
      [ -z "$names" ] || mapfile -t -O "${#files[@]}" files <<<"$names"
    else
      rest+=("$sha")
    fi
  done
  [ -n "$first" ] || { echo none; exit 0; }
  if [ ${#files[@]} -gt 0 ]; then
    top="$(g rev-parse --show-toplevel)" || die "no working tree in $clone"
    dirty="$(git -C "$top" status --porcelain -- "${files[@]}")" || die "git status failed"
    [ -z "$dirty" ] || no "uncommitted changes in a file the dropped commits touch: $(paste -sd ';' - <<<"$dirty")"
  fi
  tip="$(g rev-parse --verify -q "$first^")" || die "a root commit can't be dropped: $first"
  for sha in "${rest[@]}"; do
    tip="$(replay "$sha" "$tip")"; rc=$?
    [ "$rc" -ne 6 ] || { echo "conflict $sha"; exit 6; }
    [ "$rc" -eq 0 ] || die "could not replay $sha"
  done
  newtree="$(g rev-parse --verify -q "$tip^{tree}")" || die "can't read $tip"
  oldtree="$(g rev-parse --verify -q "$head^{tree}")" || die "can't read $head"
  [ "$newtree" = "$oldtree" ] \
    || no "dropping the commits of $ref would change the files at HEAD: revert them first (git revert, newest first), then run drop-commit again"
  short="$(g rev-parse --short "$head")" || die "can't read $head"
  backup="refs/stuck-backup/$repo-$num-$short"
  g update-ref "$backup" "$head" || die "could not write the backup ref $backup"
  g update-ref -m "drop-commit $ref" HEAD "$tip" "$head" || die "HEAD moved meanwhile, nothing changed; run it again"
  for sha in $drop; do g log -1 --format='dropped %h %s' "$sha"; done
  echo "head $head $tip"
  echo "backup $backup"
  exit 0
fi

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
  tip="$(replay "$sha" "$tip")"; rc=$?
  [ "$rc" -ne 6 ] || { echo "conflict $sha"; exit 6; }
  [ "$rc" -eq 0 ] || die "could not replay $sha"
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
