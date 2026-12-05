#!/usr/bin/env bash
# Read or set an issue's native GitHub issue type (gh issue create has no --type flag).
# Usage: issue-type.sh <issue>          print the issue's type name (empty line when it has none)
#        issue-type.sh <issue> <type>   set the type by name, e.g. Bug, Feature or Task (case-insensitive)
# <issue> is owner/repo#N, an issue URL, or #N / N for the current repo.
#
# Exit codes: 0 ok, 1 error, 2 bad arguments, 3 the repo's owner has no issue types (a user account, or an
# organization with none enabled): carry on without a type, never fall back to labels; 5 the type can't be set from
# this session (GitHub GraphQL blocked, e.g. a cloud/phone session, or the repo isn't attached to it): treat it
# like 3.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '3,5p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
blocked_msg="the issue type can't be set from this session (GitHub GraphQL is blocked, e.g. a cloud/phone session); skipping it"
. "$here/lib.sh"
gql() { ghs api graphql -H "GraphQL-Features: issue_types" "$@"; }

# Split an issue ref into "<owner/repo> <N>".
parse() {
  local arg="$1" repo num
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

data="$(gql -f owner="${repo%%/*}" -f name="${repo#*/}" -F number="$num" -f query='
query($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,name:$name){
  issue(number:$number){id}
  owner{__typename ... on Organization{issueTypes(first:50){nodes{id name isEnabled}}}}}}')" \
  || die "could not read $repo#$num (does it exist, and is gh authenticated with repo scope?)"
issue_id="$(jq -r '.data.repository.issue.id // empty' <<<"$data")"
[ -n "$issue_id" ] || die "issue $repo#$num not found"

want="$2"
types="$(jq -r '.data.repository.owner.issueTypes.nodes // [] | .[] | select(.isEnabled) | "\(.id)\t\(.name)"' <<<"$data")"
if [ -z "$types" ]; then
  echo "optivem: ${repo%%/*} has no issue types enabled (only organizations have them: Settings > Planning > Issue types); $repo#$num keeps no type" >&2
  exit 3
fi
match="$(awk -F'\t' -v w="$want" 'tolower($2)==tolower(w){print; exit}' <<<"$types")"
[ -n "$match" ] || die "${repo%%/*} has no issue type '$want'; it has: $(cut -f2 <<<"$types" | paste -sd, - | sed 's/,/, /g')"
type_id="${match%%$'\t'*}" type_name="${match#*$'\t'}"

gql -f issue="$issue_id" -f type="$type_id" -f query='
mutation($issue:ID!,$type:ID!){updateIssueIssueType(input:{issueId:$issue,issueTypeId:$type}){issue{issueType{name}}}}' >/dev/null \
  || die "could not set the type of $repo#$num to '$want' (no write access to $repo?)"
echo "$repo#$num type: $type_name"
