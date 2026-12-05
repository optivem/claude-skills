#!/usr/bin/env bash
# Per-clone lock shared by commit.sh and sync.sh (optivem/claude-skills#187, #194); source it, don't run it:
#   . "$here/lock.sh"      # needs $d (the clone) set before lock is called
# Holds only lock/unlock, no EXIT trap (lib.sh sets its own): each script adds its own `trap unlock EXIT`.
# A mkdir lock in the clone's git dir, so parallel lanes in one clone never commit, pull or push at once; a lock
# whose process is gone, or still held after OPTIVEM_LOCK_STALE seconds (default 120) of waiting, is taken over.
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
