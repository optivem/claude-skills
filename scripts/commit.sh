#!/usr/bin/env bash
# Commit, then pull and push per the repo's `branchingStrategy` (sync.sh). The plain-git default behind
# /optivem:commit; it takes the same arguments as a custom `commitCommand`.
#
# Usage: commit.sh [--repo <name|path>] [--paths "<paths>"] [--all] [--include-untracked] [--no-push] [--yes] ["message"]
#   (default)            the current repo
#   --repo <name|path>   that repo: a folder, or a repo name under the workspace root
#   --paths "<paths>"    stage and commit only these paths (space-separated; a surgical commit)
#   --all                every git repo in the workspace (ignored with --repo or --paths)
#   --include-untracked  also stage untracked files (otherwise only tracked ones: git add -u)
#   --no-push            commit locally only, no pull or push (sync.sh); for a review before pushing
#   --yes                accepted for compatibility with commitCommand; this script never asks
# A repo with nothing to commit is still synced. A message is required when a repo has changes.
# The commit runs under a per-clone lock (a directory under .git) shared with sync.sh, so parallel runs in one
# clone take turns (optivem/claude-skills#187).
# With scaled-trunk-based or feature-branching, committing on <main> is refused: switch to a work branch
# (issue-<N>-<slug> or feature/<N>-<slug>) first.
#
# One line per repo on stdout. Exit codes as sync.sh: 0 ok, 1 failed, 2 bad arguments, 6 a conflict (aborted,
# the commit stays local), 7 refused (commit on <main> with a PR strategy, or a push sync.sh refuses).
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '5,20p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

repo="" paths="" all=false untracked=false nopush=false msg=""
while [ $# -gt 0 ]; do
  case "$1" in
    --repo) [ -n "${2:-}" ] || usage; repo="$2"; shift 2 ;;
    --paths) [ -n "${2:-}" ] || usage; paths="$2"; shift 2 ;;
    --all) all=true; shift ;;
    --include-untracked) untracked=true; shift ;;
    --no-push) nopush=true; shift ;;
    --yes) shift ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) [ -z "$msg" ] || usage; msg="$1"; shift ;;
  esac
done
read -r -a pathv <<<"$paths"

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
# Per-clone lock around the commit, shared with sync.sh (same lock, same rules; see there), so parallel lanes in
# one clone never commit, pull or push at once (optivem/claude-skills#187).
lock_dir=""
lock() {
  local gd start pid
  gd="$(cd "$d" && cd "$(git rev-parse --git-common-dir)" && pwd)" || return 0
  lock_dir="$gd/optivem.lock"; start="$(date +%s)"
  until mkdir "$lock_dir" 2>/dev/null; do
    pid="$(cat "$lock_dir/pid" 2>/dev/null)" || pid=""
    if { [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; } || [ $(($(date +%s) - start)) -ge "${OPTIVEM_LOCK_STALE:-120}" ]; then
      echo "optivem: taking over the stale lock $lock_dir" >&2
      mv "$lock_dir" "$lock_dir.stale.$$" 2>/dev/null && rm -rf "$lock_dir.stale.$$"
      continue
    fi
    sleep 0.2
  done
  echo "$$" >"$lock_dir/pid"
}
unlock() { [ -z "$lock_dir" ] || rm -rf "$lock_dir"; lock_dir=""; }
trap unlock EXIT
default_branch() {
  local b
  b="$(git -C "$d" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)" && { echo "${b#origin/}"; return; }
  for b in main master; do git -C "$d" rev-parse -q --verify "refs/remotes/origin/$b" >/dev/null && { echo "$b"; return; }; done
  echo main
}

# Stage and commit one repo. Returns 0 (committed or nothing to commit), 1, 2 or 7; sets why.
commit_one() {
  local branch strategy changes
  why=""
  branch="$(git -C "$d" symbolic-ref -q --short HEAD)" || { why="failed: detached HEAD; check out a branch first"; return 1; }
  if [ ${#pathv[@]} -gt 0 ]; then
    changes="$(git -C "$d" status --porcelain -- "${pathv[@]}")"
  elif $untracked; then
    changes="$(git -C "$d" status --porcelain)"
  else
    changes="$(git -C "$d" status --porcelain --untracked-files=no)"
  fi
  [ -n "$changes" ] || return 0
  [ -n "$msg" ] || { why="failed: has changes but no commit message was given"; return 2; }
  strategy="$(bash "$here/config.sh" "$d" | jq -r '.branchingStrategy // "trunk-based"' | tr -d '\r')"
  if [ "$strategy" != trunk-based ] && [ "$branch" = "$(default_branch)" ]; then
    why="refused: branchingStrategy is $strategy, so nothing is committed on $branch; switch to a work branch first (git switch -c issue-<N>-<slug>)"
    return 7
  fi
  if [ ${#pathv[@]} -gt 0 ]; then
    # Stage only paths git can still match (on disk or in the index): a path already removed with `git rm`
    # is staged and would make `git add` fail with "pathspec did not match" (optivem/claude-skills#82).
    local addv=() p
    for p in "${pathv[@]}"; do
      if [ -e "$d/$p" ] || [ -n "$(git -C "$d" ls-files -- "$p")" ]; then addv+=("$p"); fi
    done
    { [ ${#addv[@]} -eq 0 ] || g add -A -- "${addv[@]}"; } && g commit -q -m "$msg" -- "${pathv[@]}" \
      || { why="failed: git add/commit"; return 1; }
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
    if $committed; then echo "${d##*/}: committed $(git -C "$d" rev-parse --short HEAD); not pushed (--no-push)"
    else echo "${d##*/}: nothing to commit; not synced (--no-push)"; fi
  elif [ "$rc" -eq 0 ]; then
    out="$(bash "$here/sync.sh" --autostash "$d")"; rc=$?
    ! $committed || why="committed $(git -C "$d" rev-parse --short HEAD); "
    echo "${d##*/}: $why${out#*: }"
  else
    echo "${d##*/}: $why"
  fi
  case "$rc" in 0) ;; 6) conflict=true ;; 7) refused=true ;; 2) [ ${#dirs[@]} -gt 1 ] || exit 2; failed=true ;; *) failed=true ;; esac
done
if $conflict; then exit 6; elif $refused; then exit 7; elif $failed; then exit 1; fi
exit 0
