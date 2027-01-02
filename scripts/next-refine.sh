#!/usr/bin/env bash
# The tickets /optivem:refine takes next (optivem/claude-skills#367): one rule for refine and triage, so the two can't
# drift apart. The backlog's (and no-status board items') workable tickets, by priority label (P0 first, none counts as P2), then oldest
# (in the order of gh optivem tickets when it gives one: the in-flight epic's sub-issues before another epic's, optivem/claude-skills#805), cut to
# --top or the `refineLimit` setting (null: all). A cheap first pass (optivem/claude-skills#437) drops, before any full
# read, the split parents (open sub-issues) and the tickets blocked by an open issue that is not a candidate of this run,
# directly or through a candidate that is itself dropped: one REST read per candidate (its dependency and sub-issue
# counts), plus its blocked-by list only when it has blockers. These reads run for at most 4 candidates at once
# (optivem/claude-skills#906), one call at a time per candidate; with each-repo.sh's cap of 7 repos that is at most 28
# requests at once, under GitHub's limit of 100 concurrent requests. The cut comes after the drop. Whether an open blocker
# blocks is the shared blocker-kind rule (blocker-kind.sh, optivem/claude-skills#812): a queue wait (Ready or In progress,
# a chain, optivem/claude-skills#736) and a live check never block; a repo outside the run (this clone's repo plus
# --run-repos) is the rule's `outside`.
# Usage: next-refine.sh [-C <dir>] [--top <N>] [--with-skipped] [--to-target] [--skip-unchanged] [--started] [--postponed] [--run-repos <list>]
#   -C <dir>    the clone (default: the current directory)
#   --top <N>   at most N tickets (overrides refineLimit)
#   --with-skipped  also print the dropped tickets, after the others, with a 4th column: "skipped: <reason>"
#   --to-target only what is needed to fill the ready queue to the `readyTarget` setting (optivem/claude-skills#489):
#               the cut is readyTarget minus the ready count (`gh-optivem.sh tickets list ready`; a smaller --top or refineLimit
#               wins). A full queue prints nothing and reads no ticket (stderr: "ready queue full (N of T)"). When
#               the repo isn't attached (gh optivem tickets exit 5) the ready queue can't be counted: the cut is readyTarget.
#   --started   (optivem/claude-skills#808) only the started work: the candidates that `started.sh --refs --kind refine`
#               lists (the started epics' open sub-issues to refine, in-flight epic first); the rest are dropped before any read
#   --postponed (optivem/claude-skills#1073) the user asked for the postponed questions: a ticket waiting for them is a
#               candidate like any other (never `unchanged`). Without it such a ticket (every unanswered question is marked
#               `(later <date>)`, `issue-body.sh --later`) is no candidate; --with-skipped lists it with a 4th column
#               `waiting` and a 5th, its questions (as for `unchanged`)
#   --run-repos <owner/repo,...>  the other repos of the run (optivem/claude-skills#927): a queue wait there does not block
#   --skip-unchanged  (optivem/claude-skills#547) set aside the candidates whose title, body and comment count are the
#               same as when refine last stored them (`fingerprints.sh unchanged --skill refine`; labels, assignees and
#               status don't count; one `priority.sh open-list --body` read, no call per ticket). One that waits for
#               nobody (a Done when, no stored or open question, no draft design, no `Not before:` line, no open blocker
#               or sub-issue) stays a candidate (optivem/claude-skills#962). The others skip the
#               per-candidate reads and the cut, and are printed last with a 4th column `unchanged` and a 5th, the
#               questions stored for them (a JSON array of {"s": "later|deferred|open", "t": text}). A list or
#               fingerprint read that fails sets nothing aside (stderr says so).
# A ticket with a `Not for implement: <what it waits for>` line (optivem/claude-skills#1077) is no candidate while its
# fingerprint is the one refine stored (with or without --skip-unchanged or --postponed); --with-skipped lists it as
# `waiting` (5th column: [{"s": "not-for-implement", "t": <what it waits for>}]). Changed, or none stored, or the
# fingerprints unreadable (stderr says so): a candidate like any other.
# A ticket that waits for the user to accept a mockup or decisions page (optivem/claude-skills#1051: an unticked, unanswered
# `## Open questions` line `Accept the mockup page? ...` / `Accept the decisions page? ...`, or a stored pending question
# that names such a page) stays a candidate: never dropped or set aside. Not with --to-target (nobody there to accept).
# With --to-target (an unattended prepare run) a mockup still to be prepared (`Mockup status: draft`, no page line, no
# `Not built:` line in the section) stays a candidate despite its open questions (the optivem/claude-skills#1009 review).
# A ticket with an open mockup comment (`Mockup status: draft` and an unticked `- [ ] Mockup comment (...)` line in the
# section, optivem/claude-skills#1144) is printed first, in every mode: never cut, dropped or set aside, and printed also
# when the ready queue is full.
# Source: `gh-optivem.sh tickets list intake --json` (optivem/claude-skills#387: the Backlog issues plus the open issues with no
# native status); when it exits 5 (repo not attached), `priority.sh open-list` instead, which has no status, so tickets
# already refined are not dropped here. A ticket with unticked `## Open questions` items that no `## Decisions` line
# answers waits for the sitting's topics (topics.sh, /optivem:refine) and is dropped here (optivem/claude-skills#565); one
# whose questions were all put off, or with a `Not for implement:` line, is listed as `waiting` instead (above).
# Output, tab-separated, one line per ticket: <owner/repo#N>  <priority>  <title> (an unchanged one: + `unchanged` + its questions). None: no output, exit 0. Reasons:
# "split parent (N open sub-issues)", "blocked by <owner/repo#M>" (an open issue outside the run), "blocked by <ref>,
# itself skipped" (a dropped candidate), "deferred" (labelled `deferred` or the old `parked`: never a candidate, never
# read, listed after the first pass's skips, optivem/claude-skills#610). A `stuck` ticket (implement tried and couldn't,
# optivem/claude-skills#624) is a candidate: refine resolves it and removes the label, unless another label holds it.
# A run log (`Implement run <YYYY-MM-DD>`, also `Refine run` / `Unblock run`, from before the `run` label) is never a
# candidate and is not listed (optivem/claude-skills#577): triage proposes closing it.
# Exit codes: 0 ok, 1 error (a script failed: the message says which), 2 bad arguments.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bk_defs="$(bash "$here/blocker-kind.sh" jq)"  # the shared blocker-kind rule (optivem/claude-skills#812)
usage() { sed -n '14,46p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
gh_time_limit
gho_sh="${OPTIVEM_GHO_SH:-$here/gh-optivem.sh}"          # stubs in scripts/tests/next-refine.test.sh
priority_sh="${OPTIVEM_PRIORITY_SH:-$here/priority.sh}"
fingerprints_sh="${OPTIVEM_FINGERPRINTS_SH:-$here/fingerprints.sh}"
started_sh="${OPTIVEM_STARTED_SH:-$here/started.sh}"

dir=. top="" skipped=false totarget=false skipunch=false started=false postponed=false run_repos=""
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage ;;
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --top) [ -n "${2:-}" ] || usage; top="$2"; shift 2 ;;
    --with-skipped) skipped=true; shift ;;
    --to-target) totarget=true; shift ;;
    --skip-unchanged) skipunch=true; shift ;;
    --started) started=true; shift ;;
    --postponed) postponed=true; shift ;;
    --run-repos) [ -n "${2:-}" ] || usage; run_repos="$2"; shift 2 ;;
    *) usage ;;
  esac
done
if [ -z "$top" ]; then
  top="$(bash "$here/config.sh" --get refineLimit "$dir" | tr -d '\r')" || die "could not read the refineLimit setting (config.sh failed)"
  [ "$top" != null ] || top=""
fi
[ -z "$top" ] || [[ "$top" =~ ^[1-9][0-9]*$ ]] || { echo "optivem: '$top' is not a count of tickets (a whole number, 1 or more)" >&2; exit 2; }

# The open mockup comments of an `open-list --body` file $1, one candidate line each (optivem/claude-skills#1144).
comment_lines() {
  local th
  th="$(ticket_headings "$dir")" || die "could not read the headings setting"
  jq -r -s --argjson th "$th" --arg r "$repo" "$body_defs"'
    .[] | select(.body != null and ((.labels // []) | map(ascii_downcase) | any(IN("deferred", "parked", "human", "run")) | not))
    | lines as $l | (section($l; "mockup") | map(norm | select(. != ""))) as $m
    | select((($m[0] // "") | test("^mockup status:[[:space:]]*draft")) and any($m[]; test("^- \\[ \\] mockup comment [(]")))
    | [(.ref // "\($r)#\(.number)"), .priority, .title] | @tsv' "$1" | tr -d '\r'
}

# --to-target: the room left in the ready queue caps the cut; a full queue stops here, before any ticket is read.
if $totarget; then
  target="$(bash "$here/config.sh" --get readyTarget "$dir" | tr -d '\r')" || die "could not read the readyTarget setting (config.sh failed)"
  [[ "$target" =~ ^[1-9][0-9]*$ ]] || die "the readyTarget setting '$target' is not a count of tickets (a whole number, 1 or more)"
  ready="$(bash "$gho_sh" tickets -C "$dir" list ready)"; rc=$?
  case "$rc" in
    0) n="$(tr -d '\r' <<<"$ready" | grep -c .)" ;;
    5) n=0 ;;
    *) die "could not count the ready queue (gh optivem tickets exit $rc)" ;;
  esac
  room=$((target - n))
  if [ "$room" -le 0 ]; then
    echo "ready queue full ($n of $target)" >&2
    lst="$(mktemp)"; trap 'rm -f "$lst"' EXIT
    bash "$priority_sh" -C "$dir" open-list --body --out "$lst" >/dev/null || die "could not read the open issues (priority.sh open-list failed)"
    repo="$(repo_of "$dir")" || die "could not resolve the repo of '$dir' from its origin remote"
    comment_lines "$lst" || die "could not read the ticket bodies (jq failed)"
    exit 0
  fi
  [ -n "$top" ] && [ "$top" -le "$room" ] || top="$room"
fi

# One `priority.sh open-list --body` read (no call per ticket) serves the checks below. It runs beside the intake list
# (optivem/claude-skills#1136); the counts file saves the per-candidate reads of the first pass.
lst="$(mktemp)"; trap 'wait; rm -f "$lst" "$lst.counts"' EXIT
OPTIVEM_COUNTS_OUT="$lst.counts" bash "$priority_sh" -C "$dir" open-list --body --out "$lst" >/dev/null 2>&1 & lpid=$!
out="$(bash "$gho_sh" tickets -C "$dir" list intake --json)"; rc=$?
case "$rc" in
  0) ;;
  5) out="$(bash "$priority_sh" -C "$dir" open-list)" || die "could not list the open issues (priority.sh open-list failed); the board gave exit $rc" ;;
  *) die "could not list the backlog and the no-status items (gh optivem tickets exit $rc)" ;;
esac
out="$(tr -d '\r' <<<"$out")"
[ -n "$out" ] || exit 0
repo="$(repo_of "$dir")" || die "could not resolve the repo of '$dir' from its origin remote"
# A stuck ticket is not workable for implement, but it is refine's: unassigned or own_free (claim-rule.sh), not outside, and no other holding label.
cands="$(jq -c -s --arg r "$repo" 'def stuck_only: ((.labels // []) | map(ascii_downcase)) as $l
    | ($l | index(["stuck"])) != null and ($l | any(IN("deferred", "parked", "human", "run", "decision", "discussion")) | not)
      and .outside != true and (((.assignees // []) | length) == 0 or .own_free == true);
  def run_log: (.title // "") | test("^(implement|refine|unblock) run [0-9]{4}-[0-9]{2}-[0-9]{2}"; "i");
  map(select((.workable == true or stuck_only) and ((.labels // []) | map(ascii_downcase) | index(["run"]) | not) and (run_log | not))) | sort_by([(.order // 0), .priority, .created_at]) | .[]
  | {ref: (.ref // "\($r)#\(.number)"), priority, title}' <<<"$out" | tr -d '\r')" \
  || die "could not read the ticket list (jq failed)"
# --started: only the started work (optivem/claude-skills#808), the one shared rule of started.sh.
if $started; then
  keep="$(bash "$started_sh" -C "$dir" --refs --kind refine | tr -d '\r')" || die "could not read the started work (started.sh failed)"
  cands="$(jq -c -s --arg k "$keep" '($k | split("\n") | map(select(. != ""))) as $keep | .[] | select(.ref as $r | $keep | index($r))' <<<"$cands" | tr -d '\r')" \
    || die "could not read the ticket list (jq failed)"
fi
# The deferred tickets: never candidates (not workable), listed with --with-skipped so refine can name them.
deferred=""
if $skipped; then
  deferred="$(jq -r -s --arg r "$repo" 'sort_by([.priority, .created_at]) | .[]
    | select(.workable != true and .outside != true and ((.labels // []) | map(ascii_downcase) | any(IN("deferred", "parked"))))
    | [(.ref // "\($r)#\(.number)"), .priority, .title, "skipped: deferred"] | @tsv' <<<"$out" | tr -d '\r')" \
    || die "could not read the ticket list (jq failed)"
fi
[ -n "$cands" ] || { [ -z "$deferred" ] || printf '%s\n' "$deferred"; exit 0; }

haslist=false
wait "$lpid" && haslist=true

# Open mockup comments go first and leave the candidates: no cut, no drop (optivem/claude-skills#1144).
if $haslist; then
  commented="$(comment_lines "$lst")" || die "could not read the ticket bodies (jq failed)"
  if [ -n "$commented" ]; then
    refs_c="$(cut -f1 <<<"$commented")"
    first="$(jq -r -s --arg c "$refs_c" '($c | split("\n")) as $c | .[] | select(.ref as $r | any($c[]; . == $r)) | [.ref, .priority, .title] | @tsv' <<<"$cands" | tr -d '\r')" \
      || die "could not read the ticket list (jq failed)"
    [ -z "$first" ] || printf '%s\n' "$first"
    cands="$(jq -c -s --arg c "$refs_c" '($c | split("\n")) as $c | .[] | select(.ref as $r | any($c[]; . == $r) | not)' <<<"$cands" | tr -d '\r')" \
      || die "could not read the ticket list (jq failed)"
  fi
fi

# How a ticket body is read: its lines, a section under a heading, and the bullet forms.
# The repo's own heading names (the `headings` setting, optivem/claude-skills#1071) are read as the English ones.
th="$(ticket_headings "$dir")" || die "could not read the headings setting"

# The stored fingerprints, read once: for --skip-unchanged, and for the `Not for implement:` tickets, which wait until
# they change (optivem/claude-skills#1077).
fpall="" fpok=false
if $haslist && { $skipunch || grep -qi 'not for implement:' "$lst"; }; then
  if fpall="$(bash "$fingerprints_sh" unchanged --skill refine -C "$dir" --list "$lst" 2>/dev/null | tr -d '\r')"; then fpok=true; fi
fi
$fpok || { ! $skipunch && ! grep -qi 'not for implement:' "$lst"; } \
  || echo "optivem: could not read the stored fingerprints: no candidate is set aside as unchanged or not for implement" >&2
same="$(jq -r .number <<<"$fpall" | tr -d '\r')" || die "could not read the fingerprints (jq failed)"

# Tickets whose questions wait for the sitting's topics (optivem/claude-skills#565): refine --unattended wrote unticked
# `## Open questions` items that no `## Decisions` line answers; every pass would re-read them, so they are dropped here.
# The rule is prework.sh's open_questions. A list that can't be read drops nothing.
# A page wait is not dropped (optivem/claude-skills#1051): its page is built and accepted with the candidate.
pages="" waitq="" asked=""
if $haslist; then
  unanswered="$(jq -r -s --argjson th "$th" --arg same "$same" "$body_defs$nfi_jq"'
    ($same | split("\n")) as $same
    | .[] | select(.body != null) | lines as $l
    | (.body | not_for_implement) as $nfi | (.number | tostring) as $num
    | if $nfi != null and any($same[]; . == $num) then "\(.number) nfi \([{s: "not-for-implement", t: $nfi}] | tojson)"
      else unanswered_items($l) as $items | ($items | map(.n)) as $q
    | select($q | length > 0)
    | (section($l; "mockup") | map(norm | select(. != ""))) as $m
    | "\(.number) \(if any($q[]; test("^accept the (mockup|decisions) page")) then "page"
        elif all($items[]; .later) then "later \($items | map({s: "later", t}) | tojson)"
        elif (($m[0] // "") | test("^mockup status:[[:space:]]*draft")) and (any($m[]; test("^not built:")) | not) then "build"
        else "wait" end)" end' "$lst" | tr -d '\r')" \
    || die "could not read the ticket bodies (jq failed)"
  $totarget || pages="$(awk '$2 == "page" { print $1 }' <<<"$unanswered")"
  # "page": the user is asked (a plain run). "build": only an unattended run can prepare it (--to-target).
  # "later": every question was put off; listed as waiting, or a candidate with --postponed (optivem/claude-skills#1073).
  # "nfi": a `Not for implement:` ticket nobody changed since; listed as waiting, also with --postponed.
  ! $postponed || asked="$(awk '$2 == "later" { print $1 }' <<<"$unanswered")"
  if $skipped; then
    # The lines go to jq as a file, never as an argument (Windows' command-line limit, optivem/claude-skills#845).
    uf="$(mktemp)"; if command -v cygpath >/dev/null 2>&1; then uf="$(cygpath -m "$uf")"; fi
    printf '%s\n' "$unanswered" >"$uf"
    waitq="$(jq -r -s --arg r "$repo" --arg pp "$postponed" --rawfile u "$uf" '
      ($u | split("\n") | map(capture("^(?<n>[0-9]+) (?<k>later|nfi) (?<q>.*)$") | select(.k == "nfi" or $pp != "true")
        | {key: .n, value: .q}) | from_entries) as $w
      | .[] | select((.ref | sub("#.*"; "")) == $r) | $w[.ref | sub(".*#"; "")] as $q | select($q != null)
      | [.ref, .priority, .title, "waiting", $q] | @tsv' <<<"$cands" | tr -d '\r')" \
      || { rm -f "$uf"; die "could not read the ticket list (jq failed)"; }
    rm -f "$uf"
  fi
  waiting="$(awk -v tt="$totarget" -v pp="$postponed" 'NF && ($2 == "wait" || $2 == "nfi" || ($2 == "later" && pp != "true") || ($2 == "page" && tt == "true") || ($2 == "build" && tt != "true")) { print $1 }' <<<"$unanswered")"
  if [ -n "$waiting" ]; then
    cands="$(jq -c -s --arg r "$repo" --arg w "$waiting" '($w | split("\n") | map(select(. != "") | tonumber)) as $n
      | .[] | select(((.ref | sub("#.*"; "")) == $r and (.ref | sub(".*#"; "") | tonumber | IN($n[]))) | not)' <<<"$cands" | tr -d '\r')" \
      || die "could not read the ticket list (jq failed)"
  fi
fi
# The lines after the candidates: the skipped deferred ones, the waiting ones, the unchanged ones.
unch=""
rest_lines() { local x; for x in "$deferred" "$waitq" "$unch"; do [ -z "$x" ] || printf '%s\n' "$x"; done; }
[ -n "$cands" ] || { rest_lines; exit 0; }

# --skip-unchanged: set aside what refine already checked and nobody changed since (no call per ticket).
if $skipunch; then
  if $fpok; then
    fp="$fpall"
    # Asked for (--postponed): a postponed ticket is checked again, never `unchanged`.
    if [ -n "$fp" ] && [ -n "$asked" ]; then
      fp="$(jq -c --arg a "$asked" '($a | split("\n") | map(select(. != "") | tonumber)) as $an
        | select(.number as $n | any($an[]; . == $n) | not)' <<<"$fp" | tr -d '\r')" \
        || die "could not read the fingerprints (jq failed)"
    fi
    # A page wait is never `unchanged` (optivem/claude-skills#1051): on the ticket (above) or in a stored question.
    if [ -n "$fp" ] && ! $totarget; then
      fp="$(jq -c --arg p "$pages" '($p | split("\n") | map(select(. != "") | tonumber)) as $pn
        | select((.number as $n | any($pn[]; . == $n))
            or any(.questions[]?; .s != "deferred" and (.t | test("(mockup|decisions|before/after) page"; "i"))) | not)' <<<"$fp" | tr -d '\r')" \
        || die "could not read the fingerprints (jq failed)"
    fi
    if [ -n "$fp" ]; then
      # A checked ticket that waits for nobody is a candidate again (optivem/claude-skills#962): no stored question, a
      # Done when, no draft design and no `Not before:` line (open questions were dropped above; open blockers and
      # sub-issues are known only after the first pass). Else one stored by mistake stays in the backlog for good.
      complete="$(jq -r -s --argjson th "$th" "$body_defs"'
        .[] | select(.body != null) | lines as $l
        | select((section($l; "done when") | any(test("[^[:space:]]")))
            or ([$l[] | select(heading("done when"))
                 | sub("^(#{2,}[[:space:]]*done when|[*][*][[:space:]]*done when[[:space:]]*:?[[:space:]]*[*][*]:?)"; ""; "i")
                 | select(test("[^[:space:]:]"))] | length > 0))
        | select((section($l; "design") | map(select(test("[^[:space:]]"))) | (.[0] // "") | norm | test("^design status:[[:space:]]*draft")) | not)
        | select(any($l[]; norm | test("^not before:")) | not)
        | .number' "$lst" | tr -d '\r')" || die "could not read the ticket bodies (jq failed)"
      fpmap="$(jq -c -s 'map({key: (.number | tostring), value: .questions}) | from_entries' <<<"$fp")" || die "could not read the fingerprints (jq failed)"
      # The map goes to jq as a file, never as an argument (Windows' ~32k command-line limit, optivem/claude-skills#845).
      fpf="$(mktemp)"; if command -v cygpath >/dev/null 2>&1; then fpf="$(cygpath -m "$fpf")"; fi
      printf '%s\n' "$fpmap" >"$fpf"
      split="$(jq -c -s --arg r "$repo" --arg done "$complete" --slurpfile fpa "$fpf" '
        $fpa[0] as $fp | ($done | split("\n") | map(select(. != ""))) as $done |
        map(. + {n: (.ref | sub(".*#"; "")), u: ((.ref | sub("#.*"; "")) == $r and ($fp[(.ref | sub(".*#"; ""))] != null))})
        | map(if .u and ($fp[.n] == []) and (.n | IN($done[])) then . + {u: false, again: true} else . end)
        | {rest: map(select(.u | not) | del(.n, .u)),
           unch: map(select(.u) | [.ref, .priority, .title, "unchanged", ($fp[.n] | tojson)] | @tsv)}' <<<"$cands" | tr -d '\r')" \
        || { rm -f "$fpf"; die "could not read the ticket list (jq failed)"; }
      rm -f "$fpf"
      cands="$(jq -c '.rest[]' <<<"$split" | tr -d '\r')"
      unch="$(jq -r '.unch[]' <<<"$split" | tr -d '\r')"
    fi
  fi
fi
[ -n "$cands" ] || { rest_lines; exit 0; }

# First pass, per candidate: its open sub-issues, and its open blockers (listed only when it has any).
# read_candidate <candidate json> <result file>: writes the candidate with its `subs` and `blockers` (run in a subshell).
read_candidate() {
  local c="$1" ref r n info subs nb bl
  errf="$2.gh"  # ghs keeps gh's stderr here: one file per candidate, since they run side by side
  ref="$(jq -r .ref <<<"$c" | tr -d '\r')"; r="${ref%#*}"; n="${ref##*#}"
  info="$(ghs api "repos/$r/issues/$n" --jq '"\((.sub_issues_summary.total // 0) - (.sub_issues_summary.completed // 0)) \(.issue_dependencies_summary.blocked_by // 0)"')" \
    || die "could not read $ref (its sub-issue and blocker counts)"
  read -r subs nb <<<"$(tr -d '\r' <<<"$info")"
  bl='{"all":[],"chain":[]}'
  if [ "${nb:-0}" -gt 0 ] 2>/dev/null; then
    bl="$(ghs api --paginate "repos/$r/issues/$n/dependencies/blocked_by" \
      --jq '.[] | select(.state == "open") | "\(.repository_url | sub(".*/repos/"; ""))#\(.number)\t\(.status.name // "")\t\([.labels[]?.name] | join(","))"' | tr -d '\r' \
      | jq -Rsc --arg r "$r" --arg sc "$run_repos" "$bk_defs"'
          ($sc | split(",") | map(select(. != "")) + [$r]) as $scope
          | split("\n") | map(select(. != "") | split("\t") | {ref: .[0], status: (.[1] // ""), labels: ((.[2] // "") | split(",") | map(select(. != ""))),
              outside: ((.[0] | sub("#.*"; "")) as $br | $scope | index($br) == null)})
          # Not blocking (a chain or a live check): the shared rule says queue-wait or live-check.
          | {all: map(.ref), chain: map(select(blocker_kind | blocks_kind | not) | .ref)}')" \
      || die "could not read the blockers of $ref"
  fi
  jq -c --argjson b "$bl" --arg s "${subs:-0}" '. + {subs: ($s | tonumber), blockers: ($b.all - $b.chain), open_blockers: ($b.all | length)}' <<<"$c" >"$2" \
    || die "could not read $ref (jq failed)"
}
reads=4  # candidates read at once
fdir="$(mktemp -d)" || die "could not create a temporary folder"
trap 'rm -rf "$lst" "$lst.counts" "$fdir"' EXIT
mapfile -t cand <<<"$cands"
# A candidate of this repo whose counts the list gave, with no open blocker, needs no read (and no program start).
declare -A count=()
if $haslist && [ -f "$lst.counts" ]; then
  while read -r n subs nb; do count["$repo#$n"]="$subs $nb"; done <"$lst.counts"
fi
mapfile -t refs < <(jq -r .ref <<<"$cands" | tr -d '\r')
[ ${#refs[@]} -eq ${#cand[@]} ] || die "could not read the ticket list (jq failed)"
todo=()
for k in "${!cand[@]}"; do
  read -r subs nb <<<"${count[${refs[k]}]:-}"
  if [ "${nb:-}" = 0 ]; then printf '%s,"subs":%s,"blockers":[],"open_blockers":0}\n' "${cand[k]%\}}" "$subs" >"$fdir/$k"
  else todo+=("$k"); fi
done
[ ${#todo[@]} -le 1 ] || gh_pace   # a per-ticket batch: slowed down when the allowance is low (#1106)
for ((i = 0; i < ${#todo[@]}; i += reads)); do
  pids=()
  batch=("${todo[@]:i:reads}")
  for k in "${batch[@]}"; do
    (read_candidate "${cand[k]}" "$fdir/$k") 2>"$fdir/$k.err" & pids+=("$!")
  done
  # Every read of the batch ends before the first failed one (in candidate order) stops the script with its message.
  frc=0
  for p in "${!pids[@]}"; do
    rc=0; wait "${pids[p]}" || rc=$?
    [ "$frc" -ne 0 ] || { cat "$fdir/${batch[p]}.err" >&2; frc=$rc; }
  done
  [ "$frc" -eq 0 ] || exit "$frc"
done
facts=""
for k in "${!cand[@]}"; do facts+="$(<"$fdir/$k")"$'\n' || die "could not read the first pass's result of candidate $((k + 1))"; done

# A checked ticket taken again that has an open blocker (also a queue wait) or open sub-issues does wait: it stays
# `unchanged`, with no question.
waits='select(.again == true and (.subs > 0 or .open_blockers > 0))'
back="$(jq -r "$waits"' | [.ref, .priority, .title, "unchanged", "[]"] | @tsv' <<<"$facts" | tr -d '\r')" || die "could not read the ticket list (jq failed)"
facts="$(jq -c "select([$waits] | length == 0)" <<<"$facts" | tr -d '\r')" || die "could not read the ticket list (jq failed)"
[ -z "$back" ] || unch+="${unch:+$'\n'}$back"

# Drop split parents and blocked tickets, transitively, then cut. A blocker the shared rule says does not block (a
# queue wait in a repo of the run: this clone's, plus --run-repos; or a live check) is left
# out (optivem/claude-skills#736, #812).
jq -r -s --arg top "$top" --argjson sk "$skipped" '
  . as $c | ($c | map(.ref)) as $all
  | ($c | map({key: .ref, value: (if .subs > 0 then "split parent (\(.subs) open sub-issues)"
        else ([.blockers[] | select(. as $b | any($all[]; . == $b) | not)] | if length > 0 then "blocked by \(.[0])" else null end) end)})
      | from_entries) as $s0
  | [$s0, true] | until((.[1] | not);
      .[0] as $s
      | ($c | map(select($s[.ref] == null) | . as $x | [.blockers[] | select($s[.] != null)]
          | if length > 0 then {key: $x.ref, value: "blocked by \(.[0]), itself skipped"} else empty end) | from_entries) as $new
      | [$s + $new, ($new | length > 0)])
  | .[0] as $s
  | ($c | map(select($s[.ref] == null)) | (if $top == "" then . else .[: ($top | tonumber)] end) | .[] | [.ref, .priority, .title] | @tsv),
    (if $sk then $c[] | select($s[.ref] != null) | [.ref, .priority, .title, "skipped: \($s[.ref])"] | @tsv else empty end)
' <<<"$facts" | tr -d '\r'
[ "${PIPESTATUS[0]}" -eq 0 ] || die "could not read the ticket list (jq failed)"
rest_lines
