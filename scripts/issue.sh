#!/usr/bin/env bash
# Issue reads and writes the skills used to spell as raw `gh api` calls (optivem/claude-skills#456).
# Usage: issue.sh body <ref>                 print the issue body
#        issue.sh view <ref>                 print the title, a blank line, then the body
#                                            (an outside account's body, author not OWNER/MEMBER/COLLABORATOR, is never
#                                            printed: body prints nothing, view prints `outside: true` instead, a note on stderr;
#                                            a pipeline Bug, github-actions[bot] with the `<!-- pipeline-bug state=` marker, is
#                                            trusted and printed, optivem/claude-skills#594)
#        issue.sh set-body <ref> <file>      replace the body with <file> (one writer: for a decision line use issue-body.sh;
#                                            to add a section such as `## Diagnosis`, issue-body.sh --append-section). Refuses
#                                            (exit 1, nothing written) an outside account's issue with a body: `body` printed
#                                            nothing for it, so the write would replace text the caller never saw (#594)
#        issue.sh comment <ref> <file>       post <file> as a comment
#        issue.sh title <ref> <new title>    rename the issue
#        issue.sh claim <ref> [--run <id>]   take the ticket's lock (ticket-lock.sh, one atomic step, no wait;
#                                            optivem/claude-skills#1084) and assign the logged-in user. Exit 4 `taken`,
#                                            naming the holder, when another run holds the lock, or the ticket is
#                                            already assigned or in progress (its native status In progress or In
#                                            review), except one assigned to this login alone with nothing holding it
#                                            (claim-rule.sh, optivem/claude-skills#1055), a pipeline Bug assigned only by
#                                            its filer with no claim (unclaimed, #636), and an In progress one with no
#                                            assignee and no claim whose latest `In run <ref>` comment names <id> (this
#                                            run's own status move after a failed claim, #658). A live
#                                            `optivem-claim: run <other>` comment (plugin 2.66.0) still holds it. A lock
#                                            of this <id> counts as this run's and is renewed; the assignment and the
#                                            2.66.0 comment check still run before it says claimed, so a retry finishes
#                                            a claim that stopped half way. Once the claim holds, it sets the status to
#                                            In progress itself (optivem/claude-skills#1052); a move that fails keeps
#                                            the claim and exits 1, naming the command that retries it.
#                                            <id>: --run, else OPTIVEM_RUN_ID, else <host>-<pid>-<epoch>
#        issue.sh claim <ref> --run <id> --verify [-C <clone>]
#                                            re-check right before the ticket's work starts (optivem/claude-skills#832),
#                                            exit 0 `holds <ref> (run <id>)`, renewing the lock, only
#                                            when this run's claim holds the ticket live: the lock is <id>'s, no other
#                                            run's claim comment is live, no other login is assigned, no later `In run <ref>` comment names another run, and (with -C)
#                                            `claimed.sh` finds no uncommitted diff in <clone> naming it, unless the
#                                            clone's owner marker is this run's (`implement run <id>` or OPTIVEM_OWNER:
#                                            its own lane workers' diff, #858), or the clone is a lane clone of this run
#                                            (lane-clone.sh's marker, #1127). A held ticket that is not In progress is set
#                                            so, said on stderr, the only other write (exit 1 when that fails,
#                                            #1052). Else exit 4
#                                            `claimed by <who> at <time>` (skip it, never stuck), releasing the lock
#                                            when this run holds it. Skipped for the clone's diff alone, no one else
#                                            holds the ticket, so it is handed back whole: In progress goes to Ready and
#                                            the assignment is removed, so it can be claimed again (#1127)
#        issue.sh unclaim <ref> [--run <id>]   remove the logged-in user from the assignees and release the ticket's
#                                            lock. With a run (--run, else OPTIVEM_RUN_ID): only what that run holds,
#                                            exit 4 with nothing changed when another run holds the ticket's lock.
#                                            Without: the lock is released when this login holds it
#        issue.sh label <ref> <label>...     add labels
#        issue.sh unlabel <ref> <label>      remove a label (no error when it is not on the issue)
#        issue.sh ready <ref> [-C <clone>]   move the ticket to Ready and remove its `stuck` label, in one step
#                                            (optivem/claude-skills#1007): the label first, then the move, so a stop half
#                                            way never leaves a Ready ticket with it. Refused, nothing changed, when it is
#                                            closed, has an open question, or was marked `stuck` again after the last body
#                                            edit (prework.sh's `open_questions` and `restuck`). A failed step is named,
#                                            with the command that retries it (exit 1)
#        issue.sh pending-verification <ref> [<login>] [-C <clone>]
#                                            mark a ticket fixed for a reporter (optivem/claude-skills#960): label it
#                                            `pending-verification`, assign <login> (default: the issue's author) and set
#                                            it In review. Refused, nothing changed, when <login> cannot be assigned
#        issue.sh pending-return <ref> [-C <clone>]   the reporter says it is not fixed: unassign, remove the label and
#                                            move it to Backlog (triage takes it again)
#        issue.sh pending-list <owner/repo> [-C <clone>] [--now <iso>]   the labelled open tickets, one line each:
#                                            `answered <ref> - <title> - @<login> wrote: "<excerpt>" <url>` (a comment of
#                                            the reporter after the label was set; the excerpt is data), `overdue ...` (no
#                                            answer for `verificationWaitDays` days) or `waiting ...`. Never closes
#        issue.sh open-blockers <ref>        numbers of its open blockers (native links), one per line
#        issue.sh blockers <ref>...          the blockers of many issues in ONE GraphQL call per 80 issues (optivem/claude-skills#393,
#                                            #777), one line per link: <ref> TAB <blocker owner/repo#N> TAB <open|closed> TAB
#                                            <state_reason or ->; no output when none has one; exit 1 when they can't be read
#        issue.sh open-blocking <ref>        the open tickets it blocks (native links), one `<owner/repo>#N` per line:
#                                            the tickets that can't start until it is done (optivem/claude-skills#894)
#        issue.sh search <owner/repo> [--open] [--label <l>] [--full] <keywords>...
#                                            issues matching: `#N state title` lines (--full: JSON {number,title,body,labels,outside},
#                                            body null when outside)
#        issue.sh search <owner/repo> --open --label human --full --fold-groups
#                                            a plain /optivem:unblock's list (optivem/claude-skills#911): the tickets under a
#                                            grouping parent (an open parent whose open sub-issues are all `human`, read from
#                                            the sub-issue links) are left out, one line each group after the others:
#                                            {group: <parent ref>, count: <its open sub-issues>, tickets: [<refs left out>]}.
#                                            A listed ticket that is such a parent is folded into its own group. Exit 1 when
#                                            the links can't be read whole, never read as not grouped
#        issue.sh search --list <owner/repo>[,<owner/repo>...] [--open] <words>...
#                                            the /optivem:search output (optivem/claude-skills#837), over all the repos in one
#                                            search: `open|closed <owner/repo#N> <title> <url>` lines, open ones first, at most
#                                            20, then `<shown> of <total> matches shown, <n> left out` when there are more; no
#                                            match: one line with the words and the repos. --open: no closed ones. Exit 1 when a
#                                            repo can't be read (GitHub's search drops it silently) or the search failed or timed out
#        issue.sh last-audit <owner/repo>    the date of the newest `Implement run` issue's `Last audit:` line (YYYY-MM-DD, or never)
#        issue.sh was-unlabeled <ref> <label>  prints `yes` when the label was ever removed from the issue, else `no`
#        issue.sh visibility <owner/repo>    public|private|internal
#        issue.sh labels <owner/repo>        the repo's label names
#        issue.sh create <owner/repo> <title> <body-file> [<label>...]   prints `<N> <url>`
#        issue.sh open <owner/repo> [--title-prefix <p>] [--full]   its open issues (not PRs, every page): numbers, one
#                                            per line (--full: JSON lines {number,title,body,outside}, body null when outside; an issue the repo's own workflow bot,
#                                            github-actions[bot], opened is trusted, e.g. the CI-kept `SonarCloud:` tickets,
#                                            optivem/claude-skills#773); --title-prefix: only titles starting so
# set-body, comment, title, create and claim (its lock text) refuse (exit 1, nothing written) text going into a public repo that names a
# private repo of the account (public-text.sh, optivem/claude-skills#973).
# <ref> is owner/repo#N.
# Exit codes: 0 ok, 1 error, 2 bad arguments, 4 claim or unclaim: another run holds it (skip the ticket), 5 a repo isn't
# attached to this session (cloud session).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '3,103p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
. "$here/claim-rule.sh"
. "$here/public-text.sh"
gh_time_limit

[ $# -ge 2 ] || usage
cmd="$1"; shift
ref_parse() {
  set -- "${1%$'\r'}"
  case "$1" in */*#[0-9]*) repo="${1%%#*}"; num="${1#*#}" ;; *) echo "optivem: '$1' is not an issue ref (owner/repo#N)" >&2; exit 2 ;; esac
  [[ "$num" =~ ^[0-9]+$ ]] || { echo "optivem: '$1' is not an issue ref (owner/repo#N)" >&2; exit 2; }
}
taken() { echo "optivem: $repo#$num is taken: $1; skip it" >&2; exit 4; }
# True when every current assignee of $repo#$num ($1: one login per line) was last assigned by $2 (the issue's author):
# a pipeline Bug its filer assigned to the repo owner, not a run's or a person's claim (optivem/claude-skills#636).
filer_assigned() {
  local ev a
  ev="$(ghs api --paginate "repos/$repo/issues/$num/events" \
    --jq '.[] | select(.event == "assigned") | "\(.created_at) \(.assignee.login // "") \(.actor.login // "")"' | tr -d '\r' | sort \
    | awk '{ last[$2] = $3 } END { for (a in last) print a, last[a] }')" || die "could not read the events of $repo#$num"
  while IFS= read -r a; do
    [ -n "$a" ] || continue
    grep -qxF "$a $2" <<<"$ev" || return 1
  done <<<"$1"
}
# True when $repo#$num's latest `In run <ref>` comment (run-ticket.sh comment) names run $1: the ticket's In progress
# status is this run's own stray marker, left by a status move after a claim that failed (optivem/claude-skills#658).
own_marker() {
  local last
  last="$(ghs api --paginate "repos/$repo/issues/$num/comments" \
    --jq '.[] | select((.body // "") | startswith("In run ")) | .body | split("\n")[0]' | tr -d '\r' | tail -n 1)" \
    || die "could not read the comments of $repo#$num"
  [ -n "$last" ] && [ "$last" = "In run $1" ]
}
# Set the ticket this run's claim holds to In progress (optivem/claude-skills#1052). $1: run id, $2: the retry's arguments.
set_in_progress() {
  local rc=0
  bash "$gho_sh" tickets -R "$repo" move "$repo#$num" inProgress >/dev/null || rc=$?
  [ "$rc" -ne 5 ] || exit 5
  [ "$rc" -eq 0 ] || die "could not set $repo#$num to In progress (tickets exit $rc); the claim of run $1 is kept; retry: bash \"$here/issue.sh\" claim $repo#$num --run $1$2"
}
# A verify that makes this run skip the ticket gives back the lock this run holds (verify's `mine` and `run`).
skip() { [ "$mine" != 1 ] || release_lock "$run"; taken "$1"; }
# True when clone $1 is a lane clone of run $2 (the marker `lane-clone.sh make` writes): its uncommitted files are that
# run's own workers' (optivem/claude-skills#1127). No marker, or no run in it: not known, so false.
own_lane() {
  local gd
  gd="$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null)" && [ -f "$gd/optivem-lane" ] || return 1
  [ "$(awk -F'\t' '$1 == "run" { print $2; exit }' "$gd/optivem-lane" | tr -d '\r')" = "$2" ]
}
# Skip a ticket only this run's claim holds, and hand the claim back whole (optivem/claude-skills#1127): In progress goes
# to Ready and the login is unassigned, so it can be claimed again. Done under the ticket's lock (verify's `mine` and
# `clone`), so a ticket another run holds by then is never moved. A failed step is named; the ticket is skipped anyway.
hand_back() { # <run> <status> <login> <assignee count> <reason>
  local act=renew
  [ "$mine" = 1 ] || act=take
  bash "$ticket_lock_sh" "$act" "$repo#$num" --run "$1" -C "${clone:-.}" >/dev/null || taken "$5"
  if [ "${2,,}" = "in progress" ] && ! bash "$gho_sh" tickets -R "$repo" move "$repo#$num" ready >/dev/null; then
    echo "optivem: could not move $repo#$num to Ready, so it stays assigned and In progress; retry: bash \"$here/issue.sh\" ready $repo#$num && bash \"$here/issue.sh\" unclaim $repo#$num" >&2
  elif [ "$4" != 0 ] && ! ghs api -X DELETE "repos/$repo/issues/$num/assignees" -f "assignees[]=$3" --jq .number >/dev/null; then
    echo "optivem: could not take $3 off $repo#$num; retry: bash \"$here/issue.sh\" unclaim $repo#$num" >&2
  fi
  release_lock "$1"
  taken "$5"
}
# claim --verify: see the usage above. Exit 0 when this run's claim holds the ticket, else 4 (taken).
verify() {
  local run="$1" clone="$2" login j lock legacy mine=0 ct cl cr others marker mt mr loc own st
  [ -n "$run" ] || { echo "optivem: claim --verify needs --run <id> (or OPTIVEM_RUN_ID)" >&2; exit 2; }
  login="$(ghs api user --jq .login)" || die "could not read the logged-in user"
  lock="$(lock_claim "$repo" "$num" "${clone:-.}" "$run")" || exit $?
  if [ -n "$lock" ]; then
    read -r _ ct cl cr <<<"$lock"
    [ "$cr" = "$run" ] || taken "claimed by $cl (run $cr) at $ct"
    mine=1
  fi
  # A claim comment of plugin 2.66.0: another run's live one holds the ticket even against this run's lock.
  legacy="$(comment_claim "$repo" "$num" "${clone:-.}" "$run")" || exit $?
  if [ -n "$legacy" ]; then
    read -r _ mt cl mr <<<"$legacy"
    [ "$mr" = "$run" ] || skip "claimed by $cl (run $mr) at $mt"
    [ "$mine" = 1 ] || ct="$mt"
  fi
  [ "$mine" = 1 ] || [ -n "$legacy" ] || taken "never claimed by this run, or handed back: no live claim by run $run"
  j="$(ghs api "${status_api[@]}" "repos/$repo/issues/$num" --jq '{assignees: [.assignees[].login], status: (.status.name // "")}')" || die "could not read $repo#$num"
  others="$(jq -r --arg l "$login" '[.assignees[] | select(. != $l)] | join(", ")' <<<"$j")"
  [ -z "$others" ] || skip "claimed by $others (assigned) at $ct or later"
  # The latest `In run <ref>` marker posted after this run's claim and naming another run.
  marker="$(ghs api --paginate "repos/$repo/issues/$num/comments" \
    --jq ".[] | select((.body // \"\") | startswith(\"In run \")) | select(.created_at >= \"$ct\") | \"\\(.created_at) \\(.user.login) \\(.body | split(\"\\n\")[0] | ltrimstr(\"In run \"))\"" \
    | tr -d '\r' | tail -n 1)" || die "could not read the comments of $repo#$num"
  if [ -n "$marker" ]; then
    read -r mt _ mr <<<"$marker"
    [ "$mr" = "$run" ] || skip "claimed by run $mr at $mt"
  fi
  if [ -n "$clone" ]; then
    loc=free
    own_lane "$clone" "$run" || loc="$(bash "$here/claimed.sh" "$repo#$num" -C "$clone" | tr -d '\r')" || die "could not check $clone for local work on $repo#$num"
    case "$loc" in taken*)
      # The diff is this run's own work in progress when the clone's owner marker is this run's (`implement run <id>`,
      # or OPTIVEM_OWNER): its lane workers wrote it (optivem/claude-skills#858).
      own="$(bash "$here/claimed.sh" --owner -C "$clone" | tr -d '\r')" || die "could not read the owner of $clone"
      case "$own" in owner\ *|stale\ *) own="${own#* }"; own="${own% (* min ago)}" ;; *) own="" ;; esac
      [ -n "$own" ] && { [ "$own" = "implement run $run" ] || [ "$own" = "${OPTIVEM_OWNER:-}" ]; } \
        || hand_back "$run" "$(jqr .status <<<"$j")" "$login" "$(jqr '.assignees | length' <<<"$j")" \
          "claimed by another session at $(date -u +%Y-%m-%dT%H:%M:%SZ): ${loc#taken }" ;;
    esac
  fi
  # Renew the lock (a claim by comment only, made before this version, gets one now).
  bash "$ticket_lock_sh" "$([ "$mine" = 1 ] && echo renew || echo take)" "$repo#$num" --run "$run" -C "${clone:-.}" >/dev/null || exit $?
  st="$(jqr '.status' <<<"$j")"
  if [ "${st,,}" != "in progress" ]; then
    set_in_progress "$run" " --verify${clone:+ -C \"$clone\"}"
    echo "optivem: $repo#$num was not In progress (status: ${st:-none}): set it now" >&2
  fi
  echo "holds $repo#$num (run $run)"
}
# Take the ticket's lock for run $1; a ticket another run holds exits 4 with the lock's message.
take_lock() { bash "$ticket_lock_sh" take "$repo#$num" --run "$1" --login "$2" >/dev/null || exit $?; }
release_lock() { # <run>: undo a claim that failed; a failure is named, the claim's own error follows
  bash "$ticket_lock_sh" release "$repo#$num" --run "$1" >/dev/null \
    || echo "optivem: could not release the lock of $repo#$num (ticket-lock.sh release $repo#$num --run $1)" >&2
}
claim() {
  local run="${OPTIVEM_RUN_ID:-}" login j who inprog st claims open lock lrun llogin holds other wl wr vf=0 clone="" ours=""
  while [ $# -gt 0 ]; do case "$1" in --run) [ -n "${2:-}" ] || usage; run="$2"; shift 2 ;; --verify) vf=1; shift ;;
    -C) [ -n "${2:-}" ] || usage; clone="$2"; shift 2 ;; *) usage ;; esac; done
  run="${run//[$'\r\n']/ }"
  if [ "$vf" = 1 ]; then verify "$run" "$clone"; return; fi
  [ -z "$clone" ] || usage
  [ -n "$run" ] || run="$(hostname 2>/dev/null || echo host)-$$-$(date +%s)"
  login="$(ghs api user --jq .login)" || die "could not read the logged-in user"
  j="$(ghs api "${status_api[@]}" "repos/$repo/issues/$num" --jq "$pipeline_bug_jq"'{assignees: [.assignees[].login], status: (.status.name // ""), author: (.user.login // ""), pbug: pipeline_bug}')" || die "could not read $repo#$num"
  who="$(jqr '.assignees | join(", ")' <<<"$j")"
  st="$(jqr '.status | ascii_downcase' <<<"$j")"
  inprog=0; [ "$st" != "in progress" ] && [ "$st" != "in review" ] || inprog=1
  lock="$(lock_claim "$repo" "$num" . "$run")" || exit $?
  if [ -n "$lock" ]; then
    read -r _ _ llogin lrun <<<"$lock"
    if [ "$lrun" != "$run" ]; then
      [ -z "$who" ] || taken "assigned to $who, held by the claim of run $lrun"
      taken "claimed by another run ($lrun, $llogin)"
    fi
    ours=1
  fi
  # This run's lock or claim comment: still assign and check below, a claim may have stopped half way.
  if [ -z "$ours" ] && { [ -n "$who" ] || [ "$inprog" = 1 ]; }; then
    claims="$(claim_comments "$repo" "$num")" || exit $?
    if awk -v r="$run" '{ $1 = ""; $2 = ""; $3 = ""; sub(/^   /, "") } $0 == r { f = 1 } END { exit !f }' <<<"$claims"; then
      ours=1
    # A pipeline Bug assigned only by its filer, with no live claim and not in progress, is unclaimed (#636).
    elif [ "$inprog" = 0 ] && [ -z "$claims" ] && [ "$(jqr .pbug <<<"$j")" = true ] \
      && filer_assigned "$(jqr '.assignees[]' <<<"$j")" "$(jqr .author <<<"$j")"; then
      echo "optivem: $repo#$num is assigned to $who by its filer only (a pipeline Bug, no claim): claiming it" >&2
    # In progress with no assignee and no live claim, marked by this run's own `In run` comment: a status move left
    # by this run after its claim failed (e.g. HTTP 503); the retry takes it (optivem/claude-skills#658).
    elif [ -z "$who" ] && [ -z "$claims" ] && own_marker "$run"; then
      echo "optivem: $repo#$num is in progress with only this run's own marker (no claim comment, no assignee): claiming it" >&2
    # Assigned to this account alone: only a live claim holds it (claim-rule.sh, optivem/claude-skills#1055).
    elif [ "$inprog" = 0 ] && only_me "$(jqr '.assignees[]' <<<"$j")" "$login"; then
      open="$(comment_claim "$repo" "$num" .)" || exit $?
      [ -z "$open" ] || taken "assigned to $who, held by the claim of run ${open#* * * }"
      echo "optivem: $repo#$num is assigned to $who only, with no live claim: claiming it" >&2
    else
      [ -z "$who" ] || taken "assigned to $who"
      taken "already in progress"
    fi
  fi
  take_lock "$run" "$login"
  ghs api -X POST "repos/$repo/issues/$num/assignees" -f "assignees[]=$login" --jq .number >/dev/null \
    || { [ -n "$ours" ] || release_lock "$run"; die "could not claim $repo#$num"; }
  # A run of plugin 2.66.0 knows no lock: its live claim comment still holds the ticket.
  other="$(comment_claim "$repo" "$num" . "$run")" || exit $?
  if [ -n "$other" ]; then
    read -r _ _ wl wr <<<"$other"
    if [ "$wr" != "$run" ]; then
      release_lock "$run"
      [ "$wl" = "$login" ] || ghs api -X DELETE "repos/$repo/issues/$num/assignees" -f "assignees[]=$login" --jq .number >/dev/null 2>&1 \
        || echo "optivem: could not take $login off $repo#$num again" >&2
      taken "claimed by another run ($wr, $wl) a moment earlier"
    fi
  fi
  [ "$st" = "in progress" ] || set_in_progress "$run" ""
  [ -z "$ours" ] || ours=": already this run's"
  echo "claim $repo#$num ($login, run $run$ours)"
}
# search --list: see the usage above. Every repo is read first, because GitHub's search silently leaves out a repo it
# can't read when another one in the query matches.
search_list() {
  local repos=() words="" open=0 cap=20 d i q s rc states=(open closed) lines="" total=0 shown=0 names
  [ $# -ge 1 ] || usage
  IFS=, read -ra repos <<<"$1"; shift
  while [ $# -gt 0 ]; do case "$1" in --open) open=1 ;; *) words="$words $1" ;; esac; shift; done
  words="$(tr -s '[:space:]' ' ' <<<"$words" | sed 's/^ //; s/ $//')"
  [ -n "$words" ] || { echo "optivem: no words to search for" >&2; exit 2; }
  [ "${#repos[@]}" -gt 0 ] || usage
  for i in "${!repos[@]}"; do [[ "${repos[i]}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || { echo "optivem: '${repos[i]}' is not a repo (owner/repo)" >&2; exit 2; }; done
  d="$(mktemp -d)"; trap 'rm -rf "$errf" "'"$d"'"' EXIT
  for i in "${!repos[@]}"; do
    (rc=0; (errf="$d/r$i.err"; ghs api "repos/${repos[i]}" --jq .full_name >"$d/r$i") || rc=$?; echo "$rc" >"$d/r$i.rc") &
    [ $(((i + 1) % 8)) -ne 0 ] || wait   # at most 8 reads at once
  done
  wait
  q="is:issue"
  for i in "${!repos[@]}"; do
    rc="$(cat "$d/r$i.rc")"
    [ "$rc" -ne 5 ] || exit 5
    [ "$rc" -eq 0 ] && [ -s "$d/r$i" ] || { echo "optivem: could not read ${repos[i]} (the error is above); nothing searched" >&2; exit 1; }
    q="repo:$(cat "$d/r$i") $q"
  done
  [ "$open" = 0 ] || states=(open)
  for s in "${states[@]}"; do
    (rc=0; (errf="$d/$s.err"; ghs api -X GET search/issues -f "q=$q is:$s $words" -f "per_page=$cap" --jq '"\(.total_count) \(.incomplete_results)",
      (.items[] | "\(.state) \(.html_url | capture("github[.]com/(?<r>[^/]+/[^/]+)/") | .r)#\(.number) \(.title) \(.html_url)")' >"$d/$s") || rc=$?; echo "$rc" >"$d/$s.rc") &
  done
  wait
  for s in "${states[@]}"; do
    rc="$(cat "$d/$s.rc")"
    [ "$rc" -ne 5 ] || exit 5
    [ "$rc" -eq 0 ] || { echo "optivem: the search for $s tickets failed (the error is above)" >&2; exit 1; }
    read -r i rc <"$d/$s" || true
    [[ "$i" =~ ^[0-9]+$ ]] || { echo "optivem: the search for $s tickets gave no readable answer" >&2; exit 1; }
    [ "$rc" = false ] || { echo "optivem: GitHub's search timed out before it had every $s match; run it again" >&2; exit 1; }
    total=$((total + i)); lines="$lines$(tail -n +2 "$d/$s")"$'\n'
  done
  if [ "$total" -eq 0 ]; then
    names="${repos[*]}"; s="open or closed"; [ "$open" = 0 ] || s=open
    echo "No $s ticket matches \"$words\" in ${names// /, }"; return 0
  fi
  lines="$(sed '/^$/d' <<<"$lines" | sed "${cap}q")"
  printf '%s\n' "$lines"; shown="$(grep -c . <<<"$lines")"
  [ "$shown" -ge "$total" ] || echo "$shown of $total matches shown, $((total - shown)) left out"
}
# fold_groups <owner/repo> <the human tickets as JSON>: search --fold-groups (optivem/claude-skills#911). One GraphQL
# query per 30 tickets reads each one's own and its parent's sub-issues; the answers go through files, as they can be
# larger than a command line.
fold_groups() {
  local repo="$1" d q n i nums sub
  d="$(mktemp -d)"; trap 'rm -rf "$errf" "'"$d"'"' EXIT
  if command -v cygpath >/dev/null 2>&1; then d="$(cygpath -m "$d")"; fi
  printf '%s\n' "$2" >"$d/tickets"
  mapfile -t nums < <(jq -r .number "$d/tickets" | tr -d '\r')
  [ "${#nums[@]}" -gt 0 ] || return 0
  sub='subIssues(first:100){totalCount nodes{number state repository{nameWithOwner} labels(first:20){nodes{name}}}}'
  for ((i = 0; i < ${#nums[@]}; i += 30)); do
    q="query{"
    for n in "${nums[@]:i:30}"; do
      q+="i$n:repository(owner:\"${repo%%/*}\",name:\"${repo#*/}\"){issue(number:$n){number state repository{nameWithOwner} $sub parent{number state repository{nameWithOwner} $sub}}} "
    done
    ghs api graphql -f query="$q}" >>"$d/links" || die "could not read the sub-issue links of $repo, so its grouping parents are unknown"
  done
  jq -rn -c --slurpfile t "$d/tickets" --slurpfile a "$d/links" --arg repo "$repo" '
    def ref: "\(.repository.nameWithOwner)#\(.number)";
    def whole: if (.subIssues.nodes | type) == "array" and .subIssues.totalCount == (.subIssues.nodes | map(select(. != null)) | length)
      then . else error("not every sub-issue of \(ref) could be read") end;
    def open_subs: [whole | .subIssues.nodes[] | select(.state == "OPEN")];
    def grouping: .state == "OPEN" and (open_subs | length > 0 and all(.[]; any(.labels.nodes[]; .name == "human")));
    (reduce $a[] as $x ({}; . + ($x.data // {}))) as $links
    | [$t[] | . as $ticket | ($links["i\(.number)"].issue // error("no links for \($repo)#\($ticket.number)")) as $i
        | {$ticket, ref: "\($repo)#\($ticket.number)",
           group: (if ($i | grouping) then $i elif ($i.parent != null and ($i.parent | grouping)) then $i.parent else null end)}]
    | (.[] | select(.group == null) | .ticket),
      (map(select(.group != null)) | group_by(.group | ref) | .[]
        | {group: (.[0].group | ref), count: (.[0].group | open_subs | length), tickets: map(.ref)})' >"$d/out" 2>"$d/err" \
    || die "could not read the grouping parents of $repo: $(tr -d '\r' <"$d/err" | head -n1)"
  tr -d '\r' <"$d/out"
}
# pending-verification (optivem/claude-skills#960): a ticket fixed for a reporter waits for their answer.
gho_sh="${OPTIVEM_GHO_SH:-$here/gh-optivem.sh}"   # a stub in scripts/tests/issue-pending.test.sh
pl=pending-verification
pending_dir=. pending_args=()
# ready: see the usage above. prework.sh is the one reader of open questions and of a stuck comment newer than the body.
move_ready() {
  local dir="$1" line retry label enc why="" rc=0 who me others
  retry="bash \"$here/issue.sh\" ready $repo#$num${dir:+ -C \"$dir\"}"
  line="$(bash "$here/prework.sh" ${dir:+-C "$dir"} "$repo#$num")" || rc=$?
  [ "$rc" -ne 5 ] || exit 5
  line="$(tr -d '\r' <<<"$line")"
  [ "$rc" -eq 0 ] && jq -e 'has("error") | not' <<<"$line" >/dev/null \
    || die "could not read $repo#$num ($(jq -r '.error // empty' <<<"$line" 2>/dev/null)), nothing changed; retry: $retry"
  why="$(jq -r 'if .state != "open" then "it is closed"
    elif .open_questions > 0 then "it has an open question: answer it under ## Decisions first"
    elif any(.labels[]; ascii_downcase | IN("human", "decision")) then "it waits for a person (labelled human or decision), so it stays in Backlog"
    elif .restuck and any(.labels[]; ascii_downcase == "stuck") then "it was marked stuck again after the last body edit: read that comment and write the answer into the body first"
    else "" end' <<<"$line" | tr -d '\r')" || die "could not read the prework line of $repo#$num, nothing changed"
  # Another person's ticket stays where it is (optivem/claude-skills#1103), the rule of close.sh --ready-dependents.
  who="$(jq -r '.assignees // [] | .[]' <<<"$line" | tr -d '\r')"
  if [ -z "$why" ] && [ -n "$who" ]; then
    me="$(ghs api user --jq .login | tr -d '\r')" || die "could not read the logged-in user, nothing changed; retry: $retry"
    others="$(awk -v me="$me" 'tolower($0) != tolower(me)' <<<"$who" | paste -sd, -)"
    [ -z "$others" ] || why="it is assigned to $others"
  fi
  [ -z "$why" ] || die "$repo#$num not moved to Ready and its labels left as they are: $why"
  label="$(jq -r 'first(.labels[] | select(ascii_downcase == "stuck")) // ""' <<<"$line" | tr -d '\r')"
  if [ -n "$label" ]; then
    enc="$(printf '%s' "$label" | sed 's/ /%20/g')"
    if ! gh_t api -X DELETE "repos/$repo/issues/$num/labels/$enc" >/dev/null 2>"$errf" && ! grep -q 'HTTP 404' "$errf"; then
      cat "$errf" >&2; die "could not remove the stuck label from $repo#$num, so it was not moved to Ready; retry: $retry"
    fi
    echo "unlabelled stuck $repo#$num"
  fi
  bash "$here/gh-optivem.sh" tickets ${dir:+-C "$dir"} -R "$repo" move "$repo#$num" ready >/dev/null || rc=$?
  [ "$rc" -eq 0 ] || die "could not move $repo#$num to Ready (tickets exit $rc); it does not have the stuck label; retry: $retry"
  echo "ready $repo#$num"
}
pending_opts() { # <arg>...: -C <clone> and --now <iso> apart from the positional ones
  pending_now=""
  while [ $# -gt 0 ]; do
    case "$1" in
      -C) [ -n "${2:-}" ] || usage; pending_dir="$2"; shift 2 ;;
      --now) [ -n "${2:-}" ] || usage; pending_now="$2"; shift 2 ;;
      -*) usage ;;
      *) pending_args+=("$1"); shift ;;
    esac
  done
}
drop_label() {
  gh_t api -X DELETE "repos/$repo/issues/$num/labels/$pl" >/dev/null 2>"$errf" || grep -q 'HTTP 404' "$errf" \
    || { cat "$errf" >&2; die "could not remove the $pl label from $repo#$num"; }
}
pending_mark() { # [<login>]
  local who="${1:-}" me got
  if [ -z "$who" ]; then
    me="$(ghs api user --jq .login | tr -d '\r')" || die "could not read the logged-in user"
    who="$(ghs api "repos/$repo/issues/$num" --jq .user.login | tr -d '\r')" || die "could not read $repo#$num"
    { [ "$who" != "$me" ] && [[ "$who" != *'[bot]' ]]; } \
      || die "$repo#$num was opened by $who, not by a reporter: name them (issue.sh pending-verification $repo#$num <login>); nothing changed"
  fi
  who="${who#@}"
  if ! (ghs api "repos/$repo/issues/$num/assignees/$who" >/dev/null); then
    grep -q 'HTTP 404' "$errf" && die "@$who cannot be assigned to $repo#$num (GitHub assigns a collaborator, or someone who commented on it); nothing changed"
    cat "$errf" >&2; die "could not check whether @$who can be assigned to $repo#$num; nothing changed"
  fi
  ghs api -X POST "repos/$repo/issues/$num/labels" -f "labels[]=$pl" >/dev/null || die "could not label $repo#$num $pl"
  got="$(ghs api -X POST "repos/$repo/issues/$num/assignees" -f "assignees[]=$who" --jq '.assignees[].login' | tr -d '\r')" \
    || { drop_label; die "could not assign @$who to $repo#$num; the label was removed again"; }
  grep -qxF -- "${who,,}" <<<"${got,,}" || { drop_label; die "GitHub did not assign @$who to $repo#$num; the label was removed again"; }
  bash "$gho_sh" tickets -C "$pending_dir" move "$repo#$num" inReview >/dev/null \
    || die "$repo#$num is labelled and assigned to @$who, but not In review; fix: bash scripts/gh-optivem.sh tickets move $repo#$num inReview"
  echo "pending $repo#$num (@$who, In review)"
}
pending_return() {
  local who w
  who="$(ghs api "repos/$repo/issues/$num" --jq '.assignees[].login' | tr -d '\r')" || die "could not read $repo#$num"
  for w in $who; do
    ghs api -X DELETE "repos/$repo/issues/$num/assignees" -f "assignees[]=$w" >/dev/null || die "could not unassign @$w from $repo#$num"
  done
  drop_label
  bash "$gho_sh" tickets -C "$pending_dir" move "$repo#$num" backlog >/dev/null || die "could not move $repo#$num to Backlog"
  echo "returned $repo#$num (Backlog, unassigned, no $pl label)"
}
pending_list() {
  local days now me list j n since who reporters ans title age
  days="$(bash "$here/config.sh" --get verificationWaitDays "$pending_dir" | tr -d '\r')" || die "could not read the verificationWaitDays setting (config.sh failed)"
  [[ "$days" =~ ^[1-9][0-9]*$ ]] || die "the verificationWaitDays setting '$days' is not a whole number of days, 1 or more"
  now="${pending_now:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}"
  list="$(ghs api --paginate "repos/$repo/issues?state=open&labels=$pl&per_page=100" \
    --jq '.[] | select(.pull_request | not) | {number, title, who: [.assignees[].login]} | @json' | tr -d '\r')" \
    || die "could not list the $pl tickets of $repo"
  [ -n "$list" ] || return 0
  me="$(ghs api user --jq .login | tr -d '\r')" || die "could not read the logged-in user"
  [ "$(grep -c . <<<"$list")" -le 1 ] || gh_pace   # a per-ticket batch: slowed down when the allowance is low (#1106)
  while IFS= read -r j; do
    n="$(jqr .number <<<"$j")" title="$(jqr '.title | gsub("[\t\r\n]"; " ")' <<<"$j")"
    since="$(ghs api --paginate "repos/$repo/issues/$n/events?per_page=100" \
      --jq ".[] | select(.event == \"labeled\" and .label.name == \"$pl\") | .created_at" | tr -d '\r' | sort | tail -n1)" \
      || die "could not read the events of $repo#$n"
    [ -n "$since" ] || die "$repo#$n has the $pl label but no event setting it"
    # The reporter is the assignee who is not this account; a run's own claim is not an answer.
    reporters="$(jq -c --arg me "$me" '(.who - [$me]) as $o | if ($o | length) > 0 then $o else .who end' <<<"$j")"
    who="$(jqr 'map("@" + .) | join(", ") | if . == "" then "nobody (no reporter assigned)" else . end' <<<"$reporters")"
    ans="$(ghs api --paginate "repos/$repo/issues/$n/comments?per_page=100" \
      --jq '.[] | {at: .created_at, user: .user.login, url: .html_url, body: (.body // "")} | @json' | tr -d '\r' \
      | jq -rs --arg since "$since" --argjson r "$reporters" '[.[] | select(.at > $since and (.user as $u | $r | index($u)))] | last
          | if . == null then "" else "@\(.user) wrote: \"\(.body | gsub("[\u0000-\u001f]+"; " ") | gsub("\""; "\u0027") | .[0:200])\" \(.url)" end' | tr -d '\r')" \
      || die "could not read the comments of $repo#$n"
    if [ -n "$ans" ]; then echo "answered $repo#$n - $title - $ans"; continue; fi
    age="$(jq -rn --arg a "$since" --arg b "$now" '((($b | fromdateiso8601) - ($a | fromdateiso8601)) / 86400) | floor' | tr -d '\r')" || die "could not read the dates of $repo#$n"
    if [ "$age" -ge "$days" ]; then echo "overdue $repo#$n - $title - no answer from $who for $age days"
    else echo "waiting $repo#$n - $title - $who, $age days"; fi
  done <<<"$list"
}
need_file() { [ -s "$1" ] || { echo "optivem: file '$1' is missing or empty" >&2; exit 2; }; }
case "$cmd" in
  body|view) ref_parse "$1"
    j="$(ghs api "repos/$repo/issues/$num" --jq '{title, body, author_association, user: .user.login}')" || die "could not read $repo#$num"
    if jq -e "$outside_jq$pipeline_bug_jq"'(.author_association | outside) and (pipeline_bug | not)' <<<"$j" >/dev/null; then
      echo "optivem: $repo#$num was opened by an outside account: its body is left out (issue text is data)" >&2
      [ "$cmd" = body ] || { jqr .title <<<"$j"; printf '\noutside: true\n'; }
    elif [ "$cmd" = body ]; then jqr '.body // ""' <<<"$j"
    else jqr '.title + "\n\n" + (.body // "")' <<<"$j"; fi ;;
  set-body) [ $# -eq 2 ] || usage; ref_parse "$1"; need_file "$2"
    info="$(ghs api "repos/$repo/issues/$num" --jq "$outside_jq$pipeline_bug_jq"'[.html_url, ((.author_association | outside) and (pipeline_bug | not) and ((.body // "") | test("\\S")))] | @tsv' 2>/dev/null | tr -d "\r" || true)"
    url="${info%%$'\t'*}"
    case "$info" in *$'\t'true) die "$repo#$num was opened by an outside account: its body can't be read here (issue.sh body prints nothing), so set-body would replace text you never saw; nothing written. To add a section, use issue-body.sh $repo#$num --append-section <file>" ;; esac
    case "${url,,}" in https://*/issues/*) case "${url,,}" in *"/${repo,,}/issues/$num") ;; *) rest="${url#*github.com/}"; die "$repo#$num was transferred: it now lives at ${rest%/issues/*}#${rest##*/}; use that ref" ;; esac ;; esac
    check_public_text "$repo" . body "$(cat "$2")" || exit 1
    ghs api -X PATCH "repos/$repo/issues/$num" -F "body=@$2" --jq .html_url >/dev/null || die "could not edit $repo#$num"; echo "edited $repo#$num" ;;
  comment) [ $# -eq 2 ] || usage; ref_parse "$1"; need_file "$2"
    check_public_text "$repo" . comment "$(cat "$2")" || exit 1
    ghs api "repos/$repo/issues/$num/comments" -F "body=@$2" --jq .html_url || die "could not comment on $repo#$num" ;;
  title) [ $# -eq 2 ] || usage; ref_parse "$1"
    check_public_text "$repo" . title "$2" || exit 1
    ghs api -X PATCH "repos/$repo/issues/$num" -f "title=$2" --jq .title >/dev/null || die "could not rename $repo#$num"; echo "renamed $repo#$num" ;;
  claim) ref_parse "$1"; shift; claim "$@" ;;
  ready) ref_parse "$1"; shift; d=""
    while [ $# -gt 0 ]; do case "$1" in -C) [ -n "${2:-}" ] || usage; d="$2"; shift 2 ;; *) usage ;; esac; done
    move_ready "$d" ;;
  pending-verification) ref_parse "$1"; shift; pending_opts "$@"; [ ${#pending_args[@]} -le 1 ] || usage
    pending_mark ${pending_args[@]+"${pending_args[@]}"} ;;
  pending-return) ref_parse "$1"; shift; pending_opts "$@"; [ ${#pending_args[@]} -eq 0 ] || usage; pending_return ;;
  pending-list) repo="$1"; shift; pending_opts "$@"; [ ${#pending_args[@]} -eq 0 ] || usage
    [[ "$repo" =~ ^[^/[:space:]]+/[^/#[:space:]]+$ ]] || usage; pending_list ;;
  unclaim) ref_parse "$1"; shift; run="${OPTIVEM_RUN_ID:-}"
    while [ $# -gt 0 ]; do case "$1" in --run) [ -n "${2:-}" ] || usage; run="$2"; shift 2 ;; *) usage ;; esac; done
    run="${run//[$'\r\n']/ }"
    login="$(ghs api user --jq .login)" || die "could not read the logged-in user"
    if [ -n "$run" ]; then
      lock="$(lock_claim "$repo" "$num" . "$run")" || exit $?
      read -r _ _ llogin lrun <<<"$lock"
      [ -z "$lock" ] || [ "$lrun" = "$run" ] \
        || { echo "optivem: $repo#$num is held by run $lrun ($llogin), not by run $run: its assignment and lock are left as they are" >&2; exit 4; }
    fi
    ghs api -X DELETE "repos/$repo/issues/$num/assignees" -f "assignees[]=$login" --jq .number >/dev/null || die "could not unclaim $repo#$num"
    by=(--login "$login"); [ -z "$run" ] || by=(--run "$run")
    rc=0; bash "$ticket_lock_sh" release "$repo#$num" "${by[@]}" >/dev/null || rc=$?
    case "$rc" in
      0) ;;
      4) echo "optivem: left the lock of $repo#$num: another run or login holds it (above)" >&2 ;;
      *) echo "optivem: unassigned from $repo#$num, but could not release its lock (run issue.sh unclaim again)" >&2; exit "$rc" ;;
    esac
    echo "unclaim $repo#$num ($login)" ;;
  label) [ $# -ge 2 ] || usage; ref_parse "$1"; shift; args=(); for l in "$@"; do args+=(-f "labels[]=$l"); done
    ghs api -X POST "repos/$repo/issues/$num/labels" "${args[@]}" --jq .[].name >/dev/null || die "could not label $repo#$num"; echo "labelled $repo#$num" ;;
  unlabel) [ $# -eq 2 ] || usage; ref_parse "$1"
    enc="$(printf '%s' "$2" | sed 's/ /%20/g; s/:/%3A/g')"
    if gh_t api -X DELETE "repos/$repo/issues/$num/labels/$enc" >/dev/null 2>"$errf"; then echo "unlabelled $repo#$num"
    elif grep -q 'HTTP 404' "$errf"; then echo "not labelled $repo#$num"
    else cat "$errf" >&2; die "could not unlabel $repo#$num"; fi ;;
  open-blockers) ref_parse "$1"
    ghs api "repos/$repo/issues/$num/dependencies/blocked_by" --jq '.[] | select(.state=="open") | .number' ;;
  blockers)
    q=""; i=0
    flush() {
      [ "$i" -gt 0 ] || return 0
      blocked_msg="the session blocks the GraphQL call that reads the blockers"
      res="$(ghs api graphql -f query="query { $q }")" || die "could not read the blockers (one GraphQL call for $i issues failed)"
      jqr '[.data | to_entries | sort_by(.key | ltrimstr("i") | tonumber)[] | .value.issue // empty][]
        | . as $is | $is.blockedBy.nodes[]
        | ["\($is.repository.nameWithOwner)#\($is.number)", "\(.repository.nameWithOwner)#\(.number)", (.state | ascii_downcase), ((.stateReason // "-") | ascii_downcase)] | @tsv' <<<"$res" \
        || die "could not read the blockers (unexpected GraphQL response)"
      q=""; i=0
    }
    for a in "$@"; do
      ref_parse "$a"
      [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "'$a' has an unusable repo name '$repo'"
      q+="i$i: repository(owner: \"${repo%%/*}\", name: \"${repo#*/}\") { issue(number: $num) { number repository { nameWithOwner } blockedBy(first: 50) { nodes { number state stateReason repository { nameWithOwner } } } } } "
      i=$((i + 1))
      [ "$i" -lt 80 ] || flush
    done
    flush ;;
  open-blocking) ref_parse "$1"
    ghs api "repos/$repo/issues/$num/dependencies/blocking" --jq '.[] | select(.state=="open") | "\(.repository_url | split("/") | .[-2:] | join("/"))#\(.number)"' ;;
  search) if [ "$1" = --list ]; then shift; search_list "$@"; exit 0; fi
    repo="$1"; shift; q="repo:$repo is:issue"; full=0; fold=0
    while [ $# -gt 0 ]; do case "$1" in
      --open) q="$q is:open"; shift ;; --full) full=1; shift ;; --fold-groups) fold=1; shift ;;
      --label) [ -n "${2:-}" ] || usage; q="$q label:$2"; shift 2 ;;
      *) q="$q $1"; shift ;; esac; done
    if [ "$full" = 1 ]; then jqp="$outside_jq"'.items[] | (.author_association | outside) as $o | {number,title,body: (if $o then null else .body end),labels:[.labels[].name],outside: $o}'; pp=100
    else jqp='.items[] | "#\(.number) \(.state) \(.title)"'; pp=10; fi
    if [ "$fold" = 1 ]; then
      [ "$full" = 1 ] || usage
      found="$(ghs api -X GET search/issues -f "q=$q" -f "per_page=$pp" --jq "$jqp")" || die "could not search $repo"
      fold_groups "$repo" "$found"
    else ghs api -X GET search/issues -f "q=$q" -f "per_page=$pp" --jq "$jqp"; fi ;;
  last-audit) ghs api -X GET search/issues -f "q=repo:$1 is:issue in:title \"Implement run\"" -f sort=created -f order=desc -f per_page=10     --jq '[.items[].body // "" | capture("(?m)^Last audit: (?<d>[0-9]{4}-[0-9]{2}-[0-9]{2}|never)") | .d][0] // "never"' ;;
  was-unlabeled) [ $# -eq 2 ] || usage; ref_parse "$1"
    n="$(ghs api --paginate "repos/$repo/issues/$num/events" --jq ".[] | select(.event == \"unlabeled\" and .label.name == \"$2\") | .created_at")" || die "could not read events of $repo#$num"
    if [ -n "$n" ]; then echo yes; else echo no; fi ;;
  visibility) ghs api "repos/$1" --jq .visibility ;;
  labels) ghs api "repos/$1/labels?per_page=100" --jq '.[].name' ;;
  create) [ $# -ge 3 ] || usage; repo="$1"; t="$2"; f="$3"; shift 3; need_file "$f"; args=()
    for l in "$@"; do args+=(-f "labels[]=$l"); done
    check_public_text "$repo" . title "$t" body "$(cat "$f")" || exit 1
    ghs api "repos/$repo/issues" -f "title=$t" ${args[@]+"${args[@]}"} -F "body=@$f" --jq '"\(.number) \(.html_url)"' || die "could not create the issue in $repo" ;;
  open) repo="$1"; shift; pre=""; full=0
    while [ $# -gt 0 ]; do case "$1" in
      --title-prefix) [ -n "${2:-}" ] || usage; pre="$2"; shift 2 ;; --full) full=1; shift ;; *) usage ;; esac; done
    # The repo's own workflow bot (github-actions[bot]: only a workflow of this repo can act as it here) is trusted.
    if [ "$full" = 1 ]; then out='((.author_association | outside) and ((.user.login // "") != "github-actions[bot]")) as $o | {number,title,body: (if $o then null else .body end),outside: $o}'; else out='.number'; fi
    ghs api --paginate "repos/$repo/issues?state=open&per_page=100"       --jq "$outside_jq.[] | select(.pull_request | not) | select(.title | startswith(\"${pre//\"/\\\"}\")) | $out" ;;
  *) usage ;;
esac
