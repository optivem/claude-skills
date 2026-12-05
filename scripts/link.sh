#!/usr/bin/env bash
# Add native GitHub links between issues.
# Usage: link.sh blocked-by <issue> <blocker>   <issue> is blocked by <blocker>
#        link.sh sub-issue <parent> <child>     <child> becomes a sub-issue of <parent>
# Issues are owner/repo#N (or #N / N for the current repo).
set -euo pipefail

usage() { sed -n '3,5p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
die() { echo "optivem: $*" >&2; exit 1; }
# owner/repo of the current clone, from its origin remote (gh repo view only when that isn't a GitHub URL).
repo_of() {
  local slug
  slug="$(git remote get-url origin 2>/dev/null | tr -d '\r' \
    | sed -nE 's#^(https://([^@/]+@)?github\.com/|git@github\.com:|ssh://git@github\.com(:22)?/)([^/]+/[^/]+)/?$#\4#p')" || slug=""
  slug="${slug%.git}"
  if [ -n "$slug" ]; then echo "$slug"; else gh repo view --json nameWithOwner -q .nameWithOwner | tr -d '\r'; fi
}

# Split an issue ref into "<owner/repo> <N>".
parse() {
  local arg="$1" repo num
  case "$arg" in
    */*#*) repo="${arg%%#*}"; num="${arg#*#}" ;;
    \#*|[0-9]*) repo="$(repo_of)" \
                  || die "could not resolve the current repo for '$arg'; write it as owner/repo#N"
                num="${arg#\#}" ;;
    *) die "'$arg' is not an issue ref (owner/repo#N or #N)" ;;
  esac
  [[ "$num" =~ ^[0-9]+$ ]] || die "'$arg' is not an issue ref (owner/repo#N or #N)"
  echo "$repo $num"
}

# The numeric REST id of an issue (the dependency and sub-issue APIs take it, not the number).
issue_id() { gh api "repos/$1/issues/$2" --jq .id | tr -d '\r' || die "could not read issue $1#$2"; }

[ $# -eq 3 ] || usage
case "$1" in
  blocked-by)
    ref="$(parse "$2")"; read -r repo num <<<"$ref"
    ref="$(parse "$3")"; read -r brepo bnum <<<"$ref"
    bid="$(issue_id "$brepo" "$bnum")"
    gh api -X POST "repos/$repo/issues/$num/dependencies/blocked_by" -F issue_id="$bid" >/dev/null \
      || die "could not mark $repo#$num as blocked by $brepo#$bnum (already linked, or no write access to $repo?)"
    echo "$repo#$num blocked by $brepo#$bnum"
    ;;
  sub-issue)
    ref="$(parse "$2")"; read -r repo num <<<"$ref"
    ref="$(parse "$3")"; read -r crepo cnum <<<"$ref"
    cid="$(issue_id "$crepo" "$cnum")"
    gh api -X POST "repos/$repo/issues/$num/sub_issues" -F sub_issue_id="$cid" >/dev/null \
      || die "could not add $crepo#$cnum as a sub-issue of $repo#$num (it may already have a parent, or no write access to $repo)"
    echo "$crepo#$cnum is a sub-issue of $repo#$num"
    ;;
  *) usage ;;
esac
