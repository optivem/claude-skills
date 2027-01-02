#!/usr/bin/env bash
# Renders an implement run's progress report from its state file (optivem/claude-skills#452, #428): the same output in
# the session (/optivem:progress, implement) and in the run's tracking issue.
# Usage: progress.sh <state-file> [--now <epoch>] [--summary | --workers | --schedule] [--source <text>] [--tracking <ref>] [--budget <tokens>] [--tail <minutes>] [--run-log <file>]
#        progress.sh <state-file> --counts [--skipped <list>] [--already-done <list>] [--split-closed <list>] [--queue-left <N>]
#   The state file has one tab-separated row per ticket, in solve order, lanes grouped (lines starting with # are skipped):
#     lane  ref  title  model  size  status  start  end  tokens  sha  [batch  [wait  [push  [clone]]]]
#   lane: empty means the lane of the row above; size: small|medium|big (~10 / ~30 / ~90 min); status: queued|running|
#   reviewing|committed|done|rerun|blocked|stuck (reviewing: its commit is in the review gate, finished for the time
#   left but not done: see `in review` below; committed: its local commit passed the gate and waits only for the clone's push;
#   finished for the time left; rerun: finished with no fix commit, e.g. only a workflow re-run, so the ticket stays
#   open, optivem/claude-skills#758); start, end: epoch seconds from `date +%s` (empty or `-` until set: a value that is
#   not a number counts as unset, never as epoch 0, optivem/claude-skills#758), the ticket's own start;
#   tokens: a number or `-`; sha: empty until committed; batch (optional, optivem/claude-skills#651): a number, empty
#   means the batch of the row above (the first row: 1); lanes of one batch run in parallel, batches one after another;
#   wait (optional, optivem/claude-skills#827): what a queued lane waits for, in words (e.g. `after #136, #138`);
#   push (optional, optivem/claude-skills#961): the number of the push its commits ship with, empty means the row above in
#   its lane, else 1. Unlike a batch it says nothing about when the work runs: a lane of push 2 works beside push 1;
#   clone (optional, optivem/claude-skills#969): the folder name of the clone the lane works in (a path is printed as its
#   last part), empty means the row above in its lane, else `main` (the repo's main clone). Clones are counted per repo.
# Prints, in the Report format (stage prefix `Progress ·`):
#   Progress · Verdict: running, N of M done (x%), ~<time left> left, <on pace|slower than estimated|stalled>
#     (nothing queued, running or in review: `Progress · Verdict: finished, N of M done (x%)`)
#   A ticket in review is not done (optivem/claude-skills#1038): `N of M done (x%), K in review`. In review: a
#     `reviewing` row, or a `committed` one whose last `review <ref>` line in <state-file>.activity (speedup.sh's header)
#     is started, fixes or fixing; never one whose last line is passed.
#   Source: <--source, default: state file> · updated <age> ago     (the newest start or end in the file)
#   Needs your attention: nothing | one `- <ref> <title>: <status>` line per blocked or stuck ticket, and a stalled line
#   Speed-up: (optivem/claude-skills#972) before the Parallel line, the last speed-up check: `<result> (checked <age>
#     ago)`; `no check yet` when speedup.sh never ran; while the due line below applies, `WARNING, check overdue by
#     <time> (<what changed>); last check <age> ago: <result>`, or `WARNING, no check yet, overdue by <time>` once a
#     ticket has started. <time>: since the first start or end after the last check; with none, `at least` the time
#     since the state file was written. Read-only: it never runs speedup.sh
#   Now: the running tickets, `- <ref> <title> (lane: <lane>, <model>), running <elapsed> of ~<estimate>`
#   while a ticket is queued or running, `Parallel: N clones, N lanes running, N waiting (after <refs>)`: the lanes with
#     a running ticket, the clones those work in, and the lanes with only queued tickets left, with what they wait for
#   a markdown table `Lane | Ticket | Title | Status | Estimate | Elapsed | Tokens | Commit`, the lane on its first row
#     only; with more than one clone a `Clone` column after Lane names the lane's clone. A queued ticket that waits reads
#     `waiting (<what>)`, as in --schedule. Estimate: an open ticket's estimate as below, a finished one's size estimate
#     (--estimates), so it stays beside what the ticket took. Above 15 tickets a lane whose tickets are all done collapses
#     to one row (`<lane>: N done`) with the sums of its Estimate and Elapsed (Elapsed empty when a ticket has no start).
#   FYI: with a run log (--run-log, default the run-log.tsv beside the state file when there is one) the lines of
#     `token-budget.sh --split` as they are (tokens per kind, missing figures, verdict, causes; optivem/claude-skills#924),
#     its Offer line under Needs your attention; then the Tracking line. Without a run log one line:
#     <tokens> tokens so far, ~<per ticket> per ticket[ (budget ~<budget>)].[ Tracking: <ref>]; when a finished ticket has
#     no figure it says how many instead of an average.
# Time left, per lane (optivem/claude-skills#651): each queued or running ticket's estimate (the mean elapsed time of
# the finished tickets of its size, else the size's estimate calibrated by the run's measured durations: times the
# measured / estimated ratio of all finished tickets, kept between 0.1 and 3, optivem/claude-skills#828; the size
# estimates are --estimates <small>,<medium>,<big> minutes, default 10,30,90; a running one less its elapsed time, at least 0) summed
# over the lane; per batch the longest lane; the batches summed; plus the run's tail (final pass, version bump, push:
# --tail <minutes>, the progressTailMinutes setting, default 15). A ticket's elapsed time starts at its own start, or at
# the end of the ticket before it in its lane when that is later (a lane's start stamped on all its tickets). Pace: stalled when a ticket runs and nothing was updated for longer than
# 2x the largest estimate among the running tickets; slower than estimated when a running ticket is past its estimate
# or the finished ones took longer than their estimates together; else on pace.
# --workers (optivem/claude-skills#827) prints only the workers table, one row per lane (worker) in file order:
#   | Worker (lane) | Model | Tickets | Size | Estimate | Elapsed | Status |
#   Model: the lane's models; Tickets: its refs; Size: its sizes counted (`2 small, 1 big`); Estimate: the sum of its
#   tickets' estimates (the same estimates as the time left); Elapsed: from its first start to its last end, or to now
#   while open; Status: `running` (a ticket runs), `reviewing` (a commit in review), `done` (all finished), `committed
#   N of M` (N of its M tickets finished, the rest open or stopped, plus `, K blocked` / `, K stuck`), else `waiting`:
#   with the wait field, `waiting (<wait>)`; a lane of a later batch with no wait field, `waiting (after <the open
#   tickets of the earlier batches>)`.
#   Its last row is the Total: the run's estimated wall time and its elapsed time (first start to last end, or to now).
# --schedule (optivem/claude-skills#895) prints only the table shown when workers start, one row per ticket in solve order:
#   | # | Ticket | Title | Lane | Size | Estimate | Status |
#   Status: the ticket's status; a queued one reads `waiting (<wait>)`, with no wait field `waiting (after <the open
#   ticket before it in its lane>)` or `(after <the open tickets of the earlier batches>)`, else `queued`. The last row is
#   the Total: the run's estimated wall time, computed as the time left is (per batch the longest lane, so parallel lanes
#   count once; the batches summed; plus the tail, which covers the reviews and pushes), over every ticket but the
#   blocked and stuck ones, with no elapsed time taken off. With more than one push a `Push` column before Status says
#   which push each ticket ships with (optivem/claude-skills#961).
# --summary prints only the Verdict line (and the due line below): the session shows that line, the tracking issue the full report
# (optivem/claude-skills#544). An empty state file prints `Progress · Verdict: no run in progress`.
# --summary, --workers and --schedule end with one more line while a ticket of the state file is not finished (queued,
# running, reviewing or committed) and its state is not the one speedup.sh last checked (<state-file>.speedup, which a
# successful speedup.sh run writes; optivem/claude-skills#925):
#   speed-up check due: <what changed>   the tickets whose status, commit or lane changed, joined or left (the first 5),
#                                        or `speedup.sh has not run on this state file`
# --counts (optivem/claude-skills#728): the hand-back's status line, the run's counts in one line, a count of 0 left out:
#   Status: <N> processed · <I> implemented and closed · <V> in review · <U> re-run, still open · <A> already done · <S> split-closed · <K> skipped · <B> blocked
#           · <T> stuck · <R> left in the ready queue
#   (nothing processed: `Status: nothing processed`, then ` · <R> left in the ready queue` when R is not 0). From the state
#   file: a row in review (above) is in review, other done, committed and reviewing rows are implemented and closed, a rerun row is re-run and still open (never counted as
#   closed), blocked and stuck rows as named, a queued or running row is
#   left in the ready queue. A <list> is the run's own list (the skip list, the already-done and split-closed closes): refs
#   separated by commas or spaces, or a bare count; a ref also in the state file counts once, under its list. --queue-left:
#   the ready tickets the run did not take (e.g. past --top). processed = implemented + in review + re-run +
#   already done + split-closed + skipped + blocked + stuck.
# Exit codes: 0 ok, 1 the state file is malformed, 2 bad arguments.
set -euo pipefail
usage() { sed -n '4,5p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
f="" now="$(date +%s)" summary=0 workers=0 schedule=0 estimates="10,30,90" source="state file" tracking="" budget="" tail=15 runlog=""
counts=0 c_skip="" c_already="" c_split="" c_qleft=0
while [ $# -gt 0 ]; do
  case "$1" in
    --counts) counts=1; shift ;;
    --skipped) [ $# -ge 2 ] || usage; c_skip="$2"; shift 2 ;;
    --already-done) [ $# -ge 2 ] || usage; c_already="$2"; shift 2 ;;
    --split-closed) [ $# -ge 2 ] || usage; c_split="$2"; shift 2 ;;
    --queue-left) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; c_qleft="$2"; shift 2 ;;
    --now) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; now="$2"; shift 2 ;;
    --summary) summary=1; shift ;;
    --workers) workers=1; shift ;;
    --schedule) schedule=1; shift ;;
    --estimates) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+,[0-9]+,[0-9]+$ ]] || usage; estimates="$2"; shift 2 ;;
    --source) [ $# -ge 2 ] && [ -n "$2" ] || usage; source="$2"; shift 2 ;;
    --tracking) [ $# -ge 2 ] && [ -n "$2" ] || usage; tracking="$2"; shift 2 ;;
    --budget) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; budget="$2"; shift 2 ;;
    --tail) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; tail="$2"; shift 2 ;;
    --run-log) [ $# -ge 2 ] && [ -f "$2" ] || { echo "optivem: progress.sh: --run-log needs an existing file" >&2; exit 2; }; runlog="$2"; shift 2 ;;
    -*) usage ;;
    *) [ -z "$f" ] || usage; f="$1"; shift ;;
  esac
done
[ -f "$f" ] || usage
# The one rule for a ticket in review (optivem/claude-skills#1038, #1134), for --counts and the report: both awk programs
# start with it. It reads the review lines of <state-file>.activity (ACTIVITY).
activity=""
[ ! -e "$f.activity" ] || activity="$(tr -d '\r' <"$f.activity")"
review_awk='
BEGIN { na = split(ENVIRON["ACTIVITY"], al, "\n"); for (i = 1; i <= na; i++) if (split(al[i], af, "\t") == 3 && af[1] == "review") review[af[2]] = af[3] }
function in_review(ref, status) { return review[ref] != "passed" && (status == "reviewing" || (status == "committed" && review[ref] ~ /^(started|fixes|fixing)$/)) }'
if [ "$counts" -eq 1 ]; then
  # A list: a bare count, or refs separated by commas or spaces (one per line out).
  refs() { [[ "$1" =~ ^[0-9]+$ ]] && return 0; tr ', ' '\n\n' <<<"$1" | sed '/^$/d' | sort -u; }
  cnt() { if [[ "$1" =~ ^[0-9]+$ ]]; then echo "$1"; else refs "$1" | grep -c . || true; fi; }
  listed="$( { refs "$c_skip"; refs "$c_already"; refs "$c_split"; } | sort -u)"
  read -r impl blk stk left rer rvw <<<"$(tr -d '\r' <"$f" | ACTIVITY="$activity" awk -F'\t' -v listed="$listed" "$review_awk"'
    BEGIN { n = split(listed, l, "\n"); for (i = 1; i <= n; i++) if (l[i] != "") skip[l[i]] = 1 }
    /^#/ || /^[ \t]*$/ { next }
    NF < 10 { printf "optivem: progress.sh: line %d has %d fields, expected 10 or 11\n", NR, NF > "/dev/stderr"; bad = 1; exit 1 }
    ($2 in skip) { next }
    in_review($2, $6) { rv++; next }
    $6 == "done" || $6 == "committed" || $6 == "reviewing" { im++ } $6 == "blocked" { b++ } $6 == "stuck" { s++ } $6 == "queued" || $6 == "running" { q++ }
    $6 == "rerun" { r++ }
    END { if (!bad) print im + 0, b + 0, s + 0, q + 0, r + 0, rv + 0 }')" || exit 1
  [ -n "${impl:-}" ] || exit 1
  ad="$(cnt "$c_already")" sc="$(cnt "$c_split")" sk="$(cnt "$c_skip")"
  ql=$((left + c_qleft)); proc=$((impl + rvw + rer + ad + sc + sk + blk + stk))
  line=""
  add() { [ "$1" -eq 0 ] || line+="${line:+ · }$1 $2"; }
  if [ "$proc" -eq 0 ]; then line="nothing processed"; else
    add "$proc" processed; add "$impl" "implemented and closed"; add "$rvw" "in review"; add "$rer" "re-run, still open"; add "$ad" "already done"; add "$sc" split-closed
    add "$sk" skipped; add "$blk" blocked; add "$stk" stuck
  fi
  add "$ql" "left in the ready queue"
  echo "Status: $line"
  exit 0
fi
# What changed since speedup.sh last checked this state (empty: nothing, or no ticket left to schedule).
due=""
due="$(tr -d '\r' <"$f" | SPEEDUP_STATE="$f.speedup" awk -F'\t' '
    function v(x) { return x == "" ? "none" : x }
    function add(t) { if (++c <= 5) out = out (out == "" ? "" : ", ") t }
    BEGIN {
      snap = ENVIRON["SPEEDUP_STATE"]
      while ((got = (getline line < snap)) > 0) { any = 1; if (split(line, p, "\t") != 4) broken = 1; ost[p[1]] = p[2]; osha[p[1]] = p[3]; olane[p[1]] = p[4] }
    }
    /^#/ || /^[ \t]*$/ { next }
    {
      n++; l = ($1 != "" || n == 1) ? $1 : l; here[$2] = 1
      if ($6 == "queued" || $6 == "running" || $6 == "reviewing" || $6 == "committed") left = 1
      if (!($2 in ost)) { add($2 " joined"); next }
      if ($6 != ost[$2]) add($2 " " ost[$2] " -> " $6)
      if ($10 != osha[$2]) add($2 " commit " v(osha[$2]) " -> " v($10))
      if (l != olane[$2]) add($2 " lane " olane[$2] " -> " l)
    }
    END {
      if (!left) exit 0
      if (!any) { print "speedup.sh has not run on this state file"; exit 0 }
      if (broken) { print "the stored state " snap " is malformed"; exit 0 }
      for (r in ost) if (!(r in here)) add(r " left")
      if (c > 5) out = out " and " c - 5 " more"
      if (c > 0) print out
    }')"
# The last speed-up check (optivem/claude-skills#972): when, and what it found (speedup.sh writes both).
checked_at="" checked_result=""
if [ -f "$f.speedup.result" ]; then
  IFS=$'\t' read -r checked_at checked_result < <(tr -d '\r' <"$f.speedup.result") || true
  [[ "$checked_at" =~ ^[0-9]+$ ]] || { echo "optivem: progress.sh: $f.speedup.result is malformed; run speedup.sh again" >&2; exit 1; }
# (|| true above: a file with no newline or no line is judged by the check on the time)
elif [ -f "$f.speedup" ]; then checked_result="checked, result not recorded"
fi
written="$(date -r "$f" +%s)"
# The tokens per kind, as token-budget.sh words them (full report only); a failure is shown in the report, never dropped.
split=""
if [ "$summary$workers$schedule" = 000 ]; then
  [ -n "$runlog" ] || [ ! -f "$(dirname "$f")/run-log.tsv" ] || runlog="$(dirname "$f")/run-log.tsv"
  if [ -n "$runlog" ]; then
    src=0; split="$(bash "$(dirname "${BASH_SOURCE[0]}")/token-budget.sh" --split "$runlog" --state "$f" 2>&1)" || src=$?
    [ "$src" -le 1 ] || split="Tokens by kind: could not be read (${split//$'\n'/ })"
  fi
fi
tr -d '\r' <"$f" | ACTIVITY="$activity" TOKEN_SPLIT="$split" SPEEDUP_DUE="$due" SPEEDUP_AT="$checked_at" SPEEDUP_RESULT="$checked_result" STATE_WRITTEN="$written" awk -F'\t' -v now="$now" -v summary="$summary" -v workers="$workers" -v schedule="$schedule" -v estimates="$estimates" -v source="$source" -v tracking="$tracking" -v budget="$budget" -v tail="$tail" "$review_awk"'
function dur(s) { s = int(s); if (s < 0) s = 0; return s >= 3600 ? int(s / 3600) "h " int((s % 3600) / 60) "m" : int(s / 60) "m" }
function k(t) { return t >= 1000 ? int(t / 1000 + 0.5) "k" : t }
/^#/ || /^[ \t]*$/ { next }
{
  if (NF < 10) { printf "optivem: progress.sh: line %d has %d fields, expected 10 or 11\n", NR, NF > "/dev/stderr"; bad = 1; exit 1 }
  n++; lane[n] = ($1 != "" || n == 1) ? $1 : lane[n - 1]; ref[n] = $2; title[n] = $3; model[n] = $4; st[n] = $6; sha[n] = $10
  if ($6 == "reviewing") st[n] = "committed"
  if (in_review($2, $6)) { rev[n] = 1; inrev++ }
  wt[n] = $12; t0s[n] = ($7 ~ /^[0-9]+$/) ? $7 + 0 : ""; t1s[n] = ($8 ~ /^[0-9]+$/) ? $8 + 0 : ""
  bat[n] = ($11 ~ /^[0-9]+$/) ? $11 + 0 : (n == 1 ? 1 : bat[n - 1])
  psh[n] = ($13 ~ /^[1-9][0-9]*$/) ? $13 + 0 : ((lane[n] in lpush) ? lpush[lane[n]] : 1); lpush[lane[n]] = psh[n]; if (psh[n] != psh[1]) pushes = 1
  cl[n] = $14; sub(/.*[\/\\]/, "", cl[n]); if (cl[n] == "") cl[n] = (lane[n] in lclone) ? lclone[lane[n]] : "main"; lclone[lane[n]] = cl[n]
  ck = substr($2, 1, index($2, "#") - 1) SUBSEP cl[n]; if (!(ck in clones)) { clones[ck] = 1; nclones++ }
  tok[n] = $9; sz[n] = ($5 == "big" || $5 == "medium") ? $5 : "small"
  if (!esz["small"]) { split(estimates, ev, ","); esz["small"] = ev[1] * 60; esz["medium"] = ev[2] * 60; esz["big"] = ev[3] * 60 }
  est = esz[sz[n]]; esec[n] = est
  # A start or end that is not a number (empty, `-`) is unset, never epoch 0 (optivem/claude-skills#758).
  t0 = ($7 ~ /^[0-9]+$/) ? $7 : ""; t1 = ($8 ~ /^[0-9]+$/) ? $8 : ""
  # A ticket starts at its own start, or when the ticket before it in its lane ended, whichever is later.
  s0 = t0
  if (s0 != "" && (lane[n] in laneend) && laneend[lane[n]] > s0 + 0) s0 = laneend[lane[n]]
  if (s0 != "") { el[n] = (t1 != "" ? t1 : now) - s0; if (t0 + 0 > last) last = t0 + 0 } else el[n] = ""
  if (t1 != "") { if (t1 + 0 > last) last = t1 + 0; if (t1 + 0 > laneend[lane[n]]) laneend[lane[n]] = t1 + 0 }
  if (st[n] == "rerun") { done++ }
  else if ((st[n] == "done" || st[n] == "committed") && el[n] != "") {
    done++; fin += el[n]; finest += est; szfin[sz[n]] += el[n]; szn[sz[n]]++
    if ($9 ~ /^[0-9]+$/) { dtok += $9; dn++ }
  } else if (st[n] == "done" || st[n] == "committed") {
    # Finished with no start: counted, but left out of the measured means and the pace.
    done++; if ($9 ~ /^[0-9]+$/) { dtok += $9; dn++ }
  }
  if (st[n] == "queued" || st[n] == "running") left++
  if (st[n] == "running") { running++; if (est > maxrun) maxrun = est; if (el[n] != "" && el[n] > est) late = 1 }
  if ($9 ~ /^[0-9]+$/) toks += $9
  else if (st[n] == "done" || st[n] == "committed" || st[n] == "rerun") nofig++   # finished, its own figure missing
  if (rev[n] || (st[n] != "done" && st[n] != "committed" && st[n] != "rerun")) notdone[lane[n]] = 1
  cnt[lane[n]]++
}
function ratio(   r) { if (finest <= 0) return 1; r = fin / finest; return r < 0.1 ? 0.1 : r > 3 ? 3 : r }
function estof(i) { return szn[sz[i]] > 0 ? szfin[sz[i]] / szn[sz[i]] : esec[i] * ratio() }
function short(r, home) { return (substr(r, 1, index(r, "#") - 1) == home) ? substr(r, index(r, "#")) : r }
function home_of(r) { return substr(r, 1, index(r, "#") - 1) }
function isopen(i) { return st[i] == "queued" || st[i] == "running" }
# Wall time: per batch the longest lane, the batches summed, plus the tail. rest=1: the time left (open tickets, a running
# one less its elapsed time); rest=0: the whole run (every ticket but the blocked and stuck ones).
function wall(rest,   i, e, t, b, key, kp, lsum, bmax) {
  for (i = 1; i <= n; i++) {
    if (rest ? !isopen(i) : (st[i] == "blocked" || st[i] == "stuck")) continue
    e = estof(i)
    if (rest && st[i] == "running" && el[i] != "") { e -= el[i]; if (e < 0) e = 0 }
    lsum[bat[i] SUBSEP lane[i]] += e
  }
  for (key in lsum) { split(key, kp, SUBSEP); if (lsum[key] > bmax[kp[1]]) bmax[kp[1]] = lsum[key] }
  t = tail * 60
  for (b in bmax) t += bmax[b]
  return t
}
# The first batch with an open ticket (empty: none).
function openbatch(   i, b) { for (i = 1; i <= n; i++) if (isopen(i)) if (b == "" || bat[i] < b) b = bat[i]; return b }
# `after <the open tickets of the batches before b>`, empty when b is not a later batch than the running one.
function earlier(b, home,   i, w, ob) {
  ob = openbatch()
  if (ob == "" || b <= ob) return ""
  for (i = 1; i <= n; i++) if (bat[i] < b && isopen(i)) w = w (w == "" ? "after " : ", ") short(ref[i], home)
  return w
}
# The status of a ticket in the tables: a queued one that waits names what it waits for (the wait field, else the open ticket
# before it in its lane, else the open tickets of the earlier batches).
function statof(i,   j, w) {
  if (st[i] != "queued") return rev[i] ? "reviewing" : st[i]
  w = wt[i]
  for (j = i - 1; w == "" && j >= 1; j--) if (lane[j] == lane[i] && isopen(j)) w = "after " short(ref[j], home_of(ref[i]))
  if (w == "") w = earlier(bat[i], home_of(ref[i]))
  return w == "" ? "queued" : "waiting (" w ")"
}
# How the work is spread now: the running lanes and their clones, and the lanes with only queued tickets left.
function parallel(   i, l, w, k2, nr, nw, nc, m, j, part, isrun, seenw, seenc, seenr, whats, after, other) {
  for (i = 1; i <= n; i++) if (st[i] == "running") isrun[lane[i]] = 1
  for (i = 1; i <= n; i++) {
    l = lane[i]
    if (st[i] == "running") {
      if (!(l in seenr)) { seenr[l] = 1; nr++ }
      k2 = home_of(ref[i]) SUBSEP cl[i]; if (!(k2 in seenc)) { seenc[k2] = 1; nc++ }
    } else if (st[i] == "queued" && !(l in isrun) && !(l in seenw)) {
      # The first queued ticket of a lane is what the lane waits on.
      seenw[l] = 1; nw++
      w = wt[i] != "" ? wt[i] : earlier(bat[i], home_of(ref[i]))
      if (w ~ /^after /) {
        m = split(substr(w, 7), part, /, */)
        for (j = 1; j <= m; j++) if (!(part[j] in whats)) { whats[part[j]] = 1; after = after (after == "" ? "after " : ", ") part[j] }
      } else if (w != "" && !(w in whats)) { whats[w] = 1; other = other (other == "" ? "" : "; ") w }
    }
  }
  if (other != "") after = after (after == "" ? "" : "; ") other
  return "Parallel: " nc + 0 " clone" (nc == 1 ? "" : "s") ", " nr + 0 " lane" (nr == 1 ? "" : "s") " running, " nw + 0 " waiting" (after == "" ? "" : " (" after ")")
}
function scheduletable(   i, t) {
  print "| # | Ticket | Title | Lane | Size | Estimate |" (pushes ? " Push |" : "") " Status |"
  print "|---|---|---|---|---|---|---|" (pushes ? "---|" : "")
  for (i = 1; i <= n; i++) {
    t = title[i]; gsub(/\|/, "\\|", t)
    printf "| %d | %s | %s | %s | %s | ~%s |%s %s |\n", i, ref[i], t, lane[i], sz[i], dur(estof(i)), (pushes ? " " psh[i] " |" : ""), statof(i)
  }
  printf "|  | **Total** |  |  |  | ~%s |  |%s\n", dur(wall(0)), (pushes ? "  |" : "")
}
function workertable(   i, j, l, nl, ln, home, s, tk, mo, msee, scnt, e, fs, fe, open, run, rv, fin, blk, stk, w, k2, z, el, stat, seen, order, lbat, rs, re, ropen) {
  print "| Worker (lane) | Model | Tickets | Size | Estimate | Elapsed | Status |"
  print "|---|---|---|---|---|---|---|"
  for (i = 1; i <= n; i++) if (!(lane[i] in seen)) { seen[lane[i]] = 1; order[++nl] = lane[i]; lbat[lane[i]] = bat[i] }
  for (j = 1; j <= nl; j++) {
    l = order[j]; ln = 0; tk = ""; mo = ""; split("", msee); split("", scnt); e = 0; fs = ""; fe = ""; open = 0
    run = 0; rv = 0; fin = 0; blk = 0; stk = 0; w = ""; home = ""
    for (i = 1; i <= n; i++) {
      if (lane[i] != l) continue
      ln++; if (home == "") home = substr(ref[i], 1, index(ref[i], "#") - 1)
      tk = tk (tk == "" ? "" : ", ") ref[i]
      if (!(model[i] in msee)) { msee[model[i]] = 1; mo = mo (mo == "" ? "" : "/") model[i] }
      scnt[sz[i]]++; e += estof(i)
      if (t0s[i] != "" && (fs == "" || t0s[i] < fs)) fs = t0s[i]
      if (t1s[i] != "" && t1s[i] > fe) fe = t1s[i]
      if (st[i] == "running") run++
      if (rev[i]) rv++
      if (st[i] == "done" || st[i] == "committed" || st[i] == "rerun") fin++
      if (st[i] == "blocked") blk++
      if (st[i] == "stuck") stk++
      if (st[i] == "queued" || st[i] == "running") { open++; if (w == "" && wt[i] != "") w = wt[i] }
    }
    s = ""
    for (k2 = 1; k2 <= 3; k2++) { z = k2 == 1 ? "small" : k2 == 2 ? "medium" : "big"; if (scnt[z] > 0) s = s (s == "" ? "" : ", ") scnt[z] " " z }
    el = fs == "" ? "" : dur((open > 0 ? now : (fe != "" ? fe : now)) - fs)
    if (run > 0) stat = "running"
    else if (rv > 0) stat = "reviewing"
    else if (fin == ln) stat = "done"
    else if (fin > 0 || blk + stk > 0) stat = "committed " fin " of " ln (blk > 0 ? ", " blk " blocked" : "") (stk > 0 ? ", " stk " stuck" : "")
    else {
      if (w == "") w = earlier(lbat[l], home)
      stat = w == "" ? "waiting" : "waiting (" w ")"
    }
    printf "| %s | %s | %s | %s | ~%s | %s | %s |\n", l, mo, tk, s, dur(e), el, stat
  }
  for (i = 1; i <= n; i++) {
    if (t0s[i] != "" && (rs == "" || t0s[i] < rs)) rs = t0s[i]
    if (t1s[i] != "" && t1s[i] > re) re = t1s[i]
    if (isopen(i)) ropen++
  }
  el = rs == "" ? "" : dur((ropen > 0 ? now : (re != "" ? re : now)) - rs)
  printf "| **Total** |  |  |  | ~%s | %s |  |\n", dur(wall(0)), el
}
function duelines(gap) { if (ENVIRON["SPEEDUP_DUE"] != "") print gap "speed-up check due: " ENVIRON["SPEEDUP_DUE"] }
function speedline(   res, at, since, i, late_by) {
  res = ENVIRON["SPEEDUP_RESULT"]; at = ENVIRON["SPEEDUP_AT"]
  if (ENVIRON["SPEEDUP_DUE"] == "") {
    if (res == "") return "Speed-up: no check yet"
    return "Speed-up: " res (at == "" ? "" : " (checked " dur(now - at) " ago)")
  }
  # Overdue since the first start or end after the last check; with none, at least since the state file was written.
  for (i = 1; i <= n; i++) {
    if (t0s[i] != "" && t0s[i] > at + 0 && (since == "" || t0s[i] < since)) since = t0s[i]
    if (t1s[i] != "" && t1s[i] > at + 0 && (since == "" || t1s[i] < since)) since = t1s[i]
  }
  if (res == "") return "Speed-up: " (since == "" ? "no check yet" : "WARNING, no check yet, overdue by " dur(now - since))
  late_by = since != "" ? dur(now - since) : "at least " dur(now - ENVIRON["STATE_WRITTEN"])
  return "Speed-up: WARNING, check overdue by " late_by " (" ENVIRON["SPEEDUP_DUE"] "); last check" (at == "" ? "" : " " dur(now - at) " ago") ": " res
}
END {
  if (bad) exit 1
  if (schedule) { if (n == 0) print "Progress · Schedule: no run in progress"; else { scheduletable(); duelines("\n") } exit 0 }
  if (workers) { if (n == 0) print "Progress · Workers: no run in progress"; else { workertable(); duelines("\n") } exit 0 }
  if (n == 0) { print "Progress · Verdict: no run in progress"; exit 0 }
  shown = done - inrev
  pct = int(shown * 100 / n)
  tally = sprintf("%d of %d done (%d%%)", shown, n, pct) (inrev ? ", " inrev " in review" : "")
  stalled = running > 0 && last > 0 && now - last > 2 * maxrun
  if (left == 0 && !inrev) verdict = "finished, " tally
  else {
    pace = wall(1)
    speed = stalled ? "stalled" : (late || (done > 0 && fin > finest)) ? "slower than estimated" : "on pace"
    verdict = sprintf("running, %s, ~%s left, %s", tally, dur(pace), speed)
  }
  print "Progress · Verdict: " verdict
  if (summary) { duelines(""); exit 0 }
  print "Source: " source (last > 0 ? " · updated " dur(now - last) " ago" : "")
  print ""
  att = ""
  for (i = 1; i <= n; i++) if (st[i] == "blocked" || st[i] == "stuck") att = att "\n- " ref[i] " " title[i] ": " st[i]
  ns = split(ENVIRON["TOKEN_SPLIT"], sl, "\n"); toklines = ""
  for (i = 1; i <= ns; i++) {
    if (sl[i] ~ /^Offer: /) att = att "\n- Token usage is high: " substr(sl[i], 8)
    else if (sl[i] != "") toklines = toklines "\n- " sl[i]
  }
  if (stalled) att = att "\n- no update for " dur(now - last) ", over twice the running estimate: the run looks dead; run `/optivem:implement`, which returns stale in-progress tickets to ready"
  print "Needs your attention:" (att == "" ? " nothing" : att)
  print ""
  if (running == 0) print "Now: nothing running"
  else {
    print "Now"
    for (i = 1; i <= n; i++) if (st[i] == "running")
      printf "- %s %s (lane: %s, %s), running %s of ~%s\n", ref[i], title[i], lane[i], model[i], el[i] == "" ? "0m" : dur(el[i]), dur(estof(i))
  }
  print ""
  print speedline()
  if (left > 0) print parallel()
  print ""
  many = nclones > 1
  print "| Lane |" (many ? " Clone |" : "") " Ticket | Title | Status | Estimate | Elapsed | Tokens | Commit |"
  print "|---|" (many ? "---|" : "") "---|---|---|---|---|---|---|"
  for (i = 1; i <= n; i++) {
    first = i == 1 || lane[i] != lane[i - 1]
    cell = many ? " " (first || cl[i] != cl[i - 1] ? cl[i] : "") " |" : ""
    if (n > 15 && !(lane[i] in notdone)) {
      if (!first) continue
      esum = 0; asum = 0; nostart = 0
      for (j = i; j <= n; j++) if (lane[j] == lane[i]) { esum += esec[j]; if (el[j] == "") nostart = 1; else asum += el[j] }
      printf "| %s: %d done |%s  |  |  | ~%s | %s |  |  |\n", lane[i], cnt[lane[i]], cell, dur(esum), nostart ? "" : dur(asum)
      continue
    }
    fined = st[i] == "done" || st[i] == "committed" || st[i] == "rerun"
    printf "| %s |%s %s | %s | %s | ~%s | %s | %s | %s |\n", first ? lane[i] : "", cell, ref[i], title[i], statof(i), dur(fined ? esec[i] : estof(i)), el[i] == "" ? "" : dur(el[i]), tok[i] ~ /^[0-9]+$/ ? k(tok[i]) : "", sha[i]
  }
  print ""
  if (toklines != "") {
    print "FYI:" toklines (tracking != "" ? "\n- Tracking: " tracking : "")
    exit 0
  }
  fyi = "FYI: " k(toks) " tokens so far"
  if (nofig > 0) fyi = fyi ", no average per ticket: " nofig " of " done " finished ticket(s) have no figure"
  else if (dn > 0) fyi = fyi ", ~" k(int(dtok / dn)) " per ticket"
  if (budget != "") fyi = fyi " (budget ~" k(budget) ")"
  fyi = fyi "."
  if (tracking != "") fyi = fyi " Tracking: " tracking
  print fyi
}'
