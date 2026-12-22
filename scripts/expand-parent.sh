#!/usr/bin/env bash
# Expand named parents into their open sub-issues (optivem/claude-skills#802), read-only: a skill given refs works a
# named parent's open sub-issues, never the parent itself (it closes when its last sub-issue closes,
# optivem/claude-skills#708).
#
# Usage: expand-parent.sh [-C <clone dir>] [--report] [--roots] <ref>...
#   <ref>: owner/repo#N, or #N / N for the clone's repo.
# Prints the work list, one ref per line, in the order given: a ref that is not a parent (no open sub-issue) comes
# back unchanged; a parent is replaced by its open sub-issues in sub-issue order, recursively (a sub-issue that is a
# parent itself is replaced by its own open sub-issues); closed sub-issues are left out; a ref seen twice is printed
# once. A parent with no open sub-issue (closed or not) comes back unchanged: its rollup is ticket-progress.sh's
# (optivem/claude-skills#928), and a closed sub-issue never enters these lines. One GraphQL query per level of the tree, every ref of that level in it (at most 100 sub-issues per parent).
# --report: first, one line per named parent: `parent <ref>: <its expanded refs, comma-separated>`, so the skill's
# report can say *<parent> is a parent: worked its sub-issues <refs>*.
# --roots (optivem/claude-skills#835): then, before the ref lines, the root blockers of the work list: its open
# blocked-by links outside the list, followed down (one GraphQL query per level) to the ones that wait on no open
# blocker outside the list, one line each, ranked by how many refs of the list each frees (directly or through a chain),
# then priority (P0 first, none = P2), then oldest:
#   root <ref> <kind> frees=<n> <P> <created YYYY-MM-DD> blocks=<freed refs, comma-separated> via=<the blockers between, or -> <title>
# <kind> is blocker-kind.sh's (queue-wait: Ready or In progress, implement works it first; needs-refining; needs-you),
# from the root's status, labels and title (one REST read per root). A blocker inside the list is left out (worked in
# the run anyway).
#
# Exit codes: 0 ok, 1 the sub-issues could not be read (nothing printed), 2 bad arguments, 5 as lib.sh (session block).
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
blocked_msg="can't read sub-issues from this session (GitHub GraphQL is blocked); work the named refs as given"
. "$here/lib.sh"
gh_time_limit
usage() { sed -n '6,7p' "$0" | sed 's/^# //' >&2; exit 2; }

clone="." report=false roots=false raws=()
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] || usage; clone="$2"; shift 2 ;;
    --report) report=true; shift ;;
    --roots) roots=true; shift ;;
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

# The root blockers of the work list (--roots): walk the open blocked-by links level by level, the list first.
root_lines=()
if $roots; then
  declare -A inlist=() visited=() edges=()
  walk=()
  for l in "${lines[@]}"; do case "$l" in */*#*) inlist[$l]=1; visited[$l]=1; walk+=("$l") ;; esac; done
  outs=() depth=0
  while [ ${#walk[@]} -gt 0 ] && [ "$depth" -lt 10 ]; do
    q="query{" i=0
    for ref in "${walk[@]}"; do
      repo="${ref%#*}"
      q+="i$i:repository(owner:\"${repo%%/*}\",name:\"${repo#*/}\"){issue(number:${ref##*#}){blockedBy(first:50){nodes{number state repository{nameWithOwner}}}}} "
      i=$((i + 1))
    done
    q+="}"
    out="$(ghs api graphql -f query="$q")" || { echo "expand-parent: could not read the blockers of ${walk[*]}" >&2; exit 1; }
    rows="$(jqr '.data // {} | to_entries[] | (.key | ltrimstr("i")) as $k | (.value.issue.blockedBy.nodes // [])[]
      | select(.state == "OPEN") | "\($k)\t\(.repository.nameWithOwner)#\(.number)"' <<<"$out")" \
      || { echo "expand-parent: could not parse the blockers of ${walk[*]}" >&2; exit 1; }
    next=()
    while IFS=$'\t' read -r k b; do
      [ -n "$b" ] || continue
      [ -z "${inlist[$b]:-}" ] || continue
      edges[${walk[$k]}]+="$b "
      if [ -z "${visited[$b]:-}" ]; then visited[$b]=1; outs+=("$b"); next+=("$b"); fi
    done <<<"$rows"
    walk=("${next[@]}")
    depth=$((depth + 1))
  done
  if [ ${#outs[@]} -gt 0 ]; then
    # Each root's status, labels, title and age: one REST read each.
    info="[]"
    for b in "${outs[@]}"; do
      [ -z "${edges[$b]:-}" ] || continue
      repo="${b%#*}"
      one="$(ghs api "${status_api[@]}" "repos/$repo/issues/${b##*#}" \
        --jq "{ref: \"$b\", status: (.status.name // null), labels: [.labels[]?.name], title, created_at, state}")" \
        || { echo "expand-parent: could not read the blocker $b" >&2; exit 1; }
      info="$(jq -c --argjson o "$one" '. + [$o]' <<<"$info")"
    done
    graph="$(for x in "${!edges[@]}"; do for b in ${edges[$x]}; do printf '%s\t%s\n' "$x" "$b"; done; done)"
    list="$(printf '%s\n' "${lines[@]}" | grep '/' || true)"
    mapfile -t root_lines < <(jqr -n --argjson info "$info" --arg graph "$graph" --arg list "$list" \
      "$(bash "$here/blocker-kind.sh" jq)"'
      ([$graph | split("\n")[] | select(length > 0) | split("\t")] | reduce .[] as $e ({}; .[$e[0]] += [$e[1]])) as $adj
      | def reach($n; $seen): if ($seen | index([$n])) then [] else [$n] + [($adj[$n] // [])[] | reach(.; $seen + [$n])[]] end;
      [$list | split("\n")[] | select(length > 0)] as $refs
      | [$refs[] | {s: ., r: (reach(.; []) | .[1:] | unique)}] as $reached
      | $info[]
      | . as $root
      | ([.labels[] | select(test("^P[0-3]$"))] | sort | .[0] // "P2") as $p
      | [$reached[] | select(.r | index([$root.ref])) | .s] as $freed
      | ([$reached[] | select(.r | index([$root.ref])) | .r[]] | unique
         | map(select(. != $root.ref and (reach(.; []) | index([$root.ref])))) ) as $via
      | {ref, kind: blocker_kind, frees: ($freed | length), p: $p, created: ((.created_at // "") | .[0:10]),
         blocks: ($freed | join(",")), via: (if ($via | length) > 0 then ($via | join(",")) else "-" end), title}' \
      | jq -rs 'sort_by(-.frees, .p, .created)[] | "root \(.ref) \(.kind) frees=\(.frees) \(.p) \(.created) blocks=\(.blocks) via=\(.via) \(.title)"' | tr -d '\r')
  fi
fi

if $report && [ ${#notes[@]} -gt 0 ]; then printf '%s\n' "${notes[@]}"; fi
[ ${#root_lines[@]} -eq 0 ] || printf '%s\n' "${root_lines[@]}"
printf '%s\n' "${lines[@]}"
