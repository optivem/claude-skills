#!/usr/bin/env bash
# The topic scan behind /optivem:refine's decision phase (optivem/claude-skills#257): the open tickets of a repo that wait on the
# user's judgment, in one call, so the skill never hand-writes a jq regex. Read-only, REST only.
# Usage: topics.sh [<owner/repo>] [-C <dir>]
#   <owner/repo>   the repo (default: the origin remote of -C, default the current directory, via lib.sh repo_of)
# Output, tab-separated, one line per topic (one per ticket, whatever number of kinds it matches), in asking order
# (optivem/claude-skills#836): most open tickets freed first, then priority label (P0 first, none = P2), then oldest:
#   <owner/repo>#<N>  <kind[,kind]>  <title>  <unticked questions>  <created_at>  <updated_at>  <open blocking>  <state>
#   (<open blocking>: the open issues this ticket frees, directly or through a chain of blocked-by links, one
#   dependencies/blocking call per issue reached)
# Kinds: `decision` (label `decision`, or a `Decide:` title), `deferred` (label `deferred`: a marker kept on every topic of such a ticket, next to its other kinds, whatever its latest comment says
# (optivem/claude-skills#542); a deferred ticket with no other kind is a topic only when its latest
# comment by the repo's own people, read with comments.sh, contains a `?`), `questions` (an unticked `- [ ]` item under
# a `## Open questions` heading, up to the next heading; the 4th column counts them, 0 for the other kinds).
# An 8th column says whether a topic with open questions changed since refine last stored it (optivem/claude-skills#1008):
# `unchanged` (title, body and comment count equal the stored fingerprint, `fingerprints.sh unchanged --skill refine`, the
# rule the candidates use), `changed` (they differ, nothing is stored, or the check could not run, which stderr says) or
# `-` (no open questions). The check needs -C to be a clone of the repo: one more list read, only when a topic has questions.
# A ticket whose `## Decisions` say *No longer a decision* is not a `decision` topic (optivem/claude-skills#366).
# The body of a ticket opened by an outside account (not OWNER, MEMBER or COLLABORATOR) is never read: it counts as empty
# (optivem/claude-skills#551), so only its labels and title can make it a topic.
# Skipped: tickets labelled `spike` (/optivem:implement works those unattended) or `human` (/optivem:unblock does those; it only counts these topics) or `pending-verification` (waits for its reporter), and tickets assigned to someone else (an unassigned
# ticket, or one assigned to the gh login, counts). No topics: no output, exit 0.
# Exit codes: 0 ok, 1 error (a gh call failed: the message says which), 2 bad arguments, 5 not reachable from this
# session (cloud session blocks).
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '4,5p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
gh_time_limit
priority_sh="${OPTIVEM_PRIORITY_SH:-$here/priority.sh}"              # stubs in scripts/tests/topics.test.sh
fingerprints_sh="${OPTIVEM_FINGERPRINTS_SH:-$here/fingerprints.sh}"

repo="" dir=.
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage ;;
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    -*) usage ;;
    *) [ -z "$repo" ] || usage; repo="$1"; shift ;;
  esac
done
[[ -z "$repo" || "$repo" =~ ^[^/[:space:]]+/[^/[:space:]]+$ ]] || { echo "optivem: '$repo' is not <owner/repo>" >&2; exit 2; }
[ -n "$repo" ] || repo="$(repo_of "$dir")" || die "no repo given and none found from the origin remote of $dir"

il="$(ignore_labels "$dir")" || exit 1
tdir="$(mktemp -d)" || die "could not create a temporary folder"
trap 'wait; rm -rf "$tdir"; rm -f "$errf"' EXIT
# The independent reads run side by side (optivem/claude-skills#1136): the login, the issue list and, for a clone of
# <repo>, the open-list that the unchanged check below needs. Each exit code is collected before its answer is used.
{ errf="$tdir/me.gh"; ghs api user --jq .login >"$tdir/me"; } 2>"$tdir/me.err" & mepid=$!
lst="$tdir/list" olpid=""
if [ "$(repo_of "$dir" 2>/dev/null)" = "$repo" ]; then
  bash "$priority_sh" -C "$dir" open-list --body --out "$lst" >/dev/null 2>"$tdir/list.err" & olpid=$!
fi
issues="$(ghs api --paginate "repos/$repo/issues?state=open&per_page=100" \
  --jq "$outside_jq"'.[] | select(.pull_request | not) | '"$(ignore_select "$il")"' | {number, title, body: (if (.author_association | outside) then "" else (.body // "") end), labels: [.labels[].name],
        assignees: [.assignees[].login], created_at, updated_at}')" \
  || lrc=$?
rc=0; wait "$mepid" || rc=$?
cat "$tdir/me.err" >&2
[ "$rc" -ne 5 ] || exit 5
[ "$rc" -eq 0 ] || die "could not read the gh login (gh api user failed; run gh auth status)"
me="$(<"$tdir/me")"
if [ -n "${lrc:-}" ]; then [ "$lrc" -eq 5 ] && exit 5; die "could not list the open issues of $repo (gh api failed)"; fi
[ -n "$issues" ] || exit 0

# Unticked items under `## Open questions` (the heading ends the section at the next heading of level 1-2).
topics="$(jq -r --arg me "$me" "$nld_jq"'
  def lines: (.body | gsub("\r"; "") | split("\n"));
  def open_questions:
    reduce lines[] as $l ({in: false, n: 0};
      if ($l | test("^#{1,2}[ \t]+[Oo]pen [Qq]uestions[ \t]*$")) then .in = true
      elif ($l | test("^#{1,2}[ \t]")) then .in = false
      elif .in and ($l | test("^[ 	]*[-*][ 	]+[[] []]")) then .n += 1
      else . end) | .n;
  select((.labels | index("human") | not) and (.labels | index("spike") | not) and (.labels | index("pending-verification") | not)
     and ((.assignees | length) == 0 or (.assignees | index($me) != null)))
  | open_questions as $q
  | [ (if ((any(.labels[]; ascii_downcase | IN("decision", "discussion"))) or (.title | test("^Decide:"))) and (.body | no_longer_decision | not) then "decision" else empty end),
      (if (.labels | index("deferred")) then "deferred" else empty end),
      (if $q > 0 then "questions" else empty end) ] as $k
  | select($k | length > 0)
  | ((.labels | map(ascii_downcase) | map(select(test("^p[0-3]$"))) | first // "p2") | ltrimstr("p")) as $pri
  | [.number, ($k | join(",")), .title, $q, .created_at, .updated_at, $pri] | @tsv' <<<"$issues" | tr -d '\r' | sort -t$'\t' -k5,5)" \
  || die "could not read the issues of $repo (jq failed on the issue list)"
[ -n "$topics" ] || exit 0
[ "$(grep -c . <<<"$topics")" -le 1 ] || gh_pace   # a per-topic batch: slowed down when the allowance is low (#1106)

# Open issues freed by $1: its blocking links, followed through the chain (each issue read once).
freed_count() {
  local seen=" " queue="$1" cur nums x
  while [ -n "$queue" ]; do
    cur="${queue%% *}"; [ "$queue" = "$cur" ] && queue="" || queue="${queue#* }"
    nums="$(ghs api "repos/$repo/issues/$cur/dependencies/blocking" --jq '.[] | select(.state == "open") | .number' | tr -d '\r')" \
      || { rc=$?; [ "$rc" -eq 5 ] && exit 5; die "could not read what $repo#$cur blocks (gh api dependencies/blocking failed)"; }
    for x in $nums; do
      case "$seen" in *" $x "*) ;; *) seen="$seen$x "; queue="${queue:+$queue }$x" ;; esac
    done
  done
  set -- $seen; echo $#
}

# Which topics with questions are unchanged since refine stored them.
unch=" "
if awk -F'\t' '$4 > 0 { f = 1 } END { exit !f }' <<<"$topics"; then
  olrc=1
  if [ -n "$olpid" ]; then olrc=0; wait "$olpid" || olrc=$?; cat "$tdir/list.err" >&2; fi
  if [ "$olrc" -eq 0 ] \
      && fp="$(bash "$fingerprints_sh" unchanged --skill refine -C "$dir" --list "$lst")"; then
    unch=" $(jq -r '.number' <<<"$fp" | tr -d '\r' | tr '\n' ' ') "
  else
    echo "optivem: could not check the stored fingerprints of $repo (-C must be a clone of it): its topics count as changed" >&2
  fi
fi

# A deferred ticket is a topic only when its latest comment asks a question; one comment read per deferred ticket.
# read_topic <n> <kinds>: writes what it blocks to $tdir/t<n>.blk, nothing for a deferred ticket that is no topic.
read_topic() {
  local n="$1" kinds="$2" c last
  errf="$tdir/t$n.gh"  # ghs keeps gh's stderr here: one file per topic, since they run side by side
  case ",$kinds," in
    *,deferred,*)
      c="$(bash "$here/comments.sh" "$repo#$n" 2>/dev/null)" || { echo "optivem: could not read the comments of $repo#$n (comments.sh failed)" >&2; exit 1; }
      last="$(grep '^{' <<<"$c" | tail -n1 | jq -r '.body // ""' | tr -d '\r')"
      if ! [[ "$last" == *'?'* ]]; then
        [ "$kinds" = deferred ] && return 0   # nothing else to decide: not a topic; with other kinds it keeps its marker
      fi ;;
  esac
  freed_count "$n" >"$tdir/t$n.blk"
}
# The topics are read side by side, 4 at once; the first failed one (in list order) stops the script with its message.
nums=() kindsof=()
while IFS=$'\t' read -r n kinds _; do nums+=("$n"); kindsof+=("$kinds"); done <<<"$topics"
for ((i = 0; i < ${#nums[@]}; i += 4)); do
  pids=()
  for ((k = i; k < i + 4 && k < ${#nums[@]}; k++)); do
    (read_topic "${nums[k]}" "${kindsof[k]}") 2>"$tdir/t${nums[k]}.err" & pids+=("$!")
  done
  frc=0
  for p in "${!pids[@]}"; do
    rc=0; wait "${pids[p]}" || rc=$?
    [ "$frc" -ne 0 ] || { cat "$tdir/t${nums[i + p]}.err" >&2; frc=$rc; }
  done
  [ "$frc" -eq 0 ] || exit "$frc"
done
while IFS=$'\t' read -r n kinds title q created updated pri; do
  [ -f "$tdir/t$n.blk" ] || continue
  blk="$(<"$tdir/t$n.blk")"
  state=-
  if [ "$q" -gt 0 ]; then case "$unch" in *" $n "*) state=unchanged ;; *) state=changed ;; esac; fi
  printf '%s\t%s\t%s\t%s#%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$((100000 - blk))" "$pri" "$created" "$repo" "$n" "$kinds" "$title" "$q" "$created" "$updated" "$blk" "$state"
done <<<"$topics" | sort -t$'\t' -k1,1n -k2,2n -k3,3 | cut -f4-
rcs=("${PIPESTATUS[@]}"); [ "${rcs[0]}" -eq 0 ] || exit "${rcs[0]}"
exit 0
