#!/usr/bin/env bash
# The push hold of an implement run on a clone (optivem/claude-skills#575, #660). Pulling and pushing itself is
# `gh optivem sync` (or the syncCommand setting), which gh-optivem.sh runs; this script never does it on its own.
#
# Usage: sync.sh --hold "<who>" [repo-dir]
#        sync.sh --stuck "<ref>" --who "<who>" [repo-dir]
#        sync.sh --release [--who "<who>"] [--accepted "<ref>..."] [--no-push] [repo-dir]
#   repo-dir     the clone (default: the current directory's)
#   --hold "<who>"  hold the clone's pushes and pulls: write <who> to <git dir>/optivem-push-hold; while it is there
#                every `gh optivem sync` and commit neither pulls nor pushes, and its line says `pull held by <who>`.
#                /optivem:implement holds a clone while its workers commit with --no-push, so a worker that drops the
#                flag, or another session's commit, can't push the run's unreviewed commits, nor rebase them mid-run onto
#                what origin got meanwhile. Refused (exit 3) in a clone another holder already holds, rather than overwrite
#                its hold (optivem/claude-skills#689). The file is in the clone's common git dir (like optivem.lock and
#                optivem-owner), so a linked worktree sees it too.
#   --release    lift the hold (remove that file), then pull and push the clone (gh-optivem.sh sync): the only integration
#                point. When that sync can't run (gh-optivem missing or too old, unreadable settings) it fails before the
#                hold is lifted.
#   --who "<who>"   with --release: lift only <who>'s own hold; another holder's hold is left and the release refused
#                (exit 3), so one run's release never pushes another run's held commits.
#   --stuck "<ref>" --who "<who>"  record <ref> (owner/repo#N) in <who>'s hold as a ticket the run marked stuck
#                (optivem/claude-skills#772); exit 1 when there is no hold, 3 when it is another holder's.
#   --accepted "<ref>..."  with --release: the refs the run accepted (gate and review passed; owner/repo#N, space- or
#                comma-separated, anything else a usage error); an unpushed commit
#                that names none of them is refused like a stuck ticket's.
#   --no-push    with --release: lift the hold only, never pull or push; the unpushed commits stay local (counted on
#                the line). stuck.md uses it, so a stuck ticket's commit is saved and dropped before anything pushes.
#   A --release that would push refuses (exit 4, the hold kept, nothing pulled or pushed) while a commit not on origin
#   is a stuck ticket's (its subject names a ref recorded with --stuck, or it exactly reverts such a commit; lib.sh
#   ticket_commit), or, with --accepted, whose subject does not name accepted refs only (a short `#N`: this repo's). After the `refused` line, one line per kind
#   names each such commit (`<sha> <subject>`) and what to do: a stuck ticket's (save it, revert it,
#   `stuck-branch.sh drop-commit`), one naming a stuck ticket with other tickets (never reverted or dropped), and those
#   of another session or a not-accepted ticket (never dropped as stuck; optivem/claude-skills#1002).
#
# One line on stdout: <repo>: <what happened>.
# Exit codes: 0 ok (a clone the sync skipped included), 1 failed, 2 bad arguments, 3 another holder's hold (--hold,
# --release --who, --stuck), 4 a release refused for a stuck or not-accepted ticket's commit, 6 the sync hit a conflict
# (aborted, nothing changed), 7 the sync refused the push (local commits on the default branch with a PR strategy, or a
# branch that isn't yours).
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$here/lib.sh"

usage() { sed -n '5,39p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

hold="" release=false relwho="" stuck="" accepted="" accepted_set=false nopush=false
while [ $# -gt 0 ]; do
  case "$1" in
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
modes=0; [ -z "$hold" ] || modes=$((modes + 1)); [ -z "$stuck" ] || modes=$((modes + 1)); ! $release || modes=$((modes + 1))
[ "$modes" -eq 1 ] || usage
{ [ -n "$stuck" ] && [ -z "$relwho" ]; } && usage
{ [ -n "$hold" ] && [ -n "$relwho" ]; } && usage
{ { $accepted_set || $nopush; } && ! $release; } && usage
# --accepted: owner/repo#N refs, space- or comma-separated; any other entry is a usage error, never a silent
# not-accepted refusal of every commit (optivem/claude-skills#875).
accepted="${accepted//,/ }"
for ref in $accepted; do
  [[ "$ref" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[0-9]+$ ]] || { echo "optivem: --accepted takes owner/repo#N refs, space- or comma-separated; not a ref: $ref" >&2; exit 2; }
done

d="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || { echo "optivem: '$dir' is not in a git repo" >&2; exit 1; }
name="${d##*/}"
# The push hold lives in the clone's common git dir, like the lock and the owner marker: `--git-path` would
# give a linked worktree its own private file, so a commit there never saw the clone's hold (optivem/claude-skills#689).
f="$(cd "$d" && cd "$(git rev-parse --git-common-dir)" && pwd)" || { echo "$name: failed: can't find the clone's git dir"; exit 1; }
f="$f/optivem-push-hold"
holder() { head -n1 "$f" 2>/dev/null | tr -d '\r'; }

if [ -n "$hold" ]; then
  if [ -f "$f" ] && [ -n "$(holder)" ] && [ "$(holder)" != "$hold" ]; then
    echo "$name: refused: already held by $(holder) ($f); a second hold would let one run's release push the other's commits. Work elsewhere, or, if that run is gone (preflight's push-hold warning), lift it with sync.sh --release"
    exit 3
  fi
  # The same holder holding again keeps the file, so its --stuck lines stay.
  [ -f "$f" ] && [ "$(holder)" = "$hold" ] || printf '%s\n' "$hold" >"$f" || { echo "$name: failed: can't write $f"; exit 1; }
  echo "$name: pushes and pulls held by $hold ($f); lift with sync.sh --release"; exit 0
fi
if [ -n "$stuck" ]; then
  [ -f "$f" ] || { echo "$name: failed: no push hold to record $stuck in ($f); hold the clone first"; exit 1; }
  [ "$(holder)" = "$relwho" ] || { echo "$name: refused: held by $(holder), not $relwho ($f)"; exit 3; }
  grep -qxF "stuck $stuck" "$f" || printf 'stuck %s\n' "$stuck" >>"$f" || { echo "$name: failed: can't write $f"; exit 1; }
  echo "$name: $stuck marked stuck in the hold of $relwho; a --release that would push refuses its commits"; exit 0
fi

# accepted_only <sha>: the commit's subject names accepted refs and no others (optivem/claude-skills#1069); a mention
# in the body accepts nothing. Exit 1: not accepted; 2: the commit can't be read.
accepted_only() {
  local refs ref
  refs="$(subject_refs "$d" "$1")" || return 2
  [ -n "$refs" ] || return 1
  for ref in $refs; do [[ " ${accepted//$'\n'/ } " == *" $ref "* ]] || return 1; done
}
# The commits not on origin that a release must not push (optivem/claude-skills#772): a stuck ticket's (a ref recorded
# in the hold), or, with --accepted, one whose subject is not of accepted refs only. Prints `stuck <sha> <subject>`,
# `multi <sha> <subject>` (a stuck ref with other tickets) or `other <sha> <subject>` per commit; returns 1 when the
# commits can't be listed or read.
unaccepted() {
  local shas sha ref kind whose rc own=" " stucks=""
  [ ! -f "$f" ] || stucks="$(sed -n 's/^stuck //p' "$f" | tr -d '\r')" || return 1
  { [ -n "$stucks" ] || $accepted_set; } || return 0
  shas="$(git -C "$d" rev-list --reverse --topo-order HEAD --not --remotes=origin)" || return 1
  for sha in $shas; do
    kind=""
    for ref in $stucks; do
      whose="$(ticket_commit "$d" "$sha" "$ref" "$own")" || return 1
      case "$whose" in multi) kind=multi ;; own) [ -n "$kind" ] || kind=stuck ;; esac
    done
    [ "$kind" != stuck ] || own+="$sha "
    if [ -z "$kind" ] && $accepted_set; then
      rc=0; accepted_only "$sha" || rc=$?
      case "$rc" in 0) ;; 1) kind=other ;; *) return 1 ;; esac
    fi
    [ -z "$kind" ] || git -C "$d" log -1 --format="$kind %h %s" "$sha" || return 1
  done
}

# --release
if [ -n "$relwho" ] && [ -f "$f" ] && [ "$(holder)" != "$relwho" ]; then
  echo "$name: refused: held by $(holder), not $relwho ($f); not pulled or pushed, that run releases it"; exit 3
fi
if $nopush; then
  n="$(git -C "$d" rev-list --count HEAD --not --remotes=origin)" || { echo "$name: failed: can't count the unpushed commits; the hold is kept"; exit 1; }
  rm -f "$f" || { echo "$name: failed: can't remove $f"; exit 1; }
  echo "$name: hold lifted, not pulled or pushed (--no-push); $n unpushed commit(s) stay local"; exit 0
fi
bad="$(unaccepted)" || { echo "$name: failed: can't list the unpushed commits, so not pulled or pushed, the hold kept"; exit 1; }
if [ -n "$bad" ]; then
  of_kind() { sed -n "s/^$1 //p" <<<"$bad" | paste -sd ';' - | sed 's/;/; /g'; }
  echo "$name: refused: not pulled or pushed, the hold kept (or lift with --release --no-push: every commit stays local)"
  list="$(of_kind stuck)"
  [ -z "$list" ] || echo "$name: stuck ticket's unpushed commit(s): $list. Save each ticket's with stuck-branch.sh save, revert them (git revert, newest first), drop both with stuck-branch.sh drop-commit -C $d <ref>${relwho:+ --who \"$relwho\"}, then release again"
  list="$(of_kind multi)"
  [ -z "$list" ] || echo "$name: unpushed commit(s) naming a stuck ticket together with other tickets: $list. Never revert or drop one: lift with --release --no-push, so every commit stays local, and name it in the report"
  list="$(of_kind other)"
  [ -z "$list" ] || echo "$name: unpushed commit(s) whose subject does not name accepted refs only, of another session or a not-accepted ticket: $list. A ticket of this run: handle it as a stuck one; another session's: never drop it, lift with --release --no-push and leave it to that session, or, when it may be pushed, release without --accepted"
  exit 4
fi
bash "$here/gh-optivem.sh" sync-check "$d" || { echo "$name: failed: not pulled or pushed, the hold kept: the clone can't be synced (see the line above)"; exit 1; }
rm -f "$f" || { echo "$name: failed: can't remove $f; not pulled or pushed"; exit 1; }
bash "$here/gh-optivem.sh" sync "$d"; rc=$?
case "$rc" in 0|6|7) exit "$rc" ;; *) exit 1 ;; esac
