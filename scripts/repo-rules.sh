#!/usr/bin/env bash
# Print which file holds a repo's verification gate, so no skill reads a file that may not exist (optivem/claude-skills#312).
#
# Usage: repo-rules.sh [clone-dir]
#   clone-dir   the repo (default: the current directory)
# Prints one line and exits 0 in every case (a missing file is an expected case, not an error):
#   source CLAUDE.md                          the repo has a CLAUDE.md: read it for the gate
#   source CONTRIBUTING.md                    no CLAUDE.md, but a CONTRIBUTING.md
#   source ci .github/workflows/a.yml ...     neither: the CI workflow files (point at them, don't parse them)
#   source none                               none of the three
# A CLAUDE.md that states no gate is a judgment for the caller: it then falls back to the next source itself.
# Exit codes: 0 ok, 2 bad arguments or the directory does not exist.
set -euo pipefail

usage() { sed -n '3,5p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
dir=""
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage ;;
    -*) usage ;;
    *) if [ -z "$dir" ]; then dir="$1"; else usage; fi; shift ;;
  esac
done
dir="${dir:-.}"
[ -d "$dir" ] || { echo "repo-rules.sh: not a directory: $dir" >&2; exit 2; }

if [ -f "$dir/CLAUDE.md" ]; then
  echo "source CLAUDE.md"
elif [ -f "$dir/CONTRIBUTING.md" ]; then
  echo "source CONTRIBUTING.md"
else
  wf=""
  for f in "$dir"/.github/workflows/*; do
    [ -f "$f" ] && wf="$wf .github/workflows/${f##*/}"
  done
  if [ -n "$wf" ]; then echo "source ci$wf"; else echo "source none"; fi
fi
