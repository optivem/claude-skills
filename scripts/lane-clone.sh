#!/usr/bin/env bash
# A lane's own clone in an implement run (optivem/claude-skills#959): every lane of a repo with two or more lanes works in
# a plain clone, so no lane sees another's uncommitted files; the main clone only combines, tests and pushes.
# Usage: lane-clone.sh make -C <main clone> --dir <scratchpad> --run <run id> --lane <n> [--skip-deps]
#          Clones the main clone's HEAD (its uncommitted files stay out) to <scratchpad>/<repo>-<n>, on a new local branch
#          <run>-<n>. origin is the main clone's GitHub URL, so owner/repo resolves, with a push URL that fails.
#          origin/<branch> is the main clone's origin/<branch> (what was pushed), never its local branch, so
#          `run.sh --changed origin/<branch>` in the clone picks the tests of the unpushed commits too.
#          core.autocrlf, core.filemode, core.longpaths, user.name and user.email are the main clone's.
#          The installed dependencies the gate needs are copied: each untracked node_modules or vendor folder of the main
#          clone with a tracked lock file in a folder above it. Fails when one cannot be copied: a Python environment, a
#          folder with absolute links, a lock file with uncommitted changes. --skip-deps copies none: install them yourself.
#          The clone's marker records what was copied (the folders, the settings file), for `delete`, and the session and
#          the heartbeat that `make` and `pick` write, for lane-cleanup.sh.
#          The clone's git files get the current date: they are hard links to the main clone's, with its old dates, and
#          Windows Storage Sense deletes files in the Temp folder whose dates are all over 7 days old when disk space is
#          low (#1110, #1117). The main clone's get that date too, since they are the same files on disk.
#          Checks the free disk space first: the clone and the copies must leave 2 GB free.
#          Prints `clone: <path>`, `branch: <name>`, `deps: <folders copied, or none>`, a `note:` line per lock file with
#          nothing installed beside it and per requirements.txt with an environment beside it, then the lines of
#          `brief.sh commit-cmd` for the worker's brief.
#          A failed make removes the folder it had created.
#        lane-clone.sh pick -C <into clone> <from clone> <sha>...
#          Cherry-picks these commits, in this order: from a lane's clone into the main clone once their review passed, or
#          into a lane's clone (from the main clone or another lane's) before a ticket that builds on them. Prints
#          `picked <sha> <new sha> <subject>` or `already <sha> <subject>` each. A conflict: the pick is aborted, prints
#          `conflict <sha> <subject>: <files>`, exit 6; the commits before it stay, the ones after it are not tried.
#          A commit that is in the history while its change is no longer in the files (reverted) is not picked again:
#          prints `reverted <sha> <subject>`, exit 5, and stops the same way. When later commits changed the same lines,
#          a revert cannot be told apart and the commit counts as `already`.
#          Before that, checks that the source clone can read its HEAD and these commits with their whole history
#          (`git fsck --connectivity-only`; a lane's clone can lose old git files, #1026). When it can't: picks nothing,
#          exit 1, prints git's first error and the fix.
#        lane-clone.sh pick --resolve -C <main clone> <lane clone> <sha>...
#          The same, but a conflict is left in place (still exit 6), for resolving it in the main clone.
#        lane-clone.sh pick --continue -C <main clone>
#          After the conflicted files are resolved and `git add`ed: commits them and records what the lane's commit
#          became, which `delete` needs (optivem/claude-skills#1037). A resolution committed any other way is not
#          recorded, so the lane's clone is kept.
#        lane-clone.sh delete -C <main clone> [--discard-ignored] <lane clone>
#          Deletes a clone that `make` made (its marker names this folder and this main clone), and nothing else. Refuses,
#          exit 3, while it has uncommitted files (whatever git is configured to hide), a stash, a git operation in
#          progress (a rebase, merge, pick, revert or bisect), or a commit that is not
#          in the main clone's pushed history (compared by patch, since a picked commit has a new SHA). The commits of
#          A pick that `pick` recorded counts once the commit it became is pushed.
#          The commits of the lane's HEAD reflog count too (one left on a detached HEAD), except one that was replaced:
#          amended away (`git commit --amend`), or rewritten (a rebase) into a commit of this lane with the same author,
#          author date and subject. A commit dropped with `git reset` still counts.
#          Refuses, exit 3, naming them, while it has ignored files other than what `make` copied there (the dependency
#          folders, the unchanged .claude/optivem.json). Build output is ignored too: look at the list, and only when all
#          of it may go, pass --discard-ignored, which prints `discarded <path>` each and deletes. Prints `deleted <path>`.
#          A known tool cache (the list `caches` below, a whole path part) does not stop it: each one is discarded and
#          printed, without the flag.
#        lane-clone.sh active --run <owner/repo#N> --since <epoch>
#          The first lane clone of that run on this computer with a commit or file changed after <epoch>, or nothing.
#        lane-clone.sh unpushed --run <owner/repo#N>
#          `<clone><TAB><sha> <subject>` per commit of the run's lane clones that is not pushed from its main clone, or
#          `<clone><TAB>check failed: <why>`.
# Exit codes: 0 ok, 1 a failure (disk space, dependencies, git), 2 bad arguments, 3 delete refused, 5 reverted, 6 a conflict.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n 's/^#  *\(Usage: \)*\(lane-clone\.sh \)/\2/p' "${BASH_SOURCE[0]}" >&2; exit 2; }
die() { echo "optivem: lane-clone.sh: $1" >&2; exit "${2:-1}"; }
reserve_kb=$((2 * 1024 * 1024))

top_of() {
  # A make that is stopped or fails removes its folder, so say that a missing path may be one (#1065).
  [ -e "$1" ] || die "$1 does not exist; if a lane-clone.sh make was to create it, that make did not finish (a timeout stopped it, or it failed) and removed its folder: run make again, in the background or with a longer timeout"
  git -C "$1" rev-parse --show-toplevel 2>/dev/null || die "$1 is not a git clone"
}
marker_of() { echo "$(git -C "$1" rev-parse --absolute-git-dir)/optivem-lane"; }
field() { [ -f "$1" ] || return 0; sed -n "s/^$2	//p" "$1"; }
# The heartbeat (optivem/claude-skills#991): a running implement rewrites it in the marker of each of its lanes' clones,
# so lane-cleanup.sh does not take their session for ended. $1 = the main clone, $2 = the folder holding the lanes' clones.
# It only appends, and the last line counts: a rewrite would lose the lines a `make` appends at the same time.
beat() {
  local m
  for m in "$2"/*/.git/optivem-lane; do
    [ -f "$m" ] && [ "$(field "$m" main)" = "$1" ] || continue
    printf 'heartbeat\t%s\n' "$(date +%s)" >>"$m" \
      || echo "optivem: lane-clone.sh: could not write the heartbeat in $m" >&2
  done
}
# $1 = a repo-relative folder, the rest lock file names: a tracked one lies in the folder holding $1 or above it
has_lock() {
  local d="$1" f; shift
  while :; do
    case "$d" in */*) d="${d%/*}" ;; *) d="" ;; esac
    for f in "$@"; do if grep -qxF -- "${d:+$d/}$f" <<<"$locks"; then return 0; fi; done
    [ -n "$d" ] || return 1
  done
}
node_locks="package-lock.json npm-shrinkwrap.json yarn.lock pnpm-lock.yaml bun.lock bun.lockb"
# Sets deps (the folders to copy, one per line) and notes.
find_deps() {
  local tracked others d l dir names installed links
  deps=""; notes=""
  tracked="$(git -C "$main" -c core.quotePath=false ls-files)" || die "git ls-files failed in $main (see above), so its lock files cannot be found"
  locks="$(grep -E '(^|/)(package-lock\.json|npm-shrinkwrap\.json|yarn\.lock|pnpm-lock\.yaml|bun\.lockb?|composer\.lock|Gemfile\.lock|poetry\.lock|uv\.lock|Pipfile\.lock)$' <<<"$tracked")" || [ $? -eq 1 ] || die "cannot search the files of $main for lock files"
  while IFS= read -r l; do
    case "$l" in requirements.txt|*/requirements.txt) ;; *) continue ;; esac
    dir="${l%requirements.txt}"
    for d in .venv venv; do
      if [ -d "$main/$dir$d" ]; then notes="${notes}note: $l has $dir$d beside it in the main clone, which is not copied; a gate that needs it must create it in the lane's clone first"$'\n'; fi
    done
  done <<<"$tracked"
  [ -n "$locks" ] || return 0
  while IFS= read -r l; do
    git -C "$main" diff --quiet HEAD -- "$l" || die "$l has uncommitted changes in $main, so its installed dependencies may not match the commit the lane starts from; commit it, or use --skip-deps and install them in the lane's clone"
  done <<<"$locks"
  others="$(git -C "$main" -c core.quotePath=false ls-files -o --directory | sed -n 's|/$||p')" || die "git ls-files failed in $main (see above), so its dependency folders cannot be found"
  while IFS= read -r d; do
    case "$d" in
      node_modules|*/node_modules) has_lock "$d" $node_locks || continue ;;
      vendor|*/vendor) has_lock "$d" composer.lock Gemfile.lock || continue ;;
      vendor/bundle|*/vendor/bundle) has_lock "$d" Gemfile.lock || continue ;;
      .venv|venv|*/.venv|*/venv) has_lock "$d" poetry.lock uv.lock Pipfile.lock || continue
        die "$d in $main is a Python environment, which does not work from a copy; use --skip-deps and install the dependencies in the lane's clone" ;;
      *) continue ;;
    esac
    links="$(find "$main/$d" -type l -exec readlink {} +)" || die "cannot read the links in $main/$d"
    if grep -qE '^(/|[A-Za-z]:)' <<<"$links"; then
      die "$d in $main has links with an absolute path, so a copy would still use the main clone; use --skip-deps and install the dependencies in the lane's clone"
    fi
    deps="$deps${deps:+$'\n'}$d"
  done <<<"$others"
  while IFS= read -r l; do
    case "$l" in */*) dir="${l%/*}/" ;; *) dir="" ;; esac
    case "${l##*/}" in
      composer.lock) names="vendor" ;;
      Gemfile.lock) continue ;;   # gems are normally installed outside the repo
      poetry.lock|uv.lock|Pipfile.lock) names=".venv venv" ;;
      *) names="node_modules" ;;
    esac
    installed=false; for d in $names; do if [ -d "$main/$dir$d" ]; then installed=true; fi; done
    $installed || notes="${notes}note: $l has nothing installed beside it in the main clone, so the lane has nothing either; a gate that needs it must install it first"$'\n'
  done <<<"$locks"
}
kb_of() { local k; k="$(du -sk "$1" | awk 'END { print $1 }')" && [[ "$k" =~ ^[0-9]+$ ]] || die "cannot read the size of $1"; echo "$k"; }
check_space() { # $1 = the folder the clone goes into
  local need free d
  need="$(git -C "$main" ls-tree -r -l HEAD | awk '{ s += $4 } END { printf "%d", s / 1024 }')"
  d="$(kb_of "$(cd "$main" && cd "$(git rev-parse --git-common-dir)" && pwd)")"; need=$((need + d))
  while IFS= read -r d; do [ -n "$d" ] || continue; d="$(kb_of "$main/$d")"; need=$((need + d)); done <<<"$deps"
  free="$(df -Pk "$1" | awk 'NR > 1 { for (i = 2; i <= NF; i++) if ($i ~ /^[0-9]+%$/) { print $(i - 1); exit } }')" || free=""
  [[ "$free" =~ ^[0-9]+$ ]] || die "cannot read the free disk space of $1"
  [ "$free" -ge $((need + reserve_kb)) ] || die "too little disk space in $1: the clone needs ~$((need / 1024)) MB and 2048 MB must stay free, but only $((free / 1024)) MB is free; delete old clones or free some space, then try again"
}
make_clone() {
  local dir="" run="" lane="" skip=false url repo branch path key v d head settings=""
  while [ $# -gt 0 ]; do
    case "$1" in
      -C) [ $# -ge 2 ] || usage; main="$2"; shift 2 ;;
      --dir) [ $# -ge 2 ] || usage; dir="$2"; shift 2 ;;
      --run) [ $# -ge 2 ] || usage; run="$2"; shift 2 ;;
      --lane) [ $# -ge 2 ] || usage; lane="$2"; shift 2 ;;
      --skip-deps) skip=true; shift ;;
      *) usage ;;
    esac
  done
  [ -n "$main" ] && [ -n "$dir" ] && [ -n "$run" ] && [[ "$lane" =~ ^[1-9][0-9]*$ ]] || usage
  main="$(top_of "$main")"
  [ ! -f "$(marker_of "$main")" ] || die "$main is a lane's clone itself; name the main clone"
  [ -d "$dir" ] || die "no folder $dir"
  url="$(git -C "$main" remote get-url origin 2>/dev/null)" || die "$main has no origin remote"
  head="$(git -C "$main" rev-parse --verify -q HEAD)" || die "$main has no commit"
  repo="${url%/}"; repo="${repo##*/}"; repo="${repo##*:}"; repo="${repo%.git}"
  branch="$(printf '%s' "$run" | tr -cs 'A-Za-z0-9' '-')"; branch="${branch#-}"; branch="${branch%-}-$lane"
  dir="$(cd "$dir" && pwd)"; path="$dir/$repo-$lane"
  [ ! -e "$path" ] || die "$path exists already; use another --lane number, or delete it with lane-clone.sh delete"
  deps=""; notes=""; $skip || find_deps
  check_space "$dir"

  mkdir "$path"; made="$path"; trap 'rm -rf -- "$made"' EXIT   # only until make has succeeded
  set --
  for key in core.autocrlf core.longpaths; do   # what the checkout itself needs
    v="$(git -C "$main" config --get "$key")" || continue
    set -- "$@" -c "$key=$v"
  done
  git clone -q "$@" "$main" "$path" || die "git clone of $main failed (see above)"
  # Afterwards, in the config itself: git clone sets core.filemode by its own probe of the disk.
  for key in core.autocrlf core.filemode core.longpaths user.name user.email; do
    if v="$(git -C "$main" config --get "$key")"; then git -C "$path" config --replace-all "$key" "$v"; fi
  done
  git -C "$path" remote set-url origin "$url"
  git -C "$path" remote set-url --push origin "DISABLED-lane-clone"
  pushed_origin "$main" "$path"
  # Only the objects are hard links; the other git files were just written.
  find "$path/.git/objects" -type f -exec touch -c {} + || die "cannot give the git files in $path/.git/objects the current date (see above), so a cleanup of old temp files could delete them during the run"
  git -C "$path" switch -q -c "$branch" "$head"
  # A settings file the main clone does not track would silently change the commit command: take it along, out of git's sight.
  if [ -f "$main/.claude/optivem.json" ] && [ ! -e "$path/.claude/optivem.json" ]; then
    mkdir -p "$path/.claude"; cp "$main/.claude/optivem.json" "$path/.claude/optivem.json"; echo "/.claude/optivem.json" >>"$path/.git/info/exclude"
    settings="$(git hash-object --no-filters "$path/.claude/optivem.json")" || die "cannot read $path/.claude/optivem.json"
  fi
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    mkdir -p "$(dirname "$path/$d")"; cp -RPp "$main/$d" "$path/$d" || die "copying $d from $main failed (see above)"
  done <<<"$deps"
  path="$(top_of "$path")"
  printf 'path\t%s\nmain\t%s\nbranch\t%s\nrun\t%s\n' "$path" "$main" "$branch" "$run" >"$(marker_of "$path")"
  if [ -n "$settings" ]; then printf 'settings\t%s\n' "$settings" >>"$(marker_of "$path")"; fi
  while IFS= read -r d; do
    if [ -n "$d" ]; then printf 'dep\t%s\n' "$d" >>"$(marker_of "$path")"; fi
  done <<<"$deps"
  v="$(bash "$here/brief.sh" commit-cmd -C "$path" --lanes 1)" || die "brief.sh commit-cmd failed for $path (see above)"
  if [ -n "${CLAUDE_CODE_SESSION_ID:-}" ]; then printf 'session\t%s\n' "$CLAUDE_CODE_SESSION_ID" >>"$(marker_of "$path")"; fi
  beat "$main" "$dir"
  trap - EXIT
  echo "clone: $path"; echo "branch: $branch"
  if $skip; then echo "deps: skipped (--skip-deps): install what the gate needs in the clone first"
  else echo "deps: $(if [ -n "$deps" ]; then paste -sd ' ' - <<<"$deps"; else echo none; fi)"; fi
  printf '%s' "$notes"
  printf '%s\n' "$v"
}
# A clone's origin/<branch> is the source's local branch, unpushed commits and all, so a diff against it finds nothing
# (optivem/claude-skills#1054). Takes the main clone's remote-tracking refs instead. $1 = main clone, $2 = the clone.
pushed_origin() {
  local ref head
  while IFS= read -r ref; do
    [ -z "$ref" ] || git -C "$2" update-ref --no-deref -d "$ref" || die "cannot remove $ref in $2"
  done <<<"$(git -C "$2" for-each-ref --format='%(refname)' refs/remotes/origin)"
  git -C "$2" fetch -q --no-tags "$1" '+refs/remotes/origin/*:refs/remotes/origin/*' || die "cannot read what $1 has pushed (see above)"
  # origin/HEAD came along as a plain ref: make it name the branch again
  git -C "$2" update-ref --no-deref -d refs/remotes/origin/HEAD || die "cannot remove origin/HEAD in $2"
  head="$(git -C "$1" symbolic-ref -q refs/remotes/origin/HEAD)" || head="refs/remotes/origin/$(git -C "$1" rev-parse --abbrev-ref HEAD)"
  if git -C "$2" rev-parse -q --verify "$head" >/dev/null; then
    git -C "$2" symbolic-ref refs/remotes/origin/HEAD "$head" || die "cannot set origin/HEAD in $2"
  fi
}
# $1 = a clone, $2 = a commit in its history: would applying it again cleanly change the files? A conflict: cannot tell.
reverted() {
  local out rc=0 head
  out="$(git -C "$1" merge-tree --write-tree --merge-base="$2~1" HEAD "$2")" || rc=$?
  [ "$rc" -le 1 ] || die "git merge-tree failed in $1 (see above; it needs git 2.40 or newer)"
  head="$(git -C "$1" rev-parse 'HEAD^{tree}')"
  [ "$rc" -eq 0 ] && [ "${out%%$'\n'*}" != "$head" ]
}
# Commits the resolved conflict that `pick --resolve` left, and records it. Only that commit: its state file names it.
continue_pick() {
  local into gd state full record files new out
  [ "${1:-}" = -C ] && [ $# -eq 2 ] || usage
  into="$(top_of "$2")"; gd="$(git -C "$into" rev-parse --absolute-git-dir)"; state="$gd/optivem-pick"
  [ -f "$state" ] || die "no pick to continue in $into: pick --resolve left no conflict there"
  IFS=$'\t' read -r full record <"$state" || die "cannot read $state"
  [ "$(git -C "$into" rev-parse -q --verify CHERRY_PICK_HEAD)" = "$full" ] ||
    die "the pick of $full is no longer in progress in $into (aborted, or committed by hand), so nothing is recorded; run pick --resolve again"
  files="$(git -C "$into" diff --name-only --diff-filter=U | paste -sd ' ' -)"
  [ -z "$files" ] || die "unresolved files in $into: $files; resolve them and git add them first"
  out="$(GIT_EDITOR=true git -C "$into" -c rerere.enabled=false cherry-pick --continue 2>&1)" ||
    die "git cherry-pick --continue failed in $into, so nothing is recorded: $out"
  new="$(git -C "$into" rev-parse HEAD)"
  printf '%s\t%s\n' "$full" "$new" >>"$record" || die "picked, but it could not be recorded in $record"
  rm -f "$state"
  echo "picked $(git -C "$into" rev-parse --short "$full") $(git -C "$into" rev-parse --short HEAD) $(git -C "$into" log -1 --format=%s)"
}
pick() {
  local into="" from="" gd marker sha full subject files new out record="" resolve=false
  if [ "${1:-}" = --continue ]; then shift; continue_pick "$@"; return; fi
  if [ "${1:-}" = --resolve ]; then resolve=true; shift; fi
  [ "${1:-}" = -C ] && [ $# -ge 4 ] || usage
  into="$(top_of "$2")"; from="$(top_of "$3")"; shift 3
  gd="$(git -C "$into" rev-parse --absolute-git-dir)"
  for f in CHERRY_PICK_HEAD MERGE_HEAD REVERT_HEAD rebase-merge rebase-apply; do
    [ ! -e "$gd/$f" ] || die "$into has a git operation in progress ($f); finish or abort it first"
  done
  git -C "$into" symbolic-ref -q HEAD >/dev/null || die "$into is on no branch, so a picked commit would be lost"
  marker="$(marker_of "$from")"
  if [ -f "$marker" ] && [ "$(field "$marker" main)" = "$into" ]; then record="$marker-picked"; fi
  if [ -f "$marker" ]; then beat "$(field "$marker" main)" "$(dirname "$from")"
  elif [ -f "$(marker_of "$into")" ]; then beat "$(field "$(marker_of "$into")" main)" "$(dirname "$into")"; fi
  ! $resolve || [ -n "$record" ] || die "--resolve is for picking a lane's clone into its main clone; resolve this one in the lane's clone"
  # Every commit is checked before the first one is picked.
  readable "$from" "$into" "$@"
  for sha in "$@"; do
    full="$(git -C "$from" rev-parse --verify -q "$sha^{commit}")" || die "$sha is no commit of $from"
    [ "$(git -C "$from" rev-list --parents -n 1 "$full" | wc -w)" -eq 2 ] || die "$sha is a merge or a first commit; only a plain commit can be picked"
    git -C "$into" fetch -q --no-tags "$from" "$full" || die "cannot read $sha from $from"
  done
  for sha in "$@"; do
    full="$(git -C "$from" rev-parse "$sha^{commit}")"; subject="$(git -C "$from" log -1 --format=%s "$full")"
    if git -C "$into" merge-base --is-ancestor "$full" HEAD || [ "$(git -C "$into" cherry HEAD "$full" "$full~1" | cut -c1)" = "-" ]; then
      if reverted "$into" "$full"; then echo "reverted $sha $subject: it is in the history of $into, but its change is no longer in the files; not picked again"; exit 5; fi
      echo "already $sha $subject"; continue
    fi
    if ! out="$(git -C "$into" -c rerere.enabled=false cherry-pick "$full" 2>&1)"; then
      files="$(git -C "$into" diff --name-only --diff-filter=U | paste -sd ' ' -)"
      if $resolve && [ -n "$files" ]; then
        printf '%s\t%s\n' "$full" "$record" >"$gd/optivem-pick" || die "cannot write $gd/optivem-pick"
        echo "conflict $sha $subject: $files"
        echo "resolve them in $into and git add them, then: lane-clone.sh pick --continue -C $into"
        exit 6
      fi
      if [ -e "$gd/CHERRY_PICK_HEAD" ]; then
        git -C "$into" cherry-pick --abort || die "$sha did not apply and git cherry-pick --abort failed in $into; run it there"
      fi
      if [ -n "$files" ]; then echo "conflict $sha $subject: $files"; exit 6; fi
      die "$sha ($subject) could not be picked into $into: $out"
    fi
    new="$(git -C "$into" rev-parse HEAD)"
    if [ -n "$record" ]; then printf '%s\t%s\n' "$full" "$new" >>"$record"; fi
    echo "picked $sha $(git -C "$into" rev-parse --short HEAD) $subject"
  done
}
# $1 = the source clone, $2 = the other clone of the repo, the rest the commits to be picked: dies, naming the fix, when
# $1 cannot read its HEAD or one of them, history included (optivem/claude-skills#1026). A commit that does not resolve is
# left to pick's own "is no commit of": with HEAD readable, it is most likely a wrong SHA.
readable() {
  local from="$1" other="$2" sha full out main roots="HEAD" src dst; shift 2
  for sha in "$@"; do
    if full="$(git -C "$from" rev-parse --verify -q "$sha^{commit}" 2>/dev/null)"; then roots="$roots $full"; fi
  done
  # shellcheck disable=SC2086  # one word per commit
  if out="$(git -C "$from" fsck --connectivity-only --no-dangling --no-progress $roots 2>&1)"; then return 0; fi
  main="$(field "$(marker_of "$from")" main)"
  src="$(git -C "${main:-$other}" rev-parse --path-format=absolute --git-common-dir)" || die "cannot find the git folder of ${main:-$other}"
  dst="$(git -C "$from" rev-parse --path-format=absolute --git-common-dir)" || die "cannot find the git folder of $from"
  die "$from cannot read its commits, so nothing was picked ($(grep -m1 . <<<"$out")). Fix: copy the missing files from $src/objects into $dst/objects (cp -Rn \"$src/objects/.\" \"$dst/objects\"), check with git -C \"$from\" fsck --connectivity-only, then pick again"
}
# commit $1 of the main clone's object store is in its pushed history: itself, or a commit with the same patch
pushed() {
  git -C "$main" merge-base --is-ancestor "$1" "$up" && return 0
  [ "$(git -C "$main" rev-list --parents -n 1 "$1" | wc -w)" -eq 2 ] || return 1
  [ "$(git -C "$main" cherry "$up" "$1" "$1~1" | cut -c1)" = "-" ]
}
# Test and lint tools make these again, so deleting one loses no work (optivem/claude-skills#1063). Fixed in the script,
# never a setting: a wrong entry would delete work.
caches=".phpunit.cache .phpunit.result.cache .pytest_cache __pycache__ .mypy_cache .ruff_cache"
# Sets ignored and cached: what git ignores in the lane, apart from what `make` copied there (its marker), one path per
# line; cached holds the paths with a known tool cache as a part, ignored all others.
find_ignored() {
  local kept="" d h entry inner
  while IFS= read -r d; do if [ -n "$d" ]; then kept="$kept$d/"$'\n'; fi; done <<<"$(field "$marker" dep)"
  h="$(field "$marker" settings)"
  if [ -n "$h" ] && [ -f "$lane/.claude/optivem.json" ]; then
    d="$(git hash-object --no-filters "$lane/.claude/optivem.json")" || die "cannot read $lane/.claude/optivem.json"
    [ "$d" != "$h" ] || kept="$kept.claude/optivem.json"$'\n'
  fi
  entry="$(git -C "$lane" -c core.quotePath=false ls-files -o -i --exclude-standard --directory --no-empty-directory)" || die "cannot list the ignored files of $lane"
  ignored=""; cached=""
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    # a folder holding a copied dependency folder, or the settings file, is listed file by file
    if [[ "$d" == */ ]] && K="$kept.claude/optivem.json" P="$d" awk 'BEGIN { n = split(ENVIRON["K"], k, "\n"); for (i = 1; i <= n; i++) if (k[i] != ENVIRON["P"] && index(k[i], ENVIRON["P"]) == 1) exit 0; exit 1 }'; then
      inner="$(git -C "$lane" -c core.quotePath=false ls-files -o -i --exclude-standard -- ":(literal)$d")" || die "cannot list the ignored files of $lane"
    else inner="$d"; fi
    inner="$(K="$kept" awk 'BEGIN { n = split(ENVIRON["K"], k, "\n") }
      { for (i = 1; i <= n; i++) if (k[i] != "" && ($0 == k[i] || (k[i] ~ /\/$/ && index($0, k[i]) == 1))) next; print }' <<<"$inner")" || die "cannot filter the ignored files of $lane"
    while IFS= read -r h; do
      [ -n "$h" ] || continue
      if is_cache "$h"; then cached="$cached${cached:+$'\n'}$h"; else ignored="$ignored${ignored:+$'\n'}$h"; fi
    done <<<"$inner"
  done <<<"$entry"
}
# $1 = a repo-relative path: is one of its parts, as a whole, the name of a known cache?
is_cache() {
  local c
  for c in $caches; do
    case "/${1%/}/" in */"$c"/*) return 0 ;; esac
  done
  return 1
}
# The checks `delete` and lane-cleanup.sh share (optivem/claude-skills#991). Each reads lane, and dies when it cannot
# tell: a check that fails never reads as clean, also where errexit is off.
# Sets changed: the uncommitted files, one per line. Both flags, so that no setting of the user
# (status.showUntrackedFiles, diff.ignoreSubmodules) hides a file; no lock is taken in a clone a worker may be using.
find_changed() {
  local out
  out="$(git --no-optional-locks -C "$lane" -c core.quotePath=false -c core.fsmonitor=false status --porcelain --untracked-files=normal --ignore-submodules=none)" || die "cannot read the status of $lane"
  changed="$(cut -c4- <<<"$out")"
}
# Sets stashes: one line per stash.
find_stashes() { stashes="$(git -C "$lane" stash list)" || die "cannot read the stashes of $lane"; }
# Sets ops: the git operations in progress in lane. Uncommitted work may be saved only there (an autostash).
find_operation() {
  local f
  ops=""
  for f in rebase-merge rebase-apply sequencer MERGE_HEAD MERGE_AUTOSTASH CHERRY_PICK_HEAD REVERT_HEAD BISECT_LOG; do
    if [ -e "$lane/.git/$f" ]; then ops="$ops${ops:+ }$f"; fi
  done
}
# Reads main, lane, marker. pushed_refs (an array) names what counts as pushed besides the upstream of main.
# Sets unpushed: the full SHA of each commit that is not in the pushed history, one per line.
find_unpushed() {
  local tips sha new list seen reflog amended live ids own
  up="$(git -C "$main" rev-parse --verify -q '@{u}')" || die "$main has no upstream branch, so what is pushed cannot be told; $lane is not deleted"
  tips="$( { git -C "$lane" rev-parse HEAD && git -C "$lane" for-each-ref --format='%(objectname)' refs/heads; } | sort -u)" || die "cannot read the branches of $lane"
  # the reflog, newest first: the entry after a "commit (amend)" one is the commit that was amended away
  reflog="$(git -C "$lane" log -g --format='%H %gs' HEAD)" || die "cannot read the reflog of $lane"
  amended="$(awk 'drop { print $1 } { drop = /^[0-9a-f]+ commit \(amend\)/ }' <<<"$reflog")"
  list="$( { echo "$tips"; cut -d ' ' -f 1 <<<"$reflog"; } | sort -u)"
  seen="$list"
  # shellcheck disable=SC2086  # one word per commit
  git -C "$main" fetch -q --no-tags "$lane" $list || die "cannot read the commits of $lane"
  # shellcheck disable=SC2086
  live="$(git -C "$main" rev-list $tips --not ${pushed_refs[@]+"${pushed_refs[@]}"})" || die "cannot list the commits of $lane"
  # shellcheck disable=SC2086
  list="$(git -C "$main" rev-list $list --not ${pushed_refs[@]+"${pushed_refs[@]}"})" || die "cannot list the commits of $lane"
  # What may replace a rewritten commit: the lane's own commits, never one that is only on the trunk (a title and a date
  # prove no pushed work, optivem/claude-skills#1037). A recorded pick stays the lane's own after it is pushed; one whose
  # commit is not pushed replaces nothing: it may be the only copy, also of itself when only the reflog still has it.
  # A pick made in the same second can be the very same commit, which is then pushed itself, so not in $list but in $seen.
  # shellcheck disable=SC2086
  own="$(git -C "$main" rev-list $tips --not ${pushed_refs[@]+"${pushed_refs[@]}"} "$up")" || die "cannot list the commits of $lane"
  if [ -f "$marker-picked" ]; then
    new="$(K="$list"$'\n'"$seen" awk -F '\t' 'BEGIN { n = split(ENVIRON["K"], k, "\n"); for (i = 1; i <= n; i++) mine[k[i]] = 1 }
      $1 in mine { became[$1] = $2 } END { for (s in became) print s "\t" became[s] }' "$marker-picked")" || die "cannot read $marker-picked"
    while IFS=$'\t' read -r sha new; do
      if [ -n "$new" ] && pushed "$new"; then own="$own"$'\n'"$sha"; fi
    done <<<"$new"
  fi
  ids=""
  if [ -n "$own" ]; then
    # shellcheck disable=SC2086
    ids="$(git -C "$main" log --no-walk --format='%an%x09%ae%x09%at%x09%s' $own)" || die "cannot list the commits of $lane"
  fi
  unpushed=""
  for sha in $list; do
    if ! grep -qx "$sha" <<<"$live"; then   # only the reflog has it: was it replaced?
      if grep -qx "$sha" <<<"$amended"; then continue; fi
      new="$(git -C "$main" log -1 --format='%an%x09%ae%x09%at%x09%s' "$sha")" || die "cannot read $sha of $lane"
      if grep -qxF -- "$new" <<<"$ids"; then continue; fi
    fi
    if pushed "$sha"; then continue; fi
    # A pick beside another change can differ in its context lines: then the commit it became counts.
    new=""; if [ -f "$marker-picked" ]; then new="$(sed -n "s/^$sha	//p" "$marker-picked" | tail -n 1)"; fi
    if [ -n "$new" ] && pushed "$new"; then continue; fi
    unpushed="$unpushed${unpushed:+$'\n'}$sha"
  done
}
delete_clone() {
  local lane marker sha left="" discard=false ignored cached changed stashes ops unpushed up
  [ "${1:-}" = -C ] && [ $# -ge 3 ] || usage
  main="$2"; shift 2
  if [ "$1" = --discard-ignored ]; then discard=true; shift; fi
  [ $# -eq 1 ] || usage
  main="$(top_of "$main")"; lane="$(top_of "$1")"; marker="$(marker_of "$lane")"
  [ -f "$marker" ] && [ "$marker" = "$lane/.git/optivem-lane" ] || die "$lane was not made by lane-clone.sh make, so it is not deleted" 3
  [ "$(field "$marker" path)" = "$lane" ] || die "$lane is not the folder its marker names ($(field "$marker" path)), so it is not deleted" 3
  [ "$(field "$marker" main)" = "$main" ] && [ "$lane" != "$main" ] || die "$lane belongs to $(field "$marker" main), not to $main, so it is not deleted" 3
  find_changed
  [ -z "$changed" ] || die "$lane has uncommitted files, so it is not deleted: $(paste -sd ' ' - <<<"$changed")" 3
  find_stashes
  [ -z "$stashes" ] || die "$lane has a stash, so it is not deleted" 3
  find_operation
  [ -z "$ops" ] || die "$lane has a git operation in progress ($ops), so it is not deleted" 3
  find_unpushed
  for sha in $unpushed; do left="$left"$'\n'"  $(git -C "$main" log -1 --format='%h %s' "$sha")"; done
  [ -z "$left" ] || die "$lane has commits that are not pushed from $main yet, so it is not deleted:$left" 3
  find_ignored
  if [ -n "$ignored" ]; then
    $discard || die "$lane has ignored files that deleting would lose, so it is not deleted; look at them, and pass --discard-ignored only when all may go:"$'\n'"$(sed 's/^/  /' <<<"$ignored")" 3
    sed 's/^/discarded /' <<<"$ignored"
  fi
  if [ -n "$cached" ]; then sed 's/^/discarded /' <<<"$cached"; fi
  rm -rf -- "$lane" && [ ! -e "$lane" ] || die "$lane could not be deleted completely (is a program still using it?)"
  echo "deleted $lane"
}
# The folders holding every session's scratchpad on this computer (lane-cleanup.sh searches the same ones).
scratch_roots() {
  if [ -n "${OPTIVEM_SCRATCH_ROOT:-}" ]; then printf '%s\n' "$OPTIVEM_SCRATCH_ROOT"; return; fi
  local t
  if [ -n "${LOCALAPPDATA:-}" ] && command -v cygpath >/dev/null; then printf '%s\n' "$(cygpath -u "$LOCALAPPDATA")/Temp/claude"; fi
  for t in "${CLAUDE_CODE_TMPDIR:-}" "${TMPDIR:-}" /tmp /private/tmp; do
    if [ -n "$t" ]; then printf '%s\n' "${t%/}/claude-$(id -u)"; fi
  done
}
# Sets lanes: the lane clones on this computer whose marker names run $1 (optivem/claude-skills#1091): `o/r#N`,
# `o-r-N` or `r-N`. One grep over all the markers, so old clones of other runs cost nothing.
run_lanes() {
  local ref="$1" root m out rc o r n
  [[ "$ref" =~ ^([^/#]+)/([^/#]+)#([0-9]+)$ ]] || die "'$ref' is not a run ref (owner/repo#N)" 2
  o="${BASH_REMATCH[1]//[^A-Za-z0-9]/[^A-Za-z0-9]+}" r="${BASH_REMATCH[2]//[^A-Za-z0-9]/[^A-Za-z0-9]+}" n="${BASH_REMATCH[3]}"
  local markers=()
  while IFS= read -r root; do
    for m in "$root"/*/scratchpad/*/.git/optivem-lane "$root"/*/*/scratchpad/*/.git/optivem-lane; do
      [ ! -f "$m" ] || markers+=("$m")
    done
  done <<<"$(scratch_roots)"
  lanes=""
  [ ${#markers[@]} -gt 0 ] || return 0
  rc=0; out="$(grep -ilE "^run[[:space:]]+($o[^A-Za-z0-9]+)?$r[^A-Za-z0-9]+$n[[:space:]]*$" "${markers[@]}")" || rc=$?
  [ "$rc" -le 1 ] || die "cannot read the markers of the lane clones (see above)"
  lanes="$(sed 's|/\.git/optivem-lane$||' <<<"$out" | sort -u)"
}
# The first lane clone of run $1 with a commit or a file changed after epoch $2, or nothing.
active_lanes() {
  local run="" since="" lane out rc
  while [ $# -gt 0 ]; do
    case "$1" in
      --run) [ $# -ge 2 ] || usage; run="$2"; shift 2 ;;
      --since) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; since="$2"; shift 2 ;;
      *) usage ;;
    esac
  done
  [ -n "$run" ] && [ -n "$since" ] || usage
  run_lanes "$run"
  while IFS= read -r lane; do
    [ -n "$lane" ] || continue
    # git's own files are not work: `make` gives the object files the current date
    rc=0; out="$(find "$lane" \( -name node_modules -o -name vendor -o -path "$lane/.git/objects" \) -prune -o -newermt "@$since" -print -quit)" || rc=$?
    if [ -n "$out" ]; then echo "$lane"; return 0; fi
    [ "$rc" -eq 0 ] || die "cannot search $lane for changed files (see above)"
  done <<<"$lanes"
}
# `<lane clone><TAB><sha> <subject>` per commit of a lane clone of run $1 that is not pushed from its main clone, or
# `<lane clone><TAB>check failed: <why>`: a check that cannot be made never reads as nothing unpushed.
unpushed_lanes() {
  local lane out rc errf
  [ "${1:-}" = --run ] && [ $# -eq 2 ] || usage
  run_lanes "$2"
  errf="$(mktemp)" || die "cannot make a temporary file"
  while IFS= read -r lane; do
    [ -n "$lane" ] || continue
    rc=0
    out="$(
      marker="$lane/.git/optivem-lane"; main="$(field "$marker" main)"
      [ -n "$main" ] && git -C "$main" rev-parse --git-dir >/dev/null || die "its main clone '$main' is not a git clone"
      find_unpushed
      for sha in $unpushed; do
        line="$(git -C "$main" log -1 --format='%h %s' "$sha")" || die "cannot read $sha"
        printf '%s\t%s\n' "$lane" "$line"
      done
    2>"$errf")" || rc=$?
    if [ "$rc" -ne 0 ]; then printf '%s\tcheck failed: %s\n' "$lane" "$(tr '\n' ' ' <"$errf")"
    elif [ -n "$out" ]; then printf '%s\n' "$out"; fi
  done <<<"$lanes"
  rm -f "$errf"
}
main=""; pushed_refs=(--remotes=origin)
# Sourced by lane-cleanup.sh for the checks above: nothing runs.
[ "${BASH_SOURCE[0]}" = "$0" ] || return 0
case "${1:-}" in
  make) shift; make_clone "$@" ;;
  pick) shift; pick "$@" ;;
  delete) shift; delete_clone "$@" ;;
  active) shift; active_lanes "$@" ;;
  unpushed) shift; unpushed_lanes "$@" ;;
  *) usage ;;
esac
