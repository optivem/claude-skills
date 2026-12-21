#!/usr/bin/env bash
# Pull then push without committing, following each repo's `branchingStrategy` setting.
#
# Usage: sync.sh [--all] [--autostash] [--hold "<who>" | --stuck "<ref>" --who "<who>"
#                | --release [--who "<who>"] [--accepted "<ref>..."] [--no-push]] [repo-dir]
#   (default)    the repo at repo-dir (default: the current directory)
#   --all        every git repo in the workspace (workspace.sh)
#   --autostash  integrate even with uncommitted changes, stashing them around the pull (commit.sh uses it);
#                without it a repo with uncommitted changes to tracked files is skipped
#   --hold "<who>"  hold the clone's pushes and pulls (optivem/claude-skills#575, #660): write <who> to
#                <git dir>/optivem-push-hold and exit; while it is there every sync (and commit.sh, which syncs) neither
#                pulls nor pushes, and its line says `pull held by <who>`. /optivem:implement holds a clone while its
#                workers commit with --no-push, so a worker that drops the flag, or another session's commit, can't push
#                the run's unreviewed commits, nor rebase them mid-run onto what origin got meanwhile.
#   --release    lift the hold (remove that file), then sync as usual (pull and push): the only integration point
#   --who "<who>"   with --release: lift only <who>'s own hold; another holder's hold is left and the release refused
#                (exit 3), so one run's release never pushes another run's held commits. --hold refuses (exit 3) a clone
#                another holder already holds, rather than overwrite its hold (optivem/claude-skills#689). The hold file
#                is in the clone's common git dir (like optivem.lock and optivem-owner), so a linked worktree sees it too.
#   --stuck "<ref>" --who "<who>"  record <ref> (owner/repo#N) in <who>'s hold as a ticket the run marked stuck
#                (optivem/claude-skills#772); exit 1 when there is no hold, 3 when it is another holder's.
#   --accepted "<ref>..."  with --release: the refs the run accepted (gate and review passed; owner/repo#N, space- or
#                comma-separated, anything else a usage error); an unpushed commit
#                that names none of them is refused like a stuck ticket's.
#   --no-push    with --release: lift the hold only, never pull or push; the unpushed commits stay local (counted on
#                the line). stuck.md uses it, so a stuck ticket's commit is saved and dropped before anything pushes.
#   A --release that would push refuses (exit 4, the hold kept, nothing pulled or pushed) while a commit not on origin
#   names a ref recorded with --stuck, or, with --accepted, names none of the accepted refs; its line names each such
#   commit (`<sha> <subject>`). Save it with stuck-branch.sh and drop it, then release again.
#
# Per strategy (the remote is origin, <main> is its default branch):
#   trunk-based         pull --rebase; push, never force. A branch without an upstream is pushed with `push -u origin <branch>`.
#   scaled-trunk-based  on a branch: rebase origin/<main> (after taking new commits from origin/<branch>);
#                       push; when the rebase rewrote pushed commits, --force-with-lease, and only to a branch
#                       whose remote commits are all yours.
#   feature-branching   on a branch: merge origin/<branch> and origin/<main> in; push, never force.
#   With either PR strategy, <main> itself is only pulled: local commits on it are refused (they go in by PR).
# A conflict is never resolved, with one exception: a pull --rebase conflict where every conflicted hunk is both sides
# only adding lines at the same place keeps both, the remote's lines first, and the line names each such file
# (`<file>: resolved: both sides added lines, kept both`, optivem/claude-skills#813). Any other conflict aborts the rebase
# or merge, leaves the repo as it was and names the files. With nothing new on the upstream, trunk-based pushes without a
# rebase, so a merge commit made by hand is kept.
# Runs under a per-clone lock shared with commit.sh (optivem/claude-skills#187). A rebase state left holding
# only an autostash already in HEAD fails the repo with the exact fix to run; it is never cleaned up here.
# Never force-pushes <main>, master or main.
#
# One line per repo on stdout: <repo>: <what happened>.
# Exit codes: 0 ok (skipped repos included), 1 a repo failed, 2 bad arguments, 3 another holder's hold (--hold,
# --release --who, --stuck), 4 a release refused for a stuck or not-accepted ticket's commit, 6 a conflict (rebase or merge aborted), 7 a push was refused (local commits on <main> with a
# PR strategy, or a branch that isn't yours).
# With several repos: 6 if any conflicted, else 7 if any was refused, else 1 if any failed.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '4,51p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

all=false autostash=false hold="" release=false relwho="" stuck="" accepted="" accepted_set=false nopush=false
while [ $# -gt 0 ]; do
  case "$1" in
    --all) all=true; shift ;;
    --autostash) autostash=true; shift ;;
    --hold) [ -n "${2:-}" ] || usage; hold="$2"; shift 2 ;;
    --release) release=true; shift ;;
    --who) [ -n "${2:-}" ] || usage; relwho="$2"; shift 2 ;;
    --stuck) [ -n "${2:-}" ] || usage; stuck="$2"; shift 2 ;;
    --accepted) [ $# -ge 2 ] || usage; accepted="$2"; accepted_set=true; shift 2 ;;
    --no-push) nopush=true; shift ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) break ;;
  esac
done
[ $# -le 1 ] || usage
dir="${1:-.}"
{ [ -n "$hold" ] && { $release || $all; }; } && usage
{ [ -n "$stuck" ] && { $release || $all || [ -n "$hold" ] || [ -z "$relwho" ]; }; } && usage
{ [ -n "$relwho" ] && ! $release && [ -z "$stuck" ]; } && usage
{ { $accepted_set || $nopush; } && ! $release; } && usage
# --accepted: owner/repo#N refs, space- or comma-separated; any other entry is a usage error, never a silent
# not-accepted refusal of every commit (optivem/claude-skills#875).
accepted="${accepted//,/ }"
for ref in $accepted; do
  [[ "$ref" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[0-9]+$ ]] || { echo "optivem: --accepted takes owner/repo#N refs, space- or comma-separated; not a ref: $ref" >&2; exit 2; }
done

# git in a repo, quiet on success; its output goes to stderr.
g() { git -C "$d" "$@" >&2; }
# A path inside the repo's git dir (git prints it relative to the repo, not to the current directory).
git_path() { local p; p="$(git -C "$d" rev-parse --git-path "$1")" || return; case "$p" in /*|[A-Za-z]:*) echo "$p" ;; *) echo "$d/$p" ;; esac; }
# The push hold lives in the clone's common git dir, like the lock and the owner marker (lock.sh): `--git-path` would
# give a linked worktree its own private file, so a commit there never saw the clone's hold (optivem/claude-skills#689).
hold_path() { local gd; gd="$(cd "$d" && cd "$(git rev-parse --git-common-dir)" && pwd)" || return; echo "$gd/optivem-push-hold"; }
holder() { head -n1 "$1" 2>/dev/null | tr -d '\r'; }
in_rebase() { [ -d "$(git_path rebase-merge)" ] || [ -d "$(git_path rebase-apply)" ]; }
# Per-clone lock (optivem/claude-skills#187): commit.sh and sync.sh take it around commit, pull and push, so
# parallel lanes in one clone never run git's rebase at once. A lock file in the clone's git dir (see lock.sh); a lock whose
# process is gone, or still held after OPTIVEM_LOCK_STALE seconds (default 120) of waiting, is taken over.
. "$here/lock.sh"
trap unlock EXIT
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
default_branch() {
  local b
  b="$(git -C "$d" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)" && { echo "${b#origin/}"; return; }
  for b in main master; do has_ref "refs/remotes/origin/$b" && { echo "$b"; return; }; done
  echo main
}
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

if $all; then
  list="$(bash "$here/workspace.sh" "$dir")" || exit 1
  mapfile -t dirs < <(cut -d' ' -f2- <<<"$list")
else
  top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || { echo "optivem: '$dir' is not in a git repo" >&2; exit 1; }
  dirs=("$top")
fi

if [ -n "$hold" ]; then
  d="${dirs[0]}"; f="$(hold_path)" || exit 1
  if [ -f "$f" ] && [ -n "$(holder "$f")" ] && [ "$(holder "$f")" != "$hold" ]; then
    echo "${d##*/}: refused: already held by $(holder "$f") ($f); a second hold would let one run's release push the other's commits. Work elsewhere, or, if that run is gone (preflight's push-hold warning), lift it with sync.sh --release"
    exit 3
  fi
  # The same holder holding again keeps the file, so its --stuck lines stay.
  [ -f "$f" ] && [ "$(holder "$f")" = "$hold" ] || printf '%s\n' "$hold" >"$f" || { echo "${d##*/}: failed: can't write $f"; exit 1; }
  echo "${d##*/}: pushes and pulls held by $hold ($f); lift with sync.sh --release"; exit 0
fi
if [ -n "$stuck" ]; then
  d="${dirs[0]}"; f="$(hold_path)" || exit 1
  [ -f "$f" ] || { echo "${d##*/}: failed: no push hold to record $stuck in ($f); hold the clone first"; exit 1; }
  [ "$(holder "$f")" = "$relwho" ] || { echo "${d##*/}: refused: held by $(holder "$f"), not $relwho ($f)"; exit 3; }
  grep -qxF "stuck $stuck" "$f" || printf 'stuck %s\n' "$stuck" >>"$f" || { echo "${d##*/}: failed: can't write $f"; exit 1; }
  echo "${d##*/}: $stuck marked stuck in the hold of $relwho; a --release that would push refuses its commits"; exit 0
fi

# names_ref <message> <ref>: the message names owner/repo#N, not owner/repo#N0.
names_ref() { local re; re="$(printf '%s' "$2" | sed 's/[][\.^$*+?(){}|]/\\&/g')"; grep -qE -- "${re}([^0-9]|\$)" <<<"$1"; }
# The commits not on origin that a release must not push (optivem/claude-skills#772): one naming a stuck ref recorded
# in the hold file $1, or, with --accepted, one naming none of the accepted refs. Prints `<sha> <subject>` per commit.
unaccepted() {
  local f="$1" sha msg ref bad stucks
  stucks="$( { [ -f "$f" ] && sed -n 's/^stuck //p' "$f" | tr -d '\r'; } || true)"
  { [ -n "$stucks" ] || $accepted_set; } || return 0
  for sha in $(git -C "$d" rev-list --reverse HEAD --not --remotes=origin 2>/dev/null); do
    msg="$(git -C "$d" log -1 --format=%B "$sha")"; bad=false
    for ref in $stucks; do names_ref "$msg" "$ref" && bad=true; done
    if ! $bad && $accepted_set; then
      bad=true; for ref in $accepted; do names_ref "$msg" "$ref" && bad=false; done
    fi
    $bad && git -C "$d" log -1 --format='%h %s' "$sha"
  done
}

conflict=false refused=false failed=false other=false held_back=false
for d in "${dirs[@]}"; do
  [ -n "$d" ] || continue
  if $release; then
    f="$(hold_path)" || f=""
    if [ -n "$relwho" ] && [ -f "$f" ] && [ "$(holder "$f")" != "$relwho" ]; then
      echo "${d##*/}: refused: held by $(holder "$f"), not $relwho ($f); not pulled or pushed, that run releases it"; other=true; continue
    fi
    if $nopush; then
      [ -z "$f" ] || rm -f "$f"
      n="$(git -C "$d" rev-list --count HEAD --not --remotes=origin 2>/dev/null || echo 0)"
      echo "${d##*/}: hold lifted, not pulled or pushed (--no-push); $n unpushed commit(s) stay local"; continue
    fi
    bad="$(unaccepted "$f")"
    if [ -n "$bad" ]; then
      echo "${d##*/}: refused: not pulled or pushed, the hold kept: unpushed commit(s) of a stuck or not-accepted ticket: $(paste -sd ';' - <<<"$bad" | sed 's/;/; /g'). Save each with stuck-branch.sh save and drop it, then release again (or lift with --release --no-push)"
      held_back=true; continue
    fi
    [ -z "$f" ] || rm -f "$f"
  fi
  resolved=""
  lock; sync_one; rc=$?; unlock
  note=""; for f in $resolved; do note+="; $f: resolved: both sides added lines, kept both"; done
  echo "${d##*/}: ${why:-done}$note"
  case "$rc" in 0) ;; 6) conflict=true ;; 7) refused=true ;; *) failed=true ;; esac
done
if $conflict; then exit 6; elif $refused; then exit 7; elif $failed; then exit 1; elif $held_back; then exit 4; elif $other; then exit 3; fi
exit 0
