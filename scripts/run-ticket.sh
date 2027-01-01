#!/usr/bin/env bash
# The run ticket of a skill run (optivem/claude-skills#593, #597): one issue, labelled `run`, in the run-record repo,
# listing the run's tickets as a checklist. implement, refine and unblock share it.
# Usage: run-ticket.sh [-C <dir>] open <kind> [--repo <owner/repo>] [--session <id>] [--computer <name>]
#                      [--covers <owner/repo>]... [--item "<owner/repo#N> <title>"]...
#        run-ticket.sh [-C <dir>] lock <run> <ticket>...        take each ticket's lock for a refine or triage run
#        run-ticket.sh [-C <dir>] release <run> [<ticket>...]   free the run's locks (default: every ticket of its checklist)
#        run-ticket.sh [-C <dir>] takeover <run> [--session <id>] [--computer <name>]
#                                                               this session goes on with an earlier refine or triage run
#        run-ticket.sh [-C <dir>] others --repos <list> [--self <run>]   the other live or waiting refine and triage runs
#        run-ticket.sh [-C <dir>] waiting <run> | resumed <run> the run waits for the user's answers: its locks stay
#        run-ticket.sh [-C <dir>] add <run> "<owner/repo#N> <title>"   at the end of the `## Tickets` checklist
#        run-ticket.sh [-C <dir>] comment <run> <ticket>        post `In run <run>` on the ticket and `Started <ticket>` on
#                                                               the run ticket (the heartbeat at each ticket start)
#        run-ticket.sh [-C <dir>] heartbeat <run>               write `Heartbeat <time>` on the run ticket: a run whose workers run
#                                                               longer than runStaleHours between two ticket starts calls it
#                                                               (optivem/claude-skills#816), so it is never taken for dead
#        run-ticket.sh [-C <dir>] tick <run> <ticket> <outcome> tick the ticket's item, ending it with ` - <outcome>`
#        run-ticket.sh [-C <dir>] close <run> --summary <text>  comment the summary, then close the run ticket
#        run-ticket.sh [-C <dir>] close <run> --failed <what>   comment what failed or cut the run off, leave it open
#        run-ticket.sh [-C <dir>] runs [--json] [--repo <owner/repo>] [--stale-hours <N>]
#                                                               the open run tickets with their tickets (one query)
#        run-ticket.sh [-C <dir>] dead [--apply] [--repo <owner/repo>] [--stale-hours <N>] [--run <owner/repo#N> [--finish|--abandon [--lineage]]]
#                                                               the dead runs and what to do with their tickets
#        run-ticket.sh [-C <dir>] orphans [--repo <owner/repo>] [--session <id>] [--computer <name>] [--lineage] [--hook]
#                                                               this computer's open runs led by another session
#        run-ticket.sh [-C <dir>] alive <run> [--stale-hours <N>]
#                                                               `live|dead|paused <run> <last write>` or `closed <run>`
# lock (optivem/claude-skills#1032; ticket-lock.sh) prints per ticket `locked <ticket>` (noted with fingerprints.sh, and
# put on the checklist), `held <ticket> by <run> (<login> on <computer>) since <time>`, `closed <ticket>` or `failed
# <ticket> <why>` (exit 1; a lock that can't be read is never free; a lock taken for a ticket that then fails is
# released again, or named as staying). A `held` line of a refine or triage run ends with the command that takes it over.
# <run> is the run ticket, or any id when run tickets
# are off (its locks then last runStaleHours). tick releases its ticket's lock and close releases all of them, for a
# refine or triage run; dead --apply too.
# takeover (optivem/claude-skills#1032), only when the user says the run's own session is over (/clear, crash): the run
# ticket's `Session:` and `Computer:` become this one's, a `Resumed` comment ends a pause, and it prints `taken over
# <run>` and `ticket <ref>` per unticked ticket. Its locks stay: the session locks with the same <run>. A closed run:
# exit 4 (its locks are free).
# others prints `other <run> <kind> <live|paused> <start time> <computer>` for each open refine or triage run on those
# repos (comma-separated; its `--covers` or its checklist) that is not dead.
# waiting comments `Paused: waiting for the user's answers`: the run is not dead by the timeout until `resumed` (or a
# later comment), so its locks stay; one the user never returns to ends only with dead --abandon, which every `dead`
# pass prints.
# <kind> is implement, refine, triage or unblock; the title is `<Kind> run <date>` and the body lists the run kind, session,
# computer, start time and the checklist of tickets (`- [ ] <owner/repo#N> <title>`). <run> and <ticket> are owner/repo#N.
# open prints the run's ref (<owner/repo>#N). The repo is --repo, else the homeRepo setting, else the clone's own repo; homeRepo `none` means no run tickets (exit 3). The `run` label is
# created in that repo when missing. The session defaults to $CLAUDE_CODE_SESSION_ID, else $CLAUDE_SESSION_ID (the body
# says `not known` without one), the computer to the host name. A run that fails or is cut off is never closed as if finished: close --failed.
# runs lists the open `run` tickets of the run-record repo in one REST query, each with its checklist and a stale flag:
# no write of its own for more than --stale-hours (default: the runStaleHours setting, 2): a run that died without
# closing. The age is counted from the run ticket's latest own write (creation or comment, as `dead` reads it;
# optivem/claude-skills#686), never updated_at, which a label or cross-reference bumps.
# --json: one object per run {ref, title, kind, session, computer, started, updated_at, last_write, age_hours, stale, ticked,
# total, items: [{ref, title, done, outcome}], report: [{ref, status, elapsed}] (the rows of the `| ... | Ticket | Title |
# Status | ... | Elapsed |` table of the progress report in the body, empty without one; computers.sh)}; the text form (the board's "In a run" section, optivem/claude-skills#600):
#   run<TAB><run ref><TAB><ticked>/<total><TAB>stale|ok<TAB><kind><TAB><age>h<TAB><title>
#   item<TAB><run ref><TAB>done|open<TAB><ticket ref><TAB><title and outcome>
# A run counts as dead only on positive evidence (optivem/claude-skills#816): no write of its own for longer than the
# runStaleHours setting (at least 1 hour: 0 is refused), or a closed run ticket. An unknown session (`Session: not known`)
# or a young run is never evidence: a run that started minutes ago is kept.
# dead (optivem/claude-skills#602): an open run ticket with no write of its own (its creation or a comment, read over
# REST; never updated_at, which a transfer, label or cross-reference bumps) for longer than
# --stale-hours (default: runStaleHours) is a run that died without closing. Every run kind runs it at its start.
# Per dead run `dead <run> <last write>`, then per unticked ticket of it one line:
#   return <run> <ticket> <ready|backlog>   in progress, nothing shipped: back to ready (its body has a Done when) or backlog
#                                           (a `stuck` one always: it keeps its label and never comes back to ready, #1095)
#   shipped <run> <ticket> <sha>            a commit on the upstream default branch names it: left for implement to verify
#   left <run> <ticket> - <why>             closed, not in progress, or no clone of its repo to check for a shipped commit
# --apply: each `return` ticket is unassigned from the current account, moved (gh optivem tickets) and commented `Run <run> ended
# without finishing; returned to <status>` (`returned <ticket> <status>`); then the run ticket gets a comment (cut off,
# last write, the tickets returned and left) and is closed as not completed (`closed <run>`). A ticket that fails prints
# `failed <ticket> <why>` (exit 1) and its run stays open for the next run to retry.
# A run whose lane clones on this computer changed within those hours is still working (optivem/claude-skills#1091): not
# dead here, in alive, orphans or runs. A quiet run whose lane clones hold unpushed commits prints `unpushed <run>
# <clone> <sha> <subject>` lines and `held <run> - ...` (alive: `paused`); --apply leaves it and its tickets, --abandon
# ends it.
# A run whose newest comment (not a heartbeat or `Started` line) starts with `Paused` or says it is under a push hold is not dead by
# the timeout alone (optivem/claude-skills#850): its work may exist only in its clone. dead prints `paused <run> <last
# write> - <why>` and leaves its tickets held; --finish and --abandon still end it. With --apply, tickets the run named
# in its comments or checklist whose body names a returned ticket get a blocked-by link to it (optivem/claude-skills#849):
# `linked <ticket> blocked-by <returned>`, or `attention <ticket> names <returned> ...` when the link failed.
# alive (optivem/claude-skills#681): whether the run that holds a ticket (e.g. the run named by issue.sh claim's exit 4)
# is still running, by the same own-write measure as dead: implement takes over a dead run's ticket instead of skipping it.
# dead --run <ref> looks at that run only. --finish (`/optivem:implement --finish <ref>`, optivem/claude-skills#719): the
# run is ended now when it is quiet past --stale-hours, or at once with --lineage (this session led it before a /clear);
# a run that wrote more recently, without --lineage, is refused: `live <run> <last write>` on stderr, exit 4.
# --abandon (`/optivem:implement --abandon <ref>`, optivem/claude-skills#825): ends the run like --finish (same --run,
# --lineage and live refusal), but makes every in-progress ticket available again instead of leaving shipped ones for
# implement to verify: a shipped ticket is returned too (`return <run> <ticket> <ready|backlog> <sha>`, its comment
# names the commit), and so is one with no clone to check. The run ticket's note says it was abandoned.
# orphans (optivem/claude-skills#719): the open run tickets whose `Computer:` is this computer (--computer, default the
# host name), whose `Session:` is not this session (--session, default as in `open`) and that are quiet past the
# runStaleHours setting (no write of their own, as `dead` reads it): a run whose leading session is gone. With --lineage
# a run that still writes is listed too, marked `live`. One line each:
#   orphan <run> <kind> <session> <last write> <stale|live>
# --hook: the SessionStart and SessionEnd hook form (hooks/hooks.json): reads the hook JSON on stdin (hook_event_name,
# session_id, source or reason, cwd). /clear changes the session id but not the Claude process ($CLAUDE_PID), so the
# ids of one process are kept in ~/.claude/optivem-lineage/<CLAUDE_PID> (optivem/claude-skills#1060): SessionEnd with
# reason `clear` notes the old id and prints nothing; SessionStart notes its own (`startup` starts the file anew), so
# either order works and sessions that share a folder stay apart. SessionStart then prints hook JSON, or nothing:
#   clear            one line per run an earlier session of this process led (live or quiet); no other run is named
#   startup, resume  at most one line for all the quiet runs together; a live run is never named
#   compact          nothing
# Runs with an unknown leader and quiet ones are handled by implement, refine and progress. When the check can't be made
# (no jq, no CLAUDE_PID after a clear, a failed read, the repo refused, a timeout) it prints a one-line systemMessage
# saying so. It always exits 0: a session never fails to start on it.
# (tests set RUN_TICKET_NOW to an epoch second to fix the clock). REST only (gh api), never GraphQL, so it works in a
# cloud session (optivem/claude-skills#753).
# The links are a checklist and comments, not sub-issues.
#
# Exit codes: 0 ok, 1 error, 2 bad arguments, 3 run tickets are off (homeRepo: none), 5 as lib.sh (session block).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '3,45p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
. "$here/public-text.sh"
gh_time_limit
gho_sh="${OPTIVEM_GHO_SH:-$here/gh-optivem.sh}"  # a stub in scripts/tests/run-ticket.test.sh
ticket_lock_sh="${OPTIVEM_TICKET_LOCK_SH:-$here/ticket-lock.sh}"

dir=.
if [ "${1:-}" = -C ]; then [ $# -ge 2 ] || usage; dir="$2"; shift 2; fi
[ $# -ge 1 ] || usage
cmd="$1"; shift
case "$cmd" in -h|--help) usage ;; esac

ref_re='^[^/#[:space:]]+/[^/#[:space:]]+#[0-9]+$'
check_ref() { [[ "$1" =~ $ref_re ]] || { echo "optivem: '$1' is not an issue ref (owner/repo#N)" >&2; exit 2; }; }

# The repo that holds run tickets: the homeRepo setting, else the clone's repo.
run_repo() {
  local v
  v="$(bash "$here/config.sh" --get homeRepo "$dir" | tr -d '\r')" || die "could not read the homeRepo setting (config.sh failed)"
  [ "$v" != null ] || v=""
  if [ "$v" = none ]; then echo "optivem: run tickets are off (the homeRepo setting is \"none\")" >&2; exit 3; fi
  if [ -n "$v" ]; then echo "$v"; else repo_of "$dir" || die "could not resolve the repo of '$dir' from its origin remote"; fi
}

# The run ticket's last own write: the newest of its creation and its comments (ISO time). REST only, so `dead`, `alive`,
# `orphans` and `runs` work in a cloud session, which blocks GraphQL (optivem/claude-skills#753); REST has no body-edit
# time, but each run step comments on its run ticket (the heartbeat), so creation and comments are its writes.
last_write() {
  local c i
  i="$(ghs api "repos/$1/issues/$2" --jq '.created_at')" || return 1
  # Every page (optivem/claude-skills#719): a run with more than 100 comments has its newest write on a later page.
  c="$(ghs api --paginate "repos/$1/issues/$2/comments?per_page=100" --jq '.[] | .created_at, .updated_at')" || return 1
  printf '%s\n%s\n' "$i" "$c" | tr -d '\r' | grep -E '^[0-9]{4}-' | sort | tail -n1
}

# A run whose workers commit only in their lane clones writes nothing to its run ticket until its one push
# (optivem/claude-skills#1091). 0 when a lane clone of run $1 on this computer changed in the last $2 hours (now: $3).
lanes_active() {
  local o
  o="$(bash "$here/lane-clone.sh" active --run "$1" --since "$(($3 - $2 * 3600))")" || die "could not read the lane clones of the run $1"
  [ -n "$o" ]
}
# `<clone><TAB><commit>` per unpushed commit (or failed check) of run $1's lane clones.
lanes_unpushed() { bash "$here/lane-clone.sh" unpushed --run "$1" | tr -d '\r' || die "could not read the lane clones of the run $1"; }

# The newest comment of the run ticket that is not a heartbeat or a `Started` line, one line (optivem/claude-skills#850).
last_note() {
  local c
  c="$(ghs api --paginate "repos/$1/issues/$2/comments?per_page=100" --jq '.[] | (.body // "") | gsub("\r?\n"; " ")')" || return 1
  printf '%s\n' "$c" | tr -d '\r' | grep -vE '^(Heartbeat|Started) |^$' | tail -n1 || true
}

# 0 when the run ticket's newest note is an explicit pause: it starts with `Paused` or `Run paused` (the line a run writes
# when it stops for the night), or says the run is under / has set a push hold. Later words that merely mention a pause
# ("Resumed after the pause", "push hold released", "unpaused") do not count. Prints the note on stdout.
is_paused() {
  local n
  n="$(last_note "$1" "$2")" || return 2
  grep -qiE '^[[:space:]]*(run )?paused([[:space:]:,.;!-]|$)|(under|with) (a|the) push hold|push hold (is |was )?(set|held|in place|on)([^a-z]|$)' <<<"$n" || return 1
  printf '%s\n' "$n"
}

# Every ref named in the run ticket's comments (the follow-ups it filed are among them), one per line.
comment_refs() {
  local c
  c="$(ghs api --paginate "repos/$1/issues/$2/comments?per_page=100" --jq '.[] | (.body // "")')" || return 1
  printf '%s\n' "$c" | tr -d '\r' | grep -oE '[^/[:space:](]+/[^#[:space:])]+#[0-9]+' | sort -u || true
}

# The short SHA of the newest commit on the clone's upstream default branch (as last fetched) naming <ref>, or nothing.
# A WIP, `Bump to` or partial (`(partial, o/r#N)`) commit doesn't count.
shipped_sha() {
  local c="$1" ref="$2" n="${2#*#}" r pat up sha
  r="$(repo_of "$c" 2>/dev/null || true)"
  pat="${ref%%#*}#${n}([^0-9]|\$)"
  [ "${ref%%#*}" != "$r" ] || pat="$pat|(^|[^0-9A-Za-z/_.-])#${n}([^0-9]|\$)"
  for up in "$(git -C "$c" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || true)" origin/main origin/master; do
    [ -n "$up" ] && git -C "$c" rev-parse -q --verify "$up^{commit}" >/dev/null 2>&1 || continue
    sha="$(git -C "$c" log "$up" -E --grep="$pat" --format='%h %s' 2>/dev/null | tr -d '\r' | grep -viE '^[0-9a-f]+ (WIP|Bump to )' | grep -viE '\([^)]*partial[^)]*\)' | head -n1 | cut -d' ' -f1 || true)"
    if [ -n "$sha" ]; then echo "$sha"; return 0; fi
  done
}

# The clone of <owner/repo>: -C when it is that repo, else workspace.sh's path, else empty.
clone_of() {
  if [ "$(repo_of "$dir" 2>/dev/null || true)" = "$1" ]; then echo "$dir"; return; fi
  bash "$here/workspace.sh" "$dir" 2>/dev/null | tr -d '\r' | awk -v r="$1" '$1 == r { print $2; exit }' || true
}

# The refs of the `## Tickets` checklist of the run body on stdin.
# A ref is cut out of a checklist line with LC_ALL=C: Git Bash's `.` does not match a 4-byte character in a title, so
# the rest of it stayed on the ref (optivem/claude-skills#1078).
checklist() { LC_ALL=C sed -nE "s/^[[:space:]]*- \[[ xX]\] ([^/[:space:]]+\/[^#[:space:]]+#[0-9]+).*/\1/p" | tr -d '\r'; }

run_kind() { sed -n 's/^Run kind: //p' | head -n1 | tr -d '\r'; }

# Free the locks run $1 holds on the tickets $2.., and forget what they looked like (kept while an answer for a ticket is
# still to be written: it must be compared first). A lock of another run stays. 1 when one could not be freed.
release_locks() {
  local run="$1" ref rc out waits err=0
  shift
  [ $# -gt 0 ] || return 0
  waits="$(bash "$here/answers.sh" pending | cut -f2)" || { echo "optivem: could not read the answers still to write" >&2; return 1; }
  for ref in "$@"; do
    rc=0; out="$(bash "$ticket_lock_sh" release "$ref" --run "$run" 2>&1)" || rc=$?
    case "$rc" in
      0) [[ "$out" != released* ]] || echo "$out" ;;
      4) continue ;;
      *) echo "optivem: could not release the lock of $ref: $(tail -n1 <<<"$out")" >&2; err=1; continue ;;
    esac
    grep -qxF -- "$ref" <<<"$waits" || bash "$here/fingerprints.sh" forget "$ref" || err=1
  done
  return "$err"
}

# The release at a tick or close of a refine or triage run, whose body is $2; the tickets: $3.. (default: its checklist).
release_after() {
  local run="$1" body="$2" refs=()
  shift 2
  case "$(run_kind <<<"$body")" in refine|triage) ;; *) return 0 ;; esac
  if [ $# -gt 0 ]; then refs=("$@"); else mapfile -t refs < <(checklist <<<"$body"); fi
  release_locks "$run" ${refs[@]+"${refs[@]}"} >/dev/null \
    || die "$run: a ticket lock stays; free it with run-ticket.sh release $run"
}

ensure_label() {
  local have
  have="$(ghs api --paginate "repos/$1/labels?per_page=100" --jq '.[].name')" || die "could not list the labels of $1"
  # Label names are case-insensitive on GitHub: compare lowercased text (the case-insensitive and fixed-string grep flags together abort GNU grep 3.0, optivem/claude-skills#840).
  local rc=0
  grep -qxF run <<<"$(tr '[:upper:]' '[:lower:]' <<<"$have")" || rc=$?
  [ "$rc" -le 1 ] || die "grep failed (exit $rc) while looking for the run label in $1; on Windows update Git for Windows (winget upgrade --id Git.Git)"
  [ "$rc" -ne 0 ] || return 0
  ghs api -X POST "repos/$1/labels" -f name=run -f color=bfd4f2 \
    -f description="A skill run's ticket: lists the tickets it works; left out of triage, refine and the counts" \
    >/dev/null || die "could not create the run label in $1 (no write access?)"
}

case "$cmd" in
  open)
    [ $# -ge 1 ] || usage
    kind="$1"; shift
    case "$kind" in implement|refine|triage|unblock) ;; *) echo "optivem: '$kind' is not a run kind (implement, refine, triage or unblock)" >&2; exit 2 ;; esac
    repo="" session="${CLAUDE_CODE_SESSION_ID:-${CLAUDE_SESSION_ID:-}}" computer="" items=() covers=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --repo) [ $# -ge 2 ] || usage; repo="$2"; shift 2 ;;
        --session) [ $# -ge 2 ] || usage; session="$2"; shift 2 ;;
        --computer) [ $# -ge 2 ] || usage; computer="$2"; shift 2 ;;
        --covers) [ $# -ge 2 ] || usage; covers+="${covers:+, }$2"; shift 2 ;;
        --item) [ $# -ge 2 ] || usage; check_ref "${2%% *}"; items+=("$2"); shift 2 ;;
        *) usage ;;
      esac
    done
    [ -n "$repo" ] || repo="$(run_repo)"
    [ -n "$computer" ] || computer="${COMPUTERNAME:-$(hostname)}"
    [ -n "$session" ] || session="not known"
    ensure_label "$repo"
    body="Run kind: $kind"$'\n'"Session: $session"$'\n'"Computer: $computer"$'\n'"Started: $(date -u +%Y-%m-%dT%H:%M:%SZ)"$'\n'"${covers:+Repos: $covers$'\n'}"$'\n'"## Tickets"$'\n'
    for i in ${items[@]+"${items[@]}"}; do body+="- [ ] $i"$'\n'; done
    title="$(tr '[:lower:]' '[:upper:]' <<<"${kind:0:1}")${kind:1} run $(date -u +%Y-%m-%d)"
    check_public_text "$repo" "$dir" title "$title" body "$body" || exit 1
    n="$(ghs api "repos/$repo/issues" -f "title=$title" -f "labels[]=run" -f "body=$body" --jq .number)" \
      || die "could not open the run ticket in $repo"
    echo "$repo#$n"
    ;;
  add)
    [ $# -eq 2 ] || usage
    check_ref "$1"; check_ref "${2%% *}"
    repo="${1%%#*}" num="${1#*#}"
    body="$(ghs api "repos/$repo/issues/$num" --jq '.body // ""')" || die "could not read the run ticket $1"
    # At the end of the `## Tickets` checklist: the sections after it are replaced by later writes (optivem/claude-skills#966).
    new="$(ADD_ITEM="- [ ] $2" awk '
      { line[NR] = $0 }
      !head && /^## Tickets[[:space:]]*$/ { head = NR; last = NR; next }
      head && !closed { if (/^## /) closed = 1; else if (/[^[:space:]]/) last = NR }
      END { if (!head) exit 3; for (i = 1; i <= NR; i++) { print line[i]; if (i == last) print ENVIRON["ADD_ITEM"] } }' <<<"$(tr -d '\r' <<<"$body")")" \
      || die "the run ticket $1 has no \`## Tickets\` section to add to; put the heading back above its checklist"
    check_public_text "$repo" "$dir" item "- [ ] $2" || exit 1
    ghs api -X PATCH "repos/$repo/issues/$num" -f "body=$new" >/dev/null || die "could not update the run ticket $1"
    echo "added ${2%% *} to $1"
    ;;
  comment)
    [ $# -eq 2 ] || usage
    check_ref "$1"; check_ref "$2"
    # A refused ticket comment (checked in a subshell: an unreadable check exits) still leaves the heartbeat below, so
    # the run is never taken for dead because of it (optivem/claude-skills#973); the refusal is the exit code, at the end.
    rc=0; (check_public_text "${2%%#*}" "$dir" comment "In run $1") || rc=$?
    check_public_text "${1%%#*}" "$dir" comment "Started $2" || exit 1
    [ "$rc" -ne 0 ] || ghs api "repos/${2%%#*}/issues/${2#*#}/comments" -f "body=In run $1" >/dev/null || die "could not comment on $2"
    # The heartbeat (optivem/claude-skills#602): a live run writes on its run ticket at each ticket start, so a long single
    # ticket is never taken for a dead run.
    ghs api "repos/${1%%#*}/issues/${1#*#}/comments" -f "body=Started $2" >/dev/null || die "could not comment on the run ticket $1"
    [ "$rc" -eq 0 ] || { echo "optivem: no \`In run\` comment on $2 (refused, see above); the heartbeat is on $1" >&2; exit "$rc"; }
    echo "commented on $2"
    ;;
  heartbeat)
    [ $# -eq 1 ] || usage
    check_ref "$1"
    ghs api "repos/${1%%#*}/issues/${1#*#}/comments" -f "body=Heartbeat $(date -u +%Y-%m-%dT%H:%M:%SZ)" >/dev/null || die "could not comment on the run ticket $1"
    echo "heartbeat on $1"
    ;;
  tick)
    [ $# -eq 3 ] || usage
    check_ref "$1"; check_ref "$2"
    [ -n "$3" ] || usage
    repo="${1%%#*}" num="${1#*#}"
    body="$(ghs api "repos/$repo/issues/$num" --jq '.body // ""')" || die "could not read the run ticket $1"
    new="$(TICK_OUTCOME="$3" TICK_REF="$2" awk '
      BEGIN { ref = ENVIRON["TICK_REF"]; out = ENVIRON["TICK_OUTCOME"]; state = "none" }
      {
        line = $0
        if (state == "none" && line ~ /^[[:space:]]*- \[ \] /) {
          rest = line; sub(/^[[:space:]]*- \[ \] /, "", rest)
          if (substr(rest, 1, length(ref)) == ref && (length(rest) == length(ref) || substr(rest, length(ref) + 1, 1) == " ")) {
            sub(/- \[ \] /, "- [x] ", line); line = line " - " out; state = "ticked"
          }
        } else if (state == "none" && line ~ /^[[:space:]]*- \[[xX]\] /) {
          rest = line; sub(/^[[:space:]]*- \[[xX]\] /, "", rest)
          if (substr(rest, 1, length(ref)) == ref && (length(rest) == length(ref) || substr(rest, length(ref) + 1, 1) == " ")) state = "done"
        }
        print line
      }
      END { if (state != "ticked") print "optivem-state:" state > "/dev/stderr" }' <<<"$(tr -d '\r' <<<"$body")" 2>"$errf")" || die "could not edit the run ticket body"
    case "$(cat "$errf")" in
      *optivem-state:done*) die "$2 is already ticked in $1" ;;
      *optivem-state:none*) die "$2 is not on the checklist of $1 (run-ticket.sh add first)" ;;
    esac
    check_public_text "$repo" "$dir" outcome "$2 - $3" || exit 1
    ghs api -X PATCH "repos/$repo/issues/$num" -f "body=$new" >/dev/null || die "could not update the run ticket $1"
    echo "ticked $2 in $1"
    release_after "$1" "$body" "$2"
    ;;
  close)
    [ $# -eq 3 ] || usage
    check_ref "$1"
    [ -n "$3" ] || usage
    repo="${1%%#*}" num="${1#*#}"
    body="$(ghs api "repos/$repo/issues/$num" --jq '.body // ""')" || die "could not read the run ticket $1"
    case "$2" in
      --summary)
        check_public_text "$repo" "$dir" comment "Run finished: $3" || exit 1
        ghs api "repos/$repo/issues/$num/comments" -f "body=Run finished: $3" >/dev/null || die "could not comment on the run ticket $1"
        ghs api -X PATCH "repos/$repo/issues/$num" -f state=closed -f state_reason=completed >/dev/null \
          || die "could not close the run ticket $1"
        echo "closed $1"
        release_after "$1" "$body"
        ;;
      --failed)
        check_public_text "$repo" "$dir" comment "Run failed or cut off, left open: $3" || exit 1
        ghs api "repos/$repo/issues/$num/comments" -f "body=Run failed or cut off, left open: $3" >/dev/null \
          || die "could not comment on the run ticket $1"
        echo "left $1 open"
        release_after "$1" "$body"
        ;;
      *) usage ;;
    esac
    ;;
  lock)
    [ $# -ge 2 ] || usage
    run="$1"; shift
    for ref in "$@"; do check_ref "$ref"; done
    listed="" mine="${run%%-*}"
    if [[ "$run" =~ $ref_re ]]; then
      listed="$(ghs api "repos/${run%%#*}/issues/${run#*#}" --jq '.body // ""')" || die "could not read the run ticket $run"
      mine="$(run_kind <<<"$listed")"
      listed="$(checklist <<<"$listed")"
    fi
    case "$mine" in refine|triage) ;; *) mine=refine ;; esac
    me="$(ghs api user --jq .login | tr -d '\r')" || die "could not read the current account (gh api user)"
    err=0 lerr="$(mktemp)"; trap 'rm -f "$errf" "$lerr"' EXIT
    failed() { echo "failed $1 $(tr -d '\r' <<<"$2" | tail -n1)"; err=1; }
    # The ticket $1 failed ($2) with its lock taken: free it, so it is not held by a run that does not work it.
    undo() {
      local why="$2" out
      out="$(bash "$ticket_lock_sh" release "$1" --run "$run" 2>&1)" \
        || why="$(tail -n1 <<<"$why"); its lock stays ($(tail -n1 <<<"$out")): free it with run-ticket.sh release $run $1"
      failed "$1" "$why"
    }
    [ $# -le 1 ] || gh_pace
    for ref in "$@"; do
      if ! st="$(ghs api "repos/${ref%%#*}/issues/${ref#*#}" --jq .state 2>"$lerr" | tr -d '\r')"; then
        failed "$ref" "could not read it: $(cat "$lerr" "$errf" 2>/dev/null)"; continue
      fi
      [ "$st" = open ] || { echo "closed $ref"; continue; }
      rc=0; out="$(bash "$ticket_lock_sh" take "$ref" --run "$run" --login "$me" -C "$dir" 2>"$lerr")" || rc=$?
      if [ "$rc" -eq 4 ]; then
        out="$(bash "$ticket_lock_sh" read "$ref" 2>"$lerr")" || { failed "$ref" "$(cat "$lerr")"; continue; }
        read -r _ _ taken _ login computer holder <<<"$out"
        kind="${holder%%-*}" hint=""
        if [[ "$holder" =~ $ref_re ]]; then
          if body="$(ghs api "repos/${holder%%#*}/issues/${holder#*#}" --jq '.body // ""' 2>"$lerr")"; then kind="$(run_kind <<<"$body")"
          else kind="" hint=" (could not read that run: $(tail -n1 "$lerr"))"; fi
        fi
        case "$kind" in refine|triage) hint="; if that session is over (/clear, crash), take its locks over: /optivem:$mine --run $holder" ;; esac
        echo "held $ref by $holder ($login on $computer) since $taken$hint"; continue
      fi
      [ "$rc" -eq 0 ] || { failed "$ref" "$(cat "$lerr")"; continue; }
      if ! out="$(bash "$here/fingerprints.sh" note "$ref" 2>&1)"; then undo "$ref" "$out"; continue; fi
      if [[ "$run" =~ $ref_re ]] && ! grep -qxF -- "$ref" <<<"$listed"; then
        out="$(bash "${BASH_SOURCE[0]}" -C "$dir" add "$run" "$ref" 2>&1)" || { undo "$ref" "$out"; continue; }
      fi
      echo "locked $ref"
    done
    exit "$err"
    ;;
  release)
    [ $# -ge 1 ] || usage
    run="$1"; shift
    refs=("$@")
    if [ $# -eq 0 ]; then
      check_ref "$run"
      body="$(ghs api "repos/${run%%#*}/issues/${run#*#}" --jq '.body // ""')" || die "could not read the run ticket $run"
      mapfile -t refs < <(checklist <<<"$body")
    fi
    for ref in ${refs[@]+"${refs[@]}"}; do check_ref "$ref"; done
    release_locks "$run" ${refs[@]+"${refs[@]}"} || exit 1
    ;;
  takeover)
    [ $# -ge 1 ] || usage
    run="$1"; shift
    check_ref "$run"
    session="${CLAUDE_CODE_SESSION_ID:-${CLAUDE_SESSION_ID:-}}" computer=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --session) [ $# -ge 2 ] || usage; session="$2"; shift 2 ;;
        --computer) [ $# -ge 2 ] || usage; computer="$2"; shift 2 ;;
        *) usage ;;
      esac
    done
    [ -n "$computer" ] || computer="${COMPUTERNAME:-$(hostname)}"
    [ -n "$session" ] || session="not known"
    repo="${run%%#*}" num="${run#*#}"
    j="$(ghs api "repos/$repo/issues/$num" --jq '{state, body: (.body // "")}')" || die "could not read the run ticket $run"
    body="$(jqr .body <<<"$j" | tr -d '\r')"
    case "$(run_kind <<<"$body")" in refine|triage) ;; *) die "$run is not a refine or triage run: nothing to take over" ;; esac
    [ "$(jqr .state <<<"$j")" = open ] || { echo "optivem: the run $run is closed: nothing to take over, its locks are free" >&2; exit 4; }
    new="$(S="$session" C="$computer" awk '/^Session: / { next } /^Computer: / { next }
      { print } /^Run kind: / { print "Session: " ENVIRON["S"]; print "Computer: " ENVIRON["C"] }' <<<"$body")"
    text="Resumed: taken up by session $session on $computer ($(date -u +%Y-%m-%dT%H:%M:%SZ))"
    check_public_text "$repo" "$dir" body "$new" comment "$text" || exit 1
    ghs api -X PATCH "repos/$repo/issues/$num" -f "body=$new" >/dev/null || die "could not update the run ticket $run"
    ghs api "repos/$repo/issues/$num/comments" -f "body=$text" >/dev/null || die "could not comment on the run ticket $run"
    echo "taken over $run"
    LC_ALL=C sed -nE 's/^[[:space:]]*- \[ \] ([^/[:space:]]+\/[^#[:space:]]+#[0-9]+).*/ticket \1/p' <<<"$body"
    ;;
  waiting|resumed)
    [ $# -eq 1 ] || usage
    check_ref "$1"
    if [ "$cmd" = waiting ]; then
      kind="$(ghs api "repos/${1%%#*}/issues/${1#*#}" --jq '.body // ""')" || die "could not read the run ticket $1"
      kind="$(run_kind <<<"$kind")"
      text="Paused: waiting for the user's answers since $(date -u +%Y-%m-%dT%H:%M:%SZ). Its tickets stay locked: answer in that session; when it is over (/clear, crash), go on with /optivem:${kind:-refine} --run $1, or end it with /optivem:implement --abandon $1"
    else text="Resumed: the user answered ($(date -u +%Y-%m-%dT%H:%M:%SZ))"; fi
    check_public_text "${1%%#*}" "$dir" comment "$text" || exit 1
    ghs api "repos/${1%%#*}/issues/${1#*#}/comments" -f "body=$text" >/dev/null || die "could not comment on the run ticket $1"
    echo "$cmd $1"
    ;;
  others)
    self="" repos="" repo=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --self) [ $# -ge 2 ] || usage; self="$2"; shift 2 ;;
        --repos) [ $# -ge 2 ] || usage; repos="$2"; shift 2 ;;
        --repo) [ $# -ge 2 ] || usage; repo="$2"; shift 2 ;;
        *) usage ;;
      esac
    done
    [ -n "$repos" ] || usage
    [ -n "$repo" ] || repo="$(run_repo)"
    hours="$(bash "$here/config.sh" --get runStaleHours "$dir" | tr -d '\r')" || die "could not read the runStaleHours setting (config.sh failed)"
    [[ "$hours" =~ ^[1-9][0-9]*$ ]] || die "the runStaleHours setting '$hours' is not a whole number of hours, 1 or more (0 would take every run for dead)"
    now="${RUN_TICKET_NOW:-0}"; [ "$now" != 0 ] || now="$(date +%s)"
    raw="$(ghs api --paginate "repos/$repo/issues?state=open&labels=run&per_page=100" \
      --jq '.[] | select(.pull_request | not) | {number, body: (.body // "")}')" \
      || die "could not list the open run tickets of $repo"
    [ -n "$raw" ] || exit 0
    wanted="$(tr ',' '\n' <<<"$repos" | tr -d ' ' | grep . | tr '[:upper:]' '[:lower:]')"
    mapfile -t runs_json <<<"$(tr -d '\r' <<<"$raw")"
    for j in "${runs_json[@]}"; do
      [ -n "$j" ] || continue
      num="$(jqr .number <<<"$j")"; [ "$repo#$num" != "$self" ] || continue
      b="$(jqr .body <<<"$j")"
      kind="$(run_kind <<<"$b")"
      case "$kind" in refine|triage) ;; *) continue ;; esac
      its="$({ sed -n 's/^Repos: //p' <<<"$b" | tr ',' '\n' | tr -d ' '; checklist <<<"$b" | sed 's/#.*//'; } | tr '[:upper:]' '[:lower:]')"
      grep -qxFf <(echo "$wanted") <<<"$its" || continue
      last="$(last_write "$repo" "$num")" || die "could not read the last write of the run $repo#$num"
      t="$(date -d "$last" +%s 2>/dev/null || echo 0)"
      [ "$t" -gt 0 ] || die "could not read the last write of the run $repo#$num (got '$last')"
      st=live
      prc=0; is_paused "$repo" "$num" >/dev/null || prc=$?
      [ "$prc" -ne 2 ] || die "could not read the comments of the run $repo#$num"
      if [ "$prc" -eq 0 ]; then st=paused; elif [ $(( now - t )) -ge $(( hours * 3600 )) ]; then continue; fi
      started="$(sed -n 's/^Started: //p' <<<"$b" | head -n1)" computer="$(sed -n 's/^Computer: //p' <<<"$b" | head -n1)"
      echo "other $repo#$num $kind $st ${started:-unknown} ${computer:-unknown}"
    done
    ;;
  runs)
    json=0 repo="" hours=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --json) json=1; shift ;;
        --repo) [ $# -ge 2 ] || usage; repo="$2"; shift 2 ;;
        --stale-hours) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; hours="$2"; shift 2 ;;
        *) usage ;;
      esac
    done
    [ -n "$repo" ] || repo="$(run_repo)"
    if [ -z "$hours" ]; then
      hours="$(bash "$here/config.sh" --get runStaleHours "$dir" | tr -d '\r')" || die "could not read the runStaleHours setting (config.sh failed)"
      [[ "$hours" =~ ^[1-9][0-9]*$ ]] || die "the runStaleHours setting '$hours' is not a whole number of hours, 1 or more (0 would take every run for dead)"
    fi
    raw="$(ghs api --paginate "repos/$repo/issues?state=open&labels=run&per_page=100" \
      --jq '.[] | select(.pull_request | not) | {number, title, updated_at, body: (.body // "")}')" \
      || die "could not list the open run tickets of $repo"
    [ -n "$raw" ] || exit 0
    # The age is that of the run ticket's own latest write (last_write: creation or comment), never updated_at,
    # which a label, transfer or cross-reference bumps (optivem/claude-skills#686); the same rule as `dead`.
    withw=""
    while IFS= read -r j; do
      [ -n "$j" ] || continue
      lw="$(last_write "$repo" "$(jqr .number <<<"$j")")" || die "could not read the last write of the run $repo#$(jqr .number <<<"$j")"
      [[ "$lw" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2} ]] || lw="$(jqr .updated_at <<<"$j")"
      busy=false t="$(date -d "$lw" +%s 2>/dev/null || echo 0)" n_="${RUN_TICKET_NOW:-0}"
      [ "$n_" != 0 ] || n_="$(date +%s)"
      if [ "$t" -gt 0 ] && [ $(( (n_ - t) / 3600 )) -gt "$hours" ] && [ "$hours" -gt 0 ] && lanes_active "$repo#$(jqr .number <<<"$j")" "$hours" "$n_"; then busy=true; fi
      withw+="$(jq -c --arg w "$lw" --argjson busy "$busy" '. + {last_write: $w, busy: $busy}' <<<"$j")"$'\n'
    done <<<"$(tr -d '\r' <<<"$raw")"
    raw="$withw"
    out="$(jq -c -s --arg r "$repo" --argjson h "$hours" --argjson now "${RUN_TICKET_NOW:-0}" '
      def epoch: capture("^(?<y>[0-9]+)-(?<m>[0-9]+)-(?<d>[0-9]+)T(?<H>[0-9]+):(?<M>[0-9]+):(?<S>[0-9]+)") | map_values(tonumber)
        | (if .m <= 2 then .y - 1 else .y end) as $y | (if .m <= 2 then .m + 9 else .m - 3 end) as $mp
        | (($y / 400) | floor) as $era | ($y - $era * 400) as $yoe
        | ((((153 * $mp + 2) / 5) | floor) + .d - 1) as $doy
        | ($yoe * 365 + (($yoe / 4) | floor) - (($yoe / 100) | floor) + $doy) as $doe
        | ($era * 146097 + $doe - 719468) * 86400 + .H * 3600 + .M * 60 + .S;  # no strptime on every jq (Windows)
      def field($b; $k): ([$b | split("\n")[] | capture("^" + $k + ": (?<v>.*)$") | .v] | .[0]);
      # The progress report is progress.sh text in the body; a `|` in a title shifts the cells after it, counted from the end.
      def cells: split("|") | .[1:-1] | map(gsub("^\\s+|\\s+$"; ""));
      def report($b): reduce ($b | split("\n")[]) as $l ({h: null, out: []};
          if ($l | startswith("|")) | not then .h = null
          else ($l | cells) as $c
          | if ($c | index("Ticket")) != null and ($c | index("Status")) != null and ($c | index("Elapsed")) != null
            then .h = {n: ($c | length), t: ($c | index("Ticket")), s: ($c | index("Status")), e: ($c | index("Elapsed"))}
            elif .h == null or (($c[.h.t] // "") | test("^[^/ ]+/[^# ]+#[0-9]+$") | not) then .
            else .out += [{ref: $c[.h.t], status: ($c[.h.s + ($c | length) - .h.n] // ""), elapsed: ($c[.h.e + ($c | length) - .h.n] // "")}]
            end
          end) | .out;
      ($now | if . == 0 then (now | floor) else . end) as $t
      | .[] | (.body | gsub("\r"; "")) as $b
      | [$b | split("\n")[] | capture("^[[:space:]]*- \\[(?<m>[ xX])\\] (?<ref>[^/[:space:]]+/[^#[:space:]]+#[0-9]+)(?: (?<rest>.*))?$")
          | {ref, done: (.m != " "), rest: (.rest // "")}] as $i
      | (($t - (.last_write | epoch)) / 3600 | floor) as $age
      | {ref: "\($r)#\(.number)", title, kind: field($b; "Run kind"), session: field($b; "Session"), computer: field($b; "Computer"),
         started: field($b; "Started"), updated_at, last_write, age_hours: $age, stale: ($age > $h and (.busy | not)),
         ticked: ($i | map(select(.done)) | length), total: ($i | length), report: report($b),
         items: ($i | map({ref, done, title: (.rest | sub(" - [^-]*$"; "")),
                           outcome: (if .done and (.rest | test(" - ")) then (.rest | sub("^.* - "; "")) else null end)}))}' <<<"$raw" | tr -d '\r')" \
      || die "could not read the run tickets of $repo (jq failed)"
    if [ "$json" -eq 1 ]; then printf '%s\n' "$out"; else
      jq -r '"run\t\(.ref)\t\(.ticked)/\(.total)\t\(if .stale then "stale" else "ok" end)\t\(.kind // "?")\t\(.age_hours)h\t\(.title)",
        (.ref as $r | .items[] | "item\t\($r)\t\(if .done then "done" else "open" end)\t\(.ref)\t\(.title)\(if .outcome then " - " + .outcome else "" end)")' <<<"$out" | tr -d '\r'
    fi
    ;;
  alive)
    [ $# -ge 1 ] || usage
    run="$1"; shift; check_ref "$run"; hours=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --stale-hours) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; hours="$2"; shift 2 ;;
        *) usage ;;
      esac
    done
    if [ -z "$hours" ]; then
      hours="$(bash "$here/config.sh" --get runStaleHours "$dir" | tr -d '\r')" || die "could not read the runStaleHours setting (config.sh failed)"
      [[ "$hours" =~ ^[1-9][0-9]*$ ]] || die "the runStaleHours setting '$hours' is not a whole number of hours, 1 or more (0 would take every run for dead)"
    fi
    repo="${run%%#*}" num="${run#*#}"
    st="$(ghs api "repos/$repo/issues/$num" --jq .state | tr -d '\r')" || die "could not read the run ticket $run"
    if [ "$st" != open ]; then echo "closed $run"; exit 0; fi
    last="$(last_write "$repo" "$num")" || die "could not read the last write of the run $run"
    t="$(date -d "$last" +%s 2>/dev/null || echo 0)"
    [ "$t" -gt 0 ] || die "could not read the last write of the run $run (got '$last')"
    now="${RUN_TICKET_NOW:-0}"; [ "$now" != 0 ] || now="$(date +%s)"
    if [ $(( now - t )) -ge $(( hours * 3600 )) ] && ! { [ "$hours" -gt 0 ] && lanes_active "$run" "$hours" "$now"; }; then
      # A run that ended with a pause comment or a push hold is held, never dead (optivem/claude-skills#850).
      prc=0; is_paused "$repo" "$num" >/dev/null || prc=$?
      [ "$prc" -ne 2 ] || die "could not read the comments of the run $run"
      # Unpushed commits in its lane clones hold it as a pause does (optivem/claude-skills#1091).
      [ "$prc" -eq 0 ] || { held="$(lanes_unpushed "$run")" || exit 1; [ -z "$held" ] || prc=0; }
      if [ "$prc" -eq 0 ]; then echo "paused $run $last"; else echo "dead $run $last"; fi
    else echo "live $run $last"; fi
    ;;
  orphans)
    repo="" session="${CLAUDE_CODE_SESSION_ID:-${CLAUDE_SESSION_ID:-}}" computer="" hook=0 lineage=0
    while [ $# -gt 0 ]; do
      case "$1" in
        --lineage) lineage=1; shift ;;
        --repo) [ $# -ge 2 ] || usage; repo="$2"; shift 2 ;;
        --session) [ $# -ge 2 ] || usage; session="$2"; shift 2 ;;
        --computer) [ $# -ge 2 ] || usage; computer="$2"; shift 2 ;;
        --hook) hook=1; shift ;;
        *) usage ;;
      esac
    done
    if [ "$hook" -eq 1 ]; then
      export OPTIVEM_GH_WAIT=0   # a hook: a limited call fails at once and is said, never waited out (#1106)
      # Indeterminate is never "no orphan": say the check could not be made (optivem/claude-skills#719).
      cant() { local m="optivem: could not check for orphaned implement runs: $1"
        if command -v jq >/dev/null 2>&1; then jq -cn --arg m "$m" '{systemMessage: $m}'
        else printf '{"systemMessage": "%s"}\n' "$(tr -d '"\\' <<<"$m")"; fi; exit 0; }
      command -v jq >/dev/null 2>&1 || cant "jq is not installed"
      input="$(cat 2>/dev/null || true)"
      sid="$(jq -r '.session_id // empty' <<<"$input" 2>/dev/null | tr -d '\r')" || sid=""
      src="$(jq -r '.source // empty' <<<"$input" 2>/dev/null | tr -d '\r')" || src=""
      cwd="$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null | tr -d '\r')" || cwd=""
      event="$(jq -r '.hook_event_name // empty' <<<"$input" 2>/dev/null | tr -d '\r')" || event=""
      [ -n "$sid" ] || sid="$session"
      [ -n "$cwd" ] && [ -d "$cwd" ] || cwd="$dir"
      # The session ids of this Claude process (optivem/claude-skills#1060), noted before any read that can fail.
      chain=""
      if [[ "${CLAUDE_PID:-}" =~ ^[0-9]+$ ]]; then
        chain="$HOME/.claude/optivem-lineage/$CLAUDE_PID"
        if [ "$event" = SessionEnd ]; then
          [ "$(jq -r '.reason // empty' <<<"$input" 2>/dev/null | tr -d '\r')" = clear ] || exit 0
        fi
        if [ -n "$sid" ]; then
          mkdir -p "${chain%/*}" || cant "could not create ${chain%/*}"
          if [ "$src" = startup ]; then echo "$sid" >"$chain" || cant "could not write $chain"
          else echo "$sid" >>"$chain" || cant "could not write $chain"; fi
        fi
      fi
      [ "$event" != SessionEnd ] || exit 0
      [ "$src" != compact ] || exit 0
      args=(-C "$cwd" orphans --session "${sid:-none}")
      if [ "$src" = clear ]; then
        [ -n "$chain" ] || cant "CLAUDE_PID is not set, so the run this session led before the /clear cannot be told; see /optivem:progress"
        args+=(--lineage)
      fi
      [ -z "$repo" ] || args+=(--repo "$repo")
      [ -z "$computer" ] || args+=(--computer "$computer")
      to=(); command -v timeout >/dev/null 2>&1 && to=(timeout "${RUN_TICKET_HOOK_TIMEOUT:-15}")
      errh="$(mktemp)"; hrc=0
      found="$("${to[@]}" bash "${BASH_SOURCE[0]}" "${args[@]}" </dev/null 2>"$errh")" || hrc=$?
      found="$(tr -d '\r' <<<"$found")"; why="$(tr -d '\r' <"$errh" | grep . | tail -n1 || true)"
      limited="$(tr -d '\r' <"$errh" | grep -i -m1 'rate limit' || true)"; why="${limited:-$why}"; rm -f "$errh"
      case "$hrc" in
        0) ;;
        3) exit 0 ;;  # run tickets are off (homeRepo: none): nothing to check
        124|137) cant "the check timed out" ;;
        *) cant "${why:-the check failed (exit $hrc)}" ;;
      esac
      [ -n "$found" ] || exit 0
      msg="" quiet="" n=0
      while read -r _ r k s w st; do
        [ -n "$r" ] || continue
        if [ "$src" != clear ]; then
          quiet+="${quiet:+, }$r"; n=$((n + 1))
        elif grep -qxF -- "$s" "$chain"; then
          msg+="${msg:+$'\n'}optivem: this session led the open $k run $r before the /clear: \`/optivem:implement --finish $r --lineage\` finishes it, \`--abandon $r --lineage\` drops it."
        fi
      done <<<"$found"
      [ "$n" -eq 0 ] || msg="optivem: quiet runs of this computer ($n): $quiet; see /optivem:progress."
      [ -n "$msg" ] || exit 0
      jq -cn --arg m "$msg" '{systemMessage: $m, hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $m}}'
      exit 0
    fi
    [ -n "$repo" ] || repo="$(run_repo)"
    [ -n "$computer" ] || computer="${COMPUTERNAME:-$(hostname)}"
    hours="$(bash "$here/config.sh" --get runStaleHours "$dir" | tr -d '\r')" || die "could not read the runStaleHours setting (config.sh failed)"
    [[ "$hours" =~ ^[1-9][0-9]*$ ]] || die "the runStaleHours setting '$hours' is not a whole number of hours, 1 or more (0 would take every run for dead)"
    now="${RUN_TICKET_NOW:-0}"; [ "$now" != 0 ] || now="$(date +%s)"
    raw="$(ghs api --paginate "repos/$repo/issues?state=open&labels=run&per_page=100" \
      --jq '.[] | select(.pull_request | not) | {number, body: (.body // "")}')" \
      || die "could not list the open run tickets of $repo"
    [ -n "$raw" ] || exit 0
    lc() { tr '[:upper:]' '[:lower:]' <<<"$1"; }
    mapfile -t runs_json <<<"$(tr -d '\r' <<<"$raw")"
    for j in "${runs_json[@]}"; do
      [ -n "$j" ] || continue
      b="$(jqr .body <<<"$j")"
      rc_="$(sed -n 's/^Computer: //p' <<<"$b" | head -n1)"
      rs="$(sed -n 's/^Session: //p' <<<"$b" | head -n1)"
      rk="$(sed -n 's/^Run kind: //p' <<<"$b" | head -n1)"
      [ "$(lc "$rc_")" = "$(lc "$computer")" ] || continue
      [ -z "$session" ] || [ "$rs" != "$session" ] || continue
      num="$(jqr .number <<<"$j")"
      last="$(last_write "$repo" "$num")" || die "could not read the last write of the run $repo#$num"
      t="$(date -d "$last" +%s 2>/dev/null || echo 0)"
      [ "$t" -gt 0 ] || die "could not read the last write of the run $repo#$num (got '$last')"
      if [ $(( now - t )) -ge $(( hours * 3600 )) ] && ! lanes_active "$repo#$num" "$hours" "$now"; then st=stale; else st=live; fi
      # A live run is another session's unless this session was cleared from it (its lineage).
      [ "$st" = stale ] || [ "$lineage" -eq 1 ] || continue
      echo "orphan $repo#$num ${rk:-run} ${rs// /_} $last $st"
    done
    ;;
  dead)
    apply=0 repo="" hours="" only="" finish=0 lineage=0 abandon=0
    while [ $# -gt 0 ]; do
      case "$1" in
        --apply) apply=1; shift ;;
        --finish) finish=1; shift ;;
        --abandon) finish=1; abandon=1; shift ;;
        --lineage) lineage=1; shift ;;
        --run) [ $# -ge 2 ] || usage; check_ref "$2"; only="$2"; shift 2 ;;
        --repo) [ $# -ge 2 ] || usage; repo="$2"; shift 2 ;;
        --stale-hours) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; hours="$2"; shift 2 ;;
        *) usage ;;
      esac
    done
    flag=--finish; [ "$abandon" -eq 0 ] || flag=--abandon
    [ "$finish" -eq 0 ] || [ -n "$only" ] || { echo "optivem: dead $flag needs --run <owner/repo#N>" >&2; exit 2; }
    [ -n "$repo" ] || repo="$(run_repo)"
    if [ -z "$hours" ]; then
      hours="$(bash "$here/config.sh" --get runStaleHours "$dir" | tr -d '\r')" || die "could not read the runStaleHours setting (config.sh failed)"
      [[ "$hours" =~ ^[1-9][0-9]*$ ]] || die "the runStaleHours setting '$hours' is not a whole number of hours, 1 or more (0 would take every run for dead)"
    fi
    raw="$(ghs api --paginate "repos/$repo/issues?state=open&labels=run&per_page=100" \
      --jq '.[] | select(.pull_request | not) | {number, body: (.body // "")}')" \
      || die "could not list the open run tickets of $repo"
    [ -n "$raw" ] || exit 0
    now="${RUN_TICKET_NOW:-0}"; [ "$now" != 0 ] || now="$(date +%s)"
    # --finish (optivem/claude-skills#719): this session's own cleared run ends at once; any other only when quiet.
    if [ "$finish" -eq 1 ] && [ "$lineage" -eq 1 ]; then hours=0; fi
    me="" err=0
    mapfile -t runs_json <<<"$(tr -d '\r' <<<"$raw")"
    for j in "${runs_json[@]}"; do
      [ -n "$j" ] || continue
      num="$(jqr .number <<<"$j")"; run="$repo#$num"
      [ -z "$only" ] || [ "$run" = "$only" ] || continue
      last="$(last_write "$repo" "$num")" || die "could not read the last write of the run $run"
      t="$(date -d "$last" +%s 2>/dev/null || echo 0)"
      [ "$t" -gt 0 ] || die "could not read the last write of the run $run (got '$last')"
      why_live=""
      if [ $(( now - t )) -lt $(( hours * 3600 )) ]; then why_live="wrote at $last"
      elif [ "$hours" -gt 0 ] && lanes_active "$run" "$hours" "$now"; then why_live="changed a lane clone"; fi
      if [ -n "$why_live" ]; then
        if [ "$finish" -eq 1 ]; then
          echo "live $run $last" >&2
          echo "optivem: $run $why_live, less than $hours hours ago: it looks led by a live session; ${flag#--} only a run this session led before a /clear (--lineage), or wait until it is quiet" >&2
          exit 4
        fi
        continue
      fi
      # A run that ended with a pause comment or a push hold holds work only in its clone (optivem/claude-skills#850): the
      # staleness alone never takes it for dead. --finish and --abandon are the user's explicit end of it.
      if [ "$finish" -eq 0 ]; then
        prc=0; note_="$(is_paused "$repo" "$num")" || prc=$?
        [ "$prc" -ne 2 ] || die "could not read the comments of the run $run"
        if [ "$prc" -eq 0 ]; then
          cmp_="$(jqr .body <<<"$j" | sed -n 's/^Computer: //p' | head -n1)"
          if [[ "$note_" == *"waiting for the user"* ]]; then
            echo "paused $run $last - it waits for the user's answers (computer ${cmp_:-not known}), so its tickets stay locked: answer it there, or, that session being over, /optivem:$(jqr .body <<<"$j" | run_kind) --run $run, or /optivem:implement --abandon $run"
            continue
          fi
          echo "paused $run $last - its last comment says it is paused (computer ${cmp_:-not known}); its work may exist only in its clone, so its tickets stay held: resume it there, or /optivem:implement --abandon $run"
          continue
        fi
      fi
      echo "dead $run $last"
      done_list="" left_list="" bad=0 ret_refs=() link_list=""
      # Unpushed commits in its lane clones (optivem/claude-skills#1091): returning its tickets would let a second run
      # start the same work, so only --abandon, the user's explicit end of it, goes on.
      held="$(lanes_unpushed "$run")" || exit 1
      unpushed_shas=""
      if [ -n "$held" ]; then
        while IFS=$'\t' read -r lane_ line_; do echo "unpushed $run $lane_ $line_"; done <<<"$held"
        if [ "$abandon" -eq 0 ]; then
          echo "held $run - its lane clones hold work that is not pushed, so its tickets stay held and it stays open: pick and push it, or /optivem:implement --abandon $run"
          continue
        fi
        unpushed_shas="$(awk -F '\t' '$2 !~ /^check failed/ { split($2, a, " "); printf "%s%s", (n++ ? ", " : ""), a[1] }' <<<"$held")"
      fi
      mapfile -t open_refs < <(jqr .body <<<"$j" | LC_ALL=C sed -nE 's/^[[:space:]]*- \[ \] ([^/[:space:]]+\/[^#[:space:]]+#[0-9]+).*/\1/p')
      for ref in ${open_refs[@]+"${open_refs[@]}"}; do
        [ -n "$ref" ] || continue
        ir="${ref%%#*}" in="${ref#*#}"
        if ! issue="$(ghs api "repos/$ir/issues/$in" --jq '{state, body: (.body // ""), assignees: [.assignees[]?.login], labels: [.labels[]?.name]}')"; then
          echo "failed $ref could not read it"; err=1; bad=1; continue
        fi
        if [ "$(jqr .state <<<"$issue")" != open ]; then
          echo "left $run $ref - closed"; left_list+="${left_list:+, }$ref (closed)"; continue
        fi
        if ! st="$(bash "$gho_sh" tickets -C "$dir" status "$ref" 2>/dev/null | tr -d '\r')"; then
          echo "failed $ref could not read its status"; err=1; bad=1; continue
        fi
        if [ "$st" != "In progress" ]; then
          echo "left $run $ref - status ${st:-none}, not in progress"; left_list+="${left_list:+, }$ref (${st:-no status})"; continue
        fi
        c="$(clone_of "$ir")" sha=""
        if [ -z "$c" ] && [ "$abandon" -eq 0 ]; then
          echo "left $run $ref - in progress, but no clone of $ir to check for a shipped commit"
          left_list+="${left_list:+, }$ref (no clone to check)"; continue
        fi
        [ -z "$c" ] || sha="$(shipped_sha "$c" "$ref")"
        if [ -n "$sha" ] && [ "$abandon" -eq 0 ]; then
          echo "shipped $run $ref $sha"; left_list+="${left_list:+, }$ref (shipped in $sha, for implement to verify)"; continue
        fi
        if grep -qiE '^[[:space:]]*(#+[[:space:]]*|\*\*)Done when' <<<"$(jqr .body <<<"$issue")"; then to=ready; else to=backlog; fi
        # implement skips a stuck ticket, so in ready it would be skipped on every run (optivem/claude-skills#1095).
        # A human or decision ticket waits for a person, so it is never Ready either (optivem/claude-skills#1103).
        if jq -e 'any(.labels[]; ascii_downcase | IN("stuck", "human", "decision"))' <<<"$issue" >/dev/null; then to=backlog; fi
        # Nor is a ticket that stays assigned to another person.
        if jq -e '.assignees | length > 0' <<<"$issue" >/dev/null; then
          [ -n "$me" ] || me="$(ghs api user --jq .login | tr -d '\r')" || die "could not read the current account (gh api user)"
          if jq -e --arg me "$me" 'any(.assignees[]; ascii_downcase != ($me | ascii_downcase))' <<<"$issue" >/dev/null; then to=backlog; fi
        fi
        echo "return $run $ref $to${sha:+ $sha}"
        [ "$apply" -eq 1 ] || continue
        if [ "$abandon" -eq 1 ]; then cm="Run $run was abandoned; returned to $to"
          [ -z "$sha" ] || cm+=" (its commit $sha stays on the default branch: check it before working this again)"
        else cm="Run $run ended without finishing; returned to $to"; fi
        # Checked before the ticket is touched, in a subshell: an unreadable check must not end the loop (#973).
        (check_public_text "$ir" "$dir" comment "$cm") \
          || { echo "failed $ref its comment was refused"; err=1; bad=1; continue; }
        [ -n "$me" ] || me="$(ghs api user --jq .login | tr -d '\r')" || die "could not read the current account (gh api user)"
        if jq -e --arg me "$me" '.assignees | index($me)' <<<"$issue" >/dev/null; then
          ghs api -X DELETE "repos/$ir/issues/$in/assignees" -f "assignees[]=$me" >/dev/null \
            || { echo "failed $ref could not unassign $me"; err=1; bad=1; continue; }
        fi
        if ! out="$(bash "$gho_sh" tickets -C "$dir" move "$ref" "$to" 2>&1)"; then
          echo "failed $ref $(tr -d '\r' <<<"$out" | tail -n1)"; err=1; bad=1; continue
        fi
        ghs api "repos/$ir/issues/$in/comments" -f "body=$cm" >/dev/null \
          || { echo "failed $ref could not comment"; err=1; bad=1; continue; }
        echo "returned $ref $to"; ret_refs+=("$ref"); done_list+="${done_list:+, }$ref ($to${sha:+, commit $sha})"
      done
      [ "$apply" -eq 1 ] && [ "$bad" -eq 0 ] || continue
      # Follow-ups the run filed against tickets it did not ship (optivem/claude-skills#849): a ticket named in the run's
      # comments or checklist whose body names a returned ticket is blocked by it, so no later run takes it first.
      if [ ${#ret_refs[@]} -gt 0 ]; then
        crefs="$(comment_refs "$repo" "$num")" || die "could not read the comments of the run $run to find its follow-ups"
        mapfile -t cand < <({ printf '%s\n' "$crefs"; jqr .body <<<"$j" | tr -d '\r' | grep -oE '[^/[:space:]]+/[^#[:space:]]+#[0-9]+' || true; } | sort -u)
        for f in ${cand[@]+"${cand[@]}"}; do
          [ -n "$f" ] && [ "$f" != "$run" ] || continue   # a waiting note names its own run
          printf '%s\n' "${ret_refs[@]}" | grep -qxF -- "$f" && continue
          fr="${f%%#*}" fn="${f#*#}"
          if ! fj="$(ghs api "repos/$fr/issues/$fn" --jq '{state, body: (.body // "")}' 2>&1)"; then
            echo "attention $f could not be read to look for a link to a returned ticket: $(tr -d '\r' <<<"$fj" | tail -n1)"
            link_list+="${link_list:+, }$f (needs your attention: could not be read)"; err=1; continue
          fi
          [ "$(jqr .state <<<"$fj")" = open ] || continue
          fb="$(jqr .body <<<"$fj" | tr -d '\r')"
          for r in "${ret_refs[@]}"; do
            rr="${r%%#*}" rn="${r#*#}"
            if grep -qE "$rr#$rn([^0-9]|\$)" <<<"$fb" || { [ "$rr" = "$fr" ] && grep -qE "(^|[^0-9A-Za-z/_.-])#$rn([^0-9]|\$)" <<<"$fb"; }; then
              if lo="$(bash "$gho_sh" tickets -C "$dir" link "$f" --blocked-by "$r" 2>&1)"; then
                echo "linked $f blocked-by $r"; link_list+="${link_list:+, }$f (blocked by $r)"
              else
                why="$(tr -d '\r' <<<"$lo" | tail -n1)"
                echo "attention $f names $r, which was returned: could not link it as blocked by $r (${why:-no output}); link it by hand"
                link_list+="${link_list:+, }$f (needs your attention: not linked to $r: ${why:-no output})"; err=1
              fi
            fi
          done
        done
      fi
      if [ "$abandon" -eq 1 ]; then note="Run abandoned (last write $last), closed as not completed. Returned: ${done_list:-none}. Left: ${left_list:-none}."
      else note="Run cut off: no write since $last (more than $hours hours), closed as not completed. Returned: ${done_list:-none}. Left: ${left_list:-none}."; fi
      [ -z "$link_list" ] || note+=" Follow-ups linked: $link_list."
      [ -z "$unpushed_shas" ] || note+=" Unpushed commits left in lane clones: $unpushed_shas."
      check_public_text "$repo" "$dir" comment "$note" || { echo "failed $run its closing comment names a private repo"; err=1; continue; }
      ghs api "repos/$repo/issues/$num/comments" -f "body=$note" >/dev/null || { echo "failed $run could not comment"; err=1; continue; }
      ghs api -X PATCH "repos/$repo/issues/$num" -f state=closed -f state_reason=not_planned >/dev/null \
        || { echo "failed $run could not close"; err=1; continue; }
      echo "closed $run"
      # A closed run's lock already holds nothing; this removes it (optivem/claude-skills#1032).
      b="$(jqr .body <<<"$j")"
      case "$(run_kind <<<"$b")" in
        refine|triage) mapfile -t all_refs < <(checklist <<<"$b")
          release_locks "$run" ${all_refs[@]+"${all_refs[@]}"} >/dev/null || err=1 ;;
      esac
    done
    exit "$err"
    ;;
  *) usage ;;
esac
