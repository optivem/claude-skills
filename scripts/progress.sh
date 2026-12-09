#!/usr/bin/env bash
# Renders implement's progress table and overall line from a state file (optivem/claude-skills#452).
# Usage: progress.sh <state-file> [--now <epoch>] [--summary]
#   The state file has one tab-separated row per ticket, in solve order, lanes grouped (lines starting with # are skipped):
#     lane  ref  title  model  size  status  start  end  tokens  sha
#   size: small|medium|big (~10 / ~30 / ~90 min); status: queued|running|done|blocked|deferred;
#   start, end: epoch seconds from `date +%s` (empty until set); tokens: a number or `-`; sha: empty until committed.
# Prints `N of M (x%) done, <tokens> tokens, ~<time left> left`, then a markdown table with the lane on its first row only.
# Time left: the mean elapsed time of the finished tickets times the tickets still queued or running; with none
# finished, the estimates of those tickets. --summary prints only the overall line: the session shows that line, the
# tracking issue the full table (optivem/claude-skills#544).
# Exit codes: 0 ok, 1 the state file is malformed, 2 bad arguments.
set -euo pipefail
usage() { sed -n '3,4p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
f="" now="$(date +%s)" summary=0
while [ $# -gt 0 ]; do
  case "$1" in
    --now) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; now="$2"; shift 2 ;;
    --summary) summary=1; shift ;;
    -*) usage ;;
    *) [ -z "$f" ] || usage; f="$1"; shift ;;
  esac
done
[ -f "$f" ] || usage
tr -d '\r' <"$f" | awk -F'\t' -v now="$now" -v summary="$summary" '
function dur(s) { s = int(s); if (s < 0) s = 0; return s >= 3600 ? int(s / 3600) "h " int((s % 3600) / 60) "m" : int(s / 60) "m" }
/^#/ || /^[ \t]*$/ { next }
{
  if (NF < 10) { printf "optivem: progress.sh: line %d has %d fields, expected 10\n", NR, NF > "/dev/stderr"; bad = 1; exit 1 }
  n++; lane[n] = $1; ref[n] = $2; title[n] = $3; model[n] = $4; size[n] = $5; st[n] = $6; sha[n] = $10
  tok[n] = $9; est = (size[n] == "big" ? 90 : size[n] == "medium" ? 30 : 10) * 60; esec[n] = est
  if ($7 != "") el[n] = ($8 != "" ? $8 : now) - $7; else el[n] = ""
  if (st[n] == "done") { done++; fin += el[n] }
  if (st[n] == "queued" || st[n] == "running") { left++; estleft += est }
  if ($9 ~ /^[0-9]+$/) toks += $9
}
END {
  if (bad) exit 1
  pace = done > 0 ? (fin / done) * left : estleft
  printf "%d of %d (%d%%) done, %d tokens, ~%s left\n", done, n, n ? int(done * 100 / n) : 0, toks, dur(pace)
  if (summary) exit 0
  print ""
  print "| Lane | Ticket | Title | Model | Estimate | Status | Elapsed | Tokens | Commit |"
  print "|---|---|---|---|---|---|---|---|---|"
  for (i = 1; i <= n; i++) {
    printf "| %s | %s | %s | %s | %s | %s | %s | %s | %s |\n", (i == 1 || lane[i] != lane[i - 1]) ? lane[i] : "", ref[i], title[i], model[i], dur(esec[i]), st[i], el[i] == "" ? "" : dur(el[i]), tok[i], sha[i]
  }
}'
