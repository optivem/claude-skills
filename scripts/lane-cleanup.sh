#!/usr/bin/env bash
# Leftover lane clones in this computer's session scratchpads, and leftover branches, of one repo
# (optivem/claude-skills#991). The default is to keep: a check that fails or cannot be read keeps, and says why.
# Usage: lane-cleanup.sh list -C <main clone>    report only: what would be deleted, what is kept and why
#        lane-cleanup.sh run -C <main clone>     delete what is safe, report the rest
#        lane-cleanup.sh delete -C <main clone> --changed-ok <clone>...
#          Only on the user's yes for the group `list` and `run` name as on the default branch in a changed form: deletes
#          each that is still only that; any other is kept (exit 3).
#        lane-cleanup.sh delete -C <main clone> --unsaved-ok <clone>
#          Only on the user's yes for that clone: deletes it although it has possibly unsaved work, and names that work.
#          Still refused (exit 3): a running session's clone, the main clone, a folder outside the scratchpads or reached
#          through a link, and a clone with a link pointing out of it or with worktrees.
# Clones: every folder with .git under <root>/*/scratchpad and <root>/*/*/scratchpad whose origin is the main clone's.
#   A session has ended only when a transcript of it was found, none was written within runStaleHours, its clone's
#   heartbeat is older too, it is not this one nor open (~/.claude/sessions), and every one of these checks worked.
#   Everything else counts as running, and a running session's clone is never deleted. A clone with a git operation in
#   progress counts as possibly unsaved. The main clone's own unpushed commits are listed.
#   Claude Code removes old transcripts (optivem/claude-skills#1070): with every other check passed, and nothing in the
#   clone changed within runStaleHours, such a clone is reported as `transcript gone`. `run` keeps it; only `delete` on
#   the user's yes deletes it, and not while a git operation is in progress.
#   A clone known only from such a removed transcript (no session at all) is treated the same, but only when no open
#   session can own it: the transcripts and the open sessions were read, and each open one has a known scratchpad.
#   An ended session's clone is deleted when it has nothing unsaved (the checks of lane-clone.sh delete), marker or not.
#   A known tool cache (lane-clone.sh) is not unsaved work: it is named as discarded.
#   Changed form (optivem/claude-skills#1104): an ended session's clone whose only unsaved work is commits that each have a
#   commit on the default branch with the same title (and the same author date, or a later one). That proves nothing, so
#   `run` keeps them, as one group for the user's yes. Proof is only a pick `lane-clone.sh` recorded.
#   The report starts with the counts; running, changed and deleted clones are short.
#   A kept clone (possibly unsaved work, or its transcript gone) is remembered under <claude dir>/optivem/lane-cleanup
#   (optivem/claude-skills#1105): while nothing in it changed, trunk has not moved, its session reads the same and these
#   scripts are the same, `list` and `run` repeat that answer, marked `remembered:`, and do not examine it again.
#   Links are never unlinked or followed: a clone with a link pointing out of it (on Windows: with any junction or
#   symlink) is kept, so no target outside can be deleted.
# Branches (local, origin's, and origin/ entries gone from origin), the first rule that fits: a running session's or an
#   open PR's is left alone; the default one and keepBranches are never touched; work all on the default branch: deleted;
#   tickets closed as completed and over 24 hours old: deleted, its SHA named; else over 24 hours old: kept, one line.
# Tests override: OPTIVEM_SCRATCH_ROOT (the one root searched), CLAUDE_CONFIG_DIR (projects/, sessions/, optivem/).
# Exit codes: 0 ok, 1 a failure, 2 bad arguments, 3 delete refused.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lane-clone.sh
. "$here/lane-clone.sh"
OPTIVEM_GH_LIB_ONLY=1 . "$here/lib.sh"
set +e   # every failure here is handled where it happens: it keeps
usage() { sed -n 's/^#  *\(Usage: \)*\(lane-cleanup\.sh \)/\2/p' "${BASH_SOURCE[0]}" >&2; exit 2; }
die() { echo "optivem: lane-cleanup.sh: $1" >&2; exit "${2:-1}"; }

resolve() { (cd -P -- "$1" 2>/dev/null && pwd -P); }
mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null; }
join_some() { awk 'NR <= 10 { s = s (NR > 1 ? " " : "") $0 } END { if (NR > 10) s = s " (and " NR - 10 " more)"; print s }'; }
# github.com:o/r, https://github.com/o/r.git and the like read the same
norm_url() { local u="${1%/}"; u="${u%.git}"; u="${u#*://}"; u="${u#*@}"; printf '%s' "${u/:/\/}" | tr 'A-Z' 'a-z'; }

# $1 = a clone: is its origin the main clone's, directly or through the clones it was cloned from?
same_repo() {
  local d="$1" url i top
  [ "$(field "$d/.git/optivem-lane" main)" != "$main" ] || return 0
  for i in 1 2 3; do
    url="$(git -C "$d" config --get remote.origin.url)" || return 1
    [ "$(norm_url "$url")" != "$(norm_url "$main_url")" ] || return 0
    [ -d "$url" ] || return 1
    top="$(resolve "$url")" || return 1
    [ "$top" != "$main_res" ] || return 0
    d="$url"
  done
  return 1
}
# Sets clones (resolved paths) and pads (the scratchpad of each, same index).
find_clones() {
  local root r sp found g d seen=""
  clones=(); pads=(); find_fail=""
  while IFS= read -r root; do
    r="$(resolve "$root")" || continue
    [ "$r" != / ] && [ "$r" != "$(resolve "$HOME")" ] || continue
    for sp in "$r"/*/scratchpad "$r"/*/*/scratchpad; do
      [ -d "$sp" ] || continue
      if [ -L "$sp" ] || [ "$(resolve "$sp")" != "$sp" ]; then echo "note: $sp is reached through a link, not searched"; find_fail="$sp"; continue; fi
      case "$seen" in *"|$sp|"*) continue ;; esac; seen="$seen|$sp|"
      found="$(find -P "$sp" -maxdepth 4 -name node_modules -prune -o -name .git -print 2>/dev/null)" || { find_fail="$sp"; echo "note: $sp could not be searched completely"; }
      while IFS= read -r g; do
        [ -n "$g" ] || continue
        d="${g%/.git}"
        [ "$d" != "$main_res" ] && [ "$(resolve "$d")" = "$d" ] || continue
        if [ -d "$g" ] && [ ! -L "$g" ]; then same_repo "$d" || continue
        else grep -qF -- "gitdir: $main/.git/worktrees/" "$g" 2>/dev/null || continue; fi
        clones+=("$d"); pads+=("$sp")
      done <<<"$found"
    done
  done <<<"$(scratch_roots)"
}
# Sets owners: a line `<key> <session>` per transcript that had a scratchpad; the key is its path's last three parts.
# Parsed by one awk, never a subshell per line: a transcript history holds thousands of them, and on Windows that took
# minutes (optivem/claude-skills#1105).
load_owners() {
  local out rc
  owners=""; transcripts_ok=false
  [ -d "$cfg_dir/projects" ] || return 0
  out="$(grep -rHoE '"scratchpadDirectory":"[^"]*"' "$cfg_dir/projects" --include='*.jsonl' 2>/dev/null)"; rc=$?
  [ "$rc" -le 1 ] || return 0
  out="$(awk '
    { i = index($0, ":\"scratchpadDirectory\":\""); if (!i) next
      file = substr($0, 1, i - 1); val = substr($0, i + 24); sub(/"$/, "", val)
      gsub(/\\\\/, "/", val); sub(/\/$/, "", val)
      n = split(val, p, "/"); if (n < 3) next
      j = index(file, "/subagents/")
      if (j) { id = substr(file, 1, j - 1); sub(/.*\//, "", id) } else { id = file; sub(/.*\//, "", id); sub(/\.jsonl$/, "", id) }
      line = p[n - 2] "/" p[n - 1] "/" p[n] " " id
      if (!(line in seen)) { seen[line] = 1; print line } }' <<<"$out")" || return 0
  owners="$out"; transcripts_ok=true
}
key_of() { local p="${1%/}" c b a; c="${p##*/}"; p="${p%/*}"; b="${p##*/}"; p="${p%/*}"; a="${p##*/}"; printf '%s/%s/%s' "$a" "$b" "$c"; }
# $1 = a clone: the epoch of the latest change of it or anything in it, links not followed. Fails when it cannot tell.
# .git/objects is left out: a local clone shares those files with the main clone, whose git touches them, and a change
# in the clone also shows in its index, refs or logs.
changed_last() {
  local out
  out="$(find -P "$1" -path "$1/.git/objects" -prune -o -exec stat -c %Y {} + 2>/dev/null)" ||
    out="$(find -P "$1" -path "$1/.git/objects" -prune -o -exec stat -f %m {} + 2>/dev/null)" || return 1
  out="$(sort -n <<<"$out" | tail -n 1)"
  [[ "$out" =~ ^[0-9]+$ ]] && echo "$out"
}
# For a clone with no known session: true only when it is shown that no open session can own it. Else sets not_shown.
unowned() {
  local f id found
  if ! $transcripts_ok; then not_shown="the transcripts could not be searched"; return 1; fi
  if ! ls "$cfg_dir/sessions" >/dev/null 2>&1; then not_shown="the open sessions cannot be read"; return 1; fi
  # This session too: it may be missing from the list (optivem/claude-skills#1070).
  id="${CLAUDE_CODE_SESSION_ID:-}"
  [ -z "$id" ] || S="$id" awk '$2 == ENVIRON["S"] { f = 1 } END { exit !f }' <<<"$owners" ||
    { not_shown="this session has no known scratchpad"; return 1; }
  for f in "$cfg_dir"/sessions/*.json; do
    [ -e "$f" ] || continue
    found="$(grep -oE '"sessionId":"[A-Za-z0-9-]+"' "$f" 2>/dev/null)" || { not_shown="the open sessions cannot be read"; return 1; }
    for id in $(cut -d'"' -f4 <<<"$found"); do
      S="$id" awk '$2 == ENVIRON["S"] { f = 1 } END { exit !f }' <<<"$owners" ||
        { not_shown="an open session has no known scratchpad"; return 1; }
    done
  done
}
# $1 = a clone, $2 = its scratchpad. Sets ids (its sessions), state (running|ended|gone: its transcript is, or no session
# of it is known and no open one can own it) and why; for gone, since (the time of the clone's latest change).
session_of() {
  local marker="$1/.git/optivem-lane" key hb id parent out rc f files gone_id=false t not_shown lost
  key="$(key_of "$2")"; parent="${2%/*}"; parent="${parent##*/}"
  ids="$( { field "$marker" session
            K="$key" awk '$1 == ENVIRON["K"] { print $2 }' <<<"$owners"
            if [[ "$parent" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]; then echo "$parent"; fi
          } 2>/dev/null | grep -E '^[A-Za-z0-9-]+$' | sort -u)"
  state=running
  if [ -e "$marker" ] && ! cat -- "$marker" >/dev/null; then why="its marker cannot be read, so it is treated as running"; return; fi
  hb="$(field "$marker" heartbeat | tail -n 1)"
  if [[ "$hb" =~ ^[0-9]+$ ]] && [ $(($(date +%s) - hb)) -lt $((quiet * 60)) ]; then why="its heartbeat is recent"; return; fi
  lost="no transcript of its session"
  if [ -z "$ids" ]; then
    unowned || { why="its session is not known and $not_shown, so it is treated as running"; return; }
    gone_id=true; lost="its session is not known"
  elif ! $transcripts_ok; then why="its session is not known, so it is treated as running"; return; fi
  # ended needs every probe to work and a transcript of every session: an old heartbeat alone says nothing
  for id in $ids; do
    if [ "$id" = "${CLAUDE_CODE_SESSION_ID:-}" ]; then why="this session"; return; fi
    if ! ls "$cfg_dir/sessions" >/dev/null 2>&1; then why="the open sessions cannot be read, so it is treated as running"; return; fi
    files=()
    for f in "$cfg_dir"/sessions/*.json; do [ ! -e "$f" ] || files+=("$f"); done
    if [ ${#files[@]} -gt 0 ]; then
      grep -qF -- "\"sessionId\":\"$id\"" "${files[@]}" 2>/dev/null; rc=$?
      if [ "$rc" -eq 0 ]; then why="open on this computer"; return; fi
      if [ "$rc" -ne 1 ]; then why="the open sessions cannot be read, so it is treated as running"; return; fi
    fi
    out="$(find "$cfg_dir/projects" \( -path "*/$id.jsonl" -o -path "*/$id/*" \) -type f -mmin "-$quiet" -print 2>/dev/null)" ||
      { why="the transcripts cannot be searched, so it is treated as running"; return; }
    if [ -n "$out" ]; then why="its transcript was written recently"; return; fi
    out="$(find "$cfg_dir/projects" \( -path "*/$id.jsonl" -o -path "*/$id/*" \) -type f -print 2>/dev/null)" ||
      { why="the transcripts cannot be searched, so it is treated as running"; return; }
    # not returned at once: another session of the clone may still be open
    if [ -z "$out" ]; then gone_id=true; fi
  done
  if ! $gone_id; then state=ended; why="ended"; return; fi
  t="$(changed_last "$1")" || { why="$lost and its files cannot be read, so it is treated as running"; return; }
  if [ $(($(date +%s) - t)) -lt $((quiet * 60)) ]; then why="$lost, but a file in it changed recently"; return; fi
  since="$(date -d "@$t" '+%Y-%m-%d %H:%M' 2>/dev/null || date -r "$t" '+%Y-%m-%d %H:%M' 2>/dev/null)"
  [ -n "$since" ] || { why="$lost and its last change cannot be dated, so it is treated as running"; return; }
  state=gone; why="transcript gone"
}
# Reads lane. Prints `block<TAB>...` for each link pointing out of the clone and for worktrees: not deleted, yes or not.
find_blocks() {
  local out rc l t abs r win
  if [ -e "$lane/.git/worktrees" ]; then
    out="$(ls -A "$lane/.git/worktrees")" || die "cannot read the worktrees of $lane"
    [ -z "$out" ] || printf 'block\thas worktrees of its own\n'
  fi
  out="$(find -P "$lane" -type l -print)" || die "cannot search $lane for links"
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    t="$(readlink "$l")" || die "cannot read the link $l"
    case "$t" in /*|[A-Za-z]:*) abs="$t" ;; *) abs="${l%/*}/$t" ;; esac
    if [ -d "$abs" ]; then r="$(resolve "$abs")"
    elif [ -L "$abs" ]; then r=""
    else r="$(resolve "$(dirname "$abs")")" && r="$r/$(basename "$abs")"; fi
    case "$r/" in "$lane"/*) ;; *) printf 'block\ta link points out of it: %s -> %s\n' "${l#"$lane"/}" "$t" ;; esac
  done <<<"$out"
  # Windows: list every junction and symlink natively too, whatever Git Bash takes for a link; any one keeps the clone.
  command -v cygpath >/dev/null || return 0
  command -v cmd >/dev/null || die "cmd is not on PATH, so the junctions of $lane cannot be listed"
  win="$(cygpath -w "$lane")" || die "cannot name $lane for cmd"
  # "File Not Found" is also what cmd prints for a folder it cannot find: first it has to list this one
  out="$(cmd //c dir //a //b "$win" 2>&1)" && grep -qx '\.git' <<<"${out//$'\r'/}" || die "cmd cannot list $lane, so its junctions cannot be told"
  out="$(cmd //c dir //al //s //b "$win" 2>&1)"; rc=$?
  out="${out//$'\r'/}"
  if [ "$rc" -eq 0 ] && [ -n "$out" ]; then
    while IFS= read -r l; do [ -z "$l" ] || printf 'block\thas a junction or symlink: %s\n' "$l"; done <<<"$out"
  else
    [ "$rc" -ne 0 ] && [ "$out" = "File Not Found" ] || die "cannot list the junctions of $lane: $(head -n 1 <<<"$out")"
  fi
}
ticket_in() { grep -oE '[A-Za-z0-9._-]+/[A-Za-z0-9._-]+#[0-9]+' <<<"$1" | sort -u; }
# The added lines of commit $1 that the same file on the default branch does not have. A merge is compared with its
# first parent, and never reads as all there: what its conflict resolution dropped does not show.
missing_lines() {
  local f added there miss n=0 files parents out merge=false cmp
  parents="$(git -C "$main" rev-list --parents -n 1 "$1")" || die "cannot read commit $1"
  if [ "$(wc -w <<<"$parents")" -gt 2 ]; then
    merge=true; cmp=(diff "$1^1" "$1")
    files="$(git -C "$main" -c core.quotePath=false diff-tree -r --no-commit-id --name-only -M --diff-filter=AMR "$1^1" "$1")" || die "cannot read commit $1"
  else
    cmp=(show --format= "$1")
    files="$(git -C "$main" -c core.quotePath=false diff-tree -r --root --no-commit-id --name-only -M --diff-filter=AMR "$1")" || die "cannot read commit $1"
  fi
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    there="$(git -C "$main" show "$default_ref:$f" 2>/dev/null)" || { echo "    $f is not on $default"; n=1; continue; }
    out="$(git -C "$main" "${cmp[@]}" -M -U0 -- "$f")" || die "cannot read the changes of $1 in $f"
    added="$(sed -n '/^@@/,$ s/^+//p' <<<"$out" | grep -v '^[[:space:]]*$')"
    if [ -z "$added" ]; then
      out="$(git -C "$main" "${cmp[@]}" --numstat -- "$f")" || die "cannot read the changes of $1 in $f"
      if grep -q '^-' <<<"$out"; then echo "    $f is binary: compare it by hand"; n=1; fi
      continue
    fi
    miss="$(grep -vxF -f <(printf '%s\n' "$there") <<<"$added")"
    [ $? -le 1 ] || die "cannot compare $f of $1"
    [ -n "$miss" ] || continue
    n=1; head -n 3 <<<"$miss" | sed "s|^|    missing on $default: $f: |"
    miss="$(grep -c . <<<"$miss")"; [ "$miss" -le 3 ] || echo "    ... and $((miss - 3)) more lines of $f"
  done <<<"$files"
  if $merge; then echo "    a merge commit: its conflict resolution could not be compared (look: git show --cc)"
  elif [ "$n" -eq 0 ]; then echo "    its added lines are all on $default (removed lines are not compared)"; fi
}
# Reads lane, marker, unpushed. Sets matches: `<lane sha> <trunk sha> <how>` per unpushed commit that has a counterpart on
# the default branch. Never one for a merge, for a title the trunk reverted, or a trunk commit that already stands for
# another commit of the lane (a recorded pick, the same patch, an earlier match): a follow-up under the same title as
# its first commit is work of its own.
find_counterparts() {
  local pass sha at subject rows words found used="" head
  matches=""
  [ -n "$unpushed" ] || return 0
  [ ! -f "$marker-picked" ] || used="$(cut -f 2 "$marker-picked")" || die "cannot read $marker-picked"
  head="$(git -C "$lane" rev-parse HEAD)" || die "cannot read the HEAD of $lane"
  found="$(git -C "$main" cherry "$head" "$default_ref")" || die "cannot compare $lane with $default"
  used="$used"$'\n'"$(sed -n 's/^- //p' <<<"$found")"
  for pass in date title; do   # the surer match first, so a title alone never takes its commit
    for sha in $unpushed; do
      ! grep -q "^$sha " <<<"$matches" || continue
      words="$(git -C "$main" rev-list --parents -n 1 "$sha" | wc -w)" || die "cannot read commit $sha"
      [ "$words" -eq 2 ] || continue
      at="$(git -C "$main" log -1 --format=%at "$sha")" || die "cannot read commit $sha"
      subject="$(git -C "$main" log -1 --format=%s "$sha")" || die "cannot read commit $sha"
      [ -n "$subject" ] || continue
      rows="$(git -C "$main" log --format='%H%x09%at%x09%s' "$default_ref" "^$sha")" || die "cannot list the commits of $default"
      found="$(U="$used" T="$subject" A="$at" P="$pass" awk -F '\t' '
        BEGIN { n = split(ENVIRON["U"], u, "\n"); for (i = 1; i <= n; i++) x[u[i]] = 1 }
        $3 == "Revert \"" ENVIRON["T"] "\"" { reverted = 1 }
        hit == "" && $3 == ENVIRON["T"] && !($1 in x) && (ENVIRON["P"] == "date" ? $2 == ENVIRON["A"] : $2 + 0 >= ENVIRON["A"] + 0) { hit = $1 }
        END { if (!reverted) print hit }' <<<"$rows")" || die "cannot search the commits of $default"
      [ -n "$found" ] || continue
      used="$used"$'\n'"$found"
      matches="$matches$sha $found $pass"$'\n'
    done
  done
}
# Reads lane, state. Prints the possibly unsaved work, `item<TAB>text` each, or `soft<TAB>text` for a commit that has a
# counterpart (with a `pair<TAB>text` line), and a `cache<TAB>path` line per ignored tool cache. Run in a subshell.
inspect() {
  local marker="$lane/.git/optivem-lane" sha s t hidden refs name obj ops compared matches m c how tag note
  $origin_ok || die "origin cannot be read, so what is pushed cannot be told"
  find_changed
  if [ -n "$changed" ]; then printf 'item\tuncommitted: %s\n' "$(join_some <<<"$changed")"; fi
  find_operation
  if [ -n "$ops" ]; then printf 'item\ta git operation is in progress (%s): uncommitted work may be saved only there\n' "$ops"; fi
  hidden="$(git -C "$lane" ls-files -v)" || die "cannot list the files of $lane"
  hidden="$(grep -E '^([a-z]|S) ' <<<"$hidden" | cut -c3-)"
  if [ -n "$hidden" ]; then printf 'item\tchanges hidden from git status (assume-unchanged, skip-worktree): %s\n' "$(join_some <<<"$hidden")"; fi
  find_stashes
  if [ -n "$stashes" ]; then printf 'item\tstash: %s\n' "$(join_some <<<"$stashes")"; fi
  find_unpushed
  find_counterparts
  for sha in $unpushed; do
    s="$(git -C "$main" log -1 --format='%h %s' "$sha")" || die "cannot read $sha"
    t="$(ticket_in "$s" | paste -sd ' ' -)"
    m="$(sed -n "s/^$sha //p" <<<"$matches")"
    if [ -n "$m" ]; then
      c="$(git -C "$main" rev-parse --short "${m% *}")" || die "cannot read ${m% *}"
      how="same title only"; [ "${m#* }" != date ] || how="same title and author date"
      tag=soft; note="on $default as $c ($how)"
      printf 'pair\t%s as %s (%s): %s\n' "${s%% *}" "$c" "$how" "${s#* }"
    else tag=item; note="no counterpart on $default"; fi
    printf '%s\tcommit not pushed: %s (ticket %s, session %s); %s\n' "$tag" "$s" "${t:-none}" "${state/gone/transcript gone}" "$note"
    compared="$(missing_lines "$sha")" || die "$s could not be compared with $default"
    sed "s/^/$tag\t/" <<<"$compared"
  done
  refs="$(git -C "$lane" for-each-ref --format='%(refname) %(objectname)')" || die "cannot read the refs of $lane"
  while read -r name obj; do
    case "$name" in ''|refs/heads/*|refs/remotes/*|refs/stash) continue ;; esac
    git -C "$main" fetch -q --no-tags "$lane" "$obj" || die "cannot read $name of $lane"
    s="$(git -C "$main" rev-list -n 1 "$obj" --not ${pushed_refs[@]+"${pushed_refs[@]}"} "$up")" || die "cannot list the commits of $name"
    [ -z "$s" ] || printf 'item\t%s holds commits that are not pushed\n' "$name"
  done <<<"$refs"
  find_ignored
  if [ -n "$ignored" ]; then printf 'item\tignored files: %s\n' "$(join_some <<<"$ignored")"; fi
  if [ -n "$cached" ]; then sed 's/^/cache\t/' <<<"$cached"; fi
}
# $1 = the clone, $2 = its scratchpad: the last guard before rm.
remove_clone() {
  [ ! -L "$1" ] && [ "$(resolve "$1")" = "$1" ] && [[ "$1" == "$2"/?* ]] && [ "$(resolve "$2")" = "$2" ] &&
    [ "$1" != "$main_res" ] && [[ "$main_res/" != "$1"/* ]] && [[ "$1/" != "$main_res"/* ]] || return 1
  rm -rf -- "$1" && [ ! -e "$1" ]
}
# The memory of a kept clone (optivem/claude-skills#1105), so an unchanged one is not examined again: one file per clone
# under $state_dir, outside the clone, so that writing it changes nothing in there. It only ever repeats a `kept`: a
# remembered answer never deletes, and `delete` never reads it. Anything about it that cannot be read: examined again.
memory_of() { local s; s="$(printf '%s' "$1" | cksum)" && printf '%s/kept-%s' "$state_dir" "${s%% *}"; }
# What else the answer rests on: the session's state, where trunk is, and the code that judged.
memory_key() {
  local t c
  $origin_ok || return 1
  t="$(git -C "$main" rev-parse --verify -q "$default_ref")" || return 1
  c="$(cat "$here/lane-cleanup.sh" "$here/lane-clone.sh" | cksum)" || return 1
  printf '%s %s %s' "$1" "$t" "${c%% *}"
}
# $1 = the clone, $2 = its memory file, $3 = the key. Sets remembered. Fails unless nothing in the clone changed since
# (.git/objects left out, as in changed_last).
recall() {
  local first second rest newer
  [ -f "$2" ] || return 1
  { IFS= read -r first && IFS= read -r second && rest="$(cat)"; } 2>/dev/null <"$2" || return 1
  [ "$first" = "$1" ] && [ "$second" = "$3" ] && grep -q '^  kept: ' <<<"$rest" || return 1
  newer="$(find -P "$1" -path "$1/.git/objects" -prune -o -newer "$2" -print 2>/dev/null)" || return 1
  [ -z "$newer" ] || return 1
  remembered="$rest"
}
# $1 = the clone, $2 = its memory file, $3 = the key, $4 = the report lines. The file gets the time of $2.look, made
# before the look began, so a change made during the look counts as newer.
remember() {
  printf '%s\n%s\n%s\n' "$1" "$3" "$4" >"$2.new" && touch -r "$2.look" "$2.new" && mv -f "$2.new" "$2" ||
    echo "  note: this answer could not be remembered, so the clone is examined again next time"
  rm -f "$2.look" "$2.new"
}
# $1 = index, $2 = list|run|delete. Sets class (deleted, changed, doubtful, running) and prints the clone's block: short
# in `list` and `run` unless doubtful. With only_changed, deletes nothing but a clone of the changed-form group.
do_clone() {
  local lane="${clones[$1]}" pad="${pads[$1]}" ids state why since out rc age blocks items cache ops lost
  local mem="" key="" remembered report verdict head hard pairs failed="" changed_form=false
  class=doubtful
  session_of "$lane" "$pad"
  age=$((($(date +%s) - $(mtime "$lane/.git/config" || mtime "$lane/.git")) / 3600))
  if [ "$age" -ge 48 ]; then age="$((age / 24)) days"; else age="$age hours"; fi
  echo "clone $lane"
  case "$state" in
    ended) out=ended ;;
    gone) lost="its session's transcript is gone"; out="transcript gone"
      [ -n "$ids" ] || { lost="its session is not known"; out="not known (no open session can own it)"; }
      out="$out, nothing in it changed since $since" ;;
    *) out="running ($why)" ;;
  esac
  head="  session: $(paste -sd ' ' - <<<"${ids:-unknown}"), $out"$'\n'"  age: $age"
  [ "$2" != delete ] || echo "$head"
  if [ ! -d "$lane/.git" ]; then
    [ "$2" = delete ] || echo "$head"
    echo "  kept: a worktree of the main clone, not a clone"; [ "$2" != delete ] || return 3; return 0
  fi
  if [ "$2" != delete ] && [ "$state" != running ] && key="$(memory_key "$state")" && mem="$(memory_of "$lane")"; then
    if recall "$lane" "$mem" "$key"; then
      if grep -q '^  kept: its commits are on ' <<<"$remembered"; then class=changed; else echo "$head"; fi
      printf '%s\n' "$remembered"
      echo "  remembered: nothing in it changed since the last look and trunk has not moved, so it was not examined again"
      return 0
    fi
    { mkdir -p "$state_dir" && : >"$mem.look"; } 2>/dev/null || { echo "  note: $state_dir cannot be written, so nothing is remembered"; mem=""; }
  else mem=""; fi
  # the links apart, so that a check that fails elsewhere never skips them
  out="$(find_blocks 2>&1)"; rc=$?
  blocks="$(sed -n 's/^block\t//p' <<<"$out")"
  [ "$rc" -eq 0 ] || blocks="${blocks:+$blocks$'\n'}check failed: $(grep -v '^block	' <<<"$out" | paste -sd ' ' -)"
  out="$(inspect 2>&1)"; rc=$?
  items="$(sed -nE 's/^(item|soft)\t//p' <<<"$out")"
  hard="$(sed -n 's/^item\t//p' <<<"$out")"
  pairs="$(sed -n 's/^pair\t//p' <<<"$out")"
  cache="$(sed -n 's/^cache\t//p' <<<"$out")"
  [ "$rc" -eq 0 ] || failed="  check failed: $(grep -vE '^(item|soft|pair|cache)	' <<<"$out" | paste -sd ' ' -)"
  ops=""; [ "$state" != gone ] || find_operation
  if [ "$state" = ended ] && [ "$rc" -eq 0 ] && [ -z "$blocks" ] && [ -n "$pairs" ] && [ -z "$hard" ]; then changed_form=true; fi
  # everything about the clone; `delete` has its head already
  details() {
    [ "$mode" = delete ] || echo "$head"
    [ -z "$items" ] || sed 's/^/  /' <<<"$items"
    [ -z "$blocks" ] || sed 's/^/  /' <<<"$blocks"
    [ -z "$failed" ] || echo "$failed"
  }
  if [ "$state" = running ]; then class=running
    if [ "$2" = delete ]; then details; else echo "$head"; fi
    echo "  kept: its session is running"
  elif [ -n "$blocks" ]; then details; echo "  kept: deleting could reach outside it; remove what is named above first"
  elif [ "$rc" -ne 0 ]; then details; echo "  kept: a check failed"
  # no transcript says nothing about the session's end: never without the user's yes
  elif [ -n "$ops" ]; then details; echo "  kept: $lost and a git operation is in progress, so it is not deleted, yes or not"
  elif $only_changed && ! $changed_form; then details; echo "  kept: it is not only commits on $default in a changed form"
  elif { [ "$state" = gone ] || [ -n "$items" ]; } && [ "$2" != delete ]; then
    if $changed_form; then
      class=changed
      report="$(sed 's/^/  /' <<<"$pairs")"$'\n'"  kept: its commits are on $default in a changed form; only the user's yes deletes it"
      echo "$report"
    else
      if [ "$state" = gone ]; then
        verdict="  kept: $lost; only the user's yes deletes it"
        [ -z "$cache" ] || verdict="$(sed 's/^/  would discard cache: /' <<<"$cache")"$'\n'"$verdict"
      else verdict="  kept: possibly unsaved work"; fi
      details; echo "$verdict"
      report="$verdict"
      [ -z "$items" ] || report="$(sed 's/^/  /' <<<"$items")"$'\n'"$report"
    fi
    [ -z "$mem" ] || remember "$lane" "$mem" "$key" "$report"
    return 0
  elif [ "$2" = list ]; then class=deleted
    [ -z "$cache" ] || sed 's/^/  would discard cache: /' <<<"$cache"
    echo "  would delete: nothing unsaved"; [ -z "$mem" ] || rm -f "$mem.look"; return 0
  else
    [ "$2" != delete ] || details
    if remove_clone "$lane" "$pad"; then
      class=deleted
      [ -z "$cache" ] || sed 's/^/  discarded cache: /' <<<"$cache"
      echo "  deleted$([ -z "$items" ] || echo ", with the work named above, on the user's yes")"; deleted=$((deleted + 1))
      rm -f "$(memory_of "$lane")" "$(memory_of "$lane").look"; return 0
    else [ "$2" = delete ] || details; echo "  kept: it could not be deleted completely (is a program still using it?)"; fi
  fi
  [ -z "$mem" ] || rm -f "$mem" "$mem.look"
  [ "$2" != delete ] || return 3
}
# Sets origin_ok, default, default_ref, heads (`<sha> <name>` lines of origin's branches) and pushed_refs.
read_origin() {
  local out
  origin_ok=false; default=""; default_ref=""; heads=""
  out="$(git -C "$main" ls-remote --symref origin)" || return 0
  default="$(sed -n 's|^ref: refs/heads/\(.*\)\tHEAD$|\1|p' <<<"$out")"
  [ -n "$default" ] || return 0
  git -C "$main" fetch -q --no-tags --no-prune origin || return 0
  heads="$(sed -n 's|^\([0-9a-f]*\)\trefs/heads/\(.*\)$|\1 \2|p' <<<"$out")"
  default_ref="refs/remotes/origin/$default"
  git -C "$main" rev-parse --verify -q "$default_ref" >/dev/null || return 0
  origin_ok=true
  mapfile -t pushed_refs < <(cut -d ' ' -f 1 <<<"$heads")
}
# Is all the work of commit $1 on the default branch? Also after a rebase or a squash; a reverted change is not.
all_on_default() {
  local merges cherry tree rc base top
  git -C "$main" merge-base --is-ancestor "$1" "$default_ref" && return 0
  top="$(git -C "$main" rev-parse "$default_ref^{tree}")" || return 1
  base="$(git -C "$main" merge-base "$default_ref" "$1")" || return 1
  tree="$(git -C "$main" merge-tree --write-tree "$default_ref" "$1")"; rc=$?
  [ "$rc" -le 1 ] || return 1
  if [ "$rc" -eq 0 ] && [ "${tree%%$'\n'*}" = "$top" ]; then
    git -C "$main" diff --quiet "$base" "$1"; [ $? -eq 1 ] && return 0
  fi
  merges="$(git -C "$main" rev-list --min-parents=2 "$default_ref..$1")" || return 1
  cherry="$(git -C "$main" cherry "$default_ref" "$1")" || return 1
  [ -z "$merges" ] && ! grep -q '^+' <<<"$cherry" || return 1
  [ "$rc" -eq 1 ] || [ "${tree%%$'\n'*}" = "$top" ]
}
# $1 = remote|local|tracking, $2 = branch, $3 = sha. Prints its line, and deletes it in `run`.
do_branch() {
  local kind="$1" name="$2" sha="$3" short g ct commits subjects refs named="" closed=true states="" t st out all n
  short="${sha:0:9}"
  [ "$name" != "$default" ] || return 0
  say() { echo "branch $kind $name: $1"; }
  for g in ${keep_globs[@]+"${keep_globs[@]}"}; do
    # shellcheck disable=SC2053  # a glob
    if [[ "$name" == $g ]]; then say "left alone (keepBranches)"; return 0; fi
  done
  [ -z "$branch_fail" ] || { say "kept: $branch_fail"; return 0; }
  if grep -qxF -- "$name" <<<"$running_branches"; then say "left alone (a running session's)"; return 0; fi
  if grep -qxF -- "$name" <<<"$pr_branches"; then say "left alone (open pull request)"; return 0; fi
  if all_on_default "$sha"; then drop "$kind" "$name" "$sha" "its work is all on $default"; return 0; fi
  ct="$(git -C "$main" log -1 --format=%ct "$sha")" || { say "kept: its last commit cannot be read"; return 0; }
  commits="$(git -C "$main" log --format='%h %s' "$default_ref..$sha")" || { say "kept: its commits cannot be read"; return 0; }
  subjects="$(cut -d ' ' -f 2- <<<"$commits")"
  case "$name" in
    stuck/*-*) n="${name#stuck/}"; named="${slug%/*}/${n%-*}#${n##*-}" ;;
    issue-[0-9]*) n="${name#issue-}"; named="$slug#${n%%-*}" ;;
    feature/[0-9]*) n="${name#feature/}"; named="$slug#${n%%-*}" ;;
  esac
  [[ "$named" =~ \#[0-9]+$ ]] || named=""
  refs="$( { echo "$named"; ticket_in "$subjects"; } | grep . | sort -u)"
  # without a ticket in its name, every commit must name one: else some of the work belongs to no closed ticket
  all=true
  if [ -z "$named" ]; then grep -qvE '[A-Za-z0-9._-]+/[A-Za-z0-9._-]+#[0-9]+' <<<"$subjects" && all=false; fi
  [ -n "$refs" ] || closed=false
  [ "$(wc -w <<<"$refs")" -le 1 ] || gh_pace
  for t in $refs; do
    if st="$(gh_t api "repos/${t%#*}/issues/${t#*#}" --jq '.state + " " + (.state_reason // "")' 2>/dev/null | tr -d '\r')"; then
      [ "$st" = "closed completed" ] || closed=false
      st="${st% }"
    else st="could not be read"; closed=false; fi
    states="$states${states:+, }$t $st"
  done
  if [ $(($(date +%s) - ct)) -le 86400 ]; then say "left alone (younger than 24 hours)"; return 0; fi
  if $closed && $all; then drop "$kind" "$name" "$sha" "ticket closed: $states"; return 0; fi
  say "kept, at $short: $(grep -c . <<<"$commits") commit(s) not on $default ($(head -n 3 <<<"$commits" | paste -sd ';' -)); ticket ${states:-none}"
}
drop() { # kind, name, sha, why
  local out
  if [ "$mode" = list ]; then echo "branch $1 $2: would delete, at ${3:0:9} ($4)"
  else
    case "$1" in
      remote) # with a lease: it goes only while it is still at the commit that was judged
        out="$(git -C "$main" push -q --force-with-lease="refs/heads/$2:$3" origin ":refs/heads/$2" 2>&1)" || {
          echo "branch $1 $2: kept: origin refused or the delete failed ($(tail -n 1 <<<"$out")); to delete it yourself: git -C \"$main\" push origin --delete \"$2\""; return 0; } ;;
      tracking) git -C "$main" update-ref -d "refs/remotes/origin/$2" "$3" || { echo "branch $1 $2: kept: it could not be removed"; return 0; } ;;
      local)
        [ "$(git -C "$main" rev-parse "refs/heads/$2")" = "$3" ] && git -C "$main" branch -q -D "$2" || { echo "branch $1 $2: kept: it could not be deleted"; return 0; } ;;
    esac
    echo "branch $1 $2: deleted, was $3 ($4)"
  fi
  if [ "$1" = remote ]; then gone="$gone$3 $2"$'\n'; fi
}
do_branches() {
  local sha name locals tracking globs lane pad ids state why i out wt
  gone=""; branch_fail=""; running_branches=""; pr_branches=""; keep_globs=()
  $origin_ok || { echo "branches: not checked: origin cannot be read"; return 0; }
  [ -z "$find_fail" ] || branch_fail="a scratchpad could not be searched completely, so a running session's branches cannot be told ($find_fail)"
  if globs="$(bash "$here/config.sh" --get keepBranches "$main")" && globs="$(jq -r '.[]?' <<<"${globs:-[]}" | tr -d '\r')"; then
    if [ -n "$globs" ]; then mapfile -t keep_globs <<<"$globs"; fi
  else branch_fail="the keepBranches setting cannot be read"; fi
  slug="$(norm_url "$main_url")"; slug="$(awk -F/ '{ print $(NF - 1) "/" $NF }' <<<"$slug")"
  pr_branches="$(gh_t api --paginate "repos/$slug/pulls?state=open&per_page=100" --jq '.[] | .head.ref, .base.ref' 2>/dev/null | tr -d '\r')" || branch_fail="the open pull requests cannot be read"
  wt="$(git -C "$main" worktree list --porcelain)" || branch_fail="the main clone's checked-out branches cannot be read"
  running_branches="$(sed -n 's|^branch refs/heads/||p' <<<"$wt")"
  for i in ${clones[@]+"${!clones[@]}"}; do
    lane="${clones[$i]}"; pad="${pads[$i]}"
    session_of "$lane" "$pad"
    [ "$state" != ended ] || continue   # a clone whose transcript is gone keeps its branches too
    out="$(git -C "$lane" for-each-ref --format='%(refname:lstrip=2)' refs/heads)" || branch_fail="the branches of a running session's clone cannot be read ($lane)"
    running_branches="$running_branches"$'\n'"$out"
  done
  locals="$(git -C "$main" for-each-ref --format='%(objectname) %(refname:lstrip=2)' refs/heads)" || { echo "branches: the local branches cannot be read"; return 0; }
  tracking="$(git -C "$main" for-each-ref --format='%(objectname) %(refname:lstrip=3)' refs/remotes/origin)" ||
    { echo "branches: the origin/ entries cannot be read, so those gone from origin were not checked"; tracking=""; }
  while read -r sha name; do [ -n "$name" ] && do_branch remote "$name" "$sha"; done <<<"$heads"
  while read -r sha name; do
    [ -n "$name" ] && [ "$name" != HEAD ] || continue
    cut -d ' ' -f 2- <<<"$heads" | grep -qxF -- "$name" || do_branch tracking "$name" "$sha"
  done <<<"$tracking"
  while read -r sha name; do [ -n "$name" ] && do_branch local "$name" "$sha"; done <<<"$locals"
  # what is deleted no longer counts as pushed when the clones are judged
  if [ -n "$gone" ]; then
    mapfile -t pushed_refs < <(G="$gone" awk 'BEGIN { n = split(ENVIRON["G"], g, "\n"); for (i = 1; i <= n; i++) if (g[i] != "") x[g[i]] = 1 } !($0 in x) { print $1 }' <<<"$heads")
  fi
}

# The main clone's own commits that are not in the pushed history, per local branch and for a detached HEAD: no branch
# line need name them (the default branch, a checked-out or young one).
main_commits() {
  local refs ref name list line n
  $origin_ok || { echo "main clone: its unpushed commits are not listed: origin cannot be read"; return 0; }
  refs="$(git -C "$main" for-each-ref --format='%(refname)' refs/heads)" || { echo "main clone: its unpushed commits are not listed: its branches cannot be read"; return 0; }
  git -C "$main" symbolic-ref -q HEAD >/dev/null || refs="$refs"$'\n'HEAD
  for ref in $refs; do
    name="${ref#refs/heads/}"; [ "$ref" != HEAD ] || name="a detached HEAD"
    list="$(git -C "$main" log --format='%h %s' "$ref" --not ${pushed_refs[@]+"${pushed_refs[@]}"} "$default_ref" --)" || { echo "main clone: the commits of $name cannot be listed"; continue; }
    [ -n "$list" ] || continue
    while IFS= read -r line; do echo "main clone: commit not pushed on $name: $line"; done <<<"$(head -n 10 <<<"$list")"
    n="$(grep -c . <<<"$list")"; [ "$n" -le 10 ] || echo "main clone: ... and $((n - 10)) more commits on $name"
  done
}

mode="${1:-}"; case "$mode" in list|run|delete) shift ;; *) usage ;; esac
[ "${1:-}" = -C ] && [ $# -ge 2 ] || usage
main="$2"; shift 2
targets=(); only_changed=false
if [ "$mode" = delete ]; then
  case "${1:-}" in
    --unsaved-ok) [ $# -eq 2 ] || usage ;;
    --changed-ok) [ $# -ge 2 ] || usage; only_changed=true ;;
    *) usage ;;
  esac
  shift; targets=("$@")
else [ $# -eq 0 ] || usage; fi
main="$(top_of "$main")" || exit 1
[ ! -f "$(marker_of "$main")" ] || die "$main is a lane's clone itself; name the main clone"
main_res="$(resolve "$main")"
main_url="$(git -C "$main" remote get-url origin)" || die "$main has no origin remote"
cfg_dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
state_dir="$cfg_dir/optivem/lane-cleanup"
hours="$(bash "$here/config.sh" --get runStaleHours "$main")" || die "the settings cannot be read; run config.sh --validate"
quiet="$(awk -v h="${hours:-2}" 'BEGIN { m = int(h * 60); print (m < 60 ? 60 : m) }')"
find_clones
load_owners
read_origin
deleted=0
if [ "$mode" = delete ]; then
  status=0
  for target in "${targets[@]}"; do
    t="$(resolve "$target")" || { echo "optivem: lane-cleanup.sh: no folder $target" >&2; status=3; continue; }
    found=false
    for i in ${clones[@]+"${!clones[@]}"}; do
      [ "${clones[$i]}" = "$t" ] || continue
      found=true; do_clone "$i" delete || status=$?; break
    done
    $found || { echo "optivem: lane-cleanup.sh: $target is not a clone of this repo in a scratchpad, so it is not deleted" >&2; status=3; }
  done
  exit "$status"
fi
# The report starts with the counts, so it is held back until every clone is judged; printed also when the run is cut off.
held="$(mktemp -d)" || die "cannot make a temporary folder"
total=0; n_deleted=0; n_changed=0; n_doubtful=0; n_running=0; group=""; complete=false
report() {
  local word="deleted"
  [ "$mode" = run ] || word="would be deleted"
  $complete || echo "note: the run stopped before every clone was judged"
  echo "clones: ${#clones[@]} found, $n_deleted $word, $n_changed on ${default:-the default branch} in a changed form, $n_doubtful doubtful, $n_running of a running session"
  cat "$held/branches" "$held/doubtful" "$held/changed" 2>/dev/null
  [ -z "$group" ] || echo "to delete the changed-form group, on the user's one yes: lane-cleanup.sh delete -C \"$main\" --changed-ok$group"
  cat "$held/deleted" "$held/running" 2>/dev/null
  $complete || cat "$held/one" 2>/dev/null
  rm -rf "$held"
}
exec 3>&1
trap 'report >&3' EXIT   # a `die` inside a held-back call ends with its output still redirected
{ do_branches; main_commits; } >"$held/branches"
for i in ${clones[@]+"${!clones[@]}"}; do
  do_clone "$i" "$mode" >"$held/one"
  cat "$held/one" >>"$held/$class"; : >"$held/one"
  case "$class" in
    deleted) n_deleted=$((n_deleted + 1)) ;;
    changed) n_changed=$((n_changed + 1)); group="$group \"${clones[$i]}\"" ;;
    running) n_running=$((n_running + 1)) ;;
    *) n_doubtful=$((n_doubtful + 1)) ;;
  esac
done
complete=true
