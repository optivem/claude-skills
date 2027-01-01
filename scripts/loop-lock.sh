# The loop lock (optivem/claude-skills#491, #1083): one run per loop and clone at a time. Source it, don't run it;
# scripts/loop.sh and scripts/morning.sh share it, so a scheduled wake-up and an all-day window never run the same loop
# of a clone side by side.
#
# take_lock <file>: writes this shell's pid ($$) into <file>, created exclusively (noclobber); a lock whose process is
# gone is taken over, saying so on stderr. Returns 0 taken; 1 held by a live process (its pid is printed); 2 the file
# cannot be created. The caller removes the file when it ends.
take_lock() {
  local pid
  until (set -C; echo "$$" >"$1") 2>/dev/null; do
    [ -e "$1" ] || { echo "optivem: cannot create the lock $1" >&2; return 2; }
    pid="$(cat "$1" 2>/dev/null)" || pid=""
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then echo "$pid"; return 1; fi
    echo "optivem: taking over the stale lock $1 (pid ${pid:-none} is gone)" >&2
    rm -f "$1"
  done
}
