#!/usr/bin/env bash
# Run the repo's smoke test before a deploy (optivem/claude-skills#1114). The command is the repo's smokeTest setting;
# it runs with `bash -c` from the clone's root, its output on stderr, and only its exit code is read.
# Usage: smoke-test.sh [-C <clone>]   (default: the current directory's repo)
# Prints one answer line on stdout:
#   green    exit 0: the command exited 0: deploy
#   none     exit 0: the repo names no smoke test: deploy as before
#   red      exit 1: the command failed: don't deploy
#   not run  exit 3: the command could not run or did not finish (not executable, not found, timed out, stopped by a
#            signal), or the clone or its settings could not be read: don't deploy, never a pass
# Bad arguments: exit 2.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
not_run() { echo "not run: $*"; exit 3; }
trap 'not_run "the smoke test was stopped before it finished"' HUP INT TERM

dir=.
case $# in
  0) ;;
  2) [ "$1" = -C ] && [ -n "$2" ] || { echo "usage: smoke-test.sh [-C <clone>]" >&2; exit 2; }; dir="$2" ;;
  *) echo "usage: smoke-test.sh [-C <clone>]" >&2; exit 2 ;;
esac
# config.sh skips the repo's file outside a clone, which would read as "none named".
root="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || not_run "$dir is not a git clone"
cmd="$(bash "$here/config.sh" --get smokeTest "$root")" || not_run "could not read the smokeTest setting of $root (see the error above)"
[ -n "$cmd" ] || { echo "none: $root names no smoke test"; exit 0; }
[[ "$cmd" =~ [^[:space:]] ]] || not_run "smokeTest of $root is blank; name a command or set it to null"

(cd "$root" && bash -c "$cmd") </dev/null >&2
rc=$?
case "$rc" in
  0) echo "green: $cmd"; exit 0 ;;
  124) not_run "timed out (exit 124): $cmd" ;;
  126|127) not_run "the command could not be run (exit $rc): $cmd" ;;
esac
[ "$rc" -le 128 ] || not_run "stopped by a signal before it finished (exit $rc): $cmd"
echo "red: exit $rc: $cmd"; exit 1
