#!/usr/bin/env bash
# Commit, then pull and push per the repo's `branchingStrategy`. The plain-git default behind
# /optivem:commit; it takes the same arguments as a custom `commitCommand`.
#
# Usage: commit.sh [--repo <name|path>] [--paths "<paths>"] [--paths-from <file|->] [--all] [--include-untracked] [--no-push] [--files-only] [--yes] ["message"]
#   (default)            the current repo
#   --repo <name|path>   that repo: a folder, or a repo name under the workspace root
#   --paths "<paths>"    stage and commit only these paths (space- or newline-separated; a surgical commit)
#   --paths-from <file>  the same, one path per line from a file (or - for stdin): no command-line length limit
#   --all                every git repo in the workspace (ignored with --repo or --paths)
#   --include-untracked  also stage untracked files (otherwise only tracked ones: git add -u)
#   --no-push            commit locally only, no pull or push; for a review before pushing
#   --files-only         refuse a --paths entry that is a directory (it would sweep in another lane's edits; use with 2+ lanes)
#   --yes                accepted for compatibility with commitCommand; this script never asks
# A repo with nothing to commit is still synced. A message is required when a repo has changes.
# The commit runs under a per-clone lock (a directory under .git) shared with `gh optivem sync`, so parallel runs in one
# clone take turns (optivem/claude-skills#187).
# Long path lists are staged in chunks of OPTIVEM_PATH_CHUNK (default 50) paths and committed with the paths read
# from stdin (--pathspec-from-file), so no git command line grows with the list (optivem/claude-skills#286).
# A mode-only change staged with `git update-index --chmod` (core.filemode=false: `git add` never changes a mode)
# is committed from the index when the working-tree commit finds nothing, provided only the listed paths are staged
# (optivem/claude-skills#292). With core.filemode=false use `git update-index --chmod=+x <file>`, not `git add`.
# A .git/index.lock found before staging is never removed: it is reported with the fix and the repo fails.
# With scaled-trunk-based or feature-branching, committing on <main> is refused: switch to a work branch
# (issue-<N>-<slug> or feature/<N>-<slug>) first.
#
# One line per repo on stdout. Exit codes as `gh optivem sync`: 0 ok, 1 failed, 2 bad arguments, 6 a conflict (aborted,
# the commit stays local), 7 refused (commit on <main> with a PR strategy, or a refused push). A pull conflict
# where both sides only added lines is resolved (both kept, the remote's lines first) and pushed
# (optivem/claude-skills#813).
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '5,22p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

repo="" paths="" pathsfrom="" all=false untracked=false nopush=false filesonly=false msg=""
while [ $# -gt 0 ]; do
  case "$1" in
    --repo) [ -n "${2:-}" ] || usage; repo="$2"; shift 2 ;;
    --paths) [ -n "${2:-}" ] || usage; paths="$2"; shift 2 ;;
    --paths-from) [ -n "${2:-}" ] || usage; pathsfrom="$2"; shift 2 ;;
    --all) all=true; shift ;;
    --include-untracked) untracked=true; shift ;;
    --no-push) nopush=true; shift ;;
    --files-only) filesonly=true; shift ;;
    --yes) shift ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) [ -z "$msg" ] || usage; msg="$1"; shift ;;
  esac
done
# Space- or newline-separated: a list given one path per line once committed only its first line (optivem/claude-skills#879).
read -r -d '' -a pathv <<<"$paths" || true
if [ -n "$pathsfrom" ]; then
  if [ "$pathsfrom" = - ]; then src=/dev/stdin; else src="$pathsfrom"; fi
  [ "$src" = /dev/stdin ] || [ -f "$src" ] || { echo "optivem: --paths-from file not found: $pathsfrom" >&2; exit 2; }
  while IFS= read -r line || [ -n "$line" ]; do line="${line%$'\r'}"; [ -z "$line" ] || pathv+=("$line"); done <"$src"
  [ ${#pathv[@]} -gt 0 ] && paths="${pathv[*]}"
fi
chunk="${OPTIVEM_PATH_CHUNK:-50}"
case "$chunk" in ''|*[!0-9]*|0) echo "optivem: OPTIVEM_PATH_CHUNK must be a positive number, got '$chunk'" >&2; exit 2 ;; esac

if [ -n "$repo" ]; then
  if [ -d "$repo" ]; then d="$repo"; else d="$(bash "$here/workspace.sh" --root)/$repo" || exit 1; fi
  top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" || { echo "optivem: '$repo' is not a git repo (a folder, or a repo name under the workspace root)" >&2; exit 1; }
  dirs=("$top")
elif $all && [ -z "$paths" ]; then
  list="$(bash "$here/workspace.sh")" || exit 1
  mapfile -t dirs < <(cut -d' ' -f2- <<<"$list")
else
  top="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "optivem: not in a git repo; pass --repo" >&2; exit 1; }
  dirs=("$top")
fi

g() { git -C "$d" "$@" >&2; }
# Per-clone lock around the commit, shared with `gh optivem sync` (lock.sh), so parallel lanes in
# one clone never commit, pull or push at once (optivem/claude-skills#187).
. "$here/lock.sh"
trap unlock EXIT
default_branch() {
  local b
  b="$(git -C "$d" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)" && { echo "${b#origin/}"; return; }
  for b in main master; do git -C "$d" rev-parse -q --verify "refs/remotes/origin/$b" >/dev/null && { echo "$b"; return; }; done
  echo main
}

# Pull and push after the commit, over uncommitted changes (--autostash): `gh optivem sync` skips a clone that has any.
autostash=true
# A path inside the repo's git dir (git prints it relative to the repo, not to the current directory).
git_path() { local p; p="$(git -C "$d" rev-parse --git-path "$1")" || return; case "$p" in /*|[A-Za-z]:*) echo "$p" ;; *) echo "$d/$p" ;; esac; }
# The push hold (sync.sh --hold) lives in the clone's common git dir, like the lock (optivem/claude-skills#689).
hold_path() { local gd; gd="$(cd "$d" && cd "$(git rev-parse --git-common-dir)" && pwd)" || return; echo "$gd/optivem-push-hold"; }
holder() { head -n1 "$1" 2>/dev/null | tr -d '\r'; }
in_rebase() { [ -d "$(git_path rebase-merge)" ] || [ -d "$(git_path rebase-apply)" ]; }
# A rebase state left holding only an autostash whose changes are already in HEAD (a pull that collided with
# another one): reported with the fix, never cleaned up here. Returns 0 and sets why when found.
stale_autostash() {
  local rm stash files fv
  rm="$(git_path rebase-merge)"
  [ -d "$rm" ] && [ "$(ls -A "$rm")" = autostash ] || return 1
  stash="$(tr -d '[:space:]' <"$rm/autostash")"
  git -C "$d" rev-parse -q --verify "$stash^{commit}" >/dev/null || return 1
  files="$(git -C "$d" diff --name-only "$stash^1" "$stash")"
  [ -z "$files" ] || { mapfile -t fv <<<"$files"; git -C "$d" diff --quiet "$stash" HEAD -- "${fv[@]}"; } || return 1
  why="stale rebase state: $rm holds only an autostash whose changes are already in HEAD. Fix: git -C \"$d\" rebase --quit && git -C \"$d\" stash drop"
}
in_merge() { git -C "$d" rev-parse -q --verify MERGE_HEAD >/dev/null; }
has_ref() { git -C "$d" rev-parse -q --verify "$1" >/dev/null; }
ahead() { git -C "$d" rev-list --count "$1..HEAD"; }
# A push hold (optivem/claude-skills#575): returns 0 and sets why when the clone's syncs are held. It is checked before any
# pull, fetch, rebase or merge, so a held clone's local commits are never rebased mid-run (optivem/claude-skills#660).
held() {
  local f who
  f="$(hold_path)" && [ -f "$f" ] || return 1
  who="$(holder "$f")"
  why="not pulled or pushed: pull held by ${who:-another run} ($f; that run integrates with sync.sh --release)"
}
my_email() { git -C "$d" var GIT_AUTHOR_IDENT | sed -E 's/.*<([^>]*)>.*/\1/'; }

# Integration steps. Each returns 0, 1 (failed) or 6 (conflict, aborted).
rebase_onto() {  # rebase HEAD onto $1
  local stash=(); $autostash && stash=(--autostash)
  g rebase "${stash[@]}" "$1" && return 0
  if in_rebase; then g rebase --abort; why="conflict rebasing $branch onto $1; aborted, nothing changed. Resolve it yourself"; return 6; fi
  why="git rebase $1 failed"; return 1
}
merge_in() {  # merge $1 into HEAD
  local stash=(); $autostash && stash=(--autostash)
  g merge --no-edit "${stash[@]}" "$1" && return 0
  if in_merge; then g merge --abort; why="conflict merging $1 into $branch; aborted, nothing changed. Resolve it yourself"; return 6; fi
  why="git merge $1 failed"; return 1
}
# git pull, retried once after a short wait when it fails with `Cannot rebase onto multiple branches`: another process
# (an editor's auto-fetch) rewrote FETCH_HEAD between the pull's fetch and its rebase; nothing is wrong with the clone
# (optivem/claude-skills#473). Any other failure, or the retry failing too, is the pull's failure.
pull_git() {
  local e
  e="$(git -C "$d" pull "$@" 2>&1 >/dev/null)" && return 0
  if grep -q 'Cannot rebase onto multiple branches' <<<"$e" && ! in_rebase && ! in_merge; then
    sleep "${OPTIVEM_SYNC_RETRY_WAIT:-2}"
    e="$(git -C "$d" pull "$@" 2>&1 >/dev/null)" && return 0
  fi
  [ -z "$e" ] || printf '%s
' "$e" >&2
  return 1
}
# A rebase stopped on a conflict where every conflicted hunk of every file is both sides only adding lines at the same
# place (optivem/claude-skills#813): keeps both, the remote's lines first, then the local ones, stages the files and
# adds their names to $resolved. Returns 1, changing nothing, on any other conflict: a changed or deleted line on either
# side, a binary file, a file added, deleted or renamed on one side, or a mode change.
resolve_additions() {
  local f files st t rc i=0 ok=true
  files="$(git -C "$d" diff --name-only --diff-filter=U | tr -d '\r')"
  [ -n "$files" ] || return 1
  # Only both-modified entries (UU): an add/add, delete or rename conflict is never resolved here.
  ! git -C "$d" status --porcelain | grep -qE '^(DD|AU|UD|UA|DU|AA) ' || return 1
  t="$(mktemp -d)" || return 1
  while IFS= read -r f; do
    # Stages 1 (base), 2 (the remote side, during a rebase) and 3 (the local commit), one mode for all three.
    st="$(git -C "$d" ls-files -u -- "$f" | awk '{print $1, $3}' | sort -k2 | tr '\n' ' ')"
    [[ "$st" =~ ^([0-7]+)\ 1\ ([0-7]+)\ 2\ ([0-7]+)\ 3\ $ ]] && [ "${BASH_REMATCH[1]}" = "${BASH_REMATCH[2]}" ] \
      && [ "${BASH_REMATCH[2]}" = "${BASH_REMATCH[3]}" ] || { ok=false; break; }
    git -C "$d" cat-file blob ":1:$f" >"$t/base" && git -C "$d" cat-file blob ":2:$f" >"$t/remote" \
      && git -C "$d" cat-file blob ":3:$f" >"$t/local" || { ok=false; break; }
    # A binary file (a NUL byte on any side) is never merged line by line.
    if [ "$(tr -d '\000' <"$t/base" | wc -c)" -ne "$(wc -c <"$t/base")" ] || [ "$(tr -d '\000' <"$t/remote" | wc -c)" -ne "$(wc -c <"$t/remote")" ] \
      || [ "$(tr -d '\000' <"$t/local" | wc -c)" -ne "$(wc -c <"$t/local")" ]; then ok=false; break; fi
    # diff3 markers (31 characters wide, so no markdown line is taken for one): a conflict whose base part holds a line
    # means a side changed or removed that line.
    git -C "$d" merge-file -p --diff3 --marker-size=31 "$t/remote" "$t/base" "$t/local" >"$t/diff3" 2>/dev/null; rc=$?
    [ "$rc" -gt 0 ] && [ "$rc" -lt 128 ] || { ok=false; break; }
    awk -v m="$(printf '%31s' '' | tr ' ' '|')" -v e="$(printf '%31s' '' | tr ' ' '=')" '
      index($0, m) == 1 { inbase = 1; next }
      inbase && $0 == e { inbase = 0; next }
      inbase { bad = 1 }
      END { exit bad }' "$t/diff3" || { ok=false; break; }
    git -C "$d" merge-file -p --union "$t/remote" "$t/base" "$t/local" >"$t/merged" 2>/dev/null
    [ $? -lt 128 ] || { ok=false; break; }
    i=$((i + 1)); mv "$t/merged" "$t/merged.$i"
  done <<<"$files"
  if $ok; then
    i=0
    while IFS= read -r f; do
      i=$((i + 1)); cp "$t/merged.$i" "$d/$f" && g add -- "$f" || { ok=false; break; }
      resolved+="${resolved:+ }$f"
    done <<<"$files"
  fi
  rm -rf "$t"
  $ok
}
pull_rebase() {
  local stash=() files; $autostash && stash=(--autostash)
  pull_git -q --rebase "${stash[@]}" && return 0
  if in_rebase; then
    # Each replayed commit may stop on its own conflict: resolve while every one is additions only on both sides.
    while resolve_additions; do
      GIT_EDITOR=true g rebase --continue && ! in_rebase && return 0
      in_rebase || break
    done
    if in_rebase; then
      files="$(git -C "$d" diff --name-only --diff-filter=U | tr -d '\r' | paste -sd, - | sed 's/,/, /g')"
      g rebase --abort; resolved=""
      why="conflict pulling $branch (pull --rebase)${files:+ in $files}; aborted, nothing changed. Resolve it yourself"; return 6
    fi
  fi
  why="git pull --rebase failed"; return 1
}
pull_merge() {
  local stash=(); $autostash && stash=(--autostash)
  pull_git -q --no-rebase --no-edit "${stash[@]}" && return 0
  if in_merge; then g merge --abort; why="conflict pulling $branch (merge); aborted, nothing changed. Resolve it yourself"; return 6; fi
  why="git pull failed"; return 1
}

sync_one() {
  local strategy main up n rc lease remote mine others
  why=""
  ! stale_autostash || return 1
  branch="$(git -C "$d" symbolic-ref -q --short HEAD)" || { why="skipped: detached HEAD"; return 0; }
  strategy="$(bash "$here/config.sh" "$d" | jq -r '.branchingStrategy // "trunk-based"' | tr -d '\r')" \
    || { why="can't read the plugin settings"; return 1; }
  case "$strategy" in
    trunk-based|scaled-trunk-based|feature-branching) ;;
    *) why="unknown branchingStrategy '$strategy' (trunk-based, scaled-trunk-based or feature-branching); fix it in .claude/optivem.json (/optivem:setup)"; return 1 ;;
  esac
  if ! $autostash && [ -n "$(git -C "$d" status --porcelain --untracked-files=no)" ]; then
    why="skipped: uncommitted changes (commit them first: /optivem:commit)"; return 0
  fi
  ! held || return 0
  up="$(git -C "$d" rev-parse -q --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null)" || up=""
  main="$(default_branch)"

  # trunk-based (any branch), or <main> under a PR strategy: pull, then push only under trunk-based.
  if [ "$strategy" = trunk-based ] || [ "$branch" = "$main" ]; then
    if [ -z "$up" ]; then
      # No upstream: trunk-based publishes the branch (push -u); a PR strategy never pushes <main>.
      [ "$strategy" = trunk-based ] || { why="skipped: $branch has no upstream"; return 0; }
      g push -q -u origin "$branch" || { why="git push -u origin $branch failed"; return 1; }
      why="pushed $branch to origin/$branch, upstream set ($strategy)"; return 0
    fi
    if [ "$strategy" = feature-branching ]; then pull_merge || return
    # Nothing new on the upstream: no rebase, so a merge commit made by hand is pushed as it is (optivem/claude-skills#813).
    elif g fetch --quiet && git -C "$d" merge-base --is-ancestor "$up" HEAD; then :
    else pull_rebase || return; fi
    n="$(ahead "$up")"
    [ "$n" -gt 0 ] || { why="up to date ($strategy, $branch)"; return 0; }
    if [ "$strategy" != trunk-based ]; then
      why="refused: $n local commit(s) on $main; with $strategy work goes into $main through a PR. Move them to a branch (git switch -c issue-<N>-<slug>)"
      return 7
    fi
    g push -q || { why="git push failed"; return 1; }
    why="pushed $n commit(s) to $up ($strategy)"; return 0
  fi

  case "$branch" in main|master) why="refused: $branch is a trunk name, not a work branch"; return 7 ;; esac
  g fetch --quiet origin || { why="git fetch origin failed"; return 1; }
  remote="refs/remotes/origin/$branch"

  if [ "$strategy" = scaled-trunk-based ]; then
    # Take commits pushed to the branch from elsewhere (e.g. another computer) before rebasing on main.
    if has_ref "$remote" && ! git -C "$d" merge-base --is-ancestor "$remote" HEAD; then
      rebase_onto "origin/$branch" || return
    fi
    rebase_onto "origin/$main" || return
    if has_ref "$remote"; then
      [ "$(git -C "$d" rev-parse HEAD)" != "$(git -C "$d" rev-parse "$remote")" ] || { why="up to date ($strategy, $branch)"; return 0; }
      if git -C "$d" merge-base --is-ancestor "$remote" HEAD; then
        g push -q -u origin "$branch" || { why="git push failed"; return 1; }
        why="pushed $branch, rebased on origin/$main ($strategy)"; return 0
      fi
      mine="$(my_email)"
      others="$(git -C "$d" log --format=%ae "origin/$main..$remote" | grep -vxF "$mine" | sort -u | paste -sd, -)"
      if [ -n "$others" ]; then
        why="refused: origin/$branch has commits by $others; force-pushing it would rewrite someone else's branch"
        return 7
      fi
      lease="$(git -C "$d" rev-parse "$remote")"
      g push -q --force-with-lease="refs/heads/$branch:$lease" -u origin "$branch" || { why="git push --force-with-lease failed (the branch changed on origin?)"; return 1; }
    else
      g push -q -u origin "$branch" || { why="git push failed"; return 1; }
    fi
    why="pushed $branch, rebased on origin/$main ($strategy)"; return 0
  fi

  # feature-branching
  if has_ref "$remote" && ! git -C "$d" merge-base --is-ancestor "$remote" HEAD; then
    merge_in "origin/$branch" || return
  fi
  merge_in "origin/$main" || return
  if has_ref "$remote" && [ "$(ahead "$remote")" -eq 0 ]; then why="up to date ($strategy, $branch)"; return 0; fi
  g push -q -u origin "$branch" || { why="git push failed"; return 1; }
  why="pushed $branch, merged origin/$main in ($strategy)"
}

# The number of files in the HEAD commit.
nfiles() { git -C "$d" show --name-only --format= HEAD | grep -c .; }

# Stage and commit one repo. Returns 0 (committed or nothing to commit), 1, 2 or 7; sets why.
commit_one() {
  local branch strategy changes
  why=""
  branch="$(git -C "$d" symbolic-ref -q --short HEAD)" || { why="failed: detached HEAD; check out a branch first"; return 1; }
  if $filesonly; then
    local fp
    for fp in "${pathv[@]}"; do
      if [ -d "$d/$fp" ]; then
        why="refused: --files-only: '$fp' is a directory and would sweep in other lanes' edits; list the files you changed"
        return 7
      fi
    done
  fi
  if [ ${#pathv[@]} -gt 0 ]; then
    # A --paths entry that matches nothing (on disk, in the index, or as a pending change, e.g. a staged removal) is a
    # caller mistake, most often a comma-separated list (the list is space-separated): fail, never report "up to date"
    # (optivem/claude-skills#586).
    local mp
    for mp in "${pathv[@]}"; do
      if [ ! -e "$d/$mp" ] && [ -z "$(git -C "$d" ls-files -- "$mp")" ] && [ -z "$(git -C "$d" status --porcelain -- "$mp")" ]; then
        why="failed: --paths entry matches no file: $mp (the list is space-separated, not comma-separated)"
        return 1
      fi
    done
    changes="" i=0
    while [ "$i" -lt ${#pathv[@]} ]; do
      changes+="$(git -C "$d" status --porcelain -- "${pathv[@]:i:chunk}")"
      i=$((i + chunk))
    done
  elif $untracked; then
    changes="$(git -C "$d" status --porcelain)"
  else
    changes="$(git -C "$d" status --porcelain --untracked-files=no)"
  fi
  [ -n "$changes" ] || return 0
  [ -n "$msg" ] || { why="failed: has changes but no commit message was given"; return 2; }
  local cfgjson; cfgjson="$(bash "$here/config.sh" "$d")"
  strategy="$(jq -r '.branchingStrategy // "trunk-based"' <<<"$cfgjson" | tr -d '\r')"
  # A generic message ("Sync changes", "Update", "WIP") on product code from Claude (a Claude co-author trailer) is refused
  # in every repo, no per-clone hook (optivem/claude-skills#399): it once leaked unreviewed work. The product-code paths
  # are the productCodePaths setting (globs; ** and * both match across /).
  local subj; subj="$(head -n1 <<<"$msg" | tr -d '\r' | sed 's/[[:space:]]*$//')"
  if grep -qi '^Co-Authored-By: Claude' <<<"$msg" && grep -qiE '^(sync(ed)?( all)? changes|sync|update[sd]?|changes|wip|commit)\.?$' <<<"$subj"; then
    local pc f g hit=""
    pc="$(jq -r '(.productCodePaths // ["src/**", "system/**", "system-test/**"])[]' <<<"$cfgjson" | tr -d '\r')"
    while IFS= read -r f; do
      f="${f:3}"; f="${f#*-> }"; f="${f#\"}"; f="${f%\"}"
      while IFS= read -r g; do
        [ -n "$g" ] || continue
        # shellcheck disable=SC2053
        [[ "$f" == ${g//\*\*/*} ]] && { hit="$f"; break 2; }
      done <<<"$pc"
    done <<<"$changes"
    if [ -n "$hit" ]; then
      why="refused: the generic message \"$subj\" on product code ($hit, productCodePaths); write what changed and why, with the owner/repo#N it belongs to (e.g. \"Add retry to export job (owner/repo#12)\")"
      return 7
    fi
  fi
  if [ "$strategy" != trunk-based ] && [ "$branch" = "$(default_branch)" ]; then
    why="refused: branchingStrategy is $strategy, so nothing is committed on $branch; switch to a work branch first (git switch -c issue-<N>-<slug>)"
    return 7
  fi
  # A leftover index.lock (a git process killed mid-run) blocks every git command: report it, never remove it
  # (a parallel lane may legitimately hold it) (optivem/claude-skills#286).
  if [ -e "$d/.git/index.lock" ]; then
    why="failed: $d/.git/index.lock exists. If no git process is running in this clone, remove it (rm \"$d/.git/index.lock\") and run again; otherwise wait for that process"
    return 1
  fi
  if [ ${#pathv[@]} -gt 0 ]; then
    # Stage only paths git can still match (on disk or in the index): a path already removed with `git rm`
    # is staged and would make `git add` fail with "pathspec did not match" (optivem/claude-skills#82).
    local addv=() p i=0 before after ours
    before="$(git -C "$d" diff --cached --name-only | sed 's/[[:cntrl:]]//g')"   # what another lane already staged (optivem/claude-skills#603)
    # A refused or failed run unstages exactly what it staged itself, never what was staged before, so another
    # lane's next commit does not sweep the files in.
    unstage_ours() {
      after="$(git -C "$d" diff --cached --name-only | sed 's/[[:cntrl:]]//g')"
      ours="$(comm -13 <(sort <<<"$before") <(sort <<<"$after"))"
      [ -n "$ours" ] || return 0
      printf '%s
' "$ours" | git -C "$d" restore --staged --pathspec-from-file=- >&2 2>/dev/null         && why="$why; unstaged the $(grep -c . <<<"$ours") path(s) it had staged"
    }
    for p in "${pathv[@]}"; do
      if [ -e "$d/$p" ] || [ -n "$(git -C "$d" ls-files -- "$p")" ]; then addv+=("$p"); fi
    done
    while [ "$i" -lt ${#addv[@]} ]; do
      g add -A -- "${addv[@]:i:chunk}" || { why="failed: git add"; unstage_ours; return 1; }
      i=$((i + chunk))
    done
    # A new file staged executable (git update-index --chmod=+x, core.filemode=false) would lose its mode in the
    # working-tree commit below (--only rebuilds the entry from the file as 100644): commit it from the index instead
    # (optivem/claude-skills#388). The staged-outside-the-list check in the fallback still applies.
    local newx=false
    for p in "${addv[@]}"; do
      if git -C "$d" ls-files -s -- "$p" | grep -q '^100755' && ! git -C "$d" cat-file -e "HEAD:$p" 2>/dev/null; then newx=true; break; fi
    done
    if $newx || ! printf '%s\n' "${pathv[@]}" | git -C "$d" commit -q -m "$msg" --only --pathspec-from-file=- >&2; then
      # Nothing found in the working tree: a staged mode-only change (core.filemode=false) lives only in the index.
      # Commit the index when everything staged lies under the listed paths (optivem/claude-skills#292).
      local f q ok=true staged
      staged="$(git -C "$d" diff --cached --name-only)"
      [ -n "$staged" ] || { why="failed: git commit"; unstage_ours; return 1; }
      while IFS= read -r f; do
        f="${f%$'\r'}"; q=false
        for p in "${pathv[@]}"; do p="${p%/}"; if [ "$f" = "$p" ] || [[ "$f" == "$p"/* ]]; then q=true; break; fi; done
        $q || { ok=false; break; }
      done <<<"$staged"
      $ok || { why="failed: git commit (the index holds staged changes outside the listed paths, e.g. $f; unstage them with git restore --staged <file>)"; unstage_ours; return 1; }
      git -C "$d" commit -q -m "$msg" >&2 || { why="failed: git commit"; unstage_ours; return 1; }
    fi
    committed=true
    # Every listed path's change is in the commit, and a --files-only commit leaves nothing staged; otherwise fail
    # loudly, the commit kept and not pushed (optivem/claude-skills#879: a commit once took 1 of 33 files and exited 0).
    local left="" lf
    i=0
    while [ "$i" -lt ${#pathv[@]} ]; do
      left+="$(git -C "$d" status --porcelain -- "${pathv[@]:i:chunk}" | cut -c4-)"$'\n'
      i=$((i + chunk))
    done
    if $filesonly; then left+="$(git -C "$d" diff --cached --name-only)"; fi
    lf="$(grep -v '^$' <<<"$left" | tr -d '\r' | sort -u | paste -sd ' ' -)"
    if [ -n "$lf" ]; then
      why="failed: committed $(git -C "$d" rev-parse --short HEAD) ($(nfiles) files), but these stay out of it, still staged or changed: $lf; commit or unstage them (git restore --staged <file>); not pushed"
      return 1
    fi
  else
    if $untracked; then g add -A; else g add -u; fi || { why="failed: git add"; return 1; }
    g commit -q -m "$msg" || { why="failed: git commit"; return 1; }
  fi
  committed=true
}

conflict=false refused=false failed=false
for d in "${dirs[@]}"; do
  [ -n "$d" ] || continue
  committed=false
  lock; commit_one; rc=$?; unlock
  if [ "$rc" -eq 0 ] && $nopush; then
    if $committed; then echo "${d##*/}: committed $(git -C "$d" rev-parse --short HEAD) ($(nfiles) files); not pushed (--no-push)"
    else echo "${d##*/}: nothing to commit; not synced (--no-push)"; fi
  elif [ "$rc" -eq 0 ]; then
    resolved=""
    lock; sync_one; rc=$?; unlock
    out="${why:-done}"
    for f in $resolved; do out+="; $f: resolved: both sides added lines, kept both"; done
    ! $committed || out="committed $(git -C "$d" rev-parse --short HEAD) ($(nfiles) files); $out"
    echo "${d##*/}: $out"
  else
    echo "${d##*/}: $why"
  fi
  case "$rc" in 0) ;; 6) conflict=true ;; 7) refused=true ;; 2) [ ${#dirs[@]} -gt 1 ] || exit 2; failed=true ;; *) failed=true ;; esac
done
if $conflict; then exit 6; elif $refused; then exit 7; elif $failed; then exit 1; fi
exit 0
