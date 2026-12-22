#!/usr/bin/env bash
# Read-only safety check for /optivem:wrap-up (optivem/claude-skills#282): is it safe to commit and push each clone now?
# Changes nothing in any clone (no fetch, no commit, no stash); it only reads git state, and with --gate runs the gate.
#
# Usage: wrap-up-check.sh [--gate "<command>"] <clone>...
#        wrap-up-check.sh --hook   the plugin's Stop hook (optivem/claude-skills#691): reads the hook's JSON on stdin and
#                                  checks the clone of the current directory; prints the `block` lines as a systemMessage
#                                  (a warning) and always exits 0, so it never blocks the session from ending. Skipped
#                                  (silent) where the environment has its own stop check (CLAUDE_CODE_REMOTE set: a cloud
#                                  session) or when stop_hook_active is true; also silent outside a git clone.
#   --gate  the repo's verification gate (from its CLAUDE.md), run in each clone that has uncommitted changes or
#           unpushed commits; a non-zero exit is a red gate
# One line per finding: `block <clone>: <reason>; fix: <what makes it safe>`, or `ok <clone>: ...` for a clone with
# none. Exit 0: safe (no `block` line); exit 1: not safe.
# Blocks: a rebase, merge or cherry-pick in progress; the per-clone lock (optivem.lock) held by a live commit or sync;
# unpushed commits whose push would fail (the upstream moved and rebasing them conflicts); a red gate.
# Not checked here (skill judgment): a worker mid-ticket, never a block here (wrap-up drains a running implement run
# before this check, optivem/claude-skills#461); another session's uncommitted files do not block (wrap-up
# commits only this session's files and lists the rest).
set -euo pipefail
if [ "${1:-}" = "--hook" ]; then
  input="$(cat 2>/dev/null || true)"
  [ -z "${CLAUDE_CODE_REMOTE:-}" ] || exit 0
  ! grep -Eq '"stop_hook_active"[[:space:]]*:[[:space:]]*true' <<<"$input" || exit 0
  git rev-parse --show-toplevel >/dev/null 2>&1 || exit 0
  res="$(bash "${BASH_SOURCE[0]}" "$(git rev-parse --show-toplevel)" 2>&1 || true)"
  blocks="$(grep '^block ' <<<"$res" | tr -d '\r' || true)"
  if [ -n "$blocks" ]; then
    printf '{"systemMessage": %s}\n' "$(jq -Rs '"optivem wrap-up check: the session is ending, but this is not safe to commit and push yet:\n" + .' <<<"$blocks")"
  fi
  exit 0
fi
gate=""
if [ "${1:-}" = "--gate" ]; then gate="${2:?usage: wrap-up-check.sh [--gate \"<command>\"] <clone>...}"; shift 2; fi
[ "$#" -gt 0 ] || { echo "usage: wrap-up-check.sh [--gate \"<command>\"] <clone>..." >&2; exit 1; }

# Who holds the lock directory $1; fails when its holder is known to be gone. The pid file names the process, except on
# Windows, where gh-optivem leaves it blank and names its Windows process in a file go.<pid>.<n> beside it. A holder that
# can't be told counts as live.
lock_holder() {
  local pid m list
  pid="$(tr -d '[:space:]' <"$1/pid" 2>/dev/null)" || pid=""
  if [ -n "$pid" ]; then kill -0 "$pid" 2>/dev/null || return 1; echo "pid $pid"; return; fi
  for m in "$1"/go.*; do
    [ -e "$m" ] || break
    pid="${m##*/go.}"; pid="${pid%%.*}"
    list="$(ps -W 2>/dev/null | awk 'NR > 1 { print $4 }')"
    { [ -n "$list" ] && ! grep -qx "$pid" <<<"$list"; } || { echo "Windows pid $pid"; return; }
  done
  [ -z "$pid" ] || return 1
  echo "holder unknown"
}

rc=0
for d in "$@"; do
  top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" || { echo "block $d: not a git clone; fix: pass a clone's path"; rc=1; continue; }
  found=0
  note() { echo "block $top: $1; fix: $2"; found=1; rc=1; }
  gp() { p="$(git -C "$top" rev-parse --git-path "$1")"; case "$p" in /*|[A-Za-z]:*) echo "$p" ;; *) echo "$top/$p" ;; esac; }

  [ ! -e "$(gp rebase-merge)" ] && [ ! -e "$(gp rebase-apply)" ] || note "a rebase is in progress" "finish it (git rebase --continue) or abort it (git rebase --abort), then wrap up again"
  [ ! -e "$(gp MERGE_HEAD)" ] || note "a merge is in progress" "finish it or abort it (git merge --abort), then wrap up again"
  [ ! -e "$(gp CHERRY_PICK_HEAD)" ] || note "a cherry-pick is in progress" "finish it (git cherry-pick --continue) or abort it (git cherry-pick --abort), then wrap up again"

  gd="$(cd "$top" && cd "$(git rev-parse --git-common-dir)" && pwd)"
  if [ -f "$gd/optivem.lock/pid" ]; then
    if holder="$(lock_holder "$gd/optivem.lock")"; then
      note "a commit or sync holds the clone's lock ($holder)" "wait for it to finish (it releases the lock itself; one left behind is taken over by the next \`gh optivem sync\`), then wrap up again"
    fi
  fi

  ahead=0; behind=0
  if up="$(git -C "$top" rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null)"; then
    read -r behind ahead < <(git -C "$top" rev-list --left-right --count "$up...HEAD" | tr -d '\r') || true
    if [ "${ahead:-0}" -gt 0 ] && [ "${behind:-0}" -gt 0 ]; then
      # Rebasing the unpushed commits onto the upstream must merge cleanly, else the push after the pull fails.
      conflict=0
      if git -C "$top" merge-tree --write-tree --quiet HEAD HEAD >/dev/null 2>&1; then
        git -C "$top" merge-tree --write-tree --quiet HEAD "$up" >/dev/null 2>&1 || conflict=1
      elif base="$(git -C "$top" merge-base HEAD "$up" 2>/dev/null)"; then  # git before 2.38: the old merge-tree prints conflict markers
        git -C "$top" merge-tree "$base" HEAD "$up" 2>/dev/null | grep -q '^+<<<<<<<' && conflict=1
      else
        echo "info $top: could not test whether the $ahead unpushed commit(s) would conflict with $up (no merge base)"
      fi
      [ "$conflict" -eq 0 ] || note "$ahead unpushed commit(s) conflict with $up ($behind new there), so the push would fail" "resolve it first: git pull --rebase, fix the conflict, push"
    fi
  fi

  if [ -n "$gate" ]; then
    dirty="$(git -C "$top" status --porcelain 2>/dev/null | head -n1)"
    if [ -n "$dirty" ] || [ "${ahead:-0}" -gt 0 ]; then
      if ! (cd "$top" && bash -c "$gate") >/dev/null 2>&1; then
        note "the gate is red ($gate)" "fix it, or decide to leave the changes uncommitted, then wrap up again"
      fi
    fi
  fi

  [ "$found" -eq 1 ] || echo "ok $top: nothing blocks a wrap-up"
done
exit "$rc"
