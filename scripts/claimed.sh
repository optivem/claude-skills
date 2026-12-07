#!/usr/bin/env bash
# Whether another session holds a ticket only locally (optivem/claude-skills#253): a plan's Picked-up marker or an
# uncommitted diff that names the ticket leaves no trace on GitHub (no assignee, no comment).
# Usage: claimed.sh <owner/repo#N> [-C <clone>]   (default clone: the current directory)
# Prints one line, exit 0:
#   taken <reason>   the ticket's own ref (`<owner/repo>#N` or `#N`, not `#N0`) appears in the clone's uncommitted
#                    diff (with the changed files' age in minutes), or a `plans/<N>-*.md` has a `Picked up by agent` marker
#   fyi <reason>     the clone has tracked changes but no diff names the ticket: not a claim, the run goes on (an untracked
#                    file that does not name the ticket, e.g. a crash dump, is no change worth an FYI: `free`, #359)
#   free             nothing local
# Exit codes: 0 ok, 2 bad arguments, 1 not a git clone.
set -euo pipefail
usage() { sed -n '3,4p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
ref="" dir="."
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] || usage; dir="$2"; shift 2 ;;
    -h|--help) usage ;;
    *) [ -z "$ref" ] || usage; ref="$1"; shift ;;
  esac
done
[[ "$ref" =~ ^([^/]+/[^/#]+)#([0-9]+)$ ]] || usage
slug="${BASH_REMATCH[1]}" n="${BASH_REMATCH[2]}"
top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || { echo "optivem: $dir is not a git clone" >&2; exit 1; }

# The ticket's ref as a whole token: `owner/repo#N` or `#N`, not followed by another digit.
pat="(${slug}|[^0-9A-Za-z])?#${n}([^0-9]|\$)"

# 1. A plan's Picked-up marker.
for p in "$top"/plans/"$n"-*.md; do
  [ -f "$p" ] || continue
  m="$(grep -m1 'Picked up by agent' "$p" || true)"
  if [ -n "$m" ]; then echo "taken plan ${p#"$top"/} has a marker: ${m#> }"; exit 0; fi
done

# 2. An uncommitted diff (tracked changes, and untracked files' contents) naming the ticket.
now="$(date +%s)"
files="$(git -C "$top" status --porcelain 2>/dev/null | sed 's/^...//' | sed 's/^"//; s/"$//; s/.* -> //')"
if [ -z "$files" ]; then echo free; exit 0; fi
hit=""
while IFS= read -r f; do
  [ -n "$f" ] || continue
  if git -C "$top" ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then
    git -C "$top" diff HEAD -U0 -- "$f" 2>/dev/null | grep -E '^[+-][^+-]' | grep -qE "$pat" || continue
  else
    [ -f "$top/$f" ] && grep -qE "$pat" "$top/$f" || continue
  fi
  mt="$(stat -c %Y "$top/$f" 2>/dev/null || echo "$now")"
  hit="${hit:+$hit, }$f ($(( (now - mt) / 60 )) min ago)"
done <<<"$files"
if [ -n "$hit" ]; then echo "taken the uncommitted diff names $ref: $hit"; exit 0; fi
# Only untracked files left (none names the ticket): not another session's work worth an FYI per ticket (optivem/claude-skills#359).
if ! git -C "$top" status --porcelain 2>/dev/null | grep -qv '^??'; then echo free; exit 0; fi
echo "fyi the clone has uncommitted changes that do not name $ref (another session's work?)"
