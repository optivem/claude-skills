#!/usr/bin/env bash
# The started work (finish before starting, optivem/claude-skills#807, #808): the one place that says which tickets are
# started, so /optivem:progress and the --started flag of refine, unblock and implement never disagree.
# Started = the open sub-issues of each started epic (an open `epic` with a sub-issue closed, In progress or In review),
# plus the tickets outside any epic that are In progress or In review. Read-only, REST (gh optivem tickets).
# Usage: started.sh [-C <dir>] [--refs [--kind unblock|refine|implement|wait]]
#   -C <dir>    the clone (default: the current directory); one repo per call
#   (default)   tab-separated lines, in this order:
#                 epic <ref> <closed> <total> <in-flight|-> <title>  a started epic (the in-flight one first)
#                 ticket <kind> <ref> <epic ref> <title>           an open sub-issue of it, by the command that moves it
#                 outside <ref> <status> <title>                   a started ticket outside any epic
#                 notstarted <ref> <total> <title>                 an open epic with no sub-issue closed or started
#   --refs      only the started set, one `<owner/repo#N>` per line (the epics' open sub-issues, then the outside tickets)
#   --kind <k>  with --refs: only that kind (an outside ticket is `implement`)
# Kinds: `unblock` (labelled human: an action only you can do), `refine` (labelled decision, deferred or parked: a
# question or choice of yours, optivem/claude-skills#917; else Backlog, no status or stuck), `implement` (Todo, or In
# progress), `wait` (In review, or a parent with open sub-issues).
# Exit codes: 0 ok, 1 a read failed, 2 bad arguments.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '6,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
gho_sh="${OPTIVEM_GHO_SH:-$here/gh-optivem.sh}"   # a stub in scripts/tests/started.test.sh

dir=. refs=false kind=""
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage ;;
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --refs) refs=true; shift ;;
    --kind) [ -n "${2:-}" ] || usage; kind="$2"; shift 2 ;;
    *) usage ;;
  esac
done
case "$kind" in ""|unblock|refine|implement|wait) ;; *) usage ;; esac
{ [ -z "$kind" ] || $refs; } || usage

slug="$(repo_of "$dir")" || die "could not resolve the repo of '$dir' from its origin remote"
epics="$(bash "$gho_sh" tickets -C "$dir" epics "$slug" --json | tr -d '\r')" || die "could not read the epics of $slug (gh optivem tickets failed)"
items=""
for s in intake ready inProgress inReview; do
  out="$(bash "$gho_sh" tickets -C "$dir" list "$s" --json | tr -d '\r')"; rc=$?
  [ "$rc" -eq 0 ] || die "could not list the $s tickets of $slug (gh optivem tickets exit $rc)"
  items+="$out"$'\n'
done

# A sub-issue that waits for its reporter (pending-verification) does not start its epic (optivem/claude-skills#960):
# the lists above leave it out, but the epic's in_review count has it. Read only when some epic has one in review.
pend=""
if jq -e -s 'any(.[]; .in_review > 0)' <<<"$epics" >/dev/null; then
  pend="$(ghs api --paginate "repos/$slug/issues?state=open&labels=pending-verification&per_page=100" \
    --jq '.[] | select(.pull_request | not) | .parent_issue_url // empty' | tr -d '\r')" || die "could not read the pending-verification tickets of $slug"
fi

# The epics go to jq as a file, never as an argument: a repo with many epics would pass Windows' ~32k command-line limit
# ("Argument list too long", optivem/claude-skills#830).
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT; if command -v cygpath >/dev/null 2>&1; then work="$(cygpath -m "$work")"; fi
printf '%s\n' "${epics:-}" >"$work/epics.json"
jq -r -s --argjson refs "$refs" --arg kind "$kind" --arg pend "$pend" --slurpfile epics "$work/epics.json" '
  def started_epic: ("/repos/" + (.ref | sub("#"; "/issues/"))) as $u
    | (.closed + .in_progress + .in_review - ([$pend | split("\n")[] | select(endswith($u))] | length)) > 0;
  def lbl: [(.labels // [])[] | ascii_downcase];
  def st: ((.status // "") | ascii_downcase);
  def kindof:
    if (lbl | index(["human"])) != null then "unblock"
    elif (lbl | any(IN("decision", "deferred", "parked"))) then "refine"
    elif .parent == true then "wait"
    elif (lbl | index(["stuck"])) != null or st == "" or st == "backlog" then "refine"
    elif st == "todo" or st == "in progress" then "implement"
    else "wait" end;
  ($epics | map(select(started_epic))) as $started
  | ($started | sort_by(.in_flight | not)) as $se
  | ($se | map(.ref)) as $sref
  | (map(select((lbl | index(["run"])) == null and (lbl | index(["epic"])) == null)) | unique_by(.ref)) as $items
  | ([$se[] as $e | $items[] | select(.epic == $e.ref) | {kind: kindof, ref, epic: $e.ref, title}]) as $subs
  | ([$items[] | select(.epic == null and (st | IN("in progress", "in review"))) | {ref, status: (.status // ""), title, kind: (if st == "in review" then "wait" else "implement" end)}]) as $out
  | if $refs then
      ([$subs[] | {kind, ref}] + [$out[] | {kind, ref}]) | map(select($kind == "" or .kind == $kind)) | .[].ref
    else
      ($se[] | ["epic", .ref, .closed, .total, (if .in_flight then "in-flight" else "-" end), .title] | @tsv),
      ($subs[] | ["ticket", .kind, .ref, .epic, .title] | @tsv),
      ($out[] | ["outside", .ref, .status, .title] | @tsv),
      ($epics[] | select((started_epic | not)) | ["notstarted", .ref, .total, .title] | @tsv)
    end' <<<"$items" | tr -d '\r'
[ "${PIPESTATUS[0]}" -eq 0 ] || die "could not read the started work (jq failed)"
