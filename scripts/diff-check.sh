#!/usr/bin/env bash
# Check a change's own added lines for editing damage before it is committed (optivem/claude-skills#356): a
# carriage return inside a line (not just its CRLF ending), and a line added twice in a row (8+ non-blank characters).
# Both showed up as a worker's mangled edits on a Windows CRLF checkout that its local gate did not notice.
#
# Usage: diff-check.sh [--repo <dir>] [--cached] [<file>...]
#   --repo    the clone to check (default: the current directory)
#   --cached  check the staged change (default: the working tree against HEAD)
#   <file>    limit the check to these paths
# A repo with no commit yet is checked against the empty tree. Output, one line per finding:
#   error <file>: carriage return inside a line: <line>   must be fixed (exit 1)
#   warn <file>: line added twice in a row: <line>        review it: a mangled edit is fixed, an intended duplicate
#                                                         (e.g. repeated table rows) is kept and named in the result
# Exit codes: 0 no error (warnings may be printed), 1 a carriage return found, 2 bad arguments.
set -euo pipefail

usage() { sed -n '6,9p;14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

repo=. cached=() files=()
while [ $# -gt 0 ]; do
  case "$1" in
    --repo) [ -n "${2:-}" ] || usage; repo="$2"; shift 2 ;;
    --cached) cached=(--cached); shift ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) files+=("$1"); shift ;;
  esac
done

base=HEAD
git -C "$repo" rev-parse --verify -q HEAD >/dev/null 2>&1 || base=4b825dc642cb6eb9a060e54bf8d69288fbee4904  # empty tree

git -C "$repo" diff ${cached[@]+"${cached[@]}"} --no-color -U0 "$base" -- ${files[@]+"${files[@]}"} \
  | awk '
    /^\+\+\+ / { file = substr($0, 7); prev = ""; next }
    /^@@/ { prev = ""; next }
    /^\+/ {
      line = substr($0, 2)
      sub(/\r$/, "", line)                       # the CRLF ending is allowed
      if (index(line, "\r") > 0) { printf "error %s: carriage return inside a line: %s\n", file, line; bad = 1 }
      trimmed = line; gsub(/[ \t]/, "", trimmed)
      if (length(trimmed) >= 8 && line == prev) printf "warn %s: line added twice in a row: %s\n", file, line
      prev = line; next
    }
    { prev = "" }
    END { exit bad }'
