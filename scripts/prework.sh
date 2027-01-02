#!/usr/bin/env bash
# The deterministic part of implement's pre-work checks, in one call per run (optivem/claude-skills#345): read-only, REST only.
#
# Usage: prework.sh [-C <clone dir>] <ref>...
#        prework.sh --blockers [-C <clone dir>] <ref>...
#        prework.sh --start <result file> [--no-lists] [--run-log <log>] [<clone dir>...]
#        prework.sh --wait <result file> <clone dir>
#   <ref>        owner/repo#N, an issue URL, or #N / N (the repo of -C, default: the current directory)
#   -C <dir>     the clone of the current repo; other repos' clones come from workspace.sh (not-before needs one)
#   --blockers   only what triage's blocker checks need (optivem/claude-skills#893): one line per ticket, in the order given,
#                {"ref","stale_blockers","unclear_blockers","prose_wait"} (as below; {"ref","error"} when unreadable), from the
#                ticket and its blocked-by links alone, at most 4 tickets read at once
#   --start      implement's start-up (optivem/claude-skills#581), the one mode that writes (it pulls): for every clone at once,
#                its sync (`gh-optivem.sh sync <clone>`: the syncCommand setting, or gh optivem sync) and its ready queue
#                (`gh-optivem.sh tickets -C <clone> list ready --json`), and one pipeline-Bug list for every clone and every scope.json
#                repo (`pipeline-bugs.sh --scope-default --red -C <clone>...`: the open pipeline Bugs and the untracked red
#                pipelines, #784, the same list as /optivem:fix-pipelines, #826; its line has "clone":"*"), all in
#                parallel; that list saves each repo's pipeline runs to <result file>.runs/ (--save-runs) for the setup gate
#                (`setup-gate.sh --runs-dir`), so one start-up reads them once (optivem/claude-skills#903); --no-lists: the syncs only (a run with refs). Each finished step appends one line
#                {"clone","step":"sync"|"pipelines"|"board","rc":N,"out":"<its output>"} to the result file (its first
#                line {"step":"start","lists":bool}), and {"step":"end"} last. A sync conflict is aborted here (the session resolves it), that clone's
#                rc not 0. Exit 0 every sync passed, 1 one failed (the other clones go on). Run it in the background.
#                No clone dir: the repos `scope.sh` gives in the current directory (its own scope.json's repos with a
#                clone, else the current repo; optivem/claude-skills#862), so one call covers a scope.json run.
#                --run-log <log> (optivem/claude-skills#883): each finished step also writes its own `start` and `end` rows to
#                the run log, through run-log.sh, with the step's real times: `pull` (a clone's sync), `board` and
#                `pipelines`; with 2+ clones `pull (<folder>)` and `board (<folder>)`. The caller logs none of them.
#                A log already there belongs to an earlier run of the session: it is renamed to <log>.<epoch>, so the new
#                run's token budget starts at zero (optivem/claude-skills#1101).
#                Clone dirs given, one of them with a repos file (scope.json) listing repos that were not passed: one
#                `warn scope: <clone>'s scope.json lists N repos, M given` line (printed, and in the result file as that
#                clone's {"step":"scope"} line); the list is never widened.
#                `version.sh --check` runs before anything else: on a stale plugin copy an interactive run prints its
#                warning line and goes on (optivem/claude-skills#916); a script-started one (OPTIVEM_RUN=script) stops
#                first (optivem/claude-skills#707): on exit 3 the line is printed and written to the result file as {"step":"stale","rc":3,"out"}
#                then {"step":"end"}; nothing is synced and it exits 3 (a --wait then exits 1).
#   --wait       block until that clone's steps (the "*" pipelines line counts for every clone) are in the result file
#                (or the end line), print its lines; exit 0 its
#                sync passed (its lane can start while the other clones are still syncing), 1 it failed or is missing
# Prints one JSON line per ticket:
#   {"ref","title","state","status":"<native status>"|null,"assignees":[...],"labels":[...],"type":"" when none (the native issue type),
#    "kind":"<type>"|"Feature"|"Bug"|"" and "kind_from":"type"|"label"|"none" (the native type; with none, an `enhancement`
#    label counts as Feature and a `bug` label as Bug, optivem/claude-skills#635),"outside":bool (author not OWNER/MEMBER/COLLABORATOR),
#    "pipeline_bug":bool (filed by the pipeline-bug caller: github-actions[bot] and the `<!-- pipeline-bug state=` marker;
#    trusted, so outside false, and refined true, optivem/claude-skills#596),
#    "blockers":["owner/repo#M",...] (open blocked-by links),
#    "blocker_kinds":[{"ref","kind"}] and "blocked_kind" (optivem/claude-skills#812): each open link's kind and the ticket's,
#    from the shared rule (blocker-kind.sh: needs-you, needs-refining, parked, queue-wait, live-check; the ticket's also
#    none); needs-you, needs-refining and parked block, a live check never does,
#    "not_before":{"version":null|"x.y.z","repo":null|"owner/repo" (a `Not before: <owner/repo> <version>` line: that repo's
#    release, optivem/claude-skills#595),"verdict":"none"|"released"|"waiting"|"unknown"},
#    "bare":bool (optivem/claude-skills#891: the body is empty or only images: markdown or HTML images, image and
#    user-attachment links, HTML comments; refine asks the user what is wrong before it reads any code),
#    "done_when":bool (a `## Done when` heading or a bold `**Done when**` line whose section has a non-blank line, or text
#    on the bold line itself, optivem/claude-skills#633), "done_when_in_decisions":bool (no such section, but a
#    `- Done when: ...` line under `## Decisions`: not where implement looks; refine moves it into a `## Done when` section),
#    "open_questions":N (unticked `- [ ]` under `## Open questions` or a bold `**Open questions**` line, up to the next
#    heading, code blocks left out, that no `## Decisions` line answers: a decision line starting with the question's text up to its first `?`
#    or `:`; a `- (draft) ...` line answers nothing), "decisions":bool (a `## Decisions` heading or bold `**Decisions**`
#    line), "refined":bool (done_when and open_questions 0, and neither design nor mockup "draft")
#    "unticked_elsewhere":[{"heading","line"}] (optivem/claude-skills#1072: unticked `- [ ]` outside `Steps`, `Done when`
#    and `Open questions`, code blocks left out; "heading" is "" above the first one; [] for an outside account's ticket),
#    "design":null|"unmarked"|"draft"|"approved"|"cleared" (optivem/claude-skills#909: the status of the `## Design` section
#    (code blocks left out), from its first non-blank line: exactly `Design status: approved (YYYY-MM-DD)` or `... cleared
#    (YYYY-MM-DD)`; any other `Design status` line is "draft", a section without one "unmarked", no section null)
#    "mockup":null|"unmarked"|"draft"|"approved"|"cleared" (optivem/claude-skills#1009: the same rule on the `## Mockup`
#    section's `Mockup status` line; "draft": the ticket changes a screen and has no accepted mockup, skills/issues/kickoff/mockups.md)
#    "leftover_stuck":null|"<command>" (optivem/claude-skills#1007: a Ready ticket, refined, with no open question and not
#    `restuck`, that still carries `stuck`: the label was left over; the command removes it)
#    "prose_wait":null|"<line>" (no `Not before:` line, and the line does not mention the `Not before` mechanism itself
#    (optivem/claude-skills#609), but a line that waits on a release in prose, e.g. "waits on the
#    1.1.10 release": write it as a `Not before:` line or a blocked-by link, optivem/claude-skills#538)
#    "restuck":bool (the latest own-people comment is a "Stuck"/"Not refined" comment (or an older run's "Deferred"/"Parked") newer than
#    the last body edit: the ticket came back to ready unchanged, so mark it `stuck` again without reading it; false when unstuck),
#    "unstuck":bool (an `unlabeled stuck` (or an older run's `deferred`/`parked`) event is newer than the latest own-people stuck comment:
#    refine or the user cleared it, optivem/claude-skills#624), "removed_labels":[...] (labels whose latest event is
#    `unlabeled` and that it lacks now: a label someone removed, never added back; a `deferred` or `parked` removal made by
#    the plugin's deferred-to-stuck migration (a `Relabelled deferred ...` comment by the same account within 10 minutes
#    of it) is not the user's and is left out, optivem/claude-skills#634)
#    "shipped":null|["<sha>",...] (optivem/claude-skills#637: the short SHAs, newest first, at most 10, of the commits on the
#    upstream default branch of the ticket's clone, as last fetched (origin/HEAD, origin/main, origin/master), that name the
#    full ref `owner/repo#N` (never a bare #N or another repo's #N, optivem/claude-skills#756);
#    a WIP, `Bump to` or partial commit doesn't count; [] none; null: no clone of its repo to check)
#    "shipped_uncertain":null|["<sha>",...] (optivem/claude-skills#854: the `shipped` commits whose subject says park, defer,
#    comment out, disable, temporary or until: they name the ticket but may not be its fix; pre-work reads their diff before
#    taking the shipped path; null with no clone)
#    "other_repos":[...], "archived_repos":[...] (optivem/claude-skills#855: the repos other than the ticket's own that its `Touches:`
#    line or body names as `owner/repo#N` or a github.com URL, at most 10, and which of them are archived: work outside the
#    ticket's repo, so an unattended run treats it per prework.md)
#    "duplicate_of":null|"owner/repo#M" (optivem/claude-skills#877: another ticket in the same call with the same `Touches:` line
#    and a Done-when line in common: probably the same work; work it in its twin's lane and close both on one commit;
#    never between sub-issues of the same parent, which share one template on purpose, optivem/claude-skills#921)
#    "stale_claim":null|"<run ref>" (optivem/claude-skills#703: an assigned ticket whose newest own-people `In run <ref>`
#    claim comment names a run that `run-ticket.sh alive` reports closed or dead: nothing holds it, so unassign it and work
#    it like any ready ticket; null when unassigned, no claim comment, or the run is live; an assignment with no run claim
#    is the user's: see own_free)
#    "own_free":true, only when assigned to the current account alone with no live claim (claim-rule.sh,
#    optivem/claude-skills#1055; never In progress or In review): the assignment holds nothing, work it
#    "ignored":null|"<label>" (optivem/claude-skills#846: the first of its labels in the repo's `ignoreLabels` setting: not the team's work, reported and never worked),
#    "parent_issue_url":null|"<REST URL>" (the ticket's parent, as similar.sh reads it, optivem/claude-skills#1087)
#    "open_sub_issues":N, "parent":bool (optivem/claude-skills#708: open sub-issues > 0: a parent follows its children and
#    is never worked itself: skip it as `parent`, never mark it stuck)
#    "touches":null|"<text>" (the body's `Touches:` line written by /optivem:refine, optivem/claude-skills#543: the
#    likely files / build unit, which implement forms lanes from; a bold `**Touches**:` too; null when absent)
#    "stale_blockers":[{"blocker","line"}] (optivem/claude-skills#613: an open blocker a `## Decisions` line says the
#    ticket no longer waits on: "no longer waits on / wait on / blocked by / depends on", "not blocked by", "doesn't
#    wait on", "does not wait on" followed in the same clause by the blocker (`#M` for the ticket's own repo, or
#    owner/repo#M, or its URL): remove the link with `gh-optivem.sh tickets unlink`, commenting that line),
#    "unclear_blockers":[{"blocker","line"}] ("maybe (together) with #N" is no mention (#1072); a Decisions line that names an open blocker without saying so, nor that the
#    ticket still waits on it, is blocked by it or is parked until it (optivem/claude-skills#952): ask, never remove); both [] for an outside account's ticket
#    "unlinked_spike":null|"<line>" (optivem/claude-skills#919: a `## Decisions` line says a spike comes first and no
#    blocked-by link, open or closed, is to a `spike` ticket: file it and link it, never work the ticket as it is; null
#    for a spike ticket itself and an outside account's ticket)
#    "autonomous":null|"handled by gh optivem orchestrate (ATDD repo): a story/bug" (optivem/claude-skills#839: the repo's `atdd`
#    setting is true and the kind is Feature or Bug: skip it with that reason; a Task and a non-ATDD repo: null)
# The headings `Done when`, `Open questions` and `Decisions` may also carry the repo's own names (the `headings` setting,
# optivem/claude-skills#1071).
# A ticket with open_questions > 0 and decisions true needs the judgment of whether its Decisions answer them in other words.
# What stays judgment (the caller's): already done, size, lanes, whether the Done when is testable. Comments are read here only for
# `restuck`/`unstuck` (own people, one call, only for a ticket with comments), events for `unstuck`/`removed_labels` (one call); anything else is comments.sh. A ticket that can't be read prints {"ref","error":"..."} and the script goes on (exit 1 at the end).
#
# Refs of several repos go in one call: the tickets are read in parallel, every gh call capped by OPTIVEM_GH_TIMEOUT
# (default 60 s, optivem/claude-skills#862); a ticket whose read timed out prints {"ref","error"} like an unreadable one.
#
# Exit codes: 0 ok, 1 a ticket could not be read, 2 bad arguments, 5 a repo isn't attached to this session (cloud session).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bk_defs="$(bash "$here/blocker-kind.sh" jq)"  # the shared blocker-kind rule (optivem/claude-skills#812)

usage() { sed -n '3,31p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
. "$here/claim-rule.sh"

# --start / --wait (optivem/claude-skills#581): stubs in scripts/tests/prework-start.test.sh
pbugs_sh="${OPTIVEM_PIPELINE_BUGS_SH:-$here/pipeline-bugs.sh}" gho_sh="${OPTIVEM_GHO_SH:-$here/gh-optivem.sh}"
version_sh="${OPTIVEM_VERSION_SH:-$here/version.sh}"
scope_sh="${OPTIVEM_SCOPE_SH:-$here/scope.sh}"
gh_time_limit
append() {  # append one line to the result file under a mkdir lock, so parallel steps never interleave
  local f="$1" line="$2" n=0
  until mkdir "$f.lock" 2>/dev/null; do n=$((n + 1)); [ "$n" -lt 600 ] || break; sleep 0.1; done
  printf '%s\n' "$line" >> "$f"; rmdir "$f.lock" 2>/dev/null || true
}
run_log="" many_clones=false
log_step() {  # log_step <clone> <name> <rc> <start epoch> <end epoch>: the step's two run-log rows, under one lock
  local c="$1" name="$2" rc="$3" result=ok n=0
  [ -n "$run_log" ] || return 0
  [ "$name" != sync ] || name=pull
  ! $many_clones || [ "$c" = "*" ] || name="$name ($(basename "$(cd "$c" && pwd)"))"
  [ "$rc" -eq 0 ] || result="failed, exit $rc"
  until mkdir "$run_log.lock" 2>/dev/null; do n=$((n + 1)); [ "$n" -lt 600 ] || break; sleep 0.1; done
  { RUN_LOG_NOW="$4" bash "$here/run-log.sh" --file "$run_log" start "$name" \
    && RUN_LOG_NOW="$5" bash "$here/run-log.sh" --file "$run_log" end "$name" "$result"; } \
    || echo "optivem: could not write the '$name' step to the run log $run_log" >&2
  rmdir "$run_log.lock" 2>/dev/null || true
}
step() {  # step <result file> <clone> <name> <command...>
  local f="$1" c="$2" name="$3" out rc t0; shift 3
  t0="$(date +%s)"
  out="$("$@" 2>&1)" && rc=0 || rc=$?
  log_step "$c" "$name" "$rc" "$t0" "$(date +%s)"
  # The output goes to jq on stdin: a step's output is unbounded (Windows' ~32k command line, optivem/claude-skills#892).
  append "$f" "$(printf '%s' "$out" | tr -d '\r' | jq -Rsc --arg c "$c" --arg s "$name" --argjson rc "$rc" '{clone: $c, step: $s, rc: $rc, out: .}')"
  return "$rc"
}
do_sync() {  # the clone's sync: gh-optivem.sh runs the syncCommand setting or gh optivem sync, and knows a held clone
  if [ -n "${OPTIVEM_SYNC_SH:-}" ]; then bash "$OPTIVEM_SYNC_SH" "$1"; else bash "$here/gh-optivem.sh" sync "$1"; fi
}
if [ "${1:-}" = --start ]; then
  shift; f="${1:-}"; [ -n "$f" ] || usage; shift; lists=true
  while :; do
    case "${1:-}" in
      --no-lists) lists=false; shift ;;
      --run-log) [ -n "${2:-}" ] || usage; run_log="$2"; shift 2
        mkdir -p "$(dirname "$run_log")" || die "can't create the folder of the run log $run_log"
        rmdir "$run_log.lock" 2>/dev/null || true
        # A log already there is an earlier run's in this session: keep it under another name, so this run's tokens and
        # times start at zero (optivem/claude-skills#1101).
        if [ -s "$run_log" ]; then
          old="$run_log.$(date +%s)"; while [ -e "$old" ]; do old="$old-1"; done
          mv "$run_log" "$old" || die "can't move the earlier run log $run_log aside"
        fi ;;
      *) break ;;
    esac
  done
  given=$#
  if [ $# -eq 0 ]; then  # no clone dirs: the current directory's scope (its scope.json's repos), optivem/claude-skills#862
    sc="$(bash "$scope_sh" | tr -d '\r')" || die "could not resolve the scope of the current directory (scope.sh failed)"
    set --; while read -r _ p; do [ -n "${p:-}" ] && [ -d "$p" ] && set -- "$@" "$p"; done < <(tail -n +2 <<<"$sc")
    [ $# -gt 0 ] || die "the scope of the current directory has no clone"
  fi
  for c in "$@"; do [ -d "$c" ] || die "no such clone: $c"; done
  rm -f "$f.runs"/*.json  # an earlier start-up's saved pipeline runs are never reused (optivem/claude-skills#903)
  vrc=0; vout="$(bash "$version_sh" --check 2>&1)" || vrc=$?
  if [ "$vrc" -eq 3 ]; then  # a stale plugin copy in a script-started run: version-first, before any sync (optivem/claude-skills#707)
    vout="$(tr -d '\r' <<<"$vout")"; printf '%s\n' "$vout"
    rmdir "$f.lock" 2>/dev/null || true
    jq -nc --arg o "$vout" '{step: "stale", rc: 3, out: $o}' > "$f" || die "can't write $f"
    append "$f" '{"step":"end"}'
    exit 3
  elif [ "$vrc" -eq 0 ] && [ -n "$vout" ] && [ "${OPTIVEM_RUN:-}" != script ]; then tr -d '\r' <<<"$vout"  # stale, interactive: a warning (optivem/claude-skills#916)
  elif [ "$vrc" -ne 0 ]; then  # the check itself failed: said, never read as current; the start-up goes on
    echo "warn plugin: the version check failed (version.sh --check, exit $vrc), so a stale copy can't be ruled out: $(tr -d '\r' <<<"$vout" | head -n 1)"
  fi
  rmdir "$f.lock" 2>/dev/null || true
  jq -nc --argjson l "$lists" '{step: "start", lists: $l}' > "$f" || die "can't write $f"
  pids=() pargs=()
  [ $# -lt 2 ] || many_clones=true
  # Clones given by hand whose scope.json lists more repos (optivem/claude-skills#883): one warn line, never a widening.
  if [ "$given" -gt 0 ]; then
    have=$'\n'
    for c in "$@"; do have+="$(cd "$c" && pwd -P)"$'\n'; done
    for c in "$@"; do
      [ -f "$c/${OPTIVEM_REPOS_FILE:-scope.json}" ] || continue
      line=""
      if sc="$(bash "$scope_sh" -C "$c" --missing | tr -d '\r')"; then
        n=0 left=0
        while read -r a b d; do
          case "$a" in
            scope|'') continue ;;
            missing) left=$((left + 1)) ;;
            *) p="$(cd "$b" 2>/dev/null && pwd -P)" || p=""
               [ -n "$p" ] && [[ "$have" == *$'\n'"$p"$'\n'* ]] || left=$((left + 1)) ;;
          esac
          n=$((n + 1))
        done <<<"$sc"
        [ "$left" -eq 0 ] || line="warn scope: $c's scope.json lists $n repos, $given given"
      else
        line="warn scope: could not read the scope.json of $c (scope.sh failed)"
      fi
      [ -n "$line" ] || continue
      printf '%s\n' "$line"
      append "$f" "$(jq -nc --arg c "$c" --arg o "$line" '{clone: $c, step: "scope", rc: 0, out: $o}')"
    done
  fi
  [ $# -le 1 ] || gh_pace
  for c in "$@"; do
    step "$f" "$c" sync do_sync "$c" & pids+=("$!")
    if $lists; then
      pargs+=(-C "$c")
      step "$f" "$c" board bash "$gho_sh" tickets -C "$c" list ready --json &
    fi
  done
  # One red-pipeline list for the clones and every scope.json repo (optivem/claude-skills#826), as fix-pipelines reads it.
  ! $lists || step "$f" "*" pipelines bash "$pbugs_sh" --scope-default --red "${pargs[@]}" --save-runs "$f.runs" &
  bad=0; for p in "${pids[@]}"; do wait "$p" || bad=1; done
  wait; append "$f" '{"step":"end"}'
  exit "$bad"
fi
if [ "${1:-}" = --wait ]; then
  f="${2:-}" c="${3:-}"; { [ -n "$f" ] && [ -n "$c" ]; } || usage
  n=0
  while :; do
    # done: the end line, or this clone's sync line plus (unless the run has --no-lists) both of its list lines
    if [ -f "$f" ] && st="$(jq -rs --arg c "$c" '(map(select(.step == "start"))[0].lists // true) as $l
        | (map(select(.clone == $c or (.clone == "*" and .step == "pipelines"))) | map(.step)) as $s
        | if any(.[]; .step == "end") or (($s | index("sync")) and (($l | not) or (($s | index("pipelines")) and ($s | index("board")))))
          then "done" else "wait" end' "$f" 2>/dev/null)" && [ "$st" = done ]; then
      jq -c --arg c "$c" 'select(.clone == $c or (.clone == "*" and .step == "pipelines"))' "$f"
      rc="$(jq -rs --arg c "$c" 'map(select(.clone == $c and .step == "sync"))[0].rc // "none"' "$f")"
      [ "$rc" = 0 ] && exit 0
      exit 1
    fi
    n=$((n + 1)); [ "$n" -lt "${PREWORK_WAIT_TRIES:-3600}" ] || die "timed out waiting for $c in $f"
    sleep 0.5
  done
fi

dir=. blockers_only=false
refs=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage ;;
    --blockers) blockers_only=true; shift ;;
    -C) [ $# -ge 2 ] || usage; dir="$2"; shift 2 ;;
    -*) usage ;;
    *) a="$1"; a="${a%$'\r'}"; refs+=("$a"); shift ;;
  esac
done
[ "${#refs[@]}" -gt 0 ] || usage

cur=""
cur_repo() { [ -n "$cur" ] || cur="$(repo_of "$dir")" || die "could not resolve the repo of '$dir' from its origin remote"; echo "$cur"; }
# The clone of <owner/repo>: -C when it is that repo, else workspace.sh's path, else empty.
clone_of() {
  local c list e
  [ -z "$cur" ] || [ "${cur,,}" != "${1,,}" ] || { echo "$dir"; return; }
  e="$(mktemp)"
  # -C outside a GitHub clone is not the ticket's repo: said, and looked up like any other repo, never a failed ticket.
  c="$(cur_repo 2>"$e")" || { c=""; echo "note: $(tail -n1 "$e")" >&2; }
  if [ "${c,,}" = "${1,,}" ]; then rm -f "$e"; echo "$dir"; return; fi
  # workspace.sh stops at the first folder it cannot name: the repos it listed before that still count. A path may hold a space.
  list="$(bash "$here/workspace.sh" "$dir" 2>"$e")" || echo "note: the workspace's clones were not all listed, workspace.sh failed: $(tail -n1 "$e")" >&2
  awk -v r="${1,,}" 'tolower($1) == r { sub(/^[^ ]+ /, ""); print; exit }' <<<"$list"
  rm -f "$e"
}

# Resolve every ref first (a bad one is exit 2 before any call), then read the tickets in parallel (at most $jobs at a time,
# optivem/claude-skills#574) and print their lines in the order of the arguments.
jobs="${PREWORK_JOBS:-6}"
! $blockers_only || [ "$jobs" -le 4 ] || jobs=4
repos=(); nums=()
for arg in "${refs[@]}"; do
  case "$arg" in
    https://github.com/*/*/issues/*) a="${arg#https://github.com/}"; repo="${a%%/issues/*}"; num="${a##*/issues/}"; num="${num%%[/?#]*}" ;;
    */*#*) repo="${arg%%#*}"; num="${arg#*#}" ;;
    \#*|[0-9]*) repo="$(cur_repo)"; num="${arg#\#}" ;;
    *) echo "optivem: '$arg' is not an issue ref (owner/repo#N, an issue URL, or #N)" >&2; exit 2 ;;
  esac
  [[ "$num" =~ ^[0-9]+$ ]] || { echo "optivem: '$arg' is not an issue ref (owner/repo#N, an issue URL, or #N)" >&2; exit 2; }
  repos+=("$repo"); nums+=("$num")
done

# The commits on <clone>'s upstream default branch naming <ref>, as JSON arrays of short SHAs (optivem/claude-skills#637):
# SHIPPED, and SHIPPED_UNC, those that only park it (optivem/claude-skills#854). One log per upstream ref, filtered here:
# a filter pipeline per list costs a dozen programs a ticket (optivem/claude-skills#1135).
shipped_shas() {
  local c="$1" ref="$2" n="${2#*#}" pat up head sha subject all=" " unc=" " seen=" " skip part park
  # A commit that names the ticket but only parks it: "park", "defer", "comment out", "disable", "temporary", "until".
  park='(^|[^0-9A-Za-z_])(park(ed|ing)?|defer(red|ring)?|comment(ed|ing)? out|disabl(e|ed|ing)|temporar(y|ily)|until)($|[^0-9A-Za-z_])'
  skip='^(wip|bump to )' part='\([^)]*partial[^)]*\)'
  # Only the full ref counts (optivem/claude-skills#756): a bare #N is often a plan item or another tracker's number.
  pat="(^|[^0-9A-Za-z/_.-])${ref%%#*}#${n}([^0-9]|\$)"
  SHIPPED="" SHIPPED_UNC=""
  local nu=0 na=0
  head="$(git -C "$c" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || true)"
  shopt -s nocasematch
  for up in "$head" origin/main origin/master; do
    [ -n "$up" ] && [[ "$seen" != *" $up "* ]] || continue
    seen+="$up "
    # A ref that does not exist gives no line; `--` keeps it from being read as a path.
    while read -r sha subject; do
      [ -n "$sha" ] || continue
      subject="${subject%$'\r'}"
      ! [[ "$subject" =~ $skip || "$subject" =~ $part ]] || continue
      if [ "$na" -lt 10 ] && [[ "$all" != *" $sha "* ]]; then all+="$sha "; SHIPPED+=",\"$sha\""; na=$((na + 1)); fi
      if [ "$nu" -lt 10 ] && [[ "$unc" != *" $sha "* && "$subject" =~ $park ]]; then unc+="$sha "; SHIPPED_UNC+=",\"$sha\""; nu=$((nu + 1)); fi
    done < <(git -C "$c" log "$up" -E --grep="$pat" --format='%h %s' -- 2>/dev/null)
  done
  shopt -u nocasematch
  SHIPPED="[${SHIPPED#,}]" SHIPPED_UNC="[${SHIPPED_UNC#,}]"
}

# The settings of <dir> prework reads, from one config.sh call (ticket_headings, ignore_labels and `config.sh --get atdd` of
# lib.sh, which cost a call each, optivem/claude-skills#1135): S_TH and S_IL (labels in lower case) with S_THOK / S_ILOK
# false when the value has the wrong shape, and S_ATDD. Returns 1 when config.sh failed; its message is then in $errf.
read_settings() {
  local cfg v
  cfg="$(bash "$here/config.sh" "$1" 2>"$errf")" || return 1
  mapfile -t v < <(jq -r '(if .headings == null then {} else .headings end) as $h
    | (if .ignoreLabels == null then [] else .ignoreLabels end) as $i
    | ($h | type == "object" and all(.[]; type == "array" and all(.[]; type == "string"))), ($h | if type == "string" then gsub("\n"; " ") else tojson end),
      (($i | type == "array" and all(type == "string")) as $ok | $ok, (if $ok then $i | map(ascii_downcase) else $i end | if type == "string" then gsub("\n"; " ") else tojson end)),
      (.atdd | tostring) == "true"' <<<"$cfg")
  [ "${#v[@]}" -eq 5 ] || return 1
  S_THOK="${v[0]%$'\r'}" S_TH="${v[1]%$'\r'}" S_ILOK="${v[2]%$'\r'}" S_IL="${v[3]%$'\r'}" S_ATDD="${v[4]%$'\r'}"
}

# read_bg <name> <gh args>: one GitHub read in the background, its output, stderr and exit code in $td/<name>.{out,err,rc};
# with more than one ticket it ends before the next one starts. read_ok <name>: it ended with exit 0.
read_bg() {
  local n="$1"; shift
  { rc=0; ( errf="$td/$n.gh"; ghs "$@" ) >"$td/$n.out" 2>"$td/$n.err" || rc=$?; echo "$rc" >"$td/$n.rc"; } &
  [ ${#refs[@]} -le 1 ] || wait "$!"
}
read_ok() { local r=""; [ ! -f "$td/$1.rc" ] || read -r r <"$td/$1.rc"; [ "$r" = 0 ]; }

# One ticket: prints its JSON line, returns 1 when it could not be read. Runs in its own subshell (own errf).
one() {
  local repo="$1" num="$2" ref="$1#$2"  # errf and td stay global: the EXIT trap reads them after the return
  # $td: unbounded JSON reaches jq as a file, never as an argument (optivem/claude-skills#892).
  td="$(mktemp -d)"; errf="$td/errf"; trap 'wait; rm -rf "$td"' EXIT  # wait: a background read still writes to $td
  # The ticket's reads (optivem/claude-skills#1136): side by side for one ticket, one after another in a batch, whose
  # tickets already run side by side. Every exit code is collected below, before anything uses a read.
  read_bg issue api "${status_api[@]}" "repos/$repo/issues/$num"
  read_bg blockers api "repos/$repo/issues/$num/dependencies/blocked_by" --paginate \
    --jq '[.[] | {ref: ((.repository_url | sub(".*/repos/"; "")) + "#" + (.number | tostring)), state, status: (.status.name // null), labels: [.labels[]?.name]}]'
  if ! $blockers_only; then
    read_bg events api --paginate "repos/$repo/issues/$num/events" \
      --jq '.[] | select(.event == "labeled" or .event == "unlabeled") | {event, label: (.label.name // ""), at: .created_at, actor: (.actor.login // "")}'
    # Read with the others even for a ticket with no comment, whose result is then not used.
    read_bg comments api --paginate "repos/$repo/issues/$num/comments" --jq '.[] | select((.author_association // "") | IN("OWNER", "MEMBER", "COLLABORATOR")) | {at: .created_at, who: (.user.login // ""), body: (.body // "")}'
  fi
  wait
  if ! read_ok issue; then
    jq -nc --arg ref "$ref" --arg e "$(head -c 300 "$td/issue.err" | tr '\n' ' ')" '{ref: $ref, error: ("could not read the issue: " + $e)}'
    return 1
  fi
  issue="$(<"$td/issue.out")"
  # A blocker read that fails is an error, never "no blockers" (an unread blocker must not look workable).
  # A closed spike still counts as linked (optivem/claude-skills#919); everything else reads the open blockers only.
  local spiked b
  if ! read_ok blockers || ! b="$(jq -rs '(add // []) as $b | ([$b[] | select(.state == "open") | del(.state)]) as $o
      | (any($b[]; any((.labels // [])[]; ascii_downcase == "spike")) | tojson), ($o | tojson), ($o | map(.ref) | tojson)' \
      <"$td/blockers.out" 2>>"$td/blockers.err")"; then
    jq -nc --arg ref "$ref" --arg e "$(head -c 300 "$td/blockers.err" | tr '\n' ' ')" '{ref: $ref, error: ("could not read its blockers: " + $e)}'
    return 1
  fi
  mapfile -t b <<<"${b//$'\r'/}"
  spiked="${b[0]}" bobjs="${b[1]}" blockers="${b[2]}"

  restuck=false; unstuck=false; own='[]'; removed='[]'; il='[]'
  # The repo's own heading names (optivem/claude-skills#1071): the --blockers line reads `## Decisions` too.
  # Without a clone of that repo only the user settings count, never those of -C's repo.
  local cl sc th hd atdd=false
  sc="$(clone_of "$repo")"; hd="${sc:-$td}"; cl="${sc:-$dir}"
  [ "$hd" != "$td" ] || echo "note: no clone of $repo found: its headings setting was not read for $ref" >&2
  if ! read_settings "$hd" || [ "$S_THOK" != true ]; then
    if [ "${S_THOK:-}" = false ]; then echo "optivem: the headings setting of $hd is not an object of heading lists: $S_TH" >>"$errf"
    else echo "optivem: could not read the headings setting of $hd (config.sh failed)" >>"$errf"; fi
    jq -nc --arg ref "$ref" --arg e "$(head -c 300 "$errf" | tr '\n' ' ')" '{ref: $ref, error: ("could not read the headings setting: " + $e)}'
    return 1
  fi
  th="$S_TH"
  [ -z "$sc" ] || atdd="$S_ATDD"

  claim_run=""
  if ! $blockers_only; then  # history, labels and settings: not part of the --blockers line

  # restuck (optivem/claude-skills#384, #624): the latest comment by the repo's own people is a "Stuck"/"Not refined" comment
  # (or an older run's "Deferred"/"Parked" one) newer than the last body edit, so the ticket came back to ready unchanged. One
  # comments call, and only when the ticket has comments; one GraphQL call (REST has no body-edit time), and only when that
  # comment is a stuck one. unstuck (optivem/claude-skills#435): an `unlabeled stuck` (or an older run's `deferred`/`parked`)
  # event newer than the latest own-people stuck comment: refine or the user cleared it (the user and Claude may share one
  # account, so the actor tells nothing), and it is not restuck. removed_labels: the labels whose latest label event is `unlabeled` and that are not on it now,
  # never added back. One events call per ticket.
  # removed_labels leaves out the migration's deferred removals (optivem/claude-skills#634): the plugin relabelled `deferred`
  # to `stuck` with a `Relabelled deferred ...` comment; that removal is not the user's decision.
  # All of it, and the claim's run, in one jq pass (optivem/claude-skills#1135). Lines: unstuck, the time of a last comment
  # that is a stuck one, the claim's run (assigned tickets only), removed_labels, the comments, the ticket's creation time.
  if ! read_ok events; then jq -nc --arg ref "$ref" '{ref: $ref, error: "could not read the events"}'; return 1; fi
  local cok=true h
  read_ok comments || cok=false
  if ! h="$(jq -r --argjson cok "$cok" --slurpfile events "$td/events.out" --slurpfile cm "$td/comments.out" '
    (.comments // 0) as $n
    | if $n > 0 and ($cok | not) then "comments" else
    (if $n > 0 then $cm else [] end) as $own | "^[[:space:]]*(Stuck|Not refined|Deferred|Parked)" as $re
    | ([$own[] | select(.body | test($re; "i")) | .at] | max // "") as $lastdefer
    | ($lastdefer != "" and any($events[]; .event == "unlabeled" and (.label | IN("stuck", "deferred", "parked")) and .at > $lastdefer)) as $unstuck
    | def epoch: capture("^(?<y>[0-9]+)-(?<m>[0-9]+)-(?<d>[0-9]+)T(?<H>[0-9]+):(?<M>[0-9]+):(?<S>[0-9]+)") | map_values(tonumber)
        | (if .m <= 2 then .y - 1 else .y end) as $y | (if .m <= 2 then .m + 9 else .m - 3 end) as $mp
        | (($y / 400) | floor) as $era | ($y - $era * 400) as $yoe
        | ((((153 * $mp + 2) / 5) | floor) + .d - 1) as $doy
        | ($yoe * 365 + (($yoe / 4) | floor) - (($yoe / 100) | floor) + $doy) as $doe
        | ($era * 146097 + $doe - 719468) * 86400 + .H * 3600 + .M * 60 + .S;  # no strptime on every jq (Windows)
    [.labels[].name] as $cur
    | [$own[] | select(.body | test("^[[:space:]]*Relabell?ed (deferred|parked)"; "i")) | {who, t: (.at | epoch)}] as $mig
    | "ok", $unstuck,
      (if $unstuck | not then ($own | last | if . != null and (.body | test($re; "i")) then .at else "" end) else "" end),
      (if (.assignees // []) | length > 0 then
         [$own[] | select(.body | test("^[[:space:]]*In run [^[:space:]/#]+/[^[:space:]/#]+#[0-9]+")) | {at, run: (.body | capture("^[[:space:]]*In run (?<r>[^[:space:]/#]+/[^[:space:]/#]+#[0-9]+)").r)}]
         | sort_by(.at) | last.run // "" else "" end),
      ($events | group_by(.label) | map(max_by(.at))
        | map(select(.event == "unlabeled" and (.label as $l | $cur | index($l) | not))
              | select((.label | IN("deferred", "parked")) and (.actor as $a | (.at | epoch) as $t
                  | any($mig[]; .who == $a and ((.t - $t) | fabs) <= 600)) | not)
              | .label) | sort | tojson),
      ($own | tojson), (.created_at | tostring)
    end' <<<"$issue")"; then
    if ! jq -s . "$td/events.out" >/dev/null 2>&1; then jq -nc --arg ref "$ref" '{ref: $ref, error: "could not read the events"}'
    elif ! jq -s . "$td/comments.out" >/dev/null 2>&1; then jq -nc --arg ref "$ref" '{ref: $ref, error: "could not read the comments"}'; fi
    return 1  # any other failure: jq's own message is on stderr, and the parent prints the ticket's error line from it
  fi
  mapfile -t h <<<"${h//$'\r'/}"
  if [ "${h[0]}" != ok ]; then jq -nc --arg ref "$ref" '{ref: $ref, error: "could not read the comments"}'; return 1; fi
  unstuck="${h[1]}" claim_run="${h[3]}" removed="${h[4]}" own="${h[5]}"
  printf '%s' "$own" >"$td/own"
  if [ -n "${h[2]}" ]; then
    owner="${repo%%/*}"; name="${repo#*/}"
    if ! edited="$(ghs api graphql -f query='query($o:String!,$r:String!,$n:Int!){repository(owner:$o,name:$r){issue(number:$n){lastEditedAt}}}' \
        -f o="$owner" -f r="$name" -F n="$num" --jq '.data.repository.issue.lastEditedAt // ""' 2>"$errf")"; then
      jq -nc --arg ref "$ref" '{ref: $ref, error: "could not read the last body edit"}'; return 1
    fi
    base="${edited//[[:cntrl:]]/}"; [ -n "$base" ] || base="${h[6]}"
    [[ ! "${h[2]}" > "$base" ]] || restuck=true
  fi
  # The claim's run, asked about early and in the background (optivem/claude-skills#1136): the reads and passes below
  # don't need its answer. The same one alive call as before, for an assigned ticket with an `In run <ref>` comment only.
  [ -z "$claim_run" ] || { bash "$run_ticket_sh" -C "$dir" alive "$claim_run" >"$td/alive" 2>/dev/null || : >"$td/alive"; } &

  # ignoreLabels of the ticket's clone, or of -C's repo when there is none.
  if [ -z "$sc" ] && ! read_settings "$cl"; then S_ILOK=""; fi
  if [ "${S_ILOK:-}" != true ]; then
    if [ "${S_ILOK:-}" = false ]; then echo "optivem: the ignoreLabels setting of $cl is not an array of labels: $S_IL" >>"$errf"
    else echo "optivem: could not read the ignoreLabels setting of $cl (config.sh failed)" >>"$errf"; fi
    jq -nc --arg ref "$ref" --arg e "$(head -c 300 "$errf" | tr '\n' ' ')" '{ref: $ref, error: ("could not read the ignoreLabels setting: " + $e)}'
    return 1
  fi
  il="$S_IL"
  fi
  printf '%s' "$removed" >"$td/removed"; printf '%s' "$blockers" >"$td/blockers"; printf '%s' "$bobjs" >"$td/bobjs"
  # Line 1 is the ticket's JSON; then the not-before version, its repo, whether a `Not before` is mentioned, and the other
  # repos the body names, so no later pass reads the ticket again (optivem/claude-skills#1135).
  line="$(jq -rc --arg ref "$ref" --argjson il "$il" --argjson restuck "$restuck" --argjson unstuck "$unstuck" --argjson spiked "$spiked" --slurpfile removedf "$td/removed" --slurpfile blockersf "$td/blockers" --slurpfile bobjsf "$td/bobjs" --argjson th "$th" "$bk_defs$nb_jq$pipeline_bug_jq$headings_jq$gate_jq"'
    def lines: (.body // "") | gsub("\r"; "") | split("\n") | english_headings($th);
    def heading(t): test("^(#{2,}[[:space:]]*" + t + "|[*][*][[:space:]]*" + t + "[[:space:]]*:?[[:space:]]*[*][*]:?)"; "i");
    # The lines under heading t, up to the next heading.
    def section($l; t): ([$l | to_entries[] | select(.value | heading(t)) | .key] | .[0]) as $i
      | if $i == null then []
        else ($l[($i + 1):]) as $rest
          | ([range(0; $rest | length) | select($rest[.] | test("^(#{1,6}[[:space:]]|[*][*][^*]+[*][*]:?[[:space:]]*$)"))] | .[0]) as $stop
          | (if $stop == null then $rest else $rest[:$stop] end) end;
    def bullet: "^[[:space:]]*[-*][[:space:]]+";
    def norm: ascii_downcase | gsub("[*`]"; "") | gsub("^[[:space:]]+|[[:space:]]+$"; "");
    ($removedf[0]) as $removed | ($blockersf[0]) as $blockers | ($bobjsf[0]) as $bobjs
    # other_repos (optivem/claude-skills#855): every `owner/repo#N` or github.com URL in the body, other than its own repo.
    | (($ref | sub("#[0-9]+$"; "")) as $me
       | reduce ((.body // "") | scan("[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[0-9]+|github\\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+")) as $m
           ([]; ($m | sub("^github\\.com/"; "") | sub("#.*$"; "")) as $r | if $r == $me or index($r) then . else . + [$r] end)
       | .[:10]) as $other
    | (lines) as $l
    | (section($l; "decisions") | map(select(test(bullet)) | sub(bullet; "") | norm | select(startswith("(draft)") | not))) as $dec
    | (section($l | unfenced; "open questions")
       | map(select(test(bullet + "\\[ \\]"))
             | sub(bullet + "\\[ \\][[:space:]]*"; "") | sub("[[:space:]]*[(]later [0-9]{4}-[0-9]{2}-[0-9]{2}[)][[:space:]]*$"; "")
             | sub("[[:space:]]+(—|–|-)[[:space:]]+Recommended.*$"; "") | norm
             | (capture("^(?<k>[^?:]*)").k | gsub("[[:space:]]+$"; "")) as $k
             | select(($k | length) < 3 or ([$dec[] | startswith($k)] | any | not)))
       | length) as $nq
    | ((section($l; "done when") | any(test("[^[:space:]]")))
       or ([$l[] | select(heading("done when"))
            | sub("^(#{2,}[[:space:]]*done when|[*][*][[:space:]]*done when[[:space:]]*:?[[:space:]]*[*][*]:?)"; ""; "i")
            | select(test("[^[:space:]:]"))] | length > 0)) as $dw
    | (($dw | not) and ($dec | any(test("^done when[[:space:]]*:")))) as $dwdec
    | ([$l[] | select(test("not before"; "i") | not)
        | select(test("^[[:space:]]*blocks\\b"; "i") | not)
        | select(test("[^[:space:]/]+/[^[:space:]/]+#[0-9]+.{0,200}\\b(wait(s|ed|ing)?|blocked|hold(s|ing)?)\\b"; "i") | not)
        | select(test("\\b(wait(s|ed|ing)?|blocked|on hold|hold(s|ing)?)\\b.{0,40}\\b(on|for|until|by)\\b.{0,80}\\breleases?\\b|\\buntil\\b.{0,80}\\b(is|are|gets?) released\\b"; "i"))
        | sub("^[[:space:]]+"; "") | sub("[[:space:]]+$"; "") | .[0:200]] | .[0]) as $pw
    | ([$l[] | select(test("^[[:space:]]*([*][*])?Touches([*][*])?[[:space:]]*:"; "i"))
        | sub("^[[:space:]]*([*][*])?Touches([*][*])?[[:space:]]*:([*][*])?[[:space:]]*"; ""; "i") | sub("[[:space:]]+$"; "")
        | select(length > 0)] | .[0]) as $touches
    | ((.body // "") | gsub("\r"; "") | gsub("<!--[\\s\\S]*?-->"; "")
       | gsub("!\\[[^\\]]*\\]\\([^)]*\\)"; "")
       | gsub("\\[[^\\]]*\\]\\((https://github\\.com/user-attachments/[^)]*|[^)]*\\.(png|jpe?g|gif|webp|heic)(\\?[^)]*)?)\\)"; ""; "i")
       | gsub("</?(img|p|div|br|picture|source|a)\\b[^>]*>"; ""; "i")
       | gsub("https://github\\.com/user-attachments/[^[:space:])]+|https?://[^[:space:])]+\\.(png|jpe?g|gif|webp|heic)(\\?[^[:space:])]*)?"; ""; "i")
       | test("[^[:space:]]") | not) as $bare
    | ($l | unfenced) as $nocode
    | ($nocode | gate("Design")) as $design | ($nocode | gate("Mockup")) as $mockup
    # Unticked boxes under any other heading (optivem/claude-skills#1072): a deeper heading under Steps or Done when
    # belongs to it; Open questions covers only its own lines, as open_questions counts them.
    | (reduce $nocode[] as $x ({h: "", lv: null, own: false, o: []};
         if ($x | test("^#{1,6}[[:space:]]|^[*][*][^*]+[*][*]:?$") or heading("done when") or heading("open questions")) then
           (($x | capture("^(?<m>#*)").m | length) as $n | if $n == 0 then 7 else $n end) as $n
           | .h = ($x | sub("^(#+[[:space:]]*|[*][*][[:space:]]*)"; "") | sub("[[:space:]]*:?[[:space:]]*([*][*]:?)?$"; ""))
           | .own = ($x | heading("open questions"))
           | if .lv != null and $n > .lv then .
             else .lv = (if ($x | heading("done when") or test("^(#{2,}|[*][*])[[:space:]]*steps[[:space:]]*:?[[:space:]]*([*][*]:?)?[[:space:]]*([(].*)?$"; "i")) then $n else null end) end
         elif .lv == null and (.own | not) and ($x | test(bullet + "\\[ \\]")) then
           .o += [{heading: .h, line: ($x | sub(bullet + "\\[ \\][[:space:]]*"; "") | .[0:200])}]
         else . end) | .o) as $elsewhere
    | ($ref | sub("#[0-9]+$"; "")) as $own
    | ((.author_association // "") | ascii_upcase | IN("OWNER", "MEMBER", "COLLABORATOR") | not) as $ext
    | (section($l; "decisions") | map(select(test(bullet)) | sub(bullet; "") | gsub("`"; "") | sub("[[:space:]]+$"; "")
        | select(ascii_downcase | gsub("[*]"; "") | startswith("(draft)") | not))) as $dl
    | def esc: gsub("(?<c>[^A-Za-z0-9])"; "\\\(.c)");
      def refre($b): ($b | sub("#.*"; "")) as $br | ($b | sub(".*#"; "")) as $bn
        | "(\\b" + ($br | esc) + "#" + $bn + "|github\\.com/" + ($br | esc) + "/issues/" + $bn
          + (if $br == $own then "|(?<![A-Za-z0-9_./-])#" + $bn else "" end) + ")(?![0-9])";
      def dropped: "(no longer (waits?|waiting|blocked|depends?|depending)|not blocked|(doesn.t|does not|don.t|do not) wait|not waiting)[[:space:]]+(on|for|by)\\b((?!;|\\. | but | still ).){0,80}?";
    # A line that says the blocker holds this ticket up confirms the wait (optivem/claude-skills#780, #952): not unclear.
    # "blocked by", "waits until" and "parked until" count only when the blocker follows in the same clause; a negated
    # line never confirms, and a question is judged by the answer after its "?".
    def confirms($re): sub("^.*[?]([[:space:]]+|$)"; "")
      | (test("\\b(blocks? this|still blocked by|waits? (on|for)|waiting (on|for)|still waits?)\\b"; "i")
         or test("\\b(blocked (by|on)|(waits?|waiting|on hold) until|park(ed)?( this( ticket)?| it)? (until|till))\\b((?!;|[.] | but ).){0,160}?" + $re; "i"))
        and (test("(\\bnot\\b|n[\u0027\u2019]t\\b|no longer|\\bnever\\b|no need to)([[:space:]]+[a-z]+)?[[:space:]]+(block|wait|still|park|on hold)"; "i") | not);
    # "maybe (together) with #N" only floats an idea (optivem/claude-skills#1072): those refs are no blocker mention.
    def aside: gsub("\\bmaybe([[:space:]]+(together|along))?[[:space:]]+with[[:space:]]+R((,[[:space:]]*|[[:space:]]+(and|or)[[:space:]]+)R)*"
        | gsub("R"; "(https://github[.]com/[^[:space:]),;]+|[A-Za-z0-9_./-]*#[0-9]+)"); ""; "i");
    ([$blockers[] as $b | refre($b) as $re
        | ([$dl[] | select(test(dropped + $re; "i"))] | .[0]) as $s
        | ([$dl[] | select(aside | test($re; "i")) | select(confirms($re) | not)] | .[0]) as $m
        | if $s != null then {k: "stale", blocker: $b, line: ($s | .[0:300])}
          elif $m != null then {k: "unclear", blocker: $b, line: ($m | .[0:300])} else empty end]) as $bl
    # A decision that sends a spike first (optivem/claude-skills#919): read from the answer, after the `?` of the question;
    # a plain "yes" answers the question itself, a "no" never files one.
    | def files_spike:
        (ascii_downcase | gsub("[*`]"; "")) as $x
        | (if ($x | test("[?]")) then ($x | sub("^[^?]*[?][[:space:]]*:?[[:space:]]*"; "")) else $x end) as $a
        | (if ($a | test("^yes\\b")) then $x else $a end)
        | (test("^no\\b") | not)
          and test("\\bspike\\b[^.;?]{0,60}\\b(first|before)\\b|\\b(file|run|write|create|do|needs?|start with)\\b[^.;?:]{0,30}\\bspike\\b|\\bspike (it|this)\\b")
          and (test("(\\b(no|without|not|skip|skipping)\\b|n.t\\b)[^.;:?]{0,20}\\bspike\\b") | not);
      (if $spiked or $ext or any(.labels[]; .name | ascii_downcase == "spike") then null
       else ([$dl[] | select(files_spike)] | .[0] | if . == null then null else .[0:300] end) end) as $us
    | pipeline_bug as $pb
    | {ref: $ref, title: (.title // ""), state: .state, status: (.status.name // null), assignees: [.assignees[].login], labels: [.labels[].name],
       type: (.type.name // ""), pipeline_bug: $pb,
       kind: (if (.type.name // "") != "" then .type.name
              elif ([.labels[].name | ascii_downcase] | index("bug")) then "Bug"
              elif ([.labels[].name | ascii_downcase] | index("enhancement")) then "Feature" else "" end),
       kind_from: (if (.type.name // "") != "" then "type"
                   elif ([.labels[].name | ascii_downcase] | (index("bug") or index("enhancement"))) then "label" else "none" end),
       outside: (($pb | not) and ((.author_association // "") | ascii_upcase | IN("OWNER", "MEMBER", "COLLABORATOR") | not)),
       blockers: $blockers, blocker_kinds: [$bobjs[] | {ref, kind: blocker_kind}], blocked_kind: ($bobjs | ticket_block_kind), nb: (.body | not_before), nbr: (.body | not_before_repo),
       nbm: ([$l[] | gsub("`[^`]*`"; "") | select(test("\\bnot before\\b"; "i"))] | length > 0),
       dwt: (section($l; "done when") | map(norm | select(length >= 12))), par: (.parent_issue_url // null),
       bare: $bare, done_when: $dw, done_when_in_decisions: $dwdec, open_questions: $nq, decisions: ([$l[] | select(heading("decisions"))] | length > 0),
       refined: ($pb or ($dw and $nq == 0 and $design != "draft" and $mockup != "draft")), design: $design, mockup: $mockup, restuck: $restuck, unstuck: $unstuck, removed_labels: $removed,
       touches: $touches, unticked_elsewhere: (if $ext and ($pb | not) then [] else $elsewhere end),
       ignored: ([.labels[].name | select(ascii_downcase as $n | $il | index($n))] | .[0] // null),
       open_sub_issues: ((.sub_issues_summary.total // 0) - (.sub_issues_summary.completed // 0)),
       parent: (((.sub_issues_summary.total // 0) - (.sub_issues_summary.completed // 0)) > 0),
       unlinked_spike: $us,
       stale_blockers: (if $ext and ($pb | not) then [] else [$bl[] | select(.k == "stale") | del(.k)] end),
       unclear_blockers: (if $ext and ($pb | not) then [] else [$bl[] | select(.k == "unclear") | del(.k)] end),
       prose_wait: (if (.body | not_before) == null then $pw else null end)}
    # The sections pick.sh --one prints in its brief (optivem/claude-skills#1143).
    + (if env.OPTIVEM_PREWORK_SECTIONS == "1" then {body: (.body // ""), decisions_text: section($l; "decisions"),
         done_when_text: ([$l[] | select(heading("done when")) | sub("^(#{2,}[[:space:]]*done when|[*][*][[:space:]]*done when[[:space:]]*:?[[:space:]]*[*][*]:?)[[:space:]:]*"; ""; "i")][:1] + section($l; "done when"))}
       else {} end)
    | ., (.nb // ""), (.nbr // ""), (.nbm | tostring), ($other | join(" "))' <<<"$issue")"
  mapfile -t h <<<"${line//$'\r'/}"
  line="${h[0]}"
  if $blockers_only; then jq -c '{ref, stale_blockers, unclear_blockers, prose_wait}' <<<"$line"; return; fi
  if [ "${OPTIVEM_PREWORK_SECTIONS:-}" = 1 ]; then  # what the comments say, for pick.sh --one (optivem/claude-skills#1143)
    line="$(jq -c --slurpfile o "$td/own" '($o[0] | sort_by(.at)) as $c | .comments = ($c | length)
      | .resume_notes = any($c[]; .body | test("^[[:space:]*]*Resume notes"; "i"))
      | .stuck_branch = ([$c[] | select(.body | test("^[[:space:]]*Stuck"; "i")) | .body] | last // "" | [scan("stuck/[A-Za-z0-9_.-]+-[0-9]+")] | .[0])' <<<"$line")"
  fi

  # stale_claim (optivem/claude-skills#703): one alive call, and only for an assigned ticket with an `In run <ref>` comment.
  stale_claim=""
  nb="${h[1]}" nbr="${h[2]}"
  verdict=none
  # A `Not before` line with no version (prose such as "Not before that release"): the wait can't be read, never `none` (optivem/claude-skills#878).
  if [ -z "$nb" ] && [ "${h[3]}" = true ]; then verdict=unknown; fi
  if [ -n "$nb" ] && [ -n "$nbr" ] && [ "$nbr" != "$repo" ]; then
    # Another repo's version: its releases, no clone needed.
    nrc=0; bash "$here/not-before.sh" -C "$dir" "$nbr" "$nb" >/dev/null 2>&1 || nrc=$?
    case "$nrc" in 0) verdict=released ;; 1) verdict=waiting ;; 5) return 5 ;; *) verdict=unknown ;; esac
  elif [ -n "$nb" ]; then
    if [ -z "$sc" ]; then verdict=unknown
    else
      nrc=0; bash "$here/not-before.sh" -C "$sc" "$nb" >/dev/null 2>&1 || nrc=$?
      case "$nrc" in 0) verdict=released ;; 1) verdict=waiting ;; *) verdict=unknown ;; esac
    fi
  fi
  shipped=null shipped_uncertain=null
  if [ -n "$sc" ]; then shipped_shas "$sc" "$ref"; shipped="$SHIPPED" shipped_uncertain="$SHIPPED_UNC"; fi
  # autonomous (optivem/claude-skills#839): in an `atdd: true` repo a Feature or Bug (a story or bug) belongs to `gh optivem
  # orchestrate`; atdd was read with the settings above. archived_repos (optivem/claude-skills#855): one `repos/<x>` read for
  # each other repo the body names (an unreadable one is not archived).
  other_repos="${h[4]:-}" orj="" arj=""
  for orp in $other_repos; do
    orj+=",\"$orp\""
    [ "$(ghs api "repos/$orp" --jq '.archived' 2>/dev/null)" != true ] || arj+=",\"$orp\""
  done
  orj="[${orj#,}]" arj="[${arj#,}]"
  wait
  if [ -f "$td/alive" ]; then
    alive_out="$(<"$td/alive")"; alive_out="${alive_out//$'\r'/}"
    case "$alive_out" in closed\ *|dead\ *) stale_claim="$claim_run" ;; esac
  fi
  jq -c --argjson orj "$orj" --argjson arj "$arj" --arg v "$verdict" --argjson sh "$shipped" --argjson shu "$shipped_uncertain" --arg sc "$stale_claim" --argjson atdd "$atdd" --arg fix "bash \"$here/issue.sh\" ready $ref${sc:+ -C \"$sc\"}" '(.nb) as $nb | (.nbr) as $nbr | del(.nb, .nbr, .nbm) | .not_before = {version: $nb, repo: $nbr, verdict: $v} | .other_repos = $orj | .archived_repos = $arj | .shipped = $sh | .shipped_uncertain = $shu | .stale_claim = (if $sc == "" then null else $sc end)
    | .autonomous = (if $atdd and (.kind == "Feature" or .kind == "Bug") then "handled by gh optivem orchestrate (ATDD repo): a story/bug" else null end)
    | .leftover_stuck = (if .state == "open" and ((.status // "") | ascii_downcase | IN("ready", "todo")) and .refined and .open_questions == 0 and (.restuck | not) and any(.labels[]; ascii_downcase == "stuck") then $fix else null end)' <<<"$line"
  return 0
}

work="$(mktemp -d)"; trap 'rm -rf "$work"; rm -f "$errf"' EXIT
# The repo of -C, once for every ticket's clone_of; a failure is left to clone_of, which says it.
[ -n "$cur" ] || cur="$(repo_of "$dir" 2>/dev/null)" || cur=""
pids=()
[ ${#refs[@]} -le 1 ] || gh_pace   # a per-ticket batch: slowed down when the allowance is low (#1106)
for i in "${!refs[@]}"; do
  if [ "$i" -ge "$jobs" ]; then wait "${pids[$((i - jobs))]}" || true; fi
  ( one "${repos[$i]}" "${nums[$i]}" ) >"$work/$i.out" 2>"$work/$i.err" & pids[$i]=$!
done
rc_all=0; all=""
for i in "${!refs[@]}"; do
  rc=0; wait "${pids[$i]}" || rc=$?
  all+="$(<"$work/$i.out")"$'\n'; [ ! -s "$work/$i.err" ] || cat "$work/$i.err" >&2
  [ "$rc" -ne 5 ] || exit 5
  # A ticket never vanishes (optivem/claude-skills#862, #892): one with no line, however it failed, gets an `error` line.
  if [ ! -s "$work/$i.out" ]; then
    why="$([ "$rc" -eq 124 ] && echo 'a gh call timed out' || tail -n 3 "$work/$i.err" | tr '\n' ' ' | head -c 300)"
    all+="$(jq -nc --arg r "${repos[$i]}#${nums[$i]}" --arg e "${why:-exit $rc}" '{ref: $r, error: (if $e == "a gh call timed out" then $e else "could not read the ticket: " + $e end)}')"$'\n'
    rc_all=1
  fi
  [ "$rc" -eq 0 ] || rc_all=1
done
if $blockers_only; then printf '%s' "$all" | jq -c .; exit "$rc_all"; fi
# own_free (claim-rule.sh): here, not per ticket, so the login is read once.
all="$(mark_own_free "" "$dir" <<<"$all")" || exit $?
# duplicate_of (optivem/claude-skills#877): the first other ticket of this call with the same Touches line and a Done-when line in common.
printf '%s' "$all" | jq -c -s '. as $t | [range(0; length) as $i | $t[$i]
  | if has("error") then . else . as $x | ($x.dwt // []) as $xd | (($x.touches // "") | ascii_downcase | gsub("[[:space:]]+"; " ")) as $tc
    | .parent_issue_url = $x.par | del(.dwt, .par)
    | .duplicate_of = (if $tc == "" then null else
        ([$t | to_entries[] | select(.key != $i) | .value
          | select((has("error") | not) and ($x.par == null or .par != $x.par) and ((.touches // "") | ascii_downcase | gsub("[[:space:]]+"; " ")) == $tc
                   and any((.dwt // [])[]; . as $d | $xd | any(. == $d))) | .ref] | .[0]) end) end] | .[]'
exit "$rc_all"
