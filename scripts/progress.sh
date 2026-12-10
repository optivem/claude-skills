#!/usr/bin/env bash
# Renders an implement run's progress report from its state file (optivem/claude-skills#452, #428): the same output in
# the session (/optivem:progress, implement) and in the run's tracking issue.
# Usage: progress.sh <state-file> [--now <epoch>] [--summary] [--source <text>] [--tracking <ref>] [--budget <tokens>]
#   The state file has one tab-separated row per ticket, in solve order, lanes grouped (lines starting with # are skipped):
#     lane  ref  title  model  size  status  start  end  tokens  sha
#   lane: empty means the lane of the row above; size: small|medium|big (~10 / ~30 / ~90 min); status: queued|running|
#   done|blocked|stuck|deferred; start, end: epoch seconds from `date +%s` (empty until set); tokens: a number or `-`;
#   sha: empty until committed.
# Prints, in the Report format (stage prefix `Progress ·`):
#   Progress · Verdict: running, N of M done (x%), ~<time left> left, <on pace|slower than estimated|stalled>
#     (nothing queued or running: `Progress · Verdict: finished, N of M done (x%)`)
#   Source: <--source, default: state file> · updated <age> ago     (the newest start or end in the file)
#   Needs your attention: nothing | one `- <ref> <title>: <status>` line per blocked or stuck ticket, and a stalled line
#   Now: the running tickets, `- <ref> <title> (lane: <lane>, <model>), running <elapsed> of ~<estimate>`
#   a markdown table `Lane | Ticket | Title | Status | Elapsed | Tokens | Commit`, the lane on its first row only; above
#   15 tickets a lane whose tickets are all done collapses to one row (`<lane>: N done`)
#   FYI: <tokens> tokens so far, ~<per ticket> per ticket[ (budget ~<budget>)].[ Tracking: <ref>]
# Time left: the mean elapsed time of the finished tickets times the tickets still queued or running; with none
# finished, the estimates of those tickets. Pace: stalled when a ticket runs and nothing was updated for longer than
# 2x the largest estimate among the running tickets; slower than estimated when a running ticket is past its estimate
# or the finished ones took longer than their estimates together; else on pace.
# --summary prints only the Verdict line: the session shows that line, the tracking issue the full report
# (optivem/claude-skills#544). An empty state file prints `Progress · Verdict: no run in progress`.
# Exit codes: 0 ok, 1 the state file is malformed, 2 bad arguments.
set -euo pipefail
usage() { sed -n '4,5p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
f="" now="$(date +%s)" summary=0 source="state file" tracking="" budget=""
while [ $# -gt 0 ]; do
  case "$1" in
    --now) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; now="$2"; shift 2 ;;
    --summary) summary=1; shift ;;
    --source) [ $# -ge 2 ] && [ -n "$2" ] || usage; source="$2"; shift 2 ;;
    --tracking) [ $# -ge 2 ] && [ -n "$2" ] || usage; tracking="$2"; shift 2 ;;
    --budget) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; budget="$2"; shift 2 ;;
    -*) usage ;;
    *) [ -z "$f" ] || usage; f="$1"; shift ;;
  esac
done
[ -f "$f" ] || usage
tr -d '\r' <"$f" | awk -F'\t' -v now="$now" -v summary="$summary" -v source="$source" -v tracking="$tracking" -v budget="$budget" '
function dur(s) { s = int(s); if (s < 0) s = 0; return s >= 3600 ? int(s / 3600) "h " int((s % 3600) / 60) "m" : int(s / 60) "m" }
function k(t) { return t >= 1000 ? int(t / 1000 + 0.5) "k" : t }
/^#/ || /^[ \t]*$/ { next }
{
  if (NF < 10) { printf "optivem: progress.sh: line %d has %d fields, expected 10\n", NR, NF > "/dev/stderr"; bad = 1; exit 1 }
  n++; lane[n] = ($1 != "" || n == 1) ? $1 : lane[n - 1]; ref[n] = $2; title[n] = $3; model[n] = $4; st[n] = $6; sha[n] = $10
  tok[n] = $9; est = ($5 == "big" ? 90 : $5 == "medium" ? 30 : 10) * 60; esec[n] = est
  if ($7 != "") { el[n] = ($8 != "" ? $8 : now) - $7; if ($7 + 0 > last) last = $7 + 0 } else el[n] = ""
  if ($8 != "" && $8 + 0 > last) last = $8 + 0
  if (st[n] == "done") { done++; fin += el[n]; finest += est; if ($9 ~ /^[0-9]+$/) { dtok += $9; dn++ } }
  if (st[n] == "queued" || st[n] == "running") { left++; estleft += est }
  if (st[n] == "running") { running++; if (est > maxrun) maxrun = est; if (el[n] != "" && el[n] > est) late = 1 }
  if ($9 ~ /^[0-9]+$/) toks += $9
  if (st[n] != "done") notdone[lane[n]] = 1
  cnt[lane[n]]++
}
END {
  if (bad) exit 1
  if (n == 0) { print "Progress · Verdict: no run in progress"; exit 0 }
  pct = int(done * 100 / n)
  stalled = running > 0 && last > 0 && now - last > 2 * maxrun
  if (left == 0) verdict = sprintf("finished, %d of %d done (%d%%)", done, n, pct)
  else {
    pace = done > 0 ? (fin / done) * left : estleft
    speed = stalled ? "stalled" : (late || (done > 0 && fin > finest)) ? "slower than estimated" : "on pace"
    verdict = sprintf("running, %d of %d done (%d%%), ~%s left, %s", done, n, pct, dur(pace), speed)
  }
  print "Progress · Verdict: " verdict
  if (summary) exit 0
  print "Source: " source (last > 0 ? " · updated " dur(now - last) " ago" : "")
  print ""
  att = ""
  for (i = 1; i <= n; i++) if (st[i] == "blocked" || st[i] == "stuck") att = att "\n- " ref[i] " " title[i] ": " st[i]
  if (stalled) att = att "\n- no update for " dur(now - last) ", over twice the running estimate: the run looks dead; run `/optivem:implement`, which returns stale in-progress tickets to ready"
  print "Needs your attention:" (att == "" ? " nothing" : att)
  print ""
  if (running == 0) print "Now: nothing running"
  else {
    print "Now"
    for (i = 1; i <= n; i++) if (st[i] == "running")
      printf "- %s %s (lane: %s, %s), running %s of ~%s\n", ref[i], title[i], lane[i], model[i], el[i] == "" ? "0m" : dur(el[i]), dur(esec[i])
  }
  print ""
  print "| Lane | Ticket | Title | Status | Elapsed | Tokens | Commit |"
  print "|---|---|---|---|---|---|---|"
  for (i = 1; i <= n; i++) {
    first = i == 1 || lane[i] != lane[i - 1]
    if (n > 15 && !(lane[i] in notdone)) {
      if (first) printf "| %s: %d done |  |  |  |  |  |  |\n", lane[i], cnt[lane[i]]
      continue
    }
    printf "| %s | %s | %s | %s | %s | %s | %s |\n", first ? lane[i] : "", ref[i], title[i], st[i], el[i] == "" ? "" : dur(el[i]), tok[i] ~ /^[0-9]+$/ ? k(tok[i]) : "", sha[i]
  }
  print ""
  fyi = "FYI: " k(toks) " tokens so far"
  if (dn > 0) fyi = fyi ", ~" k(int(dtok / dn)) " per ticket"
  if (budget != "") fyi = fyi " (budget ~" k(budget) ")"
  fyi = fyi "."
  if (tracking != "") fyi = fyi " Tracking: " tracking
  print fyi
}'
