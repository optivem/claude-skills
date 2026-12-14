#!/usr/bin/env bash
# Expand named parents into their open sub-issues (optivem/claude-skills#802), read-only: a skill given refs works a
# named parent's open sub-issues, never the parent itself (it closes when its last sub-issue closes,
# optivem/claude-skills#708).
#
# Usage: expand-parent.sh [-C <clone dir>] [--report] <ref>...
#   <ref>: owner/repo#N, or #N / N for the clone's repo.
# Prints the work list, one ref per line, in the order given: a ref that is not a parent (no open sub-issue) comes
# back unchanged; a parent is replaced by its open sub-issues in sub-issue order, recursively (a sub-issue that is a
# parent itself is replaced by its own open sub-issues); closed sub-issues are left out; a ref seen twice is printed
# once. One GraphQL query per level of the tree, every ref of that level in it (at most 100 sub-issues per parent).
# --report: first, one line per named parent: `parent <ref>: <its expanded refs, comma-separated>`, so the skill's
# report can say *<parent> is a parent: worked its sub-issues <refs>*.
#
# Exit codes: 0 ok, 1 the sub-issues could not be read (nothing printed), 2 bad arguments, 5 as lib.sh (session block).
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
blocked_msg="can't read sub-issues from this session (GitHub GraphQL is blocked); work the named refs as given"
. "$here/lib.sh"
usage() { sed -n '6,7p' "$0" | sed 's/^# //' >&2; exit 2; }

clone="." report=false raws=()
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] || usage; clone="$2"; shift 2 ;;
    --report) report=true; shift ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) raws+=("$1"); shift ;;
  esac
done
[ ${#raws[@]} -gt 0 ] || usage
here_repo=""

# Each named ref resolved to owner/repo#N (empty when it can't be: it is then printed unchanged, never queried).
declare -A kids=() seen=()
named=() level=()
for raw in "${raws[@]}"; do
  ref=""
  case "$raw" in
    */*#*) ref="$raw" ;;
    \#*|[0-9]*)
      [ -n "$here_repo" ] || here_repo="$(repo_of "$clone" 2>/dev/null)" || here_repo=""
      [ -z "$here_repo" ] || ref="$here_repo#${raw#\#}" ;;
  esac
  num="${ref##*#}"
  case "$num" in ''|*[!0-9]*) ref="" ;; esac
  named+=("$ref")
  if [ -n "$ref" ] && [ -z "${seen[$ref]:-}" ]; then seen[$ref]=1; level+=("$ref"); fi
done

depth=0
while [ ${#level[@]} -gt 0 ] && [ "$depth" -lt 10 ]; do
  q="query{" i=0
  for ref in "${level[@]}"; do
    repo="${ref%#*}"
    q+="i$i:repository(owner:\"${repo%%/*}\",name:\"${repo#*/}\"){issue(number:${ref##*#}){subIssues(first:100){nodes{number state repository{nameWithOwner} subIssuesSummary{total completed}}}}} "
    i=$((i + 1))
  done
  q+="}"
  out="$(ghs api graphql -f query="$q")" || { echo "expand-parent: could not read the sub-issues of ${level[*]}" >&2; exit 1; }
  # <alias index> <TAB> <open sub-issue ref> <TAB> <its open sub-issues>
  rows="$(jqr '.data // {} | to_entries[] | (.key | ltrimstr("i")) as $k | (.value.issue.subIssues.nodes // [])[]
    | select(.state == "OPEN")
    | "\($k)\t\(.repository.nameWithOwner)#\(.number)\t\((.subIssuesSummary.total // 0) - (.subIssuesSummary.completed // 0))"' <<<"$out")" \
    || { echo "expand-parent: could not parse the sub-issues of ${level[*]}" >&2; exit 1; }
  next=()
  while IFS=$'\t' read -r k child open; do
    [ -n "$child" ] || continue
    parent="${level[$k]}"
    kids[$parent]+="$child "
    if [ "${open:-0}" -gt 0 ] && [ -z "${seen[$child]:-}" ]; then next+=("$child"); fi
    seen[$child]=1
  done <<<"$rows"
  level=("${next[@]}")
  depth=$((depth + 1))
done

# A ref's open leaves, depth first in sub-issue order (a guard stops a cycle).
declare -A walking=()
leaves() {
  local r="$1" c
  if [ -z "${kids[$r]:-}" ] || [ -n "${walking[$r]:-}" ]; then echo "$r"; return; fi
  walking[$r]=1
  for c in ${kids[$r]}; do leaves "$c"; done
  unset 'walking[$r]'
}

declare -A printed=()
lines=() notes=()
for i in "${!raws[@]}"; do
  ref="${named[$i]}"
  if [ -z "$ref" ] || [ -z "${kids[$ref]:-}" ]; then
    key="${ref:-${raws[$i]}}"
    [ -n "${printed[$key]:-}" ] || { printed[$key]=1; lines+=("${raws[$i]}"); }
    continue
  fi
  mine=()
  while read -r l; do
    [ -n "$l" ] || continue
    mine+=("$l")
    [ -n "${printed[$l]:-}" ] || { printed[$l]=1; lines+=("$l"); }
  done <<<"$(leaves "$ref")"
  notes+=("parent $ref: $(printf '%s, ' "${mine[@]}" | sed 's/, $//')")
done

if $report && [ ${#notes[@]} -gt 0 ]; then printf '%s\n' "${notes[@]}"; fi
printf '%s\n' "${lines[@]}"
