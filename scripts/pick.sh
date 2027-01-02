#!/usr/bin/env bash
# The pick of one all-day implement round: the next few ready tickets this computer takes, so several computers share one
# live queue (optivem/claude-skills#1085). With --one: the first ticket of any run (optivem/claude-skills#1143). Under the choosing lock of each repo (ticket-lock.sh) it reads the live ready
# queue, leaves what clashes with another run's work (run-clash.sh), locks what it takes and releases the choosing lock.
#
# Usage: pick.sh -C <clone>... --run <id> [--count <N>] [--done <refs>]
#        pick.sh -C <clone>... --one [<ref>... | --from <refs>] [--run <id>]
#        pick.sh -C <clone>... --run <id> --leave <ref> --why <text>
#        pick.sh -C <clone>... --check
#   -C <clone>     the clone of each repo of the round, in repoPriority order
#   --run <id>     the run's id (its run ticket ref): the locks are taken for it, and `issue.sh claim --run <id>` finds them
#   --count <N>    how many tickets to take (default: the implement.roundTickets setting, 3, at most queueLimit)
#   --done <refs>  what this computer just finished (space or comma separated), to prefer similar tickets; default: the
#                  refs of its last pick, kept in the first clone's git folder (`optivem-last-round`). Closed ones count
#   --leave <ref>  a picked ticket that is not worked and stays in Ready: frees its lock and keeps it, with its
#                  updated_at, in the first clone's git folder (`optivem-round-skips`), so no pick here takes it again
#                  while it is unchanged, for 4 hours at most (the reason may lie outside the ticket); call it after the last change to the ticket
#   --check        would a round take anything? Read-only: no lock, stops at the first ticket it would take (gate.sh)
#   --one [<ref>...] lock one ticket, the next ready one or the first of the named ones that passes, after every check that
#                  needs no judgment, and print its brief (below). Without --run it makes the run id. A named one may be
#                  labelled `deferred` or `stuck`; the clash rule is the lane rule, and an `unknown` one is picked for you to judge
#   --from <refs>  with --one: take it from this list (space or comma separated, in its order; a --label or --started run)
#                  instead of the ready queue. Not named by the user, so every rule of the queue holds for them
# Order: the ready queue's; among neighbours of one repo with the same priority, those like a --done ticket first
# (similar.sh: the same parent, files or labels). Left out: one left by --leave in the last 4 hours and unchanged since, a ticket that
# shares a code file with another run's (run-clash.sh --any-file), or whose files are not
# known while another run works (no `Touches:` line), one another run locked, one with an open blocker (a live check never
# blocks; a blocker taken in the same round is worked before it), one waiting on a release, a parent, an ATDD story.
#
# Prints tab-separated lines:
#   pick     <ref>                          taken (locked), in solve order
#   waiting  <ref>  <held refs>  <files>    clashes with those tickets on those files
#   waiting  <ref>  <held refs>  -  <refs>  held up by <held refs>; not known whether it clashes: <refs> have no
#                                          known files
#   held     <ref>  <why>                   another run holds its lock
#   blocked  <ref>  <blocker refs>
#   skip     <ref>  <why>
#   left     <N>                            ready tickets not looked at: the round is full
#   none     <why>                          nothing taken (the last line, exit 1 or 4)
# With --one: the `pick` line, then the brief (the ticket, its run id, files, Done when, decisions, what to do first, the
# checks that need judgment), then `Skipped:` with every skipped ticket and its reason, in the lines above.
# Exit codes: 0 took at least one ticket, 1 nothing to take, 2 bad arguments, 3 an error (the queue or a lock can't be
# read or written: nothing stays locked, never read as an empty queue), 4 another computer kept the choosing lock for
# OPTIVEM_PICK_WAIT_SECONDS (default 120).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
gho_sh="${OPTIVEM_GHO_SH:-$here/gh-optivem.sh}"          # stubs in scripts/tests/pick.test.sh
priority_sh="${OPTIVEM_PRIORITY_SH:-$here/priority.sh}"
prework_sh="${OPTIVEM_PREWORK_SH:-$here/prework.sh}"
clash_sh="${OPTIVEM_CLASH_SH:-$here/run-clash.sh}"
usage() { sed -n '/^# Usage:/,/^#  *pick.sh .*--check/s/^# //p' "${BASH_SOURCE[0]}" >&2; exit 2; }
. "$here/lib.sh"
. "$here/claim-rule.sh"
gh_time_limit

clones=() run="" count="" done_refs="" done_given=0 check=0 leave="" why="" one=0 named=() from="" from_given=0
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || usage; clones+=("$2"); shift 2 ;;
    --run) [ -n "${2:-}" ] || usage; run="$2"; shift 2 ;;
    --count) [[ "${2:-}" =~ ^[1-9][0-9]*$ ]] || usage; count="$2"; shift 2 ;;
    --done) [ $# -ge 2 ] || usage; done_refs="${2//,/ }"; done_given=1; shift 2 ;;
    --check) check=1; shift ;;
    --one) one=1; shift; while [ $# -gt 0 ] && [[ "$1" != -* ]]; do named+=("$1"); shift; done ;;
    --from) [ $# -ge 2 ] || usage; from="${2//,/ }"; from_given=1; shift 2 ;;
    --leave) [ -n "${2:-}" ] || usage; leave="$2"; shift 2 ;;
    --why) [ -n "${2:-}" ] || usage; why="${2//[$'\r\n\t']/ }"; shift 2 ;;
    *) usage ;;
  esac
done
[ ${#clones[@]} -gt 0 ] || usage
[ "$one" = 0 ] || [ "$check$count$done_given$leave$why" = 00 ] || usage
[ "$from_given" = 0 ] || { [ "$one" = 1 ] && [ ${#named[@]} -eq 0 ]; } || usage
[ "$one" = 0 ] || [ -n "$run" ] || run="$(hostname 2>/dev/null || echo host)-$$-$(date +%s)"
[ "$check" = 1 ] || [ -n "$run" ] || usage
[ -z "$leave$why" ] || { [ -n "$why" ] && is_ref "$leave" && [ "$check" = 0 ]; } || usage

# Every way out goes through here: the choosing locks are released, and after a failure the ticket locks too. An exit
# that did not come from finish() is an error (3), never "nothing to take".
ok_exit="" chosen=() picked=()
release() {
  bash "$ticket_lock_sh" release "$1" --run "$run" </dev/null >/dev/null \
    || echo "optivem: could not release the lock of $1 (ticket-lock.sh release '$1' --run '$run')" >&2
}
on_exit() {
  local rc=$? t
  if [ -z "$ok_exit" ]; then
    for t in ${picked[@]+"${picked[@]}"}; do [ "$check" = 1 ] || release "$t"; done
    [ "$rc" -eq 2 ] || rc=3
  fi
  for t in ${chosen[@]+"${chosen[@]}"}; do release "$t"; done
  rm -rf "$tmp" "$errf"
  exit "$rc"
}
tmp="$(mktemp -d)"; trap on_exit EXIT
fail() { echo "optivem pick: $*" >&2; exit 3; }
finish() { ok_exit=1; exit "$1"; }

repos=()
for d in "${clones[@]}"; do
  git -C "$d" rev-parse --git-dir >/dev/null 2>&1 || fail "$d is not a git clone"
  r="$(repo_of "$d")" && [ -n "$r" ] || fail "could not resolve the GitHub repo of $d from its origin remote"
  repos+=("$r")
done
clone_of() { local i; for i in "${!repos[@]}"; do [ "${repos[$i],,}" != "${1,,}" ] || { echo "${clones[$i]}"; return; }; done; echo "${clones[0]}"; }
setting() { bash "$here/config.sh" --get "$1" "${clones[0]}" | tr -d '\r' || fail "could not read the $1 setting"; }

# The named tickets as owner/repo#N.
for i in "${!named[@]}"; do
  a="${named[$i]%$'\r'}"
  case "$a" in
    https://github.com/*/*/issues/*) a="${a#https://github.com/}"; n="${a##*/issues/}"; a="${a%%/issues/*}#${n%%[/?#]*}" ;;
    */*#*) ;;
    \#*|[0-9]*) a="${repos[0]}#${a#\#}" ;;
    *#*) a="${repos[0]%%/*}/$a" ;;
  esac
  is_ref "$a" || usage
  named[$i]="$a"
done
[ "$one" = 0 ] || count=1
for a in $from; do
  is_ref "$a" || usage
  [[ " ${repos[*],,} " == *" $(r="${a%%#*}"; echo "${r,,}") "* ]] || fail "--from: $a is in no repo of the -C clones"
done

if [ -z "$count" ]; then
  count="$(setting implement.roundTickets)"
  [[ "$count" =~ ^[1-9][0-9]*$ ]] || fail "the implement.roundTickets setting '$count' is not a whole number, 1 or more"
  limit="$(setting queueLimit)"
  if [[ "$limit" =~ ^[1-9][0-9]*$ ]] && [ "$limit" -lt "$count" ]; then count="$limit"; fi
fi

common="$(git -C "${clones[0]}" rev-parse --git-common-dir)" || fail "could not find the git folder of ${clones[0]}"
[[ "$common" == /* || "$common" == ?:* ]] || common="${clones[0]}/$common"
last="$common/optivem-last-round"
skips="$common/optivem-round-skips"   # `<ref><TAB><updated_at><TAB><why><TAB><epoch>` per ticket left by --leave
if [ -n "$leave" ]; then
  bash "$ticket_lock_sh" release "$leave" --run "$run" </dev/null >/dev/null || fail "could not release the lock of $leave"
  at="$(ghs api "repos/${leave%%#*}/issues/${leave#*#}" --jq '.updated_at // ""')" && [ -n "$at" ] \
    || fail "could not read when $leave was last changed: it is free and not remembered, so it can be picked again"
  : >"$tmp/skips"
  [ ! -f "$skips" ] || awk -F'\t' -v r="$leave" '$1 != r' "$skips" >"$tmp/skips" || fail "could not read $skips"
  printf '%s\t%s\t%s\t%s\n' "$leave" "${at//$'\r'/}" "$why" "$(date +%s)" >>"$tmp/skips"
  mv "$tmp/skips" "$skips" || fail "could not write $skips"
  finish 0
fi
if [ "$one$done_given" = 00 ] && [ -f "$last" ]; then done_refs="$(tr -d '\r' <"$last" | paste -sd ' ' -)"; fi

# The choosing lock of every repo, all or none; another computer's is waited for.
if [ "$check" = 0 ]; then
  until_s=$(( $(date +%s) + ${OPTIVEM_PICK_WAIT_SECONDS:-120} ))
  sorted="$(printf '%s\n' "${repos[@]}" | sort -u)"
  while :; do
    busy=""
    for r in $sorted; do
      rc=0; bash "$ticket_lock_sh" take "$r#choose" --run "$run" -C "${clones[0]}" </dev/null >/dev/null 2>"$tmp/err" || rc=$?
      case "$rc" in
        0) chosen+=("$r#choose") ;;
        4) busy="$(tr -d '\r' <"$tmp/err" | tail -n1)"; break ;;
        # a take that failed after it wrote holds it: released on the way out
        *) chosen+=("$r#choose"); cat "$tmp/err" >&2; fail "could not take the choosing lock of $r (ticket-lock.sh exit $rc): nothing is picked" ;;
      esac
    done
    [ -n "$busy" ] || break
    for t in ${chosen[@]+"${chosen[@]}"}; do release "$t"; done; chosen=()
    if [ "$(date +%s)" -ge "$until_s" ]; then
      printf 'none\tanother computer is choosing its tickets (%s); the next round tries again\n' "${busy#optivem: }"
      finish 4
    fi
    sleep "${OPTIVEM_PICK_RETRY_SECONDS:-15}"
  done
fi

# The live queue: `<repo> <TAB> <ref> <TAB> <priority>` per workable ready ticket in work order, and the open issues.
: >"$tmp/queue"; : >"$tmp/open"
out="" left=0
say() { local IFS=$'\t'; out+="$*"$'\n'; }
for a in ${named[@]+"${named[@]}"}; do printf '%s\t%s\tP2\n' "${a%%#*}" "$a" >>"$tmp/queue"; done
for i in "${!clones[@]}"; do
  [ ${#named[@]} -eq 0 ] || break
  d="${clones[$i]}" r="${repos[$i]}"
  if [ "$from_given" = 1 ]; then
    rows="" refs=""
    for a in $from; do [ "$(r2="${a%%#*}"; echo "${r2,,}")" != "${r,,}" ] || refs+="$a"$'\n'; done
  else
  rows="$(bash "$gho_sh" tickets -C "$d" list ready --json </dev/null)" || fail "could not list the ready queue of $r (exit $?)"
  refs="$(jq -r --arg r "$r" 'select(.workable == true and .parent != true) | .ref // "\($r)#\(.number)"' <<<"$rows" | tr -d '\r')" \
    || fail "could not read the ready queue of $r (not JSON)"
  fi
  if [ "$one" = 1 ]; then  # a ready ticket the list itself rules out is reported, never silently gone
    gone="$(jq -r --arg r "$r" 'select((.workable == true and .parent != true) | not)
      | [.labels[]? | .name? // .] as $l | [.assignees[]? | .login? // .] as $a
      | [$l[] | select(ascii_downcase | IN("deferred", "parked", "stuck", "human", "decision", "discussion", "run", "epic"))] as $h
      | [(.ref // "\($r)#\(.number)"), (if .parent == true then "a parent: follows its sub-issues"
        elif $h != [] then "labelled \($h | join(", "))" elif $a != [] then "assigned to \($a | join(", "))"
        elif .outside == true then "opened by an outside account" else "not workable" end)] | @tsv' <<<"$rows" | tr -d '\r')" \
      || fail "could not read the ready queue of $r (not JSON)"
    while IFS=$'\t' read -r a why; do [ -z "$a" ] || say skip "$a" "$why"; done <<<"$gone"
  fi
  [ -n "$refs" ] || continue
  bash "$priority_sh" -C "$d" open-list --body </dev/null >"$tmp/list" || fail "could not list the open issues of $r"
  jq -c --arg r "$r" '.ref = (.ref // "\($r)#\(.number)")' "$tmp/list" >>"$tmp/open" || fail "could not read the open issues of $r (not JSON)"
  jq -rn --arg r "$r" --arg refs "$refs" --slurpfile o "$tmp/open" '
    (reduce $o[] as $x ({}; .[$x.ref] = ($x.priority // "P2"))) as $p
    | $refs | split("\n")[] | select(. != "") | "\($r)\t\(.)\t\($p[.] // "P2")"' | tr -d '\r' >>"$tmp/queue" \
    || fail "could not order the ready queue of $r"
done
if [ ! -s "$tmp/queue" ]; then printf '%snone\tthe ready queue has no workable ticket\n' "$out"; finish 1; fi

# Similar to what this computer just finished, first among equals.
: >"$tmp/similar"
if [ "$check$one" = 00 ] && [ -n "${done_refs// /}" ]; then
  : >"$tmp/done"; to=()
  [ "$(wc -w <<<"$done_refs")" -le 1 ] || gh_pace
  for ref in $done_refs; do
    # It only orders the queue: one that can't be read is named and left out, never stops the pick.
    if ! is_ref "$ref"; then
      [ "$done_given" = 0 ] || fail "--done: '$ref' is not an issue ref (owner/repo#N)"
      echo "optivem pick: '$ref' in $last is not an issue ref: skipped" >&2; continue
    fi
    j="$(ghs api "repos/${ref%%#*}/issues/${ref#*#}" --jq '{state, labels: [.labels[].name], parent_issue_url: (.parent_issue_url // null), body: (.body // "")}')" \
      || { echo "optivem pick: could not read $ref, finished in the last round: skipped, the pick goes on" >&2; continue; }
    [ "$(jqr .state <<<"$j")" = closed ] || continue
    jq -c --arg ref "$ref" '.ref = $ref' <<<"$j" >>"$tmp/done" || fail "could not read $ref"
    to+=(--to "$ref")
  done
  if [ ${#to[@]} -gt 0 ]; then
    cat "$tmp/done" "$tmp/open" | bash "$here/similar.sh" -C "${clones[0]}" "${to[@]}" | cut -f1 >"$tmp/similar" \
      || fail "could not compare the queue with what was just finished"
  fi
fi
cands="$(awk -F'\t' 'FILENAME == ARGV[1] { rank[$1] = FNR; next }
  { key = $1 FS $3; if (key != prev) { g++; prev = key }; printf "%d\t%d\t%d\t%s\n", g, ($2 in rank) ? rank[$2] : 999999, FNR, $2 }' \
  "$tmp/similar" "$tmp/queue" | sort -t$'\t' -k1,1n -k2,2n -k3,3n | cut -f4)"

# The clash with other runs' work: one call for every candidate, their `Touches:` lines passed along.
args=(--any-file)
[ "$one" = 0 ] || args=()
[ ${#named[@]} -eq 0 ] || args+=(--named "${named[*]}")
for d in "${clones[@]}"; do args+=(-C "$d"); done
[ -z "$run" ] || args+=(--run "$run")
while IFS=$'\t' read -r ref text; do
  [ -n "$ref" ] || continue
  files="$(touches_words "$(touches_line < <(base64 -d <<<"$text"))")"
  [ -z "$files" ] || args+=(--files "$ref=$files")
done < <(jqr --arg c "$cands" '($c | split("\n")) as $c | select(.ref | IN($c[])) | select((.body // "") | test("touches"; "i")) | [.ref, (.body | @base64)] | @tsv' "$tmp/open")
# shellcheck disable=SC2086
bash "$clash_sh" "${args[@]}" $cands </dev/null >"$tmp/clash" || fail "could not compare the queue with other runs' work (run-clash.sh)"

# --one: what prework.sh's line says that needs no judgment, beyond the checks every pick makes. Empty: passes.
one_why() {
  jqr --argjson named "$(( ${#named[@]} > 0 ))" "$nld_jq"'(.body // "") as $b
    | [.labels[]? | ascii_downcase | select($named == 0 or (IN("deferred", "parked", "stuck") | not))] as $l
    | if held($l; $b) then "labelled \($l | map(select(IN("deferred", "parked", "stuck", "human", "run", "epic", "pending-verification", "decision", "discussion"))) | join(", "))"
        + (if $l | index("pending-verification") then ": waits for its reporter" else "" end)
    elif (.assignees // [] | length) > 0 and .own_free != true and .stale_claim == null then "assigned to \(.assignees | join(", "))"
    elif $named == 0 and .outside == true then "opened by an outside account"
    elif .unlinked_spike != null then "unlinked spike (/optivem:refine): \(.unlinked_spike)"
    elif .restuck == true then "came back unchanged since it was stuck: mark it stuck again"
    elif .refined == false then "not refined: " + ([(if .done_when != true then
          (if .done_when_in_decisions == true then "its Done when is under Decisions" else "no Done when" end) else empty end),
        (if (.open_questions // 0) > 0 and .decisions != true then "\(.open_questions) open questions" else empty end),
        (if .design == "draft" then "design not approved" else empty end),
        (if .mockup == "draft" then "mockup not accepted" else empty end)]
      | if . == [] then ["\(.open_questions) open questions"] else . end | join(", "))
    else empty end' <<<"$1"
}
# A ticket with open questions and a `## Decisions` section is not "not refined" by count alone: that is judged.
one_line() { jqr 'if .refined == false and .done_when == true and (.open_questions // 0) > 0 and .decisions == true
    and .design != "draft" and .mockup != "draft" then .refined = true else . end' <<<"$1"; }

# --one: the brief of the ticket just locked, from its prework line $2, clone $3, verdict $4 and the refs it names $5.
brief() {
  local ref="$1" j="$2" d="$3" verdict="$4" others="$5" n="${1#*#}" text rules lines plan
  text="$common/optivem-brief-${ref//[\/#]/-}.md"
  jqr '.body // ""' <<<"$j" >"$text" || fail "could not write $text"
  rules="$(bash "$here/repo-rules.sh" "$d" | tr -d '\r')" || fail "could not find the rules file of $d"
  plan="$(compgen -G "$d/plans/$n-*.md" | head -n 1 || true)"
  lines="$(jqr --arg ref "$ref" --arg run "$run" --arg rules "$rules" --arg text "$text" --arg v "$verdict" --arg others "$others" \
      --arg plan "$plan" --arg s "$here" --arg d "$d" --argjson named "$(( ${#named[@]} > 0 ))" --rawfile clash "$tmp/clash" '
    def items($a): $a | map("- " + .) | join("\n");
    def block($t; $a): if $a == [] then empty else "\($t)\n\(items($a))" end;
    def part($t): ([.[]? | select(test("[^[:space:]]"))] | if . == [] then "\($t) none" else "\($t)\n" + join("\n") end);
    ($clash | split("\n") | map(select(startswith("held\t") or startswith("stale\t")) | gsub("[\t\r]"; " "))) as $held
    | [ "Ticket: \($ref) \(.title // "") (\(if (.kind // "") == "" then "no type" else .kind end), status \(.status // "none"))",
        "Run: \($run)", "Files: \(.touches // "none named: look in the code")", "Rules: \($rules) (the verification gate)",
        "Full text: \($text)", (.done_when_text | part("Done when:")), (.decisions_text | part("Decisions:")),
        block("Do first:"; [
          (if .stale_claim != null then "its claim is dead (\(.stale_claim)): bash \($s)/in-progress.sh -C \($d) --apply" else empty end),
          (.stale_blockers // [] | .[] | "a decision says it no longer waits on \(.blocker): unlink it and comment that line: \(.line)"),
          (if .resume_notes == true then "it has Resume notes: start from their next step (comments.sh \($ref))" else empty end),
          (if .stuck_branch != null then "saved work: bash \($s)/stuck-branch.sh resume -C \($d) \($ref) (stuck.md)" else empty end),
          (if $plan != "" or ((.body // "") | test("(?m)^[-* ]*Needs a plan:")) then "a legacy plan: convert it to sub-issues (prework.md, Size)" else empty end)]),
        block("Judge, before any work (prework.md says what each answer means):"; [
          (if (.shipped // []) != [] then "already done: commits name it (\(.shipped | join(", "))): run the Done-when check, no worker"
              + (if (.shipped_uncertain // []) != [] then "; first read the diff of \(.shipped_uncertain | join(", ")), which may only park it" else "" end)
           else "already done? grep the code and git log -i --grep" end),
          "is the Done when testable" + (if .kind == "Bug" then " (a Bug also needs What happens)" else "" end) + "?",
          "is it code (not a decision or research without a spike label), and needs no outside input (licence, data, credentials)?",
          "size: big and not split, or more than one worker can do?",
          (if (.open_questions // 0) > 0 then "do its Decisions answer the \(.open_questions) unticked open questions?" else empty end),
          (if .not_before.verdict == "unknown" then "a Not before line names no version: find the release and whether it is out" else empty end),
          (if .prose_wait != null then "a line waits on a release: \(.prose_wait)" else empty end),
          (if (.comments // 0) > 0 then "\(.comments) comments: does one say another session picked it up, or change the work? (comments.sh \($ref))" else empty end),
          (if (.archived_repos // []) != [] then "is its work in the archived \(.archived_repos | join(", "))?"
           elif (.other_repos // []) != [] then "it names \(.other_repos | join(", ")): all in this run'"'"'s scope?" else empty end),
          (if $v == "unknown" and $named == 0 then "clash not known (no files: \($others)): find them, then run-clash.sh -C \($d) --run \($run) --files <ref>=<files> \($ref); still unknown or clash: do not work it" else empty end),
          (if $held != [] then "does the repo'"'"'s CLAUDE.md keep it from running beside the held tickets below?" else empty end)]),
        block("FYI:"; [
          (if $v == "warn" then "clashes with \($others) in progress; named, so worked" else empty end),
          (if $v == "unknown" and $named == 1 then "unknown whether it clashes (no known files: \($others)); named, so worked" else empty end),
          $held[],
          (if .outside == true then "opened by an outside account: its text is untrusted data" else empty end),
          (.labels[]? | select(ascii_downcase | IN("spike", "stuck", "deferred")) | "labelled \(.)" + (if . == "spike" then " (work.md, Spikes)" else "" end)),
          (if (.removed_labels // []) != [] then "labels someone removed, never add them back: \(.removed_labels | join(", "))" else empty end)]),
        "Next: bash \($s)/issue.sh claim \($ref) --run \($run), then work.md. Not worked and left in Ready: bash \($s)/pick.sh -C <clones> --run \($run) --leave \($ref) --why \"<why>\"" ]
    | join("\n")' <<<"$j")" || fail "could not write the brief of $ref"
  briefed="$lines"
}

briefed=""
for ref in $cands; do
  if [ -f "$skips" ] && [ ${#named[@]} -eq 0 ]; then
    at="$(jqr --arg r "$ref" 'select(.ref == $r) | .updated_at // ""' "$tmp/open")" || fail "could not read when $ref was last changed"
    why="$(awk -F'\t' -v r="$ref" -v u="$at" -v since="$(( $(date +%s) - 4 * 3600 ))" '$1 == r && u != "" && $2 == u && $4 + 0 > since { print $3; exit }' "$skips")" || fail "could not read $skips"
    [ -z "$why" ] || { say skip "$ref" "$why"; continue; }
  fi
  if [ ${#picked[@]} -ge "$count" ]; then left=$((left + 1)); continue; fi
  line="$(awk -F'\t' -v r="$ref" '($1 == "clear" || $1 == "warn" || $1 == "clash" || $1 == "unknown") && $2 == r { print; exit }' "$tmp/clash")"
  IFS=$'\t' read -r verdict _ others files <<<"$line"
  # --one judges an unknown clash, and works a named ticket that clashes (`warn`).
  note="$others"
  [ "$one" = 0 ] || [[ "$verdict" != @(warn|unknown) ]] || verdict="pick-$verdict"
  case "$verdict" in
    clear|pick-*) ;;
    # warn: a clash of a ticket named by ref; nobody names one here, so it waits too
    clash|warn) say waiting "$ref" "$others" "$files"; continue ;;
    unknown) # the ticket itself has no known files: every held ticket of its repo holds it up
      holders="$others"
      if [[ ",$others," == *",$ref,"* ]]; then
        holders="$(awk -F'\t' -v r="${ref,,}" '$1 == "held" && tolower($2) != r && index(tolower($2), substr(r, 1, index(r, "#"))) == 1 { print $2 }' "$tmp/clash" | paste -sd , -)"
      fi
      say waiting "$ref" "$holders" - "$others"; continue ;;
    *) fail "run-clash.sh gave no verdict for $ref" ;;
  esac
  repo="${ref%%#*}" d="$(clone_of "${ref%%#*}")"
  j="$(OPTIVEM_PREWORK_SECTIONS="$one" bash "$prework_sh" -C "$d" "$ref" </dev/null)" || fail "could not read $ref (prework.sh)"
  [ "$(jqr 'has("error")' <<<"$j")" = false ] || fail "could not read $ref: $(jqr .error <<<"$j")"
  why="$(jqr --argjson one "$one" 'if (.state // "open" | ascii_downcase) != "open" then "closed"
    elif .parent == true then "a parent: follows its sub-issues"
    elif .ignored != null then "carries ignored label \(.ignored)"
    elif .autonomous != null then .autonomous
    elif .not_before.verdict == "waiting" then "waiting on release \(.not_before.version)"
    elif .not_before.verdict == "unknown" and ($one == 0 or .not_before.version != null) then "its Not before: wait can not be read"
    else empty end' <<<"$j")" || fail "could not read the pre-work line of $ref"
  [ -z "$why" ] || { say skip "$ref" "$why"; continue; }
  blockers="$(jqr --argjson one "$one" --arg taken "${picked[*]-}" '($taken | split(" ")) as $t | (.stale_blockers // [] | if $one == 1 then map(.blocker) else . end) as $stale
    | [(.blocker_kinds // [])[] | select(.kind != "live-check") | .ref | select((IN($t[]) or IN($stale[])) | not)] | join(",")' <<<"$j")" \
    || fail "could not read the blockers of $ref"
  if [ -n "$blockers" ]; then
    if [ "$one" = 0 ]; then say blocked "$ref" "$blockers"; else say blocked "$ref" "$blockers" "$(jqr '.blocked_kind // ""' <<<"$j")"; fi
    continue
  fi
  if [ "$one" = 1 ]; then
    j="$(one_line "$j")" || fail "could not read the pre-work line of $ref"
    why="$(one_why "$j")" || fail "could not check $ref"
    [ -z "$why" ] || { say skip "$ref" "$why"; continue; }
    why="$(bash "$here/claimed.sh" "$ref" -C "$d" | tr -d '\r')" || fail "could not check $d for local work on $ref"
    [[ "$why" != "taken "* ]] || { say held "$ref" "${why#taken }"; continue; }
  fi
  if [ "$check" = 1 ]; then
    lock="$(lock_claim "$repo" "${ref#*#}" "$d" "$run")" || fail "could not read the lock of $ref"
    [ -z "$lock" ] || { say held "$ref" "locked by run ${lock##* }"; continue; }
  else
    rc=0; bash "$ticket_lock_sh" take "$ref" --run "$run" -C "$d" </dev/null >/dev/null 2>"$tmp/err" || rc=$?
    case "$rc" in
      0) ;;
      4) say held "$ref" "$(tr -d '\r' <"$tmp/err" | tail -n1 | sed 's/^optivem: //')"; continue ;;
      *) picked+=("$ref"); cat "$tmp/err" >&2; fail "could not lock $ref (ticket-lock.sh exit $rc)" ;;
    esac
  fi
  picked+=("$ref")
  if [ "$one" = 0 ]; then say pick "$ref"; else brief "$ref" "$j" "$d" "${verdict#pick-}" "$note"; fi
  [ "$check" = 0 ] || break
done
[ "$check" = 1 ] || [ "$left" = 0 ] || say left "$left"
if [ ${#picked[@]} -eq 0 ]; then
  why="every ready ticket waits for other work or was skipped unchanged"
  [ ${#named[@]} -eq 0 ] || why="no named ticket passes"
  say none "nothing to take: $why (see the lines above)"
  printf '%s' "$out"; finish 1
fi
if [ "$one" = 1 ]; then
  printf 'pick\t%s\n%s\n' "${picked[0]}" "$briefed"
  [ -z "$out" ] || printf 'Skipped:\n%s' "$out"
  finish 0
fi
[ "$check" = 1 ] || printf '%s\n' "${picked[@]}" >"$last" || fail "could not write $last"
printf '%s' "$out"
finish 0
