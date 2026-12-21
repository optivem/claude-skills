#!/usr/bin/env bash
# Commit, then pull and push per the repo's `branchingStrategy` (sync.sh). The plain-git default behind
# /optivem:commit; it takes the same arguments as a custom `commitCommand`.
#
# Usage: commit.sh [--repo <name|path>] [--paths "<paths>"] [--paths-from <file|->] [--all] [--include-untracked] [--no-push] [--files-only] [--yes] ["message"]
#   (default)            the current repo
#   --repo <name|path>   that repo: a folder, or a repo name under the workspace root
#   --paths "<paths>"    stage and commit only these paths (space- or newline-separated; a surgical commit)
#   --paths-from <file>  the same, one path per line from a file (or - for stdin): no command-line length limit
#   --all                every git repo in the workspace (ignored with --repo or --paths)
#   --include-untracked  also stage untracked files (otherwise only tracked ones: git add -u)
#   --no-push            commit locally only, no pull or push (sync.sh); for a review before pushing
#   --files-only         refuse a --paths entry that is a directory (it would sweep in another lane's edits; use with 2+ lanes)
#   --yes                accepted for compatibility with commitCommand; this script never asks
# A repo with nothing to commit is still synced. A message is required when a repo has changes.
# The commit runs under a per-clone lock (a directory under .git) shared with sync.sh, so parallel runs in one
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
# One line per repo on stdout. Exit codes as sync.sh: 0 ok, 1 failed, 2 bad arguments, 6 a conflict (aborted,
# the commit stays local), 7 refused (commit on <main> with a PR strategy, or a push sync.sh refuses). A pull conflict
# where both sides only added lines is resolved by sync.sh (both kept, the remote's lines first) and pushed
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
# Per-clone lock around the commit, shared with sync.sh (same lock, same rules; see there), so parallel lanes in
# one clone never commit, pull or push at once (optivem/claude-skills#187).
. "$here/lock.sh"
trap unlock EXIT
default_branch() {
  local b
  b="$(git -C "$d" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)" && { echo "${b#origin/}"; return; }
  for b in main master; do git -C "$d" rev-parse -q --verify "refs/remotes/origin/$b" >/dev/null && { echo "$b"; return; }; done
  echo main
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
    out="$(bash "$here/sync.sh" --autostash "$d")"; rc=$?
    ! $committed || why="committed $(git -C "$d" rev-parse --short HEAD) ($(nfiles) files); "
    echo "${d##*/}: $why${out#*: }"
  else
    echo "${d##*/}: $why"
  fi
  case "$rc" in 0) ;; 6) conflict=true ;; 7) refused=true ;; 2) [ ${#dirs[@]} -gt 1 ] || exit 2; failed=true ;; *) failed=true ;; esac
done
if $conflict; then exit 6; elif $refused; then exit 7; elif $failed; then exit 1; fi
exit 0
