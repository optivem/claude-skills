#!/usr/bin/env bash
# Read or set an issue's native GitHub issue type (gh issue create has no --type flag).
# Usage: issue-type.sh <issue>          print the issue's type name (empty line when it has none)
#        issue-type.sh <issue> <type>   set the type by name, e.g. Bug, Feature or Task (case-insensitive)
# <issue> is owner/repo#N, an issue URL, or #N / N for the current repo.
#
# Exit codes: 0 ok, 1 error, 2 bad arguments, 3 the repo's owner has no issue types (a user account, or an
# organization with none enabled, or no type of that name): carry on without a type, never fall back to labels; 5 the
# repo isn't attached to this session (add_repo): treat it
# like 3.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '3,5p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
gh_time_limit

# Split an issue ref into "<owner/repo> <N>".
parse() {
  local arg="${1%$'\r'}" repo num
  case "$arg" in
    https://github.com/*/*/issues/*) arg="${arg#https://github.com/}"; repo="${arg%%/issues/*}"; num="${arg##*/issues/}"; num="${num%%[/?#]*}" ;;
    */*#*) repo="${arg%%#*}"; num="${arg#*#}" ;;
    \#*|[0-9]*) repo="$(repo_of)" \
                  || die "could not resolve the current repo for '$arg'; write it as owner/repo#N"
                num="${arg#\#}" ;;
    *) die "'$arg' is not an issue ref (owner/repo#N, an issue URL, or #N)" ;;
  esac
  [[ "$num" =~ ^[0-9]+$ ]] || die "'$arg' is not an issue ref (owner/repo#N, an issue URL, or #N)"
  echo "$repo $num"
}

[ $# -eq 1 ] || [ $# -eq 2 ] || usage
case "$1" in -h|--help) usage ;; esac
ref="$(parse "$1")"; read -r repo num <<<"$ref"

# Reading goes through REST, which also works where GraphQL is blocked (e.g. cloud sessions).
if [ $# -eq 1 ]; then
  name="$(ghs api "repos/$repo/issues/$num" --jq '.type.name // ""')" \
    || die "could not read $repo#$num (does it exist, and is gh authenticated with repo scope?)"
  echo "$name"
  exit 0
fi

# Setting goes through REST too (PATCH with type=<name>), which works in cloud sessions where GraphQL is refused. REST
# answers 422 for a type name the owner doesn't have: no issue types enabled, or no such name (optivem/claude-skills#718).
want="$(tr '[:upper:]' '[:lower:]' <<<"$2")"; want="$(tr '[:lower:]' '[:upper:]' <<<"${want:0:1}")${want:1}"
errf2="$(mktemp)"; trap 'rm -f "$errf2"' EXIT
if ! name="$(ghs api -X PATCH "repos/$repo/issues/$num" -f type="$want" --jq '.type.name // ""' 2>"$errf2")"; then
  if grep -q 'HTTP 422' "$errf2"; then
    echo "optivem: ${repo%%/*} has no issue type '$want' (only organizations have issue types: Settings > Planning > Issue types); $repo#$num keeps no type" >&2
    exit 3
  fi
  cat "$errf2" >&2
  die "could not set the type of $repo#$num to '$want' (does it exist, and is there write access to $repo?)"
fi
echo "$repo#$num type: ${name:-$want}"
