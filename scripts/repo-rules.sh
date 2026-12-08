#!/usr/bin/env bash
# Print which file holds a repo's verification gate, so no skill reads a file that may not exist (optivem/claude-skills#312).
#
# Usage: repo-rules.sh [clone-dir]
#   clone-dir   the repo (default: the current directory)
# Prints one line and exits 0 in every case (a missing file is an expected case, not an error):
#   source CLAUDE.md                          the repo has a CLAUDE.md: read it for the gate
#   source CONTRIBUTING.md                    no CLAUDE.md, but a CONTRIBUTING.md that names a gate (see below), or that
#                                             names none and there are no CI workflow files either
#   source ci .github/workflows/a.yml ...     neither: the CI workflow files (point at them, don't parse them); also when
#                                             CONTRIBUTING.md names no gate (optivem/claude-skills#383)
#   source none                               none of the three
# "Names a gate" (heuristic, CONTRIBUTING.md only): a backtick code span, or a 4-space/tab indented line, containing the
# word test, lint, build, validate, verify or check. Plain prose mentioning those words does not count.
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

ci_files=""
for f in "$dir"/.github/workflows/*; do
  [ -f "$f" ] && ci_files="$ci_files .github/workflows/${f##*/}"
done

# CONTRIBUTING.md "names a gate" when a code span (`...`) or an indented/fenced command line mentions test, lint, build,
# validate, verify or check as a word; prose that only says "please test your changes" does not count.
names_gate() {
  grep -Eiq '`[^`]*\b(test|tests|lint|build|validate|verify|check)\b[^`]*`|^(    |	)[^[:space:]].*\b(test|tests|lint|build|validate|verify|check)\b' "$1"
}

if [ -f "$dir/CLAUDE.md" ]; then
  echo "source CLAUDE.md"
elif [ -f "$dir/CONTRIBUTING.md" ] && { names_gate "$dir/CONTRIBUTING.md" || [ -z "$ci_files" ]; }; then
  echo "source CONTRIBUTING.md"
elif [ -n "$ci_files" ]; then
  echo "source ci$ci_files"
else
  echo "source none"
fi
