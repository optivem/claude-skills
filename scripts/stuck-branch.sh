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
#          A refused push prints git's reason (credentials removed) and writes the work as a patch to <patch-dir>
#          (default: a temp dir): one diff with little context, checked to rebuild the saved work on its base, split
#          into comment-sized files. Prints
#            patch <file>                     one per part: post each to the ticket as a comment, unchanged
#            apply <command>
#          and exits 3. A patch no comment can hold (not UTF-8, a line too long) prints `diff <file>` instead, the
#          reason on stderr. Nothing to save (no commit, no change): prints `none`, exit 0. A commit that does not replay
#          onto the upstream: prints `conflict <sha>`, exit 6.
#        stuck-branch.sh resume -C <clone> <owner/repo>#<N>
#          When origin has the ticket's stuck branch, else when its comments hold a patch of `save` (comments.sh: the
#          repo's own people only; the latest one, <branch> is then `patch`): replays that work onto the clone's HEAD as
#          uncommitted changes (gate and commit them as usual). Prints `applied <branch> <file>...`; `none` when there
#          is neither (exit 0); `conflict <branch> <file>...` when it does not rebase cleanly or a file it touches has
#          local changes: nothing is applied, the branch is kept, exit 6 (mark the ticket stuck again). A patch with a
#          missing or changed part, or that writes outside the clone, into .git, a link or a submodule: exit 1, nothing
#          applied.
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
usage() { sed -n '2,46p' "$0" | sed 's/^# \{0,1\}//' >&2; exit "${1:-2}"; }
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

# git's output without the credentials a remote URL, token or header may hold.
redact() {
  sed -E -e "s#(://)[^/[:space:]'\"]*@#\1#g" -e 's#(gh[pousr]_|github_pat_)[A-Za-z0-9_]+#***#g' \
    -e "s#((access_token|private_token|token|password)=)[^&[:space:]'\"]+#\1***#g" -e 's#([Aa]uthorization:).*#\1 ***#'
}
# push <args>: git push; a refused one prints git's own reason (optivem/claude-skills#1057).
push() {
  local err
  err="$(g push -q "$@" 2>&1)" && return 0
  printf 'stuck-branch.sh: push of %s failed, git says:\n%s\n' "$branch" "$(redact <<<"$err")" >&2
  return 1
}
# Only git's exit 2 means there is no such branch.
remote_has() {
  local err rc=0
  err="$(g ls-remote --exit-code --heads origin "refs/heads/$branch" 2>&1)" || rc=$?
  case "$rc" in 0) return 0 ;; 2) return 1 ;; *) die "could not read origin's branches: $(redact <<<"$err")" ;; esac
}

# patch_tree <base> <patch file>: the tree of <base> with the patch applied, built in a temporary index, so nothing in
# the clone changes; all of the patch applies or none of it.
patch_tree() {
  local idx top rc=0
  top="$(g rev-parse --show-toplevel)" || return 1
  idx="$(mktemp)" || return 1
  rm -f "$idx"
  (export GIT_INDEX_FILE="$idx"
    git -C "$top" read-tree "$1" && git -C "$top" apply --cached --whitespace=nowarn - && git -C "$top" write-tree
  ) < "$2" || rc=1
  rm -f "$idx"
  return "$rc"
}

# The patch parts in the ticket's comments, one line each: <id> <i> <n> <base> <tree> <base64> <base64 without CR>.
# The first CR form is the file's own bytes, the second undoes the line ends of a comment edited in the browser.
comment_parts() {
  local out
  out="$(bash "$(dirname "${BASH_SOURCE[0]}")/comments.sh" "$ref")" \
    || die "could not read the comments of $ref, so whether they hold a patch is unknown"
  { grep '^{' <<<"$out" || true; } | jq -r --arg ref "$ref" '
    (.body | split("\n")) as $l
    | (($l[0] // "") | rtrimstr("\r")
        | capture("^optivem-stuck-patch (?<id>[0-9a-f]{40,64}) part (?<i>[0-9]{1,3})/(?<n>[0-9]{1,3}) of (?<ref>[^ ]+)$")) as $m
    | select(($m.ref | ascii_downcase) == ($ref | ascii_downcase))
    | (($l[1] // "") | rtrimstr("\r") | capture("^base (?<base>[0-9a-f]{40,64}) tree (?<tree>[0-9a-f]{40,64})$")) as $b
    | [range($l | length) | select($l[.] | startswith("```"))] as $f
    | select(($f | length) >= 2)
    | $l[$f[0] + 1:$f[-1]] as $p
    | select(($p | length) > 0)
    | "\($m.id) \($m.i | tonumber) \($m.n | tonumber) \($b.base) \($b.tree) \($p | map(. + "\n") | add | @base64) \($p | map(rtrimstr("\r") + "\n") | add | @base64)"
  ' | tr -d '\r'
}

# Sets tip to a commit holding the latest patch in the ticket's comments, on its recorded base. Returns 1 when the
# comments hold none; dies, with the clone untouched, on a patch that is incomplete, changed or unsafe.
comment_tip() {
  local rows id rid i n base="" tree="" total=0 b t p q work top names f built
  local -A exact=() plain=()
  rows="$(comment_parts)" || exit 1
  [ -n "$rows" ] || return 1
  id="$(tail -n1 <<<"$rows" | cut -d' ' -f1)"
  while read -r rid i n b t p q; do
    [ "$rid" = "$id" ] || continue
    total="$n" base="$b" tree="$t" exact[$i]="$p" plain[$i]="$q"
  done <<<"$rows"
  names=""
  for ((i = 1; i <= total; i++)); do [ -n "${exact[$i]:-}" ] || names+=" $i"; done
  [ "$total" -gt 0 ] && [ -z "$names" ] || die "the patch in the comments of $ref is incomplete, missing part(s)$names of $total; nothing applied"
  work="$(mktemp)" || die "no temporary file"
  for ((i = 1; i <= total; i++)); do base64 -d <<<"${exact[$i]}"; done > "$work"
  if [ "$(g hash-object --no-filters --stdin < "$work")" != "$id" ]; then
    for ((i = 1; i <= total; i++)); do base64 -d <<<"${plain[$i]}"; done > "$work"
    [ "$(g hash-object --no-filters --stdin < "$work")" = "$id" ] \
      || die "the patch in the comments of $ref does not match its id (a part was changed); nothing applied"
  fi
  g cat-file -e "$base^{commit}" 2>/dev/null || g fetch -q origin >/dev/null 2>&1 || die "could not fetch origin"
  g cat-file -e "$base^{commit}" 2>/dev/null || die "the patch's base commit $base is not in $clone or on origin; nothing applied"
  top="$(g rev-parse --show-toplevel)" || die "no working tree in $clone"
  names="$(git -C "$top" apply --numstat -z - < "$work" | tr '\0' '\n' | cut -f3-)" \
    || die "git refuses the patch in the comments of $ref (above); nothing applied"
  while IFS= read -r f; do
    case "/${f,,}/" in
      *//?*|*/../*|*/.git/*|*/git~1/*|*\\*) die "refused, nothing applied: the patch writes outside the clone or into .git: $f" ;;
    esac
  done <<<"$names"
  built="$(patch_tree "$base" "$work")" || die "the patch does not apply to its base $base (above); nothing applied"
  [ "$built" = "$tree" ] || die "the patch applied to its base $base does not give the saved work; nothing applied"
  names="$(g diff-tree -r --no-renames "$base" "$built")" || die "can't read the patch's files"
  ! grep -qE '^:[0-7]{6} (120000|160000) ' <<<"$names" \
    || die "refused, nothing applied: the patch in the comments of $ref writes a link or a submodule; apply it by hand"
  rm -f "$work"
  tip="$(printf 'Saved work of %s, from its comments\n' "$ref" | g commit-tree "$built" -p "$base")" \
    || die "could not build the saved work"
}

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
  push origin --delete "$branch" || die "could not delete $branch on origin"
  echo "dropped $branch"; exit 0
fi

if [ "$cmd" = resume ]; then
  if remote_has; then
    g fetch -q origin "+refs/heads/$branch:refs/remotes/origin/$branch" 2>/dev/null || die "could not fetch $branch"
    tip="$(g rev-parse "refs/remotes/origin/$branch")"
  else
    comment_tip || { echo none; exit 0; }
    branch=patch
  fi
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
if push origin "+$tip:refs/heads/$branch"; then
  echo "branch $branch $tip"
  echo "apply bash \"\$S/stuck-branch.sh\" resume -C <clone> $ref   (plain git: git fetch origin $branch && git cherry-pick ..FETCH_HEAD)"
  exit 0
fi

# Refused: the same work as a patch, in files a comment holds (65536 characters).
[ -n "$patch_dir" ] || patch_dir="$(mktemp -d)"
mkdir -p "$patch_dir" || die "could not create $patch_dir"
out="$patch_dir/$repo-$num.patch"
saved="$(g rev-parse --verify -q "$tip^{tree}")" || die "can't read $tip"
# Little context keeps it small; whatever the context, it must rebuild exactly the saved tree on its base.
made=""
for context in 1 3; do
  g diff-tree -p -r --binary --full-index "-U$context" "$up" "$tip" > "$out" || die "could not write $out"
  built="$(patch_tree "$up" "$out")" && [ "$built" = "$saved" ] && { made=yes; break; }
done
[ -n "$made" ] || die "the patch $out does not rebuild the saved work on $up; the clone's commits and files are untouched"

limit=60000 why=""
if command -v iconv >/dev/null 2>&1 && ! iconv -f UTF-8 -t UTF-8 "$out" >/dev/null 2>&1; then
  why="it is not valid UTF-8, which a comment would change"
elif ! LC_ALL=C awk -v max="$limit" 'length >= max { exit 1 }' "$out"; then
  why="one of its lines is too long for a comment"
fi
if [ -n "$why" ]; then
  echo "stuck-branch.sh: the patch can't be posted as comments: $why; keep the file and say so in the report" >&2
  echo "diff $out"; exit 3
fi

# Whole lines per part, counted in bytes.
split_patch() {
  local LC_ALL=C line size=0
  n=1
  exec 3>"$out.1"
  while IFS= read -r line; do
    if [ "$size" -gt 0 ] && [ $((size + ${#line} + 1)) -gt "$limit" ]; then
      n=$((n + 1)) size=0
      exec 3>"$out.$n"
    fi
    printf '%s\n' "$line" >&3
    size=$((size + ${#line} + 1))
  done < "$out"
  exec 3>&-
}
split_patch
# A code fence longer than any in the patch.
ticks="$(grep -o '```*' "$out" | awk '{ if (length > m) m = length } END { print (m < 2 ? 3 : m + 1) }')"
printf -v fence '%*s' "$ticks" ''; fence="${fence// /\`}"
id="$(g hash-object --no-filters --stdin < "$out")" || die "could not hash $out"
for ((i = 1; i <= n; i++)); do
  printf -v part '%s/%s-%s.part-%03d.md' "$patch_dir" "$repo" "$num" "$i"
  {
    printf 'optivem-stuck-patch %s part %s/%s of %s\nbase %s tree %s\n\n' "$id" "$i" "$n" "$ref" "$up" "$saved"
    printf 'Work of a stuck ticket, kept here because its push was refused. `stuck-branch.sh resume` applies all parts.\n\n'
    printf '%sdiff\n' "$fence"
    cat "$out.$i"
    printf '%s\n' "$fence"
  } > "$part" || die "could not write $part"
  rm -f "$out.$i"
  echo "patch $part"
done
echo "apply bash \"\$S/stuck-branch.sh\" resume -C <clone> $ref   (once every part is a comment on the ticket)"
if g ls-remote --exit-code --heads origin "refs/heads/$branch" >/dev/null 2>&1; then
  echo "stuck-branch.sh: origin still has an older $branch, which resume takes before a patch: delete it with \`stuck-branch.sh drop\` once the parts are posted" >&2
fi
exit 3
