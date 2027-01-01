#!/usr/bin/env bash
# Priority labels P0 (drop everything) to P3 (someday), Jira-style. An issue without one counts as P2.
# Usage: priority.sh [-C <dir>] missing                  print the labels the repo lacks (P0-P3, decision, spike, human, deferred, live-check, setup, stuck, run, epic, pending-verification)
#        priority.sh [-C <dir>] create [--dry-run]       create the missing ones (a default in every skill; --dry-run: only print)
#        priority.sh [-C <dir>] set <issue> <P0|P1|P2|P3>  label the issue, removing its other priority labels
#        priority.sh [-C <dir>] open-list [--body] [--out <file>]  every open issue (no PRs, no `run` or `pending-verification` tickets) by priority, then oldest, as
#                                                        one JSON object per line (JSON Lines): {number, title,
#                                                        priority, labels, assignees, created_at, updated_at, comments (the count), status (the native status name, or null), parent_issue_url, workable,
#                                                        not_before, author_association, outside, pipeline_bug} (workable: unassigned, or `own_free` (claim-rule.sh),
#                                                        not labelled deferred, stuck, human, epic or decision (a decision whose ## Decisions say No longer a decision is workable), and not opened by an
#                                                        outside account: a ticket a worker may take; not_before:
#                                                        the version of the body's `Not before:` line, or null; outside:
#                                                        the author is not OWNER, MEMBER or COLLABORATOR: untrusted, show
#                                                        only number and title, never read or work it, unless pipeline_bug: filed by
#                                                        github-actions[bot] with the `<!-- pipeline-bug state=` marker, trusted)
#                                                        --body adds each body (null for an outside account's, which is never carried);
#                                                        --out <file> writes the lines there and prints only `<N> open issues -> <file>`
# The repo is the clone's origin remote (-C, default: the current directory). <issue> is owner/repo#N, or #N / N.
# `missing` and `create` also cover `decision` (needs a person's judgment: closed only with their approval), `spike` (a Task to find out, try, check or measure: /optivem:implement works it),
# `human` (an action only a person can do), `deferred` (the user's choice: not for now; only the user sets it, optivem/claude-skills#624), `live-check` (a human ticket whose code has shipped and only a real run is left), `setup` (a human ticket to create an account or token or do a one-off admin step), `stuck` (implement tried and couldn't: back to /optivem:refine), `run` (a skill run's ticket, run-ticket.sh: left out of every list here), `pending-verification` (fixed for a reporter who has not confirmed it, `issue.sh pending-verification`: left out of every list here) (statuses are native issue statuses, gh optivem tickets, optivem/claude-skills#259).
# REST only, so it also works where GraphQL is blocked (phone and web sessions).
#
# Exit codes: 0 ok, 1 error, 2 bad arguments, 3 (set) the repo lacks the label: run `create` first (a default,
# no question), 5 the repo isn't attached to this session (cloud session): attach it.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '3,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
. "$here/claim-rule.sh"
gh_time_limit

color() { case "$1" in P0) echo b60205 ;; P1) echo d93f0b ;; P2) echo fbca04 ;; P3) echo c5def5 ;; decision) echo d4c5f9 ;; spike) echo 1d76db ;; human) echo 0e8a16 ;; deferred) echo ededed ;; live-check) echo 5319e7 ;; setup) echo c2e0c6 ;; stuck) echo e99695 ;; run) echo bfd4f2 ;; epic) echo 3e4b9e ;; pending-verification) echo fef2c0 ;; *) echo bfdadc ;; esac; }
desc() {
  case "$1" in
    P0) echo "Priority: drop everything" ;; P1) echo "Priority: high" ;;
    P2) echo "Priority: normal (the default when unlabelled)" ;; P3) echo "Priority: someday" ;;
    decision) echo "Needs a person's judgment: closed only with their approval" ;;
    spike) echo "Find out, try, check or measure: worked by /optivem:implement, findings posted, then closed" ;;
    human) echo "An action only a person can do: closed when they confirm it (/optivem:unblock)" ;;
    deferred) echo "Not for now, the user's choice (only the user sets it): skipped by /optivem:implement" ;;
    live-check) echo "Code shipped, only a real run by a person is left: a human ticket, usually deferred; never blocks" ;;
    setup) echo "An account, token or one-off admin step only a person can do: a human ticket" ;;
    stuck) echo "Implement tried and could not: skipped until /optivem:refine resolves it and removes the label" ;;
    epic) echo "Roadmap-level capability: never worked itself; follows its sub-issues, closes with the last one" ;;
    pending-verification) echo "Fixed for a reporter who has not confirmed it: waits for their answer" ;;
    run) echo "A skill run's ticket: lists the tickets the run works; left out of triage, refine and the counts" ;;
  esac
}

dir=.
if [ "${1:-}" = -C ]; then [ $# -ge 2 ] || usage; dir="$2"; shift 2; fi
[ $# -ge 1 ] || usage
cmd="$1"; shift
case "$cmd" in -h|--help) usage ;; esac

repo_here() { repo_of "$dir" || die "could not resolve the repo of '$dir' from its origin remote"; }

# The labels to have: priorities, decision, spike, and (unless $1 is "priority") human, deferred, live-check, setup, stuck, run, epic and pending-verification.
names() {
  printf '%s\n' P0 P1 P2 P3 decision spike
  [ "${1:-}" != priority ] || return 0
  printf '%s\n' human deferred live-check setup stuck run epic pending-verification
}
# The labels <repo> lacks (label names are case-insensitive on GitHub); $2 as for names.
missing() {
  local have n rc
  have="$(ghs api --paginate "repos/$1/labels?per_page=100" --jq '.[].name')" || die "could not list the labels of $1"
  have="$(lower "$have")"
  while IFS= read -r n; do
    rc=0; grep -qxF "$(lower "$n")" <<<"$have" || rc=$?
    [ "$rc" -le 1 ] || die "grep failed (exit $rc) while looking for the $n label in $1"
    [ "$rc" -eq 0 ] || echo "$n"
  done < <(names "${2:-}")
}
# Lowercased text, so labels compare with grep -xF: the case-insensitive and fixed-string grep flags together abort GNU grep 3.0 (optivem/claude-skills#840).
lower() { tr '[:upper:]' '[:lower:]' <<<"$1"; }

case "$cmd" in
  missing)
    [ $# -eq 0 ] || usage
    missing "$(repo_here)"
    ;;
  create)
    dry=0
    case "${1:-}" in --dry-run) dry=1; shift ;; esac
    [ $# -eq 0 ] || usage
    repo="$(repo_here)"
    todo="$(missing "$repo")"
    [ -n "$todo" ] || { echo "$repo has all priority, decision, spike, human, deferred, live-check, setup, stuck, run, epic and pending-verification labels"; exit 0; }
    while IFS= read -r n; do
      # A repo still on an old label name gets it renamed, never recreated, so its tickets keep it (parked -> deferred: optivem/claude-skills#563; discussion -> decision: #534).
      old=""; case "$n" in deferred) old=parked ;; decision) old=discussion ;; esac
      has_old=1
      if [ -n "$old" ]; then
        rc=0; grep -qxF "$(lower "$old")" <<<"$(lower "$(ghs api --paginate "repos/$repo/labels?per_page=100" --jq '.[].name')")" || rc=$?
        [ "$rc" -le 1 ] || die "grep failed (exit $rc) while looking for the $old label in $repo"
        has_old=$rc
      fi
      if [ "$has_old" -eq 0 ]; then
        if [ "$dry" -eq 1 ]; then echo "would rename $repo label $old to $n"; continue; fi
        res="$(ghs api -X PATCH "repos/$repo/labels/$old" -f new_name="$n" -f description="$(desc "$n")" 2>&1)" || die "could not rename label $old to $n in $repo: $res"
        echo "renamed $repo label $old to $n"; continue
      fi
      if [ "$dry" -eq 1 ]; then echo "would create $repo label $n ($(desc "$n"))"; continue; fi
      res="$(ghs api -X POST "repos/$repo/labels" -f name="$n" -f color="$(color "$n")" -f description="$(desc "$n")" 2>&1)" \
        || die "could not create label $n in $repo: $res"
      echo "created $repo label $n"
    done <<<"$todo"
    ;;
  set)
    [ $# -eq 2 ] || usage
    case "$2" in P0|P1|P2|P3) p="$2" ;; *) echo "optivem: '$2' is not a priority (P0, P1, P2 or P3)" >&2; exit 2 ;; esac
    case "$1" in
      */*#*) repo="${1%%#*}"; num="${1#*#}" ;;
      \#*|[0-9]*) repo="$(repo_here)"; num="${1#\#}" ;;
      *) num="" ;;
    esac
    [[ "$num" =~ ^[0-9]+$ ]] || { echo "optivem: '$1' is not an issue ref (owner/repo#N or #N)" >&2; exit 2; }
    have="$(ghs api "repos/$repo/issues/$num" --jq '.labels[].name')" || die "could not read issue $repo#$num"
    if ! grep -qxF "$p" <<<"$have"; then
      if grep -qx "$p" <<<"$(missing "$repo" priority)"; then
        echo "optivem: $repo has no $p label; create the plugin labels first (priority.sh create)" >&2
        exit 3
      fi
      ghs api -X POST "repos/$repo/issues/$num/labels" -f "labels[]=$p" >/dev/null || die "could not label $repo#$num $p"
    fi
    for l in $(grep -ixE 'P[0-3]' <<<"$have" || true); do
      [ "$l" = "$p" ] || ghs api -X DELETE "repos/$repo/issues/$num/labels/$l" >/dev/null \
        || die "could not remove label $l from $repo#$num"
    done
    echo "$repo#$num $p"
    ;;
  open-list)
    withbody=false out=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --body) withbody=true; shift ;;
        --out) [ $# -ge 2 ] || usage; out="$2"; shift 2 ;;
        *) usage ;;
      esac
    done
    repo="$(repo_here)"
    # OPTIVEM_COUNTS_OUT=<file> (next-refine.sh, optivem/claude-skills#1136): also writes `<number> <open sub-issues>
    # <open blockers>` per issue there, from the same list read, so the caller needs no read per ticket. An issue whose
    # summaries the response lacks gets no line. The printed lines are the same either way.
    cf="${OPTIVEM_COUNTS_OUT:-}" more=""
    [ -z "$cf" ] || more=', sub_issues_summary, issue_dependencies_summary'
    # One list call per 100 issues (no search API, so no search rate limit), PRs dropped.
    il="$(ignore_labels "$dir")" || exit 1
    th="$(ticket_headings "$dir")" || exit 1
    items="$(ghs api "${status_api[@]}" --paginate "repos/$repo/issues?state=open&per_page=100" \
      --jq '.[] | select(.pull_request | not) | '"$(ignore_select "$il")"' | select([.labels[].name | ascii_downcase] | any(IN("run", "pending-verification")) | not) | {number, title,
              priority: ([.labels[].name | ascii_upcase | select(test("^P[0-3]$"))] | sort | .[0] // "P2"),
              labels: [.labels[].name], assignees: [.assignees[].login], created_at, updated_at, comments: (.comments // 0), status: (.status.name // null), parent_issue_url: (.parent_issue_url // null), body, author_association, user: (.user.login // "")'"$more"'}')" \
      || die "could not list the open issues of $repo"
    tmp_list="$(mktemp)"
    if [ -n "$items" ]; then
      items="$(mark_own_free "$repo" "$dir" <<<"$items")" || exit $?
      if [ -n "$cf" ]; then
        jq -r 'select(.sub_issues_summary != null and .issue_dependencies_summary != null)
          | "\(.number) \((.sub_issues_summary.total // 0) - (.sub_issues_summary.completed // 0)) \(.issue_dependencies_summary.blocked_by // 0)"' \
          <<<"$items" | tr -d '\r' >"$cf" || die "could not read the sub-issue and blocker counts of $repo"
      fi
      jq -c -s --argjson th "$th" "$nb_jq$outside_jq$nld_jq$pipeline_bug_jq$headings_jq"'sort_by([.priority, .created_at]) | .[]
      | .pipeline_bug = pipeline_bug
      | .outside = ((.pipeline_bug | not) and (.author_association | outside))
      | .workable = ((.outside | not) and ((.assignees | length) == 0 or .own_free == true) and (held(.labels; .body | english_body($th)) | not))
      | .not_before = (if .outside then null else .body | not_before end)
      | del(.user, .sub_issues_summary, .issue_dependencies_summary) | if $withbody and (.outside | not) then . else del(.body) end' --argjson withbody "$withbody" <<<"$items" | tr -d '\r' >"$tmp_list"
    fi
    if [ -n "$out" ]; then mv "$tmp_list" "$out"; echo "$(wc -l <"$out" | tr -d ' ') open issues -> $out"; else cat "$tmp_list"; rm -f "$tmp_list"; fi
    ;;
  *) usage ;;
esac
