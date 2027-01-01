#!/usr/bin/env bash
# The tickets refined while an implement run is going (optivem/claude-skills#945): whenever a worker returns, the run looks
# for tickets that came to Ready after it started and adds them to its lanes. Which ones join is decided here, by
# comparing the ready queues with the ones seen before, never by judgment. Read-only on GitHub.
#
# Usage: new-ready.sh start --seen <file> --from <start.jsonl> [--also "<refs>"] <clone dir>...
#          remember the ready queues the run started from: the `board` lines of `prework.sh --start`'s result file.
#          The clone dirs go in solve order (repoPriority): `look` prints in that order. --also: tickets the run's
#          pre-work judged that are not in those lines (e.g. returned to Ready by in-progress.sh), so a skipped one stays out
#        new-ready.sh start --seen <file> --fixed
#          the run keeps to its own tickets (issue refs, --label, --started, --top, queueLimit): every `look` finds nothing
#        new-ready.sh look --seen <file> --state <progress state file>
#          list the ready queues again and print the tickets that came to Ready since the last look (or the start)
# look prints one tab-separated line per new ticket, repos in solve order, each repo's in its queue order (priority label,
# then oldest, the in-flight epic first); nothing new: no output:
#   add     <ref>  <title>         takes part: the judgment checks of prework.md, then claim, run ticket, lane
#   left    <ref>  <title>  <why>  pre-work leaves it out (stuck, deferred, assigned, blocked, not refined, ...), or the run
#                                  already worked it
#   failed  <ref or clone dir>  <title or ->  <why>   could not be read: not counted as seen, so the next look tries it again
# The prework.sh lines of the new tickets are kept in <seen file>.prework.jsonl (replaced by each look that finds one),
# so pre-work is not run on them twice. A ticket is printed once: skipped tickets stay out until they leave Ready and
# come back (e.g. through refine). A ticket the state file has as queued, running or committed is not new: no line.
#
# Exit codes: 0 ok (nothing new included), 1 a `failed` line was printed (the other lines still hold), or `start` found no
# readable ready queue of a clone (nothing is remembered: run it again), 2 bad arguments.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '6,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
gho_sh="${OPTIVEM_GHO_SH:-$here/gh-optivem.sh}" prework_sh="${OPTIVEM_PREWORK_SH:-$here/prework.sh}"   # stubs in the tests

cmd="${1:-}"; [ $# -eq 0 ] || shift
case "$cmd" in start|look) ;; *) usage ;; esac
seen="" from="" also="" state="" fixed=false dirs=()
while [ $# -gt 0 ]; do
  case "$1" in
    --seen) [ -n "${2:-}" ] || usage; seen="$2"; shift 2 ;;
    --from) [ -n "${2:-}" ] || usage; from="$2"; shift 2 ;;
    --also) [ $# -ge 2 ] || usage; also="$2"; shift 2 ;;
    --state) [ -n "${2:-}" ] || usage; state="$2"; shift 2 ;;
    --fixed) fixed=true; shift ;;
    -*) usage ;;
    *) dirs+=("$1"); shift ;;
  esac
done
[ -n "$seen" ] || usage

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
# The seen file, tab-separated: `fixed`, or `clone <dir>` lines in solve order and one `seen <dir> <ref>` line per ticket
# (<dir> `*`: any clone).
save() { mv -f "$tmp/new" "$seen" || die "could not write $seen"; }
abs() { (cd "$1" 2>/dev/null && pwd); }

if [ "$cmd" = start ]; then
  [ -z "$state" ] || usage
  if $fixed; then [ ${#dirs[@]} -eq 0 ] && [ -z "$from$also" ] || usage; echo fixed >"$tmp/new"; save; exit 0; fi
  [ -n "$from" ] && [ ${#dirs[@]} -gt 0 ] || usage
  [ -f "$from" ] || die "no such file: $from"
  # The newest board line of each clone, by its absolute path (the caller may write the same folder another way).
  jq -r 'select(.step == "board") | [.clone, (.rc | tostring), (.out | @base64)] | @tsv' "$from" 2>"$tmp/err" | tr -d '\r' >"$tmp/boards" \
    || die "could not read $from: $(head -n1 "$tmp/err")"
  for d in "${dirs[@]}"; do
    a="$(abs "$d")" || die "no such folder: $d"
    rc="" out=""
    while IFS=$'\t' read -r c r o; do [ "$(abs "$c")" != "$a" ] || { rc="$r"; out="$o"; }; done <"$tmp/boards"
    [ -n "$rc" ] || die "$from has no board line for $d; list it again with prework.sh --start"
    [ "$rc" = 0 ] || die "the ready queue of $d could not be read at the start (exit $rc in $from); list it again with prework.sh --start"
    printf 'clone\t%s\n' "$a" >>"$tmp/new"
    refs="$(base64 -d <<<"$out" | jq -r .ref 2>"$tmp/err" | tr -d '\r')" || die "the ready queue of $d in $from is not JSON Lines: $(head -n1 "$tmp/err")"
    for r in $refs; do printf 'seen\t%s\t%s\n' "$a" "$r" >>"$tmp/new"; done
  done
  for r in ${also//,/ }; do
    [[ "$r" =~ ^[^/[:space:]]+/[^#[:space:]]+#[0-9]+$ ]] || { echo "optivem: '$r' is not an issue ref (owner/repo#N)" >&2; exit 2; }
    printf 'seen\t*\t%s\n' "$r" >>"$tmp/new"
  done
  save; exit 0
fi

[ -n "$state" ] && [ ${#dirs[@]} -eq 0 ] && [ -z "$from$also" ] && ! $fixed || usage
[ -f "$seen" ] || die "no such file: $seen (run new-ready.sh start when the run starts)"
[ "$(head -n1 "$seen" | tr -d '\r')" != fixed ] || exit 0
[ -f "$state" ] || die "no such file: $state"
while IFS=$'\t' read -r k d _; do [ "$k" != clone ] || dirs+=("$d"); done < <(tr -d '\r' <"$seen")
[ ${#dirs[@]} -gt 0 ] || die "$seen names no clone (run new-ready.sh start again)"

# The ready queues now, side by side.
i=0
for d in "${dirs[@]}"; do
  { bash "$gho_sh" tickets -C "$d" list ready --json >"$tmp/list.$i" 2>"$tmp/listerr.$i"; echo $? >"$tmp/rc.$i"; } &
  i=$((i + 1))
done
wait

why_of() { grep . "$1" | head -n1 | tr -d '\r' | tr '\t' ' '; }
failed=0 i=0 repos=""
: >"$tmp/rows"      # one line per new ticket, in print order: <verdict or -> <dir> <ref> <title> <why>
: >"$tmp/candidates"
for d in "${dirs[@]}"; do
  printf 'clone\t%s\n' "$d" >>"$tmp/new"
  repo="$(repo_of "$d")" || die "could not resolve the repo of $d from its origin remote"
  repos+="$repo"$'\n'
  rc="$(cat "$tmp/rc.$i")"
  if [ "$rc" = 0 ]; then
    # `workable: false` with its reason; a ticket the list calls workable goes through prework.sh below.
    jq -r '[.ref, ((.title // "") | gsub("[\t\r\n]"; " ")),
        (if .workable == true then "-"
         else ((.labels // []) | map(ascii_downcase)) as $l
           | ([("deferred", "stuck", "human", "decision", "epic", "run", "pending-verification") as $x | select($l | index($x)) | $x] | .[0]) as $lab
           | if $lab then "labelled \($lab)"
             elif ((.assignees // []) | length) > 0 and .own_free != true then "assigned to \(.assignees | map(.login? // .) | join(", "))"
             elif .parent == true then "a parent with open sub-issues"
             elif .outside == true then "opened by an outside account"
             else "not workable" end end)] | @tsv' "$tmp/list.$i" 2>"$tmp/listerr.$i" | tr -d '\r' >"$tmp/now" || rc=jq
  fi
  if [ "$rc" != 0 ]; then
    printf 'failed\t%s\t-\t%s\n' "$d" "its ready queue could not be read ($(why_of "$tmp/listerr.$i"))" >>"$tmp/rows"
    tr -d '\r' <"$seen" | awk -F'\t' -v d="$d" -v r="$repo#" '$1 == "seen" && ($2 == d || ($2 == "*" && index($3, r) == 1))' >>"$tmp/new"
    failed=1 i=$((i + 1)); continue
  fi
  while IFS=$'\t' read -r ref title why; do
    [ -n "$ref" ] || continue
    if tr -d '\r' <"$seen" | awk -F'\t' -v d="$d" -v r="$ref" '$1 == "seen" && ($2 == d || $2 == "*") && $3 == r { f = 1 } END { exit !f }'; then
      printf 'seen\t%s\t%s\n' "$d" "$ref" >>"$tmp/new"; continue
    fi
    st="$(tr -d '\r' <"$state" | awk -F'\t' -v r="$ref" '$2 == r { s = $6 } END { print s }')"
    case "$st" in
      "") if [ "$why" = - ]; then printf 'check\t%s\t%s\t%s\n' "$ref" "$title" "$d" >>"$tmp/rows"; echo "$ref" >>"$tmp/candidates"; continue; fi
          printf 'left\t%s\t%s\t%s\n' "$ref" "$title" "$why" >>"$tmp/rows" ;;
      queued|running|committed) ;;
      *) printf 'left\t%s\t%s\tthis run already had it (%s)\n' "$ref" "$title" "$st" >>"$tmp/rows" ;;
    esac
    printf 'seen\t%s\t%s\n' "$d" "$ref" >>"$tmp/new"
  done <"$tmp/now"
  i=$((i + 1))
done
: >"$tmp/verdicts"; prc=0
if [ -s "$tmp/candidates" ]; then
  # shellcheck disable=SC2046
  bash "$prework_sh" -C "${dirs[0]}" $(cat "$tmp/candidates") >"$tmp/prework" 2>"$tmp/preerr" || prc=$?
  tr -d '\r' <"$tmp/prework" | grep '^{' >"$seen.prework.jsonl" || true
  # What prework.md leaves out without judgment, from the ticket's line. The rest of its checks stay with the caller
  # (schedule.md -> Newly refined tickets): duplicate_of, shipped, other_repos, stale_blockers, open questions with Decisions.
  jq -r --arg repos "$repos" '($repos | split("\n") | map(select(. != "") | ascii_downcase)) as $run
    | ([.stale_blockers[]?.blocker]) as $stale   # a Decisions line says it no longer waits on them: no block (prework.md)
    | ([.blocker_kinds[]? | select(.ref as $r | $stale | index($r) | not)]) as $bk
    | [.ref, (if has("error") then "failed" else "ok" end),
       (if has("error") then .error
        elif .state != "open" then "it is \(.state)"
        elif .ignored then "carries ignored label \(.ignored)"
        elif .autonomous then .autonomous
        elif .parent == true then "a parent with open sub-issues"
        elif .outside == true then "opened by an outside account"
        elif .restuck == true then "stuck before and came back unchanged"
        elif .design == "draft" then "not refined: its design note is a draft"
        elif .mockup == "draft" then "not refined: it has no accepted mockup"
        elif .done_when != true then "not refined: no Done when"
        elif ((.open_questions // 0) > 0 and .decisions != true) then "not refined: \(.open_questions) open questions"
        elif any($bk[]; .kind | IN("needs-you", "needs-refining", "parked", "outside-wait"))
          then "blocked by \([$bk[] | select(.kind | IN("needs-you", "needs-refining", "parked", "outside-wait")) | "\(.ref) (\(.kind))"] | join(", "))"
        elif (($stale | length) == 0 and (.blocked_kind // "none" | IN("needs-you", "needs-refining", "parked", "outside-wait"))) then "blocked (\(.blocked_kind))"
        elif any($bk[]; .kind == "queue-wait" and ((.ref | split("#")[0] | ascii_downcase) as $r | $run | index($r) | not))
          then "blocked by a ticket outside this run: \([$bk[] | select(.kind == "queue-wait") | .ref] | join(", "))"
        elif .not_before.verdict == "waiting" then "waiting on release \(.not_before.version)"
        elif .not_before.verdict == "unknown" then (if .not_before.version then "waits on release \(.not_before.version), and whether it is out could not be read"
          else "waits on a release that could not be read (its Not before line names no version)" end)
        elif ((.archived_repos // []) | length) > 0 then "its work is in an archived repo: \(.archived_repos | join(", "))"
        elif .unlinked_spike then "its spike is not filed or linked"
        else "" end | gsub("[\t\r\n]"; " "))] | @tsv' "$seen.prework.jsonl" 2>"$tmp/jqerr" | tr -d '\r' >"$tmp/verdicts" \
    || die "could not read the pre-work lines: $(head -n1 "$tmp/jqerr")"
fi

while IFS=$'\t' read -r v ref title why; do
  if [ "$v" = check ]; then
    d="$why" ok="" why=""
    while IFS=$'\t' read -r r o w; do [ "$r" != "$ref" ] || { ok="$o" why="$w"; }; done <"$tmp/verdicts"
    case "$ok" in
      ok) if [ -n "$why" ]; then v=left; else v=add; fi ;;
      failed) v=failed ;;
      *) v=failed why="prework.sh gave no line for it (exit $prc$([ ! -s "$tmp/preerr" ] || printf ': %s' "$(why_of "$tmp/preerr")"))" ;;
    esac
    [ "$v" = failed ] || printf 'seen\t%s\t%s\n' "$d" "$ref" >>"$tmp/new"
  fi
  [ "$v" != failed ] || failed=1
  if [ "$v" = add ]; then printf 'add\t%s\t%s\n' "$ref" "$title"; else printf '%s\t%s\t%s\t%s\n' "$v" "$ref" "$title" "$why"; fi
done <"$tmp/rows"
save
exit "$failed"
