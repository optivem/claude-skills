#!/usr/bin/env bash
# Read an issue's comments, keeping only the ones written by the repo's own people (optivem/claude-skills#279). On
# 2026-12-07 two outside accounts posted bait comments telling the reader to run a download-and-execute one-liner; a skill
# or agent that reads comments must never see text from accounts like that, so every read goes through this script.
#
# Usage: comments.sh <owner/repo#N>
#   <owner/repo#N>   the issue (#N or N: the current directory's repo)
# Prints one JSON object per kept comment, oldest first: {"user":"<login>","body":"<text>"}. Kept: author_association
# OWNER, MEMBER or COLLABORATOR; every other comment is dropped. When any were dropped, the last line is
# `N comments from outside accounts left out` (never their text). Skills and scripts that need an issue's comments
# call this instead of a raw `gh api .../comments`.
#
# Exit codes: 0 ok, 1 error, 2 bad arguments, 5 the repo isn't attached to this session (cloud session).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '5,6p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
gh_time_limit

ref=""
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage ;;
    -*) usage ;;
    *) if [ -z "$ref" ]; then ref="$1"; else usage; fi; shift ;;
  esac
done
[ -n "$ref" ] || usage

ref="${ref%$'\r'}"  # a ref from jq -r on Windows ends in CR (optivem/claude-skills#882)
case "$ref" in
  */*#*) repo="${ref%%#*}"; num="${ref#*#}" ;;
  \#*|[0-9]*) repo="$(repo_of)" || die "could not resolve the current repo for '$ref'; write it as owner/repo#N"
              num="${ref#\#}" ;;
  *) echo "optivem: '$ref' is not an issue ref (owner/repo#N or #N)" >&2; exit 2 ;;
esac
[[ "$num" =~ ^[0-9]+$ ]] || { echo "optivem: '$ref' is not an issue ref (owner/repo#N or #N)" >&2; exit 2; }

raw="$(ghs api --paginate "repos/$repo/issues/$num/comments" \
  --jq '.[] | {user:(.user.login // "ghost"),assoc:(.author_association // "NONE"),body:(.body // "")}')" \
  || die "could not read the comments of $repo#$num"

# A comment is kept only for an OWNER, MEMBER or COLLABORATOR; anything else, or no association, is dropped.
printf '%s\n' "$raw" | jq -c 'select(.assoc == "OWNER" or .assoc == "MEMBER" or .assoc == "COLLABORATOR") | {user,body}'
dropped="$(printf '%s\n' "$raw" | jq -s '[.[] | select(.assoc != "OWNER" and .assoc != "MEMBER" and .assoc != "COLLABORATOR")] | length' | tr -d '\r')"
[ "$dropped" -eq 0 ] || echo "$dropped comments from outside accounts left out"
