#!/usr/bin/env bash
# Add or remove native GitHub links between issues.
# Usage: link.sh blocked-by <issue> <blocker>   <issue> is blocked by <blocker>
#        link.sh sub-issue <parent> <child>     <child> becomes a sub-issue of <parent>
#        link.sh unblock <issue> <blocker>      remove that blocked-by link
#        link.sh remove-sub-issue <parent> <child>   detach <child> from <parent>
#        link.sh blockers <issue>...            read the blockers of many issues in ONE GraphQL call (optivem/claude-skills#393):
#                                               one line per link: <issue> TAB <blocker owner/repo#N> TAB <open|closed> TAB <state_reason or ->
#        link.sh parent <issue>                 the parent of a sub-issue (optivem/claude-skills#708): <owner/repo#N> TAB <open|closed>;
#                                               no output when it has none (REST 404); any other failure is an error
#        link.sh sub-issues <issue>             its sub-issues, one line each: <owner/repo#N> TAB <open|closed> TAB <state_reason or -> TAB <title>
# Issues are owner/repo#N (or #N / N for the current repo).
#
# Exit codes: 0 ok (blockers: no output when none are blocked), 1 error, 2 bad arguments, 5 a repo isn't attached to this session (cloud session): attach it.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '3,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
gh_time_limit

# Split an issue ref into "<owner/repo> <N>".
parse() {
  local arg="${1%$'\r'}" repo num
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
issue_id() { ghs api "repos/$1/issues/$2" --jq .id || die "could not read issue $1#$2"; }

[ $# -ge 1 ] || usage
case "$1" in blockers) ;; parent|sub-issues) [ $# -eq 2 ] || usage ;; *) [ $# -eq 3 ] || usage ;; esac
case "$1" in
  parent)
    ref="$(parse "$2")"; read -r repo num <<<"$ref"
    perr="$(mktemp)"; trap 'rm -f "$errf" "$perr"' EXIT
    rc=0; out="$(ghs api "repos/$repo/issues/$num/parent" \
      --jq '"\(.repository_url | sub(".*/repos/"; ""))#\(.number)\t\(.state)"' 2>"$perr")" || rc=$?
    [ "$rc" -ne 5 ] || { cat "$perr" >&2; exit 5; }
    if [ "$rc" -eq 0 ]; then [ -z "$out" ] || printf '%s\n' "$out"
    elif grep -q 'HTTP 404' "$errf"; then :   # no parent
    else die "could not read the parent of $repo#$num: $(head -c 200 "$errf" | tr '\n' ' ')"; fi
    ;;
  sub-issues)
    ref="$(parse "$2")"; read -r repo num <<<"$ref"
    ghs api --paginate "repos/$repo/issues/$num/sub_issues?per_page=100" \
      --jq '.[] | ["\(.repository_url | sub(".*/repos/"; ""))#\(.number)", .state, (.state_reason // "-"), .title] | @tsv' \
      || die "could not read the sub-issues of $repo#$num"
    ;;
  blockers)
    [ $# -ge 2 ] || usage
    shift
    # At most 80 refs per GraphQL call: one query with 160+ refs overflowed the OS argument limit (optivem/claude-skills#777).
    batch=80; q=""; i=0
    flush() {
      [ "$i" -gt 0 ] || return 0
      blocked_msg="the session blocks the GraphQL call that reads the blockers"
      res="$(ghs api graphql -f query="query { $q }")" || die "could not read the blockers (one GraphQL call for $i issues failed)"
      jqr '[.data | to_entries | sort_by(.key | ltrimstr("i") | tonumber)[] | .value.issue // empty][]
        | . as $is | $is.blockedBy.nodes[]
        | ["\($is.repository.nameWithOwner)#\($is.number)", "\(.repository.nameWithOwner)#\(.number)", (.state | ascii_downcase), ((.stateReason // "-") | ascii_downcase)] | @tsv' <<<"$res"       || die "could not read the blockers (unexpected GraphQL response)"
      q=""; i=0
    }
    for a in "$@"; do
      ref="$(parse "$a")"; read -r repo num <<<"$ref"
      [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "'$a' has an unusable repo name '$repo'"
      q+="i$i: repository(owner: \"${repo%%/*}\", name: \"${repo#*/}\") { issue(number: $num) { number repository { nameWithOwner } blockedBy(first: 50) { nodes { number state stateReason repository { nameWithOwner } } } } } "
      i=$((i + 1))
      [ "$i" -lt "$batch" ] || flush
    done
    flush
    ;;
  blocked-by)
    ref="$(parse "$2")"; read -r repo num <<<"$ref"
    ref="$(parse "$3")"; read -r brepo bnum <<<"$ref"
    bid="$(issue_id "$brepo" "$bnum")"
    ghs api -X POST "repos/$repo/issues/$num/dependencies/blocked_by" -F issue_id="$bid" >/dev/null \
      || die "could not mark $repo#$num as blocked by $brepo#$bnum (already linked, or no write access to $repo?)"
    echo "$repo#$num blocked by $brepo#$bnum"
    ;;
  sub-issue)
    ref="$(parse "$2")"; read -r repo num <<<"$ref"
    ref="$(parse "$3")"; read -r crepo cnum <<<"$ref"
    cid="$(issue_id "$crepo" "$cnum")"
    ghs api -X POST "repos/$repo/issues/$num/sub_issues" -F sub_issue_id="$cid" >/dev/null \
      || die "could not add $crepo#$cnum as a sub-issue of $repo#$num (it may already have a parent, or no write access to $repo)"
    echo "$crepo#$cnum is a sub-issue of $repo#$num"
    ;;
  unblock)
    ref="$(parse "$2")"; read -r repo num <<<"$ref"
    ref="$(parse "$3")"; read -r brepo bnum <<<"$ref"
    bid="$(issue_id "$brepo" "$bnum")"
    ghs api -X DELETE "repos/$repo/issues/$num/dependencies/blocked_by/$bid" >/dev/null       || die "could not remove the link: $repo#$num is not blocked by $brepo#$bnum, or no write access to $repo"
    echo "$repo#$num no longer blocked by $brepo#$bnum"
    ;;
  remove-sub-issue)
    ref="$(parse "$2")"; read -r repo num <<<"$ref"
    ref="$(parse "$3")"; read -r crepo cnum <<<"$ref"
    cid="$(issue_id "$crepo" "$cnum")"
    ghs api -X DELETE "repos/$repo/issues/$num/sub_issue" -F sub_issue_id="$cid" >/dev/null       || die "could not remove $crepo#$cnum from the sub-issues of $repo#$num (it is not one, or no write access to $repo)"
    echo "$crepo#$cnum is no longer a sub-issue of $repo#$num"
    ;;
  *) usage ;;
esac
