#!/usr/bin/env bash
# Finds the faster schedule for an implement run before its first estimate (optivem/claude-skills#857): reads the
# progress state file (lanes, refs, sizes, batch) and each ticket's files and blocked-by links, and prints the critical
# path and every move that shortens it, so the speed-up check is a script, not a judgment.
# Usage: speedup.sh <state-file> --tickets <file> [-C <clone>] [--estimates <small>,<medium>,<big>]
#   <state-file>  progress.sh's state file (its header has the fields); only queued and running tickets count, each at
#                 its size's estimate (--estimates minutes, default 10,30,90: pass progress-estimates.sh get's line)
#   --tickets     one tab-separated line per ticket: `<ref>  <files, space-separated>  <blocked-by refs, space-separated>
#                 [<build unit>]` (files: the ticket's Touches, repo-relative, globs allowed; `-` for none)
#                 (a glob or a directory covers the files under it; a ticket with no known files, `-`, is never moved
#                 to a second clone). Every queued or running ticket of the state file needs a line: a missing one fails.
#   -C <clone>    a ticket without a build unit column gets it from the clone's gateUnits setting (gate.sh units: the
#                 units its files belong to; a file outside every unit: the full gate). No gateUnits, or no -C: the
#                 whole repo is one build unit, so split-units only comes from the unit column
# Prints `critical-path ~<total>: <lane> (batch <b>, ~<min>) -> ...` (the longest lane of each batch, batches in order),
# then one `speedup <move> <refs>: <why>, saves ~<min>` line per move that shortens the total, or one
# `speedup none: <why>` line. Moves:
#   second-clone  a lane of a later batch none of whose tickets is blocked by a ticket outside it, sharing no file with
#                 the open lanes of the earlier batches: start it now in a second clone
#   split-units   a lane whose open tickets span several build units: one lane per unit, a dependent starting when its
#                 blocker is committed
#   split-long    a lane at least 2x the next-longest lane of its batch that split-units does not shorten, whose tickets fall into
#                 groups sharing no file and no blocked-by link: one worker per group
# Exit codes: 0 ok, 1 a malformed input, a ticket missing from --tickets or a gate.sh error, 2 bad arguments.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '5,5p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
state=""; tickets=""; dir=""; estimates="10,30,90"
while [ $# -gt 0 ]; do
  case "$1" in
    --tickets) [ $# -ge 2 ] || usage; tickets="$2"; shift 2 ;;
    -C) [ $# -ge 2 ] || usage; dir="$2"; shift 2 ;;
    --estimates) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+,[0-9]+,[0-9]+$ ]] || usage; estimates="$2"; shift 2 ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) [ -z "$state" ] || usage; state="$1"; shift ;;
  esac
done
[ -n "$state" ] && [ -n "$tickets" ] || usage
[ -r "$state" ] || { echo "optivem: cannot read the state file $state" >&2; exit 1; }
[ -r "$tickets" ] || { echo "optivem: cannot read the tickets file $tickets" >&2; exit 1; }

# Fill in the build unit column: gateUnits (with -C), else one unit for the whole repo.
filled="$(mktemp)"; trap 'rm -f "$filled"' EXIT
while IFS=$'\t' read -r ref files blockers unit || [ -n "$ref" ]; do
  ref="${ref%$'\r'}"; files="${files%$'\r'}"; blockers="${blockers%$'\r'}"; unit="${unit%$'\r'}"
  [ -n "$ref" ] && [ "${ref:0:1}" != "#" ] || continue
  [ "$files" != "-" ] || files=""
  [ "$blockers" != "-" ] || blockers=""
  if [ -z "$unit" ] && [ -n "$files" ]; then
    read -ra fa <<<"$files"
    unit=repo
    if [ -n "$dir" ]; then
      out="$(bash "$here/gate.sh" units -C "$dir" "${fa[@]}")" || { echo "optivem: speedup.sh: gate.sh units failed for $ref (see above)" >&2; exit 1; }
      out="$(tr -d '\r' <<<"$out")"
      if grep -q '^full gateUnits is empty' <<<"$out"; then unit=repo
      elif grep -q '^full' <<<"$out"; then unit=full
      else unit="$(sed -n 's/^unit //p' <<<"$out" | sort -u | paste -sd '|' -)"
      fi
    fi
  fi
  printf '%s\t%s\t%s\t%s\n' "$ref" "$files" "$blockers" "$unit"
done <"$tickets" >"$filled"

awk -F'\t' -v estimates="$estimates" '
function fmt(m) { m = int(m + 0.5); return m >= 60 ? int(m / 60) "h " (m % 60) "m" : m "m" }
function repo(r) { return substr(r, 1, index(r, "#") - 1) }
# total of a schedule: per batch the longest lane, batches summed; lb[] the lane batches, ll[] the lane lengths
function total(lb, ll,   l, b, mx, t) { split("", mx); for (l in ll) { b = lb[l]; if (ll[l] > mx[b]) mx[b] = ll[l] } t = 0; for (b in mx) t += mx[b]; return t }
function copy(src, dst,   k) { split("", dst); for (k in src) dst[k] = src[k] }
# a path glob as a regex: `**` any depth, `*` and `?` within one directory
function glob2re(g,   i, c, out) {
  out = ""
  for (i = 1; i <= length(g); i++) {
    c = substr(g, i, 1)
    if (c == "*" && substr(g, i + 1, 1) == "*") { out = out ".*"; i++ }
    else if (c == "*") out = out "[^/]*"
    else if (c == "?") out = out "[^/]"
    else if (index("\\^$.[]|()+{}", c)) out = out "\\" c
    else out = out c
  }
  return "^" out "(/.*)?$"
}
function lit(g,   i) { i = match(g, /[*?]/); return i ? substr(g, 1, i - 1) : g }
# two file entries share a file: equal, a directory or glob covering the other, or two globs with overlapping prefixes
function shares(a, b,   ga, gb, pa, pb) {
  if (a == b) return 1
  ga = (a ~ /[*?]/); gb = (b ~ /[*?]/)
  if (!gb && b ~ glob2re(a)) return 1
  if (!ga && a ~ glob2re(b)) return 1
  if (ga && gb) { pa = lit(a); pb = lit(b); return index(pa, pb) == 1 || index(pb, pa) == 1 }
  # exactly one glob: shared when the plain entry is a directory holding the literal prefix of the glob
  if (ga) { pa = lit(a); return pa == b || index(pa, b "/") == 1 }
  if (gb) { pb = lit(b); return pb == a || index(pb, a "/") == 1 }
  return 0
}
FILENAME == ARGV[1] {   # the tickets file
  known[$1] = 1; tf[$1] = $2; tb[$1] = $3; tu[$1] = $4; next
}
/^#/ || /^[ \t]*$/ { next }
{
  if (NF < 10) { printf "optivem: speedup.sh: state line %d has %d fields, expected 10 or more\n", FNR, NF > "/dev/stderr"; bad = 1; exit 1 }
  n++; lane[n] = ($1 != "" || n == 1) ? $1 : lane[n - 1]; ref[n] = $2; st[n] = $6
  bat[n] = ($11 ~ /^[0-9]+$/) ? $11 + 0 : (n == 1 ? 1 : bat[n - 1])
  sz = ($5 == "big" || $5 == "medium") ? $5 : "small"
  est[n] = (sz == "small") ? ev[1] : (sz == "medium") ? ev[2] : ev[3]
  if (!(lane[n] in seen)) { seen[lane[n]] = 1; order[++nl] = lane[n]; lb[lane[n]] = bat[n] }
  if ((st[n] == "queued" || st[n] == "running") && !($2 in known)) { printf "optivem: speedup.sh: %s (state line %d) has no line in the tickets file\n", $2, FNR > "/dev/stderr"; bad = 1; exit 1 }
  if (st[n] == "queued" || st[n] == "running") { open[n] = 1; ll[lane[n]] += est[n]; lopen[lane[n]] = lopen[lane[n]] (lopen[lane[n]] == "" ? "" : " ") n }
  idx[ref[n]] = n
}
BEGIN { split(estimates, ev, ",") }
END {
  if (bad) exit 1
  for (l in ll) if (ll[l] > 0) any = 1
  if (!any) { print "critical-path ~0m: nothing open"; print "speedup none: no queued or running ticket"; exit 0 }
  base = total(lb, ll)
  # the critical path: the longest lane of each batch, batches in order
  split("", mx); split("", ml)
  for (j = 1; j <= nl; j++) { l = order[j]; b = lb[l]; if (ll[l] > 0 && ll[l] > mx[b]) { mx[b] = ll[l]; ml[b] = l } }
  nb = 0; for (b in mx) bs[++nb] = b + 0
  for (i = 2; i <= nb; i++) { t = bs[i]; for (k = i - 1; k >= 1 && bs[k] > t; k--) bs[k + 1] = bs[k]; bs[k + 1] = t }
  cp = ""; for (i = 1; i <= nb; i++) cp = cp (i > 1 ? " -> " : "") ml[bs[i]] " (batch " bs[i] ", ~" fmt(mx[bs[i]]) ")"
  print "critical-path ~" fmt(base) ": " cp
  first = bs[1]; moves = 0
  for (j = 1; j <= nl; j++) {
    l = order[j]; if (ll[l] <= 0) continue
    m = split(lopen[l], ti, " "); refs = ""; for (i = 1; i <= m; i++) refs = refs (i > 1 ? "," : "") ref[ti[i]]
    # move 1: a later-batch lane with no blocker outside it and no shared file with the earlier open lanes
    if (lb[l] > first) {
      free = 1; why = ""
      for (i = 1; i <= m && free; i++) {
        nb2 = split(tb[ref[ti[i]]], bl, " ")
        for (q = 1; q <= nb2; q++) { o = bl[q]; if (!(o in idx) || lane[idx[o]] != l) { free = 0; why = ref[ti[i]] " is blocked by " o } }
      }
      for (i = 1; i <= m && free; i++) {
        nf = split(tf[ref[ti[i]]], fa, " ")
        if (nf == 0) { free = 0; break }   # unknown files: it may share one
        for (p = 1; p <= n && free; p++) {
          if (!open[p] || lb[lane[p]] >= lb[l] || repo(ref[p]) != repo(ref[ti[i]])) continue
          ng = split(tf[ref[p]], fb, " ")
          for (q = 1; q <= nf && free; q++) for (r = 1; r <= ng && free; r++) if (shares(fa[q], fb[r])) { free = 0 }
        }
      }
      if (free) {
        copy(lb, nlb); nlb[l] = first; s = base - total(nlb, ll)
        if (s > 0) { printf "speedup second-clone %s: lane %s (batch %d) waits on no blocked-by link and shares no file with the earlier batches, start it now in a second clone, saves ~%s\n", refs, l, lb[l], fmt(s); moves++ }
      }
    }
    # move 2: a lane spanning several build units; its longest chain is the same-unit order plus its blocked-by links
    split("", us); nu = 0
    for (i = 1; i <= m; i++) { u = tu[ref[ti[i]]]; if (u != "" && u != "full" && !(u in us)) { us[u] = 1; nu++ } }
    if (nu >= 2) {
      split("", fin); split("", lastu); longest = 0; barrier = 0
      for (i = 1; i <= m; i++) {
        # a ticket on the full gate (or with no unit) waits for the lane so far, and the rest wait for it
        p = ti[i]; u = tu[ref[p]]; s0 = (u == "" || u == "full") ? longest : (u in lastu) ? fin[lastu[u]] : 0
        if (barrier > s0) s0 = barrier
        nb2 = split(tb[ref[p]], bl, " ")
        for (q = 1; q <= nb2; q++) if ((bl[q] in idx) && (idx[bl[q]] in fin) && fin[idx[bl[q]]] > s0) s0 = fin[idx[bl[q]]]
        fin[p] = s0 + est[p]; if (u == "" || u == "full") barrier = fin[p]; else lastu[u] = p; if (fin[p] > longest) longest = fin[p]
      }
      copy(ll, nll); nll[l] = longest; s = base - total(lb, nll)
      if (s > 0) { printf "speedup split-units %s: lane %s spans %d build units, one lane per unit, a dependent starting when its blocker is committed, saves ~%s\n", refs, l, nu, fmt(s); moves++; continue }
    }
    # move 3: a lane at least 2x the next-longest of its batch, split into groups sharing no file and no blocked-by link
    next2 = 0; for (k in ll) if (k != l && lb[k] == lb[l] && ll[k] > next2) next2 = ll[k]
    if (m >= 2 && ll[l] >= 2 * next2) {
      split("", grp); for (i = 1; i <= m; i++) grp[i] = i
      do {
        changed = 0
        for (i = 1; i <= m; i++) for (k = i + 1; k <= m; k++) {
          if (grp[i] == grp[k]) continue
          link = 0; a = ref[ti[i]]; c = ref[ti[k]]
          if (index(" " tb[a] " ", " " c " ") || index(" " tb[c] " ", " " a " ")) link = 1
          nf = split(tf[a], fa, " "); ng = split(tf[c], fb, " ")
          for (q = 1; q <= nf && !link; q++) for (r = 1; r <= ng && !link; r++) if (shares(fa[q], fb[r])) link = 1
          if (!link && (nf == 0 || ng == 0)) link = 1   # a ticket with no known files is kept with the others
          if (link) { g = grp[k]; for (r = 1; r <= m; r++) if (grp[r] == g) grp[r] = grp[i]; changed = 1 }
        }
      } while (changed)
      split("", gl); ng2 = 0; longest = 0
      for (i = 1; i <= m; i++) { if (!(grp[i] in gl)) ng2++; gl[grp[i]] += est[ti[i]]; if (gl[grp[i]] > longest) longest = gl[grp[i]] }
      if (ng2 >= 2) {
        copy(ll, nll); nll[l] = longest; s = base - total(lb, nll)
        if (s > 0) { printf "speedup split-long %s: lane %s is ~%s, at least 2x the next-longest of batch %d (~%s), and splits into %d groups sharing no file, one worker per group, saves ~%s\n", refs, l, fmt(ll[l]), lb[l], fmt(next2), ng2, fmt(s); moves++ }
      }
    }
  }
  if (!moves) print "speedup none: no later-batch lane is free to start now, no lane spans build units, and no lane at least 2x the next-longest splits into file-disjoint groups (or a move would not shorten the critical path)"
}' "$filled" <(tr -d '\r' <"$state")
