#!/usr/bin/env bash
# Per-clone lock shared by commit.sh and sync.sh (optivem/claude-skills#187, #194); source it, don't run it:
#   . "$here/lock.sh"      # needs $d (the clone) set before lock is called
# Holds only lock/unlock, no EXIT trap (lib.sh sets its own): each script adds its own `trap unlock EXIT`.
# A lock in the clone's git dir, so parallel lanes in one clone never commit, pull or push at once; a lock whose
# process is gone, or still held after OPTIVEM_LOCK_STALE seconds (default 120) of waiting, is taken over.
# The lock is the file optivem.lock/pid, created with bash's noclobber (an exclusive create done by bash itself),
# never mkdir's exit code: uutils coreutils' mkdir (Ubuntu 26.04) also succeeds when another process created the
# directory at the same moment, so two runs held the lock at once (optivem/claude-skills#251).
lock_dir=""
lock() {
  local gd start pid
  gd="$(cd "$d" && cd "$(git rev-parse --git-common-dir)" && pwd)" || return 0
  lock_dir="$gd/optivem.lock"; start="$(date +%s)"
  until mkdir -p "$lock_dir" 2>/dev/null && (set -C; echo "$$" >"$lock_dir/pid") 2>/dev/null; do
    pid="$(cat "$lock_dir/pid" 2>/dev/null)" || pid=""
    if { [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; } || [ $(($(date +%s) - start)) -ge "${OPTIVEM_LOCK_STALE:-120}" ]; then
      echo "optivem: taking over the stale lock $lock_dir" >&2
      mv "$lock_dir/pid" "$lock_dir/pid.stale.$$" 2>/dev/null && rm -f "$lock_dir/pid.stale.$$"
      continue
    fi
    sleep 0.2
  done
}
# The pid file goes first (that frees the lock); the directory only if no one has taken the lock since.
unlock() { [ -z "$lock_dir" ] || { rm -f "$lock_dir/pid"; rmdir "$lock_dir" 2>/dev/null; }; lock_dir=""; }
