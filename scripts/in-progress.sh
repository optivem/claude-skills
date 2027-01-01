#!/usr/bin/env bash
# Sorts a repo's open tickets marked in progress into live, shipped and stale (optivem/claude-skills#429, #430, #436).
#
# Usage: in-progress.sh [-C <clone>] [--tracking <owner/repo|none>] [--ending <owner/repo#N>] [--recent <hours>]
#                       [--me <login>] [--apply]
#   -C <clone>          the clone whose ticket statuses are read (default: the current directory)
#   --tracking <repo>   where `Implement run` tracking issues live (default: the homeRepo setting; null: the
#                       clone's repo; none: no tracking issues)
#   --ending <ref>      the tracking issue of the run that is handing back now: its unticked tickets are no longer
#                       being worked, so they count as stale, not live
#   --recent <hours>    how recent a commit naming the ticket, or a claim (the issue's last update), keeps it live
#                       (default: the triage.staleInProgressHours setting, 1); also the quiet time that flags another
#                       account's ticket
#   --me <login>        the current account (default: gh api user)
#   --apply             return each stale ticket: unassign the current account, move it to its target status (a
#                       shipped one is left as it is: implement checks its code-side Done when and closes it; a
#                       CI-only or Sonar-only item is met at the push, never re-verified, #628)
# Reads the tickets with gh-optivem.sh tickets list inProgress --json (native statuses) and prints one line each:
#   live <ref> - <reason> - <title>            in flight, left to implement: unticked in an open tracking issue that
#                                             wrote in the last runStaleHours, its ref in the clone's uncommitted diff,
#                                             or a commit or claim in --recent
#   shipped <ref> <sha> - <reason> - <title>
#                                             no running run holds it, but a commit on the upstream default branch
#                                             (origin/HEAD as last fetched) names it: shipped, not verified; a commit
#                                             whose subject starts with WIP or `Bump to`, or
#                                             marks itself partial (`partial` inside the parenthesised ref, e.g.
#                                             `(partial, o/r#N)`), doesn't count
#   stale <ref> <ready|backlog> - <reason> - <title>
#                                             no running run holds it: back to ready (its body has a Done when) or to
#                                             backlog (not refined, or labelled `deferred`, `stuck`, `human` or `decision`: never ready, #838, #1095, #1103). A tracking issue with no write of its own (its
#                                             creation or a comment, read over REST; never updatedAt, which a transfer,
#                                             label or cross-reference bumps) for longer than the runStaleHours setting
#                                             is a dead run: it holds nothing, the reason names it and its last write
#                                             (optivem/claude-skills#650), unless its lane clones on this computer changed
#                                             in that time or hold unpushed commits (optivem/claude-skills#1091)
#   epic <ref> - <reason> - <title>           an `epic` label: never judged, moved or unassigned (it follows its
#                                             sub-issues, which have their own lines; optivem/claude-skills#838)
#   other <ref> - assigned to <logins> - <title>
#                                             someone else's ticket, updated in --recent: left alone
#   flagged <ref> - assigned to <logins>, no update since <time> (more than <N> hours) - <title>
#                                             someone else's ticket with no update for --recent hours: flagged for the
#                                             user, never moved or unassigned (optivem/claude-skills#681)
#   stale-ready <ref> <run> - <reason> - <title>
#                                             a Ready ticket assigned to the current account whose newest `In run <ref>`
#                                             claim comment names a run that run-ticket.sh alive reports closed or dead
#                                             (optivem/claude-skills#703), and which no live claim holds (claim-rule.sh,
#                                             optivem/claude-skills#1092): nothing holds it, implement works it like any
#                                             ready ticket; an assignment with no run claim is the user's and is not listed.
#                                             A claim that can't be read is named on stderr and the ticket stays assigned
# --apply also releases a returned ticket's lock (ticket-lock.sh) when the run judged stale holds it; another run's stays.
# With --apply each stale-ready line is followed by `unassigned <ref>` (it stays in Ready; a `stuck` one is first moved,
# `moved <ref> backlog`); each stale line is followed by `moved <ref> <ready|backlog>` (or a `failed <ref> <why>` line, exit 1).
#
# Every gh call, and every one of the scripts it runs, has a time limit (optivem/claude-skills#861): OPTIVEM_GH_TIMEOUT
# seconds per call (default 60, 0: none). A call over it prints `optivem: gh timed out after <N>s (<owner/repo>): gh
# <call>` and stops the script (exit 124), never read as an empty list.
#
# Exit codes: 0 ok, 1 error, 2 bad arguments, 5 as gh-optivem.sh tickets (the repo isn't attached to this session: nothing checked),
# 124 a gh call timed out.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
gho_sh="${OPTIVEM_GHO_SH:-$here/gh-optivem.sh}"  # a stub in scripts/tests/in-progress.test.sh

usage() { sed -n '4,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
. "$here/claim-rule.sh"  # also sets run_ticket_sh
gh_time_limit
# A read that may be skipped when it fails is still never skipped when it timed out (exit 124): its stderr goes to
# $skip_err, and a timeout shows it and stops the script.
skip_err="$(mktemp)"; trap 'rm -f "$errf" "$skip_err"' EXIT
timed_out() { [ "$1" -eq 124 ] || return 0; cat "$skip_err" >&2; exit 124; }
# Free the lock of the returned ticket $1 when it is run $2's, the one judged stale; another run's stays (#1084).
free_lock_of() {
  local rc=0
  bash "$ticket_lock_sh" release "$1" --run "$2" >/dev/null 2>"$skip_err" </dev/null || rc=$?
  case "$rc" in 0|4) return 0 ;; esac
  timed_out "$rc"; cat "$skip_err" >&2; return 1
}

dir="." tracking="" tracking_set="" ending="" recent="" me="" apply=""
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] || usage; dir="$2"; shift 2 ;;
    --tracking) [ $# -ge 2 ] || usage; tracking="$2"; tracking_set=1; shift 2 ;;
    --ending) [ $# -ge 2 ] || usage; ending="$2"; shift 2 ;;
    --recent) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; recent="$2"; shift 2 ;;
    --me) [ $# -ge 2 ] || usage; me="$2"; shift 2 ;;
    --apply) apply=1; shift ;;
    *) usage ;;
  esac
done
if [ -z "$recent" ]; then
  recent="$(bash "$here/config.sh" --get triage.staleInProgressHours "$dir" | tr -d '\r')" || { echo "optivem: could not read the triage.staleInProgressHours setting (config.sh failed)" >&2; exit 1; }
  [[ "$recent" =~ ^[1-9][0-9]*$ ]] || { echo "optivem: the triage.staleInProgressHours setting '$recent' is not a count of hours (a whole number, 1 or more)" >&2; exit 1; }
fi
[ -z "$ending" ] || [[ "$ending" =~ ^[^/#[:space:]]+/[^/#[:space:]]+#[0-9]+$ ]] || usage
top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || { echo "optivem: $dir is not a git clone" >&2; exit 1; }

rc=0
list="$(bash "$gho_sh" tickets -C "$top" list inProgress --json)" || rc=$?
[ "$rc" -eq 0 ] || exit "$rc"
list="$(tr -d '\r' <<<"$list")"
[ "$(grep -c . <<<"$list")" -le 1 ] || gh_pace   # a per-ticket batch: slowed down when the allowance is low (#1106)

err=0
[ -n "$me" ] || me="$(ghs api user --jq .login)" || die "could not read the current account (gh api user)"

# Ready tickets assigned to $me whose run claim is stale (optivem/claude-skills#703): one comments call per assigned Ready
# ticket, one alive call per claimed one, and for a stale one the claim rule. A Ready list that can't be read is skipped
# (the in-progress sort stands).
stale_ready() {
  local rl j ref n who comments run out claim
  rl="$(bash "$gho_sh" tickets -C "$top" list ready --json 2>"$skip_err" | tr -d '\r')" || { timed_out "$?"; return 0; }
  [ "$(grep -c . <<<"$rl")" -le 1 ] || gh_pace
  while IFS= read -r j; do
    [ -n "$j" ] || continue
    ref="$(jqr .ref <<<"$j")" who="$(jqr '.assignees // [] | join(",")' <<<"$j")"
    [[ ",$who," == *",$me,"* ]] || continue
    n="${ref#*#}"
    comments="$(ghs api --paginate "repos/${ref%%#*}/issues/$n/comments" \
      --jq '.[] | select((.author_association // "") | IN("OWNER", "MEMBER", "COLLABORATOR")) | {at: .created_at, body: (.body // "")}' 2>"$skip_err" | jq -sc '.')" || { timed_out "$?"; continue; }
    run="$(jq -r '[.[] | select(.body | test("^[[:space:]]*In run [^[:space:]/#]+/[^[:space:]/#]+#[0-9]+")) | {at, run: (.body | capture("^[[:space:]]*In run (?<r>[^[:space:]/#]+/[^[:space:]/#]+#[0-9]+)").r)}] | sort_by(.at) | last.run // ""' <<<"$comments" | tr -d '\r')" || continue
    [ -n "$run" ] || continue
    out="$(bash "$run_ticket_sh" -C "$top" alive "$run" 2>"$skip_err" | tr -d '\r')" || { timed_out "$?"; continue; }
    case "$out" in closed\ *|dead\ *) ;; *) continue ;; esac
    # A run that has just claimed it has not written its `In run` comment yet (optivem/claude-skills#1092).
    claim="$(open_claim "${ref%%#*}" "$n" "$top" 2>"$skip_err" </dev/null)" \
      || { timed_out "$?"; cat "$skip_err" >&2; echo "optivem: $ref: its claim could not be read, left assigned" >&2; continue; }
    cat "$skip_err" >&2
    [ -z "$claim" ] || continue
    echo "stale-ready $ref $run - its claim names the run $run, which is ${out%% *}: nothing holds it - $(jqr .title <<<"$j")"
    [ -n "$apply" ] || continue
    # A stuck ticket never stays in ready (optivem/claude-skills#1095): moved first, so a failed move keeps it assigned
    # and the next run retries.
    if jq -e 'any(.labels[]?; (if type == "object" then .name else . end) | ascii_downcase == "stuck")' <<<"$j" >/dev/null; then
      if mv="$(bash "$gho_sh" tickets -C "$top" move "$ref" backlog 2>&1)"; then echo "moved $ref backlog"
      else echo "failed $ref $(tr -d '\r' <<<"$mv" | tail -n1)"; err=1; continue; fi
    fi
    if (ghs api -X DELETE "repos/${ref%%#*}/issues/$n/assignees" -f "assignees[]=$me" >/dev/null 2>"$skip_err"); then echo "unassigned $ref"
      free_lock_of "$ref" "$run" || { echo "failed $ref could not release its lock"; err=1; }
    else timed_out "$?"; echo "failed $ref could not unassign $me"; err=1; fi
  done <<<"$(tr -d '\r' <<<"$rl")"
}
if [ -z "$list" ]; then stale_ready; exit "$err"; fi
if [ -z "$tracking_set" ]; then
  tracking="$(bash "$here/config.sh" --get homeRepo "$top" 2>/dev/null | tr -d '\r' || true)"
  [ -n "$tracking" ] && [ "$tracking" != null ] || tracking="$(repo_of "$top")"
fi

# Unticked checklist refs of the open `Implement run` issues: `<tracking ref> <ticket ref>` per line.
held=""
if [ "$tracking" != none ]; then
  issues="$(ghs api "repos/$tracking/issues?state=open&per_page=100" \
    --jq '.[] | select(.pull_request|not) | select(.title|startswith("Implement run")) | {number, body: (.body // "")} | @json')" \
    || die "could not list the tracking issues of $tracking"
  re='^[[:space:]]*- \[ \] ([^/[:space:]]+/[^#[:space:]]+#[0-9]+)'
  while IFS= read -r j; do
    [ -n "$j" ] || continue
    n="$(jqr .number <<<"$j")"
    while IFS= read -r line; do
      [[ "$line" =~ $re ]] && held+="$tracking#$n ${BASH_REMATCH[1]}"$'\n'
    done < <(jqr .body <<<"$j")
  done <<<"$(tr -d '\r' <<<"$issues")"
fi
# The run ticket's last own write: the newest of its creation and its comments (ISO time). REST only, so it works in a
# cloud session, which blocks GraphQL (optivem/claude-skills#753); REST has no body-edit time, but each run step comments
# on its run ticket (the heartbeat), so creation and comments are its writes.
last_write() {
  local i c
  i="$(ghs api "repos/$1/issues/$2" --jq '.created_at')" || return 1
  # Every page (optivem/claude-skills#719): a run with more than 100 comments has its newest write on a later page.
  c="$(ghs api --paginate "repos/$1/issues/$2/comments?per_page=100" --jq '.[] | .created_at, .updated_at')" || return 1
  printf '%s\n%s\n' "$i" "$c" | tr -d '\r' | grep -E '^[0-9]{4}-' | sort | tail -n1
}
# A run is live only while it writes (optivem/claude-skills#650): its last own write is the newest of its creation and
# its comments, never updatedAt. A run quiet longer than runStaleHours holds nothing.
now="$(date +%s)" quiet=""
if [ -n "$held" ]; then
  run_hours="$(bash "$here/config.sh" --get runStaleHours "$top" | tr -d '\r')" || die "could not read the runStaleHours setting (config.sh failed)"
  [[ "$run_hours" =~ ^[1-9][0-9]*$ ]] || die "the runStaleHours setting '$run_hours' is not a whole number of hours, 1 or more (0 would take every run for dead)"
  for r in $(awk '{ print $1 }' <<<"$held" | sort -u); do
    [ "$r" != "$ending" ] || continue
    rr="${r%%#*}"
    last="$(last_write "$rr" "${r#*#}")" || die "could not read the last write of the run $r"
    t="$(date -d "$last" +%s 2>/dev/null || echo 0)"
    [ "$t" -gt 0 ] || die "could not read the last write of the run $r (got '$last')"
    [ $(( now - t )) -ge $(( run_hours * 3600 )) ] || continue
    # Still working in its lane clones, or holding unpushed commits there (optivem/claude-skills#1091): not quiet.
    busy="$(bash "$here/lane-clone.sh" active --run "$r" --since "$(( now - run_hours * 3600 ))")" || die "could not read the lane clones of the run $r"
    [ -n "$busy" ] || busy="$(bash "$here/lane-clone.sh" unpushed --run "$r")" || die "could not read the lane clones of the run $r"
    [ -n "$busy" ] || quiet+="$r $last"$'\n'
  done
fi
if [ -n "$ending" ] && ! grep -q "^$ending " <<<"$held"; then
  body="$(ghs api "repos/${ending%%#*}/issues/${ending#*#}" --jq '.body // ""')" || die "could not read $ending"
  re='^[[:space:]]*- \[ \] ([^/[:space:]]+/[^#[:space:]]+#[0-9]+)'
  while IFS= read -r line; do
    [[ "$line" =~ $re ]] && held+="$ending ${BASH_REMATCH[1]}"$'\n'
  done < <(tr -d '\r' <<<"$body")
fi

since="$(( recent * 3600 ))"
log="$(git -C "$top" log --since="$recent hours ago" --format=%B 2>/dev/null | tr -d '\r' || true)"
# The upstream branches as last fetched (no fetch here): origin/HEAD, origin/main, origin/master and the current branch's
# upstream, each only when it exists. A ticket whose commit is in any of them was pushed (optivem/claude-skills#463).
ups=()
for b in "$(git -C "$top" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || true)" origin/main origin/master \
         "$(git -C "$top" rev-parse -q --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null || true)"; do
  [ -n "$b" ] && git -C "$top" rev-parse -q --verify "$b^{commit}" >/dev/null 2>&1 && ups+=("$b")
done
repo="$(repo_of "$top" 2>/dev/null || true)"
# A repo with a deploy closes no ticket at the push (optivem/claude-skills#1103): a verified shipped one goes to In review.
close_at="$(bash "$here/config.sh" --get closeAt "$top" | tr -d '\r')" || die "could not read the closeAt setting (config.sh failed)"
next=""; [ "$close_at" != deploy ] || next="; verify it, then move it to In review (closeAt: deploy)"
while IFS= read -r j; do
  [ -n "$j" ] || continue
  ref="$(jqr .ref <<<"$j")" title="$(jqr .title <<<"$j")"
  who="$(jqr '.assignees // [] | join(",")' <<<"$j")" upd="$(jqr '.updated_at // ""' <<<"$j")"
  if [ -n "$who" ] && [[ ",$who," != *",$me,"* ]]; then
    t="$(date -d "$upd" +%s 2>/dev/null || echo 0)"
    if [ "$t" -gt 0 ] && [ $(( now - t )) -ge "$since" ]; then
      echo "flagged $ref - assigned to $who, no update since $upd (more than $recent hours) - $title"
    else echo "other $ref - assigned to $who - $title"; fi
    continue
  fi
  # An epic follows its sub-issues and is never worked itself, so no run ever holds it: never judged, moved or
  # unassigned here (optivem/claude-skills#838); its sub-issues have their own lines.
  labels="$(jqr '[.labels // [] | .[] | (if type == "object" then .name else . end) | ascii_downcase] | join(",")' <<<"$j")"
  if [[ ",$labels," == *,epic,* ]]; then
    echo "epic $ref - an epic follows its sub-issues, never returned itself: judged by their own lines - $title"; continue
  fi
  n="${ref#*#}" reason=""
  # The ref as a whole token: owner/repo#N, or a bare #N for the clone's own repo.
  pat="${ref%%#*}#${n}([^0-9]|\$)"
  [ "${ref%%#*}" != "$repo" ] || pat="$pat|(^|[^0-9A-Za-z/_.-])#${n}([^0-9]|\$)"
  holders="$(awk -v r="$ref" '$2 == r { print $1 }' <<<"$held")"
  alive="" dead=""
  while IFS= read -r h; do
    [ -n "$h" ] && [ "$h" != "$ending" ] || continue
    q="$(awk -v r="$h" '$1 == r { print $2 }' <<<"$quiet")"
    if [ -z "$q" ]; then alive="$h"; break; fi
    [ -n "$dead" ] || dead="$h $q"
  done <<<"$holders"
  if [ -n "$ending" ] && grep -qx "$ending" <<<"$holders"; then
    reason="its implement run $ending is ending"
  elif [ -n "$alive" ]; then
    echo "live $ref - unticked in the open run $alive - $title"; continue
  else
    reason="no running implement run holds it"
    [ -z "$dead" ] || reason="its run ${dead%% *} is quiet, last write ${dead#* } (more than $run_hours hours ago)"
    c="$(bash "$here/claimed.sh" "$ref" -C "$top" 2>/dev/null || true)"
    if [[ "$c" == taken* ]]; then echo "live $ref - ${c#taken } - $title"; continue; fi
    if grep -qE "$pat" <<<"$log"; then
      echo "live $ref - a commit names it in the last $recent hours - $title"; continue
    fi
    t="$(date -d "$upd" +%s 2>/dev/null || echo 0)"
    if [ "$t" -gt 0 ] && [ $(( now - t )) -lt "$since" ]; then
      echo "live $ref - claimed or updated in the last $recent hours - $title"; continue
    fi
  fi
  # Shipped, not verified (#436): a pushed commit names it, so it is never returned to ready, however recent the push and
  # whether or not --ending holds it (#463); implement verifies and closes it (CI and Sonar items count as met, #628).
  for up in ${ups[@]+"${ups[@]}"}; do
    sha="$(git -C "$top" log "$up" -E --grep="$pat" --format='%h %s' 2>/dev/null | tr -d '\r' | grep -viE '^[0-9a-f]+ (WIP|Bump to )' | grep -viE '\([^)]*partial[^)]*\)' | head -n1 | cut -d' ' -f1 || true)"
    if [ -n "$sha" ]; then echo "shipped $ref $sha - $reason, but commit $sha on $up names it$next - $title"; continue 2; fi
  done
  body="$(ghs api "repos/${ref%%#*}/issues/$n" --jq '.body // ""')" || die "could not read $ref"
  if grep -qiE '^[[:space:]]*(#+[[:space:]]*|\*\*)Done when' <<<"$(tr -d '\r' <<<"$body")"; then to=ready; else to=backlog; fi
  # A deferred ticket is parked on purpose: never ready, whatever its body (optivem/claude-skills#838).
  if [[ ",$labels," == *,deferred,* ]]; then to=backlog; reason="$reason; it is deferred"; fi
  # implement skips a stuck ticket, so in ready it would be skipped on every run (optivem/claude-skills#1095).
  if [[ ",$labels," == *,stuck,* ]]; then to=backlog; reason="$reason; it is stuck"; fi
  # A ticket that waits for a person is never Ready (optivem/claude-skills#1103).
  if [[ ",$labels," == *,human,* || ",$labels," == *,decision,* ]]; then to=backlog; reason="$reason; it waits for a person"; fi
  # Nor is a ticket that stays assigned to another person once $me is unassigned.
  others="$(tr ',' '\n' <<<"$who" | awk -v me="$me" 'NF && tolower($0) != tolower(me)' | paste -sd, -)"
  if [ -n "$others" ]; then to=backlog; reason="$reason; it is also assigned to $others"; fi
  echo "stale $ref $to - $reason - $title"
  [ -n "$apply" ] || continue
  if [ -n "$who" ]; then
    ghs api -X DELETE "repos/${ref%%#*}/issues/$n/assignees" -f "assignees[]=$me" >/dev/null \
      || { echo "failed $ref could not unassign $me"; err=1; continue; }
  fi
  if out="$(bash "$gho_sh" tickets -C "$top" move "$ref" "$to" 2>&1)"; then echo "moved $ref $to"
    for h in $holders; do  # only the ending run's and the quiet runs': with --ending a live run may list the ticket too
      [ "$h" = "$ending" ] || grep -q "^$h " <<<"$quiet" || continue
      free_lock_of "$ref" "$h" || { echo "failed $ref could not release its lock"; err=1; }
    done
  else echo "failed $ref $(tr -d '\r' <<<"$out" | tail -n1)"; err=1; fi
done <<<"$list"
stale_ready
exit "$err"
