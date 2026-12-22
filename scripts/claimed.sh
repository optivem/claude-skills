#!/usr/bin/env bash
# Whether another session holds a ticket only locally (optivem/claude-skills#253): an uncommitted diff that names the
# ticket leaves no trace on GitHub (no assignee, no comment).
# Usage: claimed.sh <owner/repo#N> [-C <clone>]   (default clone: the current directory); the owner marker: below
# Prints one line, exit 0:
#   taken <reason>   the ticket's own ref (`<owner/repo>#N` or `#N`, not `#N0`) appears in the clone's uncommitted
#                    diff (with the changed files' age in minutes)
#   fyi <reason>     the clone has tracked changes but no diff names the ticket: not a claim, the run goes on (an untracked
#                    file that does not name the ticket, e.g. a crash dump, is no change worth an FYI: `free`, #359)
#   free             nothing local
#
# The clone's owner marker (optivem/claude-skills#587): an implement run whose lane workers own a clone marks it, so
# another session is told which run owns it (every `gh optivem commit` and `gh optivem sync` there prints it) and waits or
# works elsewhere. The marker is <git dir>/optivem-owner (next to optivem.lock): line 1 who, line 2 when (epoch).
#        claimed.sh --own "<who>" [-C <clone>]       mark the clone owned by <who> (e.g. "implement run optivem/hq#110");
#                                                    prints `owned <who>`; exit 3 `taken <other> (N min ago)` while another
#                                                    owner's marker is younger than the runStaleHours setting (an older one
#                                                    is taken over: `owned <who> (took over a stale marker of <other>)`)
#        claimed.sh --release "<who>" [-C <clone>]   remove the marker if <who> holds it; prints `released` or `free`;
#                                                    exit 3 `taken <other>` when another owner holds it (left as it is)
#        claimed.sh --owner [-C <clone>]             prints `owner <who> (N min ago)`, `stale <who> (N min ago)` (older than
#                                                    runStaleHours: a run that ended without releasing it) or `free`
# Exit codes: 0 ok, 2 bad arguments, 1 not a git clone, 3 (--own, --release) another owner holds the clone.
set -euo pipefail
usage() { sed -n '3,4p;15,23p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ref="" dir="." mode="" who=""
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] || usage; dir="$2"; shift 2 ;;
    --own|--release) [ -z "$mode" ] && [ -n "${2:-}" ] || usage; mode="${1#--}"; who="$2"; shift 2 ;;
    --owner) [ -z "$mode" ] || usage; mode=owner; shift ;;
    -h|--help|-*) usage ;;
    *) [ -z "$ref" ] || usage; ref="$1"; shift ;;
  esac
done
if [ -n "$mode" ]; then
  [ -z "$ref" ] || usage
  [[ "$who" != *$'\n'* ]] || usage
  gd="$(cd "$dir" 2>/dev/null && cd "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd)" \
    || { echo "optivem: $dir is not a git clone" >&2; exit 1; }
  f="$gd/optivem-owner" now="$(date +%s)"
  hours="$(bash "$here/config.sh" --get runStaleHours "$dir" 2>/dev/null | tr -d '\r')" || hours=""
  [[ "$hours" =~ ^[0-9]+$ ]] || hours=2
  cur="" age=0
  if [ -f "$f" ]; then
    cur="$(sed -n 1p "$f" | tr -d '\r')"; since="$(sed -n 2p "$f" | tr -d '\r')"
    [[ "$since" =~ ^[0-9]+$ ]] || since=0
    age=$(( (now - since) / 60 ))
  fi
  stale=false; [ -n "$cur" ] && [ "$age" -ge $(( hours * 60 )) ] && stale=true
  case "$mode" in
    owner)
      if [ -z "$cur" ]; then echo free; elif $stale; then echo "stale $cur ($age min ago)"; else echo "owner $cur ($age min ago)"; fi ;;
    own)
      if [ -n "$cur" ] && [ "$cur" != "$who" ] && ! $stale; then echo "taken $cur ($age min ago)"; exit 3; fi
      printf '%s\n%s\n' "$who" "$now" > "$f.$$" && mv -f "$f.$$" "$f"
      if [ -n "$cur" ] && [ "$cur" != "$who" ]; then echo "owned $who (took over a stale marker of $cur)"; else echo "owned $who"; fi ;;
    release)
      if [ -z "$cur" ]; then echo free; elif [ "$cur" = "$who" ]; then rm -f "$f"; echo released; else echo "taken $cur ($age min ago)"; exit 3; fi ;;
  esac
  exit 0
fi
[[ "$ref" =~ ^([^/]+/[^/#]+)#([0-9]+)$ ]] || usage
slug="${BASH_REMATCH[1]}" n="${BASH_REMATCH[2]}"
top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || { echo "optivem: $dir is not a git clone" >&2; exit 1; }

# The ticket's ref as a whole token: `owner/repo#N` or `#N`, not followed by another digit.
pat="(${slug}|[^0-9A-Za-z])?#${n}([^0-9]|\$)"

# An uncommitted diff (tracked changes, and untracked files' contents) naming the ticket.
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
