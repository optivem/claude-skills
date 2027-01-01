#!/usr/bin/env bash
# Repo-level GitHub reads and writes the skills used to spell as raw `gh api`/`gh run` calls (optivem/claude-skills#456).
# Usage: repo.sh pr-create <owner/repo> <head> <base> <title> <body-file>   open a PR (REST, works in cloud sessions); prints `<P> <url>`
#        repo.sh pr-merge <owner/repo> <P> <squash|rebase|merge>          merge PR #P; GitHub's refusal message on stderr, exit 1
#        repo.sh run-log <owner/repo> <run-id> [--errors]                 the failing jobs (`gh run view`), then the failed steps' log
#                                                                          (--errors: only lines that look like an error, at most 50)
#        repo.sh requires-pr <owner/repo> <branch>                        yes|no|unknown: does the branch's protection or a ruleset
#                                                                          require a pull request (unknown: protection unreadable, 403,
#                                                                          or rules hidden by the plan, private free repo)
#        repo.sh branches <owner/repo>                                    the remote branch names, one per line
#        repo.sh secrets <owner/repo>                                     the Actions secret names, one per line
# Exit codes: 0 ok, 1 error, 2 bad arguments, 5 a repo isn't attached to this session (cloud session).
# Tests: scripts/tests/repo.test.sh.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '3,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
gh_time_limit

[ $# -ge 2 ] || usage
cmd="$1"; repo="$2"; shift 2
[[ "$repo" =~ ^[^/[:space:]]+/[^/[:space:]]+$ ]] || { echo "optivem: '$repo' is not owner/repo" >&2; exit 2; }
case "$cmd" in
  pr-create) [ $# -eq 4 ] || usage; [ -s "$4" ] || { echo "optivem: file '$4' is missing or empty" >&2; exit 2; }
    ghs api "repos/$repo/pulls" -f "title=$3" -f "head=$1" -f "base=$2" -F "body=@$4" --jq '"\(.number) \(.html_url)"' \
      || die "could not open a PR from $1 into $2 in $repo" ;;
  pr-merge) [ $# -eq 2 ] && [[ "$1" =~ ^[0-9]+$ ]] || usage
    case "$2" in squash|rebase|merge) ;; *) usage ;; esac
    ghs api -X PUT "repos/$repo/pulls/$1/merge" -f "merge_method=$2" --jq .message || die "GitHub refused to merge $repo#$1" ;;
  run-log) [ $# -ge 1 ] && [[ "$1" =~ ^[0-9]+$ ]] || usage; id="$1"; errors=0
    [ $# -lt 2 ] || { [ "$2" = --errors ] && [ $# -eq 2 ] || usage; errors=1; }
    ghs run view "$id" -R "$repo" || die "could not read run $id of $repo"
    echo "--- failed steps"
    if [ "$errors" = 1 ]; then
      ghs run view "$id" -R "$repo" --log-failed | grep -iE 'error|fail|exception|assert|panic' | head -50 || true
    else ghs run view "$id" -R "$repo" --log-failed || die "could not read the log of run $id of $repo"; fi ;;
  requires-pr) [ $# -eq 1 ] || usage; b="$1"
    if p="$(gh_t api "repos/$repo/branches/$b/protection" --jq '.required_pull_request_reviews != null' 2>"$errf")"; then p="$(tr -d '\r' <<<"$p")"
    elif grep -q 'HTTP 404' "$errf"; then p=false
    elif grep -q "$unattached" "$errf"; then echo "optivem: $repo isn't attached to this session; attach it to the session (add_repo) and retry" >&2; exit 5
    else p=unknown; fi
    r="$(ghs api "repos/$repo/rules/branches/$b" --jq 'any(.[]; .type == "pull_request")')" || { rc=$?
      grep -q 'Upgrade to GitHub Pro or make this repository public.*HTTP 403' "$errf" || { (exit "$rc") || die "could not read the rules of $repo $b"; }
      echo "optivem: the GitHub plan of $repo hides its rules (private repo on the free plan); requires-pr is unknown" >&2; r=false; p="${p/false/unknown}"; }
    if [ "$p" = true ] || [ "$r" = true ]; then echo yes; elif [ "$p" = unknown ]; then echo unknown; else echo no; fi ;;
  branches) [ $# -eq 0 ] || usage; ghs api --paginate "repos/$repo/branches?per_page=100" --jq '.[].name' ;;
  secrets) [ $# -eq 0 ] || usage; ghs api --paginate "repos/$repo/actions/secrets?per_page=100" --jq '.secrets[].name' ;;
  *) usage ;;
esac
