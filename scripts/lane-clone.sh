#!/usr/bin/env bash
# A lane's own clone in an implement run (optivem/claude-skills#959): every lane of a repo with two or more lanes works in
# a plain clone, so no lane sees another's uncommitted files; the main clone only combines, tests and pushes.
# Usage: lane-clone.sh make -C <main clone> --dir <scratchpad> --run <run id> --lane <n> [--skip-deps]
#          Clones the main clone's HEAD (its uncommitted files stay out) to <scratchpad>/<repo>-<n>, on a new local branch
#          <run>-<n>. origin is the main clone's GitHub URL, so owner/repo resolves, with a push URL that fails.
#          core.autocrlf, core.filemode, core.longpaths, user.name and user.email are the main clone's.
#          The installed dependencies the gate needs are copied: each untracked node_modules or vendor folder of the main
#          clone with a tracked lock file in a folder above it. Fails when one cannot be copied: a Python environment, a
#          folder with absolute links, a lock file with uncommitted changes. --skip-deps copies none: install them yourself.
#          Checks the free disk space first: the clone and the copies must leave 2 GB free.
#          Prints `clone: <path>`, `branch: <name>`, `deps: <folders copied, or none>`, a `note:` line per lock file with
#          nothing installed beside it, then the lines of `brief.sh commit-cmd` for the worker's brief.
#          A failed make removes the folder it had created.
#        lane-clone.sh pick -C <into clone> <from clone> <sha>...
#          Cherry-picks these commits, in this order: from a lane's clone into the main clone once their review passed, or
#          into a lane's clone (from the main clone or another lane's) before a ticket that builds on them. Prints
#          `picked <sha> <new sha> <subject>` or `already <sha> <subject>` each. A conflict: the pick is aborted, prints
#          `conflict <sha> <subject>: <files>`, exit 6; the commits before it stay, the ones after it are not tried.
#        lane-clone.sh delete -C <main clone> <lane clone>
#          Deletes a clone that `make` made (its marker names this folder and this main clone), and nothing else. Refuses,
#          exit 3, while it has uncommitted files, a stash, or a commit that is not in the main clone's pushed history
#          (compared by patch, since a picked commit has a new SHA). Prints `deleted <path>`.
# Exit codes: 0 ok, 1 a failure (disk space, dependencies, git), 2 bad arguments, 3 delete refused, 6 a conflict.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n 's/^#  *\(Usage: \)*\(lane-clone\.sh \)/\2/p' "${BASH_SOURCE[0]}" >&2; exit 2; }
die() { echo "optivem: lane-clone.sh: $1" >&2; exit "${2:-1}"; }
reserve_kb=$((2 * 1024 * 1024))

top_of() { git -C "$1" rev-parse --show-toplevel 2>/dev/null || die "$1 is not a git clone"; }
marker_of() { echo "$(git -C "$1" rev-parse --absolute-git-dir)/optivem-lane"; }
field() { sed -n "s/^$2	//p" "$1"; }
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
  local others d l dir names installed links
  deps=""; notes=""
  locks="$(git -C "$main" ls-files | grep -E '(^|/)(package-lock\.json|npm-shrinkwrap\.json|yarn\.lock|pnpm-lock\.yaml|bun\.lockb?|composer\.lock|Gemfile\.lock|poetry\.lock|uv\.lock|Pipfile\.lock)$' || true)"
  [ -n "$locks" ] || return 0
  while IFS= read -r l; do
    git -C "$main" diff --quiet HEAD -- "$l" || die "$l has uncommitted changes in $main, so its installed dependencies may not match the commit the lane starts from; commit it, or use --skip-deps and install them in the lane's clone"
  done <<<"$locks"
  others="$(git -C "$main" -c core.quotePath=false ls-files -o --directory | sed -n 's|/$||p')"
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
  local dir="" run="" lane="" skip=false url repo branch path key v d head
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
  git -C "$path" switch -q -c "$branch" "$head"
  # A settings file the main clone does not track would silently change the commit command: take it along, out of git's sight.
  if [ -f "$main/.claude/optivem.json" ] && [ ! -e "$path/.claude/optivem.json" ]; then
    mkdir -p "$path/.claude"; cp "$main/.claude/optivem.json" "$path/.claude/optivem.json"; echo "/.claude/optivem.json" >>"$path/.git/info/exclude"
  fi
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    mkdir -p "$(dirname "$path/$d")"; cp -RPp "$main/$d" "$path/$d" || die "copying $d from $main failed (see above)"
  done <<<"$deps"
  path="$(top_of "$path")"
  printf 'path\t%s\nmain\t%s\nbranch\t%s\nrun\t%s\n' "$path" "$main" "$branch" "$run" >"$(marker_of "$path")"
  v="$(bash "$here/brief.sh" commit-cmd -C "$path" --lanes 1)" || die "brief.sh commit-cmd failed for $path (see above)"
  trap - EXIT
  echo "clone: $path"; echo "branch: $branch"
  if $skip; then echo "deps: skipped (--skip-deps): install what the gate needs in the clone first"
  else echo "deps: $(if [ -n "$deps" ]; then paste -sd ' ' - <<<"$deps"; else echo none; fi)"; fi
  printf '%s' "$notes"
  printf '%s\n' "$v"
}
pick() {
  local into="" from="" gd marker sha full subject files new out record=""
  [ "${1:-}" = -C ] && [ $# -ge 4 ] || usage
  into="$(top_of "$2")"; from="$(top_of "$3")"; shift 3
  gd="$(git -C "$into" rev-parse --absolute-git-dir)"
  for f in CHERRY_PICK_HEAD MERGE_HEAD REVERT_HEAD rebase-merge rebase-apply; do
    [ ! -e "$gd/$f" ] || die "$into has a git operation in progress ($f); finish or abort it first"
  done
  git -C "$into" symbolic-ref -q HEAD >/dev/null || die "$into is on no branch, so a picked commit would be lost"
  marker="$(marker_of "$from")"
  if [ -f "$marker" ] && [ "$(field "$marker" main)" = "$into" ]; then record="$marker-picked"; fi
  # Every commit is checked before the first one is picked.
  for sha in "$@"; do
    full="$(git -C "$from" rev-parse --verify -q "$sha^{commit}")" || die "$sha is no commit of $from"
    [ "$(git -C "$from" rev-list --parents -n 1 "$full" | wc -w)" -eq 2 ] || die "$sha is a merge or a first commit; only a plain commit can be picked"
    git -C "$into" fetch -q --no-tags "$from" "$full" || die "cannot read $sha from $from"
  done
  for sha in "$@"; do
    full="$(git -C "$from" rev-parse "$sha^{commit}")"; subject="$(git -C "$from" log -1 --format=%s "$full")"
    if git -C "$into" merge-base --is-ancestor "$full" HEAD || [ "$(git -C "$into" cherry HEAD "$full" "$full~1" | cut -c1)" = "-" ]; then
      echo "already $sha $subject"; continue
    fi
    if ! out="$(git -C "$into" -c rerere.enabled=false cherry-pick "$full" 2>&1)"; then
      files="$(git -C "$into" diff --name-only --diff-filter=U | paste -sd ' ' -)"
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
# commit $1 of the main clone's object store is in its pushed history: itself, or a commit with the same patch
pushed() {
  git -C "$main" merge-base --is-ancestor "$1" "$up" && return 0
  [ "$(git -C "$main" rev-list --parents -n 1 "$1" | wc -w)" -eq 2 ] || return 1
  [ "$(git -C "$main" cherry "$up" "$1" "$1~1" | cut -c1)" = "-" ]
}
delete_clone() {
  local lane marker tips sha new left="" list
  [ "${1:-}" = -C ] && [ $# -eq 3 ] || usage
  main="$(top_of "$2")"; lane="$(top_of "$3")"; marker="$(marker_of "$lane")"
  [ -f "$marker" ] && [ "$marker" = "$lane/.git/optivem-lane" ] || die "$lane was not made by lane-clone.sh make, so it is not deleted" 3
  [ "$(field "$marker" path)" = "$lane" ] || die "$lane is not the folder its marker names ($(field "$marker" path)), so it is not deleted" 3
  [ "$(field "$marker" main)" = "$main" ] && [ "$lane" != "$main" ] || die "$lane belongs to $(field "$marker" main), not to $main, so it is not deleted" 3
  list="$(git -C "$lane" status --porcelain)" || die "cannot read the status of $lane"
  [ -z "$list" ] || die "$lane has uncommitted files, so it is not deleted: $(cut -c4- <<<"$list" | paste -sd ' ' -)" 3
  [ -z "$(git -C "$lane" stash list)" ] || die "$lane has a stash, so it is not deleted" 3
  up="$(git -C "$main" rev-parse --verify -q '@{u}')" || die "$main has no upstream branch, so what is pushed cannot be told; $lane is not deleted"
  tips="$( { git -C "$lane" rev-parse HEAD; git -C "$lane" for-each-ref --format='%(objectname)' refs/heads; } | sort -u)"
  for sha in $tips; do git -C "$main" fetch -q --no-tags "$lane" "$sha" || die "cannot read the commits of $lane"; done
  # shellcheck disable=SC2086  # one word per tip
  list="$(git -C "$main" rev-list $tips --not --remotes=origin)" || die "cannot list the commits of $lane"
  for sha in $list; do
    if pushed "$sha"; then continue; fi
    # A pick beside another change can differ in its context lines: then the commit it became counts.
    new=""; if [ -f "$marker-picked" ]; then new="$(sed -n "s/^$sha	//p" "$marker-picked" | tail -n 1)"; fi
    if [ -n "$new" ] && pushed "$new"; then continue; fi
    left="$left"$'\n'"  $(git -C "$main" log -1 --format='%h %s' "$sha")"
  done
  [ -z "$left" ] || die "$lane has commits that are not pushed from $main yet, so it is not deleted:$left" 3
  rm -rf -- "$lane" && [ ! -e "$lane" ] || die "$lane could not be deleted completely (is a program still using it?)"
  echo "deleted $lane"
}
main=""
case "${1:-}" in
  make) shift; make_clone "$@" ;;
  pick) shift; pick "$@" ;;
  delete) shift; delete_clone "$@" ;;
  *) usage ;;
esac
