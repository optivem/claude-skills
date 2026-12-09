#!/usr/bin/env bash
# Gate check: did a ticket's change touch a human-owned file? (optivem/claude-skills#510) The repo's protectedPaths
# setting lists globs (git pathspec glob syntax, e.g. ".github/workflows/**", "CLAUDE.md") the agent may not change
# unless the ticket's Done when names the path.
# Usage: protected-paths.sh [-C <clone>] (--range <rev-range> | --uncommitted) [--done-when <file>]
#   --range <rev-range>  the ticket's commits, e.g. <sha>~1..<sha> or <first>~1..<last>
#   --uncommitted        the working tree against HEAD, staged, unstaged and untracked files (an inline ticket)
#   --done-when <file>   the ticket's Done when text: a changed protected file whose path it names is allowed
# Prints `hit <path>` per changed protected file the Done when doesn't name, `named <path>` per one it names, or
# `off protectedPaths is empty` when the setting is unset. Exit codes: 0 no hit, 1 a hit (the gate fails),
# 2 bad arguments, 3 an error (git or the settings could not be read): never read as "no hit".
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '5,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
fail() { echo "optivem protected-paths: $*" >&2; exit 3; }
dir=. range="" uncommitted=false dw=""
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] || usage; dir="$2"; shift 2 ;;
    --range) [ $# -ge 2 ] || usage; range="$2"; shift 2 ;;
    --uncommitted) uncommitted=true; shift ;;
    --done-when) [ $# -ge 2 ] || usage; dw="$2"; shift 2 ;;
    *) usage ;;
  esac
done
{ [ -n "$range" ] && ! $uncommitted; } || { [ -z "$range" ] && $uncommitted; } || usage
[ -z "$dw" ] || [ -f "$dw" ] || fail "no such Done-when file: $dw"
git -C "$dir" rev-parse --git-dir >/dev/null 2>&1 || fail "not a git clone: $dir"

json="$(bash "$here/config.sh" --get protectedPaths "$dir")" || fail "could not read the protectedPaths setting in $dir"
[ -n "$json" ] || json='[]'
jq -e 'type == "array" and all(.[]; type == "string")' <<<"$json" >/dev/null 2>&1 ||
  fail "protectedPaths is not an array of strings: $json"
mapfile -t globs < <(jq -r '.[]' <<<"$json" | tr -d '\r')
if [ ${#globs[@]} -eq 0 ]; then echo "off protectedPaths is empty"; exit 0; fi
specs=(); for g in "${globs[@]}"; do specs+=(":(glob)$g"); done

if $uncommitted; then
  changed="$({ git -C "$dir" diff --name-only HEAD -- "${specs[@]}" &&
               git -C "$dir" ls-files --others --exclude-standard -- "${specs[@]}"; })" || fail "git diff failed in $dir"
else
  changed="$(git -C "$dir" diff --name-only "$range" -- "${specs[@]}")" || fail "git diff failed for $range in $dir"
fi

hit=0
while IFS= read -r p; do
  [ -n "$p" ] || continue
  if [ -n "$dw" ] && grep -qF -- "$p" "$dw"; then echo "named $p"; else echo "hit $p"; hit=1; fi
done < <(printf '%s\n' "$changed" | sort -u)
exit "$hit"
