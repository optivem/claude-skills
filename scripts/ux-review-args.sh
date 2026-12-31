#!/usr/bin/env bash
# The arguments of /optivem:ux-review (optivem/claude-skills#1012): one repository, both reviews or one of them.
#
# Usage: ux-review-args.sh [--repo <name|owner/repo|path>] [--look | --reuse]
# Prints `repo <value>` (`.`: the current repo) and `reviews <look reuse|look|reuse>`.
# Exit codes: 0 ok, 2 refused arguments (--workspace, --scope, two repos, both --look and --reuse, anything else).
set -euo pipefail
die() { echo "ux-review: $*" >&2; exit 2; }
repo=""; look=0; reuse=0
while [ $# -gt 0 ]; do
  case "$1" in
    --workspace|--scope) die "$1 is not supported: a UX review covers one repository. Run it in that repo, or name it with --repo <name>." ;;
    --repo)
      [ $# -ge 2 ] && [ -n "$2" ] && [[ "$2" != --* ]] || die "--repo needs a repository (name, owner/repo or path)."
      [ -z "$repo" ] && [[ "$2" != *,* ]] || die "one repository only: run the review once per repo."
      repo="$2"; shift 2 ;;
    --look) look=1; shift ;;
    --reuse) reuse=1; shift ;;
    *) die "unknown argument '$1'. Usage: /optivem:ux-review [--repo <name|owner/repo|path>] [--look | --reuse]" ;;
  esac
done
[ $((look + reuse)) -lt 2 ] || die "--look and --reuse each mean only that review: leave both out to run both."
if [ "$look" -eq 1 ]; then reviews=look; elif [ "$reuse" -eq 1 ]; then reviews=reuse; else reviews="look reuse"; fi
printf 'repo %s\nreviews %s\n' "${repo:-.}" "$reviews"
