#!/usr/bin/env bash
# The open pipeline Bugs of a repo: the issues the pipeline-bug caller (optivem/actions file-pipeline-bug) files
# for a red pipeline, for /optivem:implement step 1, which scans no pipeline itself (optivem/claude-skills#525).
# One REST call per repo: the open issues labelled P0 (the caller's label), kept when the title starts with the
# caller's title prefix "Pipeline red: ". Oldest first.
#
# Usage: pipeline-bugs.sh [-C <clone dir>]... [--repo <owner/repo>]...
#   -C <dir>          a clone (its origin's owner/repo); repeatable
#   --repo <o/r>      a repo by name; repeatable
#   (none)            the current directory's repo
# Prints one line per Bug: `<owner/repo>#<N> <title>`; a repo without any prints nothing.
#
# Exit codes: 0 ok, 1 a repo could not be read (its line on stderr names it and the cause), 2 bad arguments.
set -uo pipefail

usage() { sed -n '7,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

slug_of() { # <dir>: owner/repo of its github origin
  git -C "$1" remote get-url origin 2>/dev/null | sed -E 's#^(git@github\.com:|https://github\.com/)##; s#\.git$##'
}

repos=()
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] || usage; s="$(slug_of "$2")"; [ -n "$s" ] || { echo "optivem: $2 has no github origin" >&2; exit 1; }; repos+=("$s"); shift 2 ;;
    --repo) [ $# -ge 2 ] || usage; repos+=("$2"); shift 2 ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
done
if [ ${#repos[@]} -eq 0 ]; then
  s="$(slug_of .)"; [ -n "$s" ] || { echo "optivem: not in a clone with a github origin; pass -C or --repo" >&2; exit 1; }
  repos=("$s")
fi

rc=0
for r in "${repos[@]}"; do
  if ! out="$(gh api --paginate "repos/$r/issues?state=open&labels=P0&sort=created&direction=asc&per_page=100" \
      --jq '.[] | select(.pull_request | not) | select(.title | startswith("Pipeline red: ")) | "\(.number)\t\(.title)"' 2>&1)"; then
    echo "optivem: could not list the open issues of $r: $(tail -n 1 <<<"$out")" >&2
    rc=1; continue
  fi
  while IFS=$'\t' read -r n t; do
    t="${t%$'\r'}" # jq on Windows ends lines with CRLF
    [ -n "$n" ] && printf '%s#%s %s\n' "$r" "$n" "$t"
  done <<<"$out"
done
exit "$rc"
