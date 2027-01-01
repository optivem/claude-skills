#!/usr/bin/env bash
# Compare a product's errors before and after a deploy and warn when they rise (optivem/claude-skills#1115). No AI.
# It only warns: it never blocks, undoes or fixes a deploy.
#
# Usage: deploy-errors.sh before [-C <clone>] [--file <path>]   before the deploy: save the error list
#        deploy-errors.sh after  [-C <clone>] [--file <path>]   the deploy's last step: wait, list again, compare
#   -C      the product's clone (default: the current directory's repo)
#   --file  where the "before" list is kept (default: <clone's git dir>/optivem-deploy-errors-before.tsv); name it
#           when the two calls run in different clones or jobs, or when one clone deploys to several places
#
# Settings: errorsCommand (runs with `bash -c` from the clone's root) and errorsWaitMinutes (default 15).
#
# What errorsCommand prints on stdout, exit 0: one line per kind of error, three tab-separated fields
#     <kind> TAB <count> TAB <last time>
#   kind       the same text for the same error in both lists (no ids or times in it)
#   count      a whole number: how often this kind occurred in the command's time window, the same window length in
#              both lists. A count that went down (old errors left the window) is never a rise; 0 is as if not listed.
#   last time  any non-empty text, shown in the warning
# With no errors it prints the single line `none`. Empty output, or any other line, is unreadable: unknown.
# A command that cannot read the monitoring must exit non-zero.
#
# A kind is warned about when it is new (no count before, at least 1 after) or its count at least doubled. A rise in
# the total alone is not warned about.
#
# First line on stdout, and the exit code:
#   saved: ...     exit 0  (before) the list is saved
#   ok: ...        exit 0  (after) no new and no doubled kind
#   warning: ...   exit 1  (after) followed by one line per new or doubled kind
#   unknown: ...   exit 3  the errors could not be compared or saved, with the reason; never read it as "no errors"
# Bad arguments: exit 2. The command's own stderr passes through.
# The command is stopped after 300 seconds (OPTIVEM_ERRORS_TIMEOUT_SECONDS), where `timeout` is installed.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { echo "usage: deploy-errors.sh before|after [-C <clone>] [--file <path>]" >&2; exit 2; }
unknown() { echo "unknown: $*"; exit 3; }
trap 'unknown "stopped before it finished"' HUP INT TERM

mode="${1:-}"; [ "$mode" = before ] || [ "$mode" = after ] || usage
shift
dir=. file=""
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] && [ -n "$2" ] || usage; dir="$2"; shift 2 ;;
    --file) [ $# -ge 2 ] && [ -n "$2" ] || usage; file="$2"; shift 2 ;;
    *) usage ;;
  esac
done

# config.sh skips the repo's file outside a clone, which would read as "no command".
root="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || unknown "$dir is not a git clone"
if [ -z "$file" ]; then
  gitdir="$(git -C "$root" rev-parse --absolute-git-dir)" || unknown "could not find the git dir of $root"
  file="$gitdir/optivem-deploy-errors-before.tsv"
fi
# An earlier deploy's list must never stand in for this one's, so it goes before anything else can fail.
if [ "$mode" = before ]; then
  rm -f -- "$file" || unknown "could not remove the earlier list $file"
fi

cmd="$(bash "$here/config.sh" --get errorsCommand "$root")" || unknown "could not read the errorsCommand setting of $root (see the error above)"
[[ "$cmd" =~ [^[:space:]] ]] || unknown "no errorsCommand is set for $root"

if [ "$mode" = after ]; then
  [ -f "$file" ] || unknown "no list from before the deploy ($file): run 'deploy-errors.sh before' first"
  minutes="$(bash "$here/config.sh" --get errorsWaitMinutes "$root")" || unknown "could not read the errorsWaitMinutes setting of $root (see the error above)"
  [[ "$minutes" =~ ^[0-9]{1,5}$ ]] || unknown "errorsWaitMinutes of $root is not a whole number of minutes: '$minutes'"
fi

case "$file" in /*|?:*) ;; *) file="./$file" ;; esac   # awk would read a bare name with a = as an assignment
tmp="$(mktemp -d)" || unknown "could not make a temporary directory"
trap 'rm -rf "$tmp"' EXIT

# Runs errorsCommand and writes its checked list to $1, one `<count> TAB <kind> TAB <last time>` line per kind.
list_errors() { # <out>
  local limit="${OPTIVEM_ERRORS_TIMEOUT_SECONDS:-300}" rc=0 bad
  if command -v timeout >/dev/null 2>&1; then
    (cd "$root" && timeout -k 5 "$limit" bash -c "$cmd") </dev/null >"$tmp/raw" || rc=$?
  else
    (cd "$root" && bash -c "$cmd") </dev/null >"$tmp/raw" || rc=$?
  fi
  [ "$rc" -ne 124 ] || unknown "errorsCommand timed out after $limit seconds: $cmd"
  [ "$rc" -eq 0 ] || unknown "errorsCommand failed (exit $rc): $cmd"
  # The error texts are data. Control characters are dropped (tab and newline stay), so a printed kind is one line.
  LC_ALL=C tr -d '\000-\010\013-\037\177' <"$tmp/raw" >"$tmp/clean" || unknown "could not read the output of errorsCommand"
  bad="$(LC_ALL=C awk -F '\t' -v out="$1" '
    BEGIN { printf "" > out }
    /^[[:space:]]*$/ { next }
    $0 == "none" { none = 1; next }
    NF != 3 || $1 !~ /[^ ]/ || $2 !~ /^[0-9]+$/ || length($2) > 15 || $3 !~ /[^ ]/ { print "line " NR " is not <kind> TAB <count> TAB <last time>"; failed = 1; exit }
    { if (!($1 in n)) { order[++k] = $1 }; n[$1] += $2; last[$1] = $3 }
    END {
      if (failed) exit
      if (!k && !none) { print "it printed nothing (no errors is the single line: none)"; exit }
      if (k && none) { print "it printed both the line none and error lines"; exit }
      for (i = 1; i <= k; i++) printf "%.0f\t%s\t%s\n", n[order[i]], order[i], last[order[i]] > out
    }' "$tmp/clean")" || unknown "could not parse the output of errorsCommand"
  [ -z "$bad" ] || unknown "unreadable output of errorsCommand: $bad: $cmd"
}

if [ "$mode" = before ]; then
  list_errors "$tmp/before"
  mkdir -p -- "$(dirname -- "$file")" && cp -- "$tmp/before" "$file" || { rm -f -- "$file"; unknown "could not save the list to $file"; }   # never half a list
  echo "saved: $(wc -l <"$file" | tr -d ' ') kinds of error before the deploy, in $file"
  exit 0
fi

# A saved list that was changed or cut short would make every kind look new or none.
LC_ALL=C awk -F '\t' 'NF != 3 || $1 !~ /^[0-9]+$/ { exit 1 }' "$file" || unknown "the list from before the deploy cannot be read: $file"
[ "$minutes" -eq 0 ] || { echo "waiting $minutes minutes before listing the errors again" >&2; sleep "$((10#$minutes * 60))" || unknown "the wait was interrupted"; }
list_errors "$tmp/after"

# FILENAME, not NR == FNR: an empty "before" list (no errors) must not make the "after" list read as the "before" one.
LC_ALL=C B="$file" awk -F '\t' '
  FILENAME == ENVIRON["B"] { was[$2] = $1 + 0; next }
  { now = $1 + 0; old = ($2 in was) ? was[$2] : 0 }
  now == 0 { next }
  old == 0 { printf "  new: %s (%.0f, last %s)\n", $2, now, $3; next }
  now >= 2 * old { printf "  doubled: %s (%.0f before, %.0f now, last %s)\n", $2, old, now, $3 }
' "$file" "$tmp/after" >"$tmp/rises" || unknown "could not compare the two lists"

# Each list is for one deploy: once compared, it is gone.
rm -f -- "$file" || echo "deploy-errors: could not remove $file" >&2
if [ -s "$tmp/rises" ]; then
  echo "warning: $(wc -l <"$tmp/rises" | tr -d ' ') kinds of error are new or at least doubled after the deploy"
  cat "$tmp/rises"
  exit 1
fi
echo "ok: no kind of error is new or doubled after the deploy"
