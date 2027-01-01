#!/usr/bin/env bash
# Read issues' comments, keeping only the ones written by the repo's own people (optivem/claude-skills#279). On
# 2026-12-07 two outside accounts posted bait comments telling the reader to run a download-and-execute one-liner; a skill
# or agent that reads comments must never see text from accounts like that, so every read goes through this script.
#
# Usage: comments.sh [--no-run-notes] <owner/repo#N>...
#   <owner/repo#N>   the issue (#N or N: the current directory's repo); several may be given
#   --no-run-notes   also leave out the plugin's own claim and run comments (optivem/claude-skills#987): `optivem-claim: run
#                    <ref>`, `In run <ref>` and `Run log for <ref>`; they carry no evidence, so a reader that classifies a
#                    ticket skips them. The last lines then count them. Never for a claim check: it needs them.
# With several issues (optivem/claude-skills#1040), each one's lines follow a `== owner/repo#N ==` line, in the order given;
# one that can't be read stops the call with exit 1, naming it, and the ones after it are not read.
# Prints one JSON object per kept comment, oldest first: {"user":"<login>","body":"<text>"}. Kept: author_association
# OWNER, MEMBER or COLLABORATOR; every other comment is dropped. When any were dropped, the last line is
# `N comments from outside accounts left out` (never their text). Skills and scripts that need an issue's comments
# call this instead of a raw `gh api .../comments`.
#
# Exit codes: 0 ok, 1 error, 2 bad arguments, 5 the repo isn't attached to this session (cloud session).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '5,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
gh_time_limit

refs=() notes=keep
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage ;;
    --no-run-notes) notes=drop; shift ;;
    -*) usage ;;
    *) refs+=("$1"); shift ;;
  esac
done
[ "${#refs[@]}" -gt 0 ] || usage

# every ref is checked before the first read, so a bad one costs no call
targets=()
for ref in "${refs[@]}"; do
  ref="${ref%$'\r'}"  # a ref from jq -r on Windows ends in CR (optivem/claude-skills#882)
  case "$ref" in
    */*#*) repo="${ref%%#*}"; num="${ref#*#}" ;;
    \#*|[0-9]*) repo="$(repo_of)" || die "could not resolve the current repo for '$ref'; write it as owner/repo#N"
                num="${ref#\#}" ;;
    *) echo "optivem: '$ref' is not an issue ref (owner/repo#N or #N)" >&2; exit 2 ;;
  esac
  [[ "$num" =~ ^[0-9]+$ ]] || { echo "optivem: '$ref' is not an issue ref (owner/repo#N or #N)" >&2; exit 2; }
  targets+=("$repo#$num")
done

# A comment is kept only for an OWNER, MEMBER or COLLABORATOR; anything else, or no association, is dropped.
ours='select(.assoc == "OWNER" or .assoc == "MEMBER" or .assoc == "COLLABORATOR")'
# the first line of what issue.sh (claim), run-ticket.sh (`In run`) and run-log.sh (post-ticket) post
note='(.body | test("^\\s*(optivem-claim: run |In run [^ /#]+/[^ /#]+#[0-9]+\\s*$|Run log for [^ /#]+/[^ /#]+#[0-9]+)"))'
if [ "$notes" = keep ]; then note=false; fi

for target in "${targets[@]}"; do
  repo="${target%%#*}" num="${target#*#}"
  raw="$(ghs api --paginate "repos/$repo/issues/$num/comments" \
    --jq '.[] | {user:(.user.login // "ghost"),assoc:(.author_association // "NONE"),body:(.body // "")}')" \
    || die "could not read the comments of $repo#$num"
  [ "${#targets[@]}" -eq 1 ] || echo "== $repo#$num =="
  printf '%s\n' "$raw" | jq -c "$ours | select($note | not) | {user,body}"
  noted="$(printf '%s\n' "$raw" | jq -s "[.[] | $ours | select($note)] | length" | tr -d '\r')"
  [ "$noted" -eq 0 ] || echo "$noted claim and run comments left out"
  dropped="$(printf '%s\n' "$raw" | jq -s '[.[] | select(.assoc != "OWNER" and .assoc != "MEMBER" and .assoc != "COLLABORATOR")] | length' | tr -d '\r')"
  [ "$dropped" -eq 0 ] || echo "$dropped comments from outside accounts left out"
done
