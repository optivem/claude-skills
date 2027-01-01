#!/usr/bin/env bash
# The per-size minutes an implement run's estimates start from, kept across runs (optivem/claude-skills#843): before
# any ticket of a run finishes, progress.sh has only its --estimates, so they come from earlier runs, not 10/30/90.
# Usage: progress-estimates.sh get [-C <clone>] [--file <history>]
#        progress-estimates.sh record <state-file> [--file <history>]
#   get     prints `<small>,<medium>,<big>` minutes for `progress.sh --estimates`: the progressEstimates setting when
#           set; else, per size, the median of its last 20 kept durations when there are at least 3; a size with
#           fewer: 10/30/90 times the median measured/estimated ratio of all kept durations (kept between 0.1 and 3);
#           no history: 10,30,90. A saved duration under 60 s is not real and is ignored
#           (optivem/claude-skills#1025). On stderr, `source: setting|history (<n> tickets)|default` says which.
#   record  appends each finished ticket of a progress state file (done, committed or reviewing, with a start and an
#           end) to the history as `<ref>\t<size>\t<seconds>\t<end>`, the elapsed time measured as progress.sh does
#           (from its own start, or the end of the ticket before it in its lane when later); a ref already kept is
#           replaced; the newest 300 lines are kept. A duration under 60 s (a ticket stamped after it was finished) is left
#           out. Prints `recorded=<n>`, with ` left_out=<n>` when any was left out. Run once when a run hands back.
#   --file  the history file (default: $OPTIVEM_DURATIONS, else ~/.claude/optivem-runs/durations.tsv)
# Exit codes: 0 ok, 1 the setting or the state file is malformed or the settings can't be read, 2 bad arguments.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '4,5p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
cmd="${1:-}"; [ -n "$cmd" ] || usage; shift
dir=.; hist="${OPTIVEM_DURATIONS:-$HOME/.claude/optivem-runs/durations.tsv}"; state=""
case "$cmd" in
  get) ;;
  record) [ $# -ge 1 ] || usage; state="$1"; shift ;;
  *) usage ;;
esac
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] || usage; dir="$2"; shift 2 ;;
    --file) [ $# -ge 2 ] || usage; hist="$2"; shift 2 ;;
    *) usage ;;
  esac
done

if [ "$cmd" = record ]; then
  [ -r "$state" ] || { echo "optivem: cannot read the state file $state" >&2; exit 1; }
  mkdir -p "$(dirname "$hist")"; touch "$hist"
  new="$(tr -d '\r' <"$state" | awk -F'\t' '
    /^#/ || /^[ \t]*$/ { next }
    {
      n++; lane = ($1 != "" || n == 1) ? $1 : prev; prev = lane
      t0 = ($7 ~ /^[0-9]+$/) ? $7 + 0 : ""; t1 = ($8 ~ /^[0-9]+$/) ? $8 + 0 : ""
      s0 = t0; if (s0 != "" && (lane in le) && le[lane] > s0) s0 = le[lane]
      if (t1 != "" && t1 > le[lane]) le[lane] = t1
      sz = ($5 == "big" || $5 == "medium") ? $5 : "small"
      if (($6 == "done" || $6 == "committed" || $6 == "reviewing") && s0 != "" && t1 != "" && t1 >= s0)
        printf "%s\t%s\t%d\t%d\n", $2, sz, t1 - s0, t1
    }')"
  left="$(awk -F'\t' '$3 != "" && $3 + 0 < 60 { n++ } END { print n + 0 }' <<<"$new")"
  new="$(awk -F'\t' '$3 + 0 >= 60' <<<"$new")"
  note=""; [ "$left" -eq 0 ] || note=" left_out=$left"
  [ -n "$new" ] || { echo "recorded=0$note"; exit 0; }
  tmp="$(mktemp)"; trap 'rm -f "$tmp"' EXIT
  { awk -F'\t' 'NR == FNR { keep[$1] = 1; next } !($1 in keep)' <(printf '%s\n' "$new") <(tr -d '\r' <"$hist"); printf '%s\n' "$new"; } | tail -n 300 >"$tmp"
  cat "$tmp" >"$hist"
  echo "recorded=$(printf '%s\n' "$new" | grep -c .)$note"
  exit 0
fi

set_val="$(bash "$here/config.sh" --get progressEstimates "$dir")" || { echo "optivem: could not read the progressEstimates setting (config.sh failed, see above)" >&2; exit 1; }
set_val="$(tr -d '\r' <<<"$set_val")"
if [ -n "$set_val" ]; then
  [[ "$set_val" =~ ^[0-9]+,[0-9]+,[0-9]+$ ]] || { echo "optivem: the progressEstimates setting '$set_val' is not <small>,<medium>,<big> minutes" >&2; exit 1; }
  echo "$set_val"; echo "source: setting" >&2; exit 0
fi
[ -s "$hist" ] || { echo "10,30,90"; echo "source: default" >&2; exit 0; }
tr -d '\r' <"$hist" | awk -F'\t' '
  function median(a, m,   i, j, t) {
    for (i = 2; i <= m; i++) { t = a[i]; for (j = i - 1; j >= 1 && a[j] > t; j--) a[j + 1] = a[j]; a[j + 1] = t }
    return m % 2 ? a[(m + 1) / 2] : (a[m / 2] + a[m / 2 + 1]) / 2
  }
  BEGIN { def["small"] = 10; def["medium"] = 30; def["big"] = 90 }
  $3 ~ /^[0-9]+$/ && $3 >= 60 && ($2 in def) { n++; sz[n] = $2; sec[n] = $3 }
  END {
    if (!n) { print "10,30,90"; print "source: default" > "/dev/stderr"; exit }
    for (i = n; i >= 1; i--) {
      s = sz[i]; if (c[s] < 20) { c[s]++; v[s, c[s]] = sec[i] / 60 }
      if (rn < 20) { rn++; r[rn] = sec[i] / 60 / def[s] }
    }
    ratio = rn ? median(r, rn) : 1; if (ratio < 0.1) ratio = 0.1; if (ratio > 3) ratio = 3
    split("small medium big", order, " "); out = ""
    for (k = 1; k <= 3; k++) {
      s = order[k]
      if (c[s] >= 3) { split("", a); for (i = 1; i <= c[s]; i++) a[i] = v[s, i]; m = median(a, c[s]) } else m = def[s] * ratio
      m = int(m + 0.5); if (m < 1) m = 1
      out = out (k > 1 ? "," : "") m
    }
    print out; printf "source: history (%d tickets)\n", n > "/dev/stderr"
  }'
