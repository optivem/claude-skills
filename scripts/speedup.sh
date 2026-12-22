#!/usr/bin/env bash
# Finds the faster schedule for an implement run, before its first estimate and again on every change
# (optivem/claude-skills#857, #925): reads the progress state file (lanes, refs, sizes, batch) and each ticket's files and
# blocked-by links, and prints the critical path and every safe move, so the speed-up check is a script, not a judgment.
# Usage: speedup.sh <state-file> --tickets <file> [-C <clone>] [--estimates <small>,<medium>,<big>]
#   <state-file>  progress.sh's state file (its header has the fields); only queued and running tickets count, each at
#                 its size's estimate (--estimates minutes, default 10,30,90: pass progress-estimates.sh get's line)
#   --tickets     one tab-separated line per ticket: `<ref>  <files, space-separated>  <blocked-by refs, space-separated>
#                 [<build unit>]  [after <refs>]` (files: the ticket's Touches, repo-relative, globs allowed; `-` for none)
#                 (a glob or a directory covers the files under it; a ticket with no known files, `-`, is never moved
#                 to a second clone). Every queued or running ticket of the state file needs a line: a missing one fails.
#                 A file may name the part the ticket changes, `<file>::<part>` (e.g. `scripts/x.sh::parse`): the file
#                 counts as shared, the part only says that own-checkout is possible
#                 `after <refs>` (with or without the build unit column before it): tickets of the state file this one must
#                 follow by a decision, with no blocked-by link; it holds every move as a blocked-by link does. A ref not in
#                 the state file fails
#   -C <clone>    a ticket without a build unit column gets it from the clone's gateUnits setting (gate.sh units: the
#                 units its files belong to; a file outside every unit: the full gate). No gateUnits, or no -C: the
#                 whole repo is one build unit, so split-units only comes from the unit column
#   <state-file>.activity  (optional, read when it exists; optivem/claude-skills#925) what the state file can't say, one
#                 tab-separated line each, `<ref>` a ticket of the state file; an unknown kind or ref fails:
#                   review <ref> started|passed|fixes|fixing   its review (no line: not started; fixes: its fix is not
#                                                       worked yet; fixing: a worker is on it, so the ticket is never moved
#                                                       and holds its files as a running one does). The last line counts
#                   review <owner/repo> none            the repo has no review gate: its commits need no review
#                   open <ref> <files>                  the files a running (or fixing) ticket still has open or will still change
#                                                       (no line: all its files in --tickets)
#                   made <ref> <files>                  files a running ticket has committed or created and is done with
#                   swept <ref> <sha>                   a full test run covering this commit was started or passed
#                   idle <N>                            idle workers (no line: the lanes whose tickets are all finished)
#                   room no                             the computer is at its job limit: moves that add work are `held`
#                   release <owner/repo>                its closing work was started
#                   closeout <owner/repo>               its end-of-run checks were started
# A successful run stores the state it checked (each ticket's status, commit and lane) in <state-file>.speedup, which
# progress.sh compares to print `speed-up check due`.
# Prints `critical-path ~<total>: <lane> (batch <b>, ~<min>) -> ...` (the longest lane of each batch, batches in order),
# then one `speedup <move> <refs>: <why>[, saves ~<min>]` line per move (the first three only when they shorten the total;
# the others say `saves` when they do), `held <move> <refs>: <why>` for a move the computer has no room for now, or one
# `speedup none: <why>` line. Moves:
#   second-clone  a lane of a later batch none of whose tickets is blocked by a ticket outside it, sharing no file with
#                 the open lanes of the earlier batches: start it now in a second clone
#   split-units   a lane whose open tickets span several build units: one lane per unit, a dependent starting when its
#                 blocker is committed
#   split-long    a lane at least 2x the next-longest lane of its batch that split-units does not shorten, whose tickets fall into
#                 groups sharing no file and no blocked-by link: one worker per group
#   review-now    a committed ticket with no review started, whatever its lane is still doing
#   hand-over     a queued ticket, or a committed one waiting for its review fixes, in a busy lane, sharing no file with a
#                 running ticket's open files nor with a later ticket of its lane, while a worker is idle: that worker takes it
#   own-checkout  a queued ticket that shares files with the tickets before it only in different, named parts: start it in
#                 its own checkout, the change there small and separate
#   split-seam    a queued ticket held only by shared files, when each running ticket it shares one with has already made a
#                 separate file: start it in new files against a short fixed contract
#   push-now      a repo whose commits all passed review while other tickets of it are still open: test and push them now
#   early-sweep   commits no full test run covers yet (not when push-now tests them): run it on a clean copy of HEAD
#   prepare-release  a repo with only running tickets left next to its committed ones: start its closing work
#   close-out     a repo whose tickets are all pushed: run its end-of-run checks now
# A queued ticket is moved only when nothing blocks it (a blocker committed in this run no longer does), its files are
# known, and it shares no file with a running or fixing ticket, a ticket before it in the state file, or one just moved
# (own-checkout and split-seam: only as described), and no later ticket of its lane, which that lane's worker would start
# next, shares a file with it (own-checkout and split-seam: the same part of a file, or an unnamed one). Never printed for a ticket that shares an open file otherwise.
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
filled="$(mktemp)"; rows="$(mktemp)"; act="$(mktemp)"; snap=""; trap 'rm -f "$filled" "$rows" "$act" ${snap:+"$snap"}' EXIT
# One copy of the state for the whole check, so the state stored at the end is the one that was checked.
tr -d '\r' <"$state" >"$rows"
if [ -e "$state.activity" ]; then tr -d '\r' <"$state.activity" >"$act"; fi
while IFS=$'\t' read -r ref files blockers unit after || [ -n "$ref" ]; do
  ref="${ref%$'\r'}"; files="${files%$'\r'}"; blockers="${blockers%$'\r'}"; unit="${unit%$'\r'}"; after="${after%$'\r'}"
  [ -n "$ref" ] && [ "${ref:0:1}" != "#" ] || continue
  if [[ "$unit" =~ ^[Aa]fter([[:space:]]|$) ]] && [ -z "$after" ]; then after="$unit"; unit=""; fi
  if [ -n "$after" ]; then
    [[ "$after" =~ ^[Aa]fter(\ +[^[:space:]\#]+\#[0-9]+)+\ *$ ]] || { echo "optivem: speedup.sh: $ref: \`$after\` in the tickets file needs refs: after <owner/repo#N> ..." >&2; exit 1; }
    after="${after#?fter }"
  fi
  # Only spaces is unknown too (and would leave an empty array below, an unbound variable on bash 3.2).
  [ "$files" != "-" ] && [[ "$files" =~ [^[:space:]] ]] || files=""
  [ "$blockers" != "-" ] || blockers=""
  if [ -z "$unit" ] && [ -n "$files" ]; then
    read -ra fa <<<"$files"; fa=("${fa[@]%%::*}")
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
  printf '%s\t%s\t%s\t%s\t%s\n' "$ref" "$files" "$blockers" "$unit" "$after"
done <"$tickets" >"$filled"

awk -F'\t' -v estimates="$estimates" -v actname="$state.activity" '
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
  sub(/::.*$/, "", a); sub(/::.*$/, "", b)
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
# how two file lists meet: 0 no shared file, 1 a shared file, 2 shared only in different named parts of the same files
function meet(x, y,   fx, fy, nx, ny, a, b, px, py, hit) {
  nx = split(x, fx, " "); ny = split(y, fy, " "); hit = 0
  for (a = 1; a <= nx; a++) for (b = 1; b <= ny; b++) {
    if (!shares(fx[a], fy[b])) continue
    px = index(fx[a], "::"); py = index(fy[b], "::")
    if (!px || !py || substr(fx[a], 1, px - 1) != substr(fy[b], 1, py - 1) || substr(fx[a], px) == substr(fy[b], py)) return 1
    hit = 2
  }
  return hit
}
# a committed ticket whose review fix is being worked, and a ticket a worker is on now: it runs, or its fix is being worked
function fixing(p) { return (st[p] == "committed" || st[p] == "reviewing") && (ref[p] in review) && review[ref[p]] == "fixing" }
function active(p) { return st[p] == "running" || fixing(p) }
# the files a ticket holds: what an active one still has open when that is known, else all its files
function held(p) { return (active(p) && (ref[p] in aopen)) ? aopen[ref[p]] : tf[ref[p]] }
# ticket p shares a file with a review fix being worked, or may (unknown files)
function onfix(p,   q) {
  for (q = 1; q <= n; q++) if (q != p && fixing(q) && repo(ref[q]) == repo(ref[p]) && (tf[ref[p]] == "" || (held(q) == "" && !(ref[q] in aopen)) || meet(tf[ref[p]], held(q)))) return 1
  return 0
}
# ticket p waits for a ticket outside its lane that is not finished
function waits(p,   bl, q, c) {
  c = split(tb[ref[p]], bl, " ")
  for (q = 1; q <= c; q++) if (!(bl[q] in idx) || (lane[idx[bl[q]]] != lane[p] && !finished(idx[bl[q]]))) return 1
  return 0
}
function finished(p) { return st[p] == "committed" || st[p] == "reviewing" || st[p] == "done" || st[p] == "rerun" }
# a blocker that is not finished in this run (one outside the run is open: the tickets file lists open blockers only)
function blocked(p,   bl, q, c) {
  c = split(tb[ref[p]], bl, " ")
  for (q = 1; q <= c; q++) if (!(bl[q] in idx) || !finished(idx[bl[q]])) return 1
  return 0
}
# the minutes saved by giving ticket p a lane of its own in the first open batch
function own(p,   nll, nlb) {
  if (!open[p]) return 0
  copy(ll, nll); copy(lb, nlb); nll[lane[p]] -= est[p]; nll[SUBSEP "own"] = est[p]; nlb[SUBSEP "own"] = first
  return base - total(nlb, nll)
}
function where(p,   q, s) {
  for (q = 1; q <= n; q++) if (st[q] == "running" && repo(ref[q]) == repo(ref[p]) && (tu[ref[q]] == tu[ref[p]] || tu[ref[q]] == "full" || tu[ref[p]] == "full")) return " (in a second clone: a running ticket holds its build unit)"
  return ""
}
function say(move, who, why, saves, adds) {
  if (adds && noroom) { printf "held %s %s: %s; the computer has no room for more jobs now\n", move, who, why; nheld++; return }
  printf "speedup %s %s: %s%s\n", move, who, why, (saves > 0 ? ", saves ~" fmt(saves) : ""); moves++
}
function mark(refs,   a, c, q) { c = split(refs, a, ","); for (q = 1; q <= c; q++) moved[idx[a[q]]] = 1 }
FILENAME == ARGV[1] {   # the tickets file
  known[$1] = 1; tf[$1] = $2; tb[$1] = $3 ($5 == "" ? "" : " " $5); tu[$1] = $4; ta[$1] = $5; next
}
/^#/ || /^[ \t]*$/ { next }
FILENAME == ARGV[3] {   # the activity file: checked against the state in END
  na++; ak[na] = $1; aw[na] = $2; av[na] = $3; al[na] = FNR; next
}
{
  if (NF < 10) { printf "optivem: speedup.sh: state line %d has %d fields, expected 10 or more\n", FNR, NF > "/dev/stderr"; bad = 1; exit 1 }
  n++; lane[n] = ($1 != "" || n == 1) ? $1 : lane[n - 1]; ref[n] = $2; st[n] = $6; sha[n] = $10; inrepo[repo($2)] = 1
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
  for (w in ta) {   # an order is only worth something when the ticket it names is there
    c = split(ta[w], bl, " ")
    for (q = 1; q <= c; q++) if (!(bl[q] in idx) || bl[q] == w) { printf "optivem: speedup.sh: tickets file: %s is after %s, which is %s\n", w, bl[q], bl[q] == w ? "itself" : "not in the state file" > "/dev/stderr"; exit 1 }
  }
  idle = -1
  for (i = 1; i <= na; i++) {
    a = ak[i]; w = aw[i]; v = av[i]; e = ""
    if (a == "review" && v == "none") { if (w in inrepo) noreview[w] = 1; else e = "repo " w " has no ticket in the state file" }
    else if (a == "release" || a == "closeout") { if (!(w in inrepo)) e = "repo " w " has no ticket in the state file"; else if (a == "release") released[w] = 1; else closed[w] = 1 }
    else if (a == "idle") { if (w ~ /^[0-9]+$/) idle = w + 0; else e = "idle needs a number" }
    else if (a == "room") { if (w == "no" || w == "yes") noroom = (w == "no"); else e = "room is yes or no" }
    else if (a != "review" && a != "open" && a != "made" && a != "swept") e = "unknown kind " a
    else if (!(w in idx)) e = "ticket " w " is not in the state file"
    else if (v == "") e = a " " w " has no value"
    else if (a == "review") { if (v == "started" || v == "passed" || v == "fixes" || v == "fixing") review[w] = v; else e = "review is started, passed, fixes, fixing or (for a repo) none" }
    else if (a == "open") aopen[w] = (v == "-") ? "" : v
    else if (a == "made") made[w] = (v == "-") ? "" : v
    else swept[w] = v
    if (e != "") { printf "optivem: speedup.sh: %s line %d: %s\n", actname, al[i], e > "/dev/stderr"; exit 1 }
  }
  for (p = 1; p <= n; p++) if (fixing(p) && !(ref[p] in known)) { printf "optivem: speedup.sh: %s (its review fix is being worked) has no line in the tickets file\n", ref[p] > "/dev/stderr"; exit 1 }
  for (l in ll) if (ll[l] > 0) any = 1
  if (!any) print "critical-path ~0m: nothing open"
  moves = 0
  if (any) {
  base = total(lb, ll)
  # the critical path: the longest lane of each batch, batches in order
  split("", mx); split("", ml)
  for (j = 1; j <= nl; j++) { l = order[j]; b = lb[l]; if (ll[l] > 0 && ll[l] > mx[b]) { mx[b] = ll[l]; ml[b] = l } }
  nb = 0; for (b in mx) bs[++nb] = b + 0
  for (i = 2; i <= nb; i++) { t = bs[i]; for (k = i - 1; k >= 1 && bs[k] > t; k--) bs[k + 1] = bs[k]; bs[k + 1] = t }
  cp = ""; for (i = 1; i <= nb; i++) cp = cp (i > 1 ? " -> " : "") ml[bs[i]] " (batch " bs[i] ", ~" fmt(mx[bs[i]]) ")"
  print "critical-path ~" fmt(base) ": " cp
  first = bs[1]
  for (j = 1; j <= nl; j++) {
    l = order[j]; if (ll[l] <= 0) continue
    m = split(lopen[l], ti, " "); refs = ""; for (i = 1; i <= m; i++) refs = refs (i > 1 ? "," : "") ref[ti[i]]
    # a queued ticket on the files of a review fix being worked stays where it is, and so does its lane
    fixheld = 0; outside = 0
    for (i = 1; i <= m; i++) if (st[ti[i]] == "queued") { if (onfix(ti[i])) fixheld = 1; if (waits(ti[i])) outside = 1 }
    if (fixheld) continue
    # move 1: a later-batch lane with no blocker outside it and no shared file with the earlier open lanes
    if (lb[l] > first) {
      free = 1; why = ""
      for (i = 1; i <= m && free; i++) {
        nb2 = split(tb[ref[ti[i]]], bl, " ")
        for (q = 1; q <= nb2; q++) { o = bl[q]; if (!(o in idx) || (lane[idx[o]] != l && !finished(idx[o]))) { free = 0; why = ref[ti[i]] " is blocked by " o } }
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
        if (s > 0) { printf "speedup second-clone %s: lane %s (batch %d) waits on no blocked-by link and shares no file with the earlier batches, start it now in a second clone, saves ~%s\n", refs, l, lb[l], fmt(s); moves++; mark(refs) }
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
      if (s > 0) { printf "speedup split-units %s: lane %s spans %d build units, one lane per unit, a dependent starting when its blocker is committed, saves ~%s\n", refs, l, nu, fmt(s); moves++; mark(refs); continue }
    }
    # move 3: a lane at least 2x the next-longest of its batch, split into groups sharing no file and no blocked-by link
    # (not with a ticket that waits on another lane: a group of its own would start it at once)
    next2 = 0; for (k in ll) if (k != l && lb[k] == lb[l] && ll[k] > next2) next2 = ll[k]
    if (m >= 2 && !outside && ll[l] >= 2 * next2) {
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
        if (s > 0) { printf "speedup split-long %s: lane %s is ~%s, at least 2x the next-longest of batch %d (~%s), and splits into %d groups sharing no file, one worker per group, saves ~%s\n", refs, l, fmt(ll[l]), lb[l], fmt(next2), ng2, fmt(s); moves++; mark(refs) }
      }
    }
  }
  }
  # Moves on committed work and on tickets held in a busy lane (optivem/claude-skills#925).
  for (p = 1; p <= n; p++) {
    if (st[p] == "running") busy[lane[p]] = ref[p]
    if (fixing(p) && !(lane[p] in busy)) busy[lane[p]] = ref[p]
    if (active(p) || st[p] == "queued") lact[lane[p]] = 1
    if (finished(p)) lfin[lane[p]] = 1
  }
  if (idle < 0) { idle = 0; for (l in lfin) if (!(l in lact)) idle++ }
  for (p = 1; p <= n; p++) if (st[p] == "committed" && !(ref[p] in review) && !(repo(ref[p]) in noreview))
    say("review-now", ref[p], "committed" ((lane[p] in busy) ? " while lane " lane[p] " is still on " busy[lane[p]] : "") " with no review started, start it now", 0, 0)
  for (p = 1; p <= n; p++) {
    fixes = (st[p] == "committed" || st[p] == "reviewing") && review[ref[p]] == "fixes"
    if (moved[p] || tf[ref[p]] == "" || !(st[p] == "queued" || fixes) || blocked(p)) continue
    worst = 0; seam = ""; behind = ""; noseam = 0; later = 0; laterpart = 0
    for (q = 1; q <= n; q++) {
      if (q == p || repo(ref[q]) != repo(ref[p])) continue
      # a later ticket of the same lane sharing a file: the busy worker would start it next, on the same file
      if (st[q] == "queued" && (q > p || fixes) && lane[q] == lane[p] && (tf[ref[q]] == "" || meet(tf[ref[p]], tf[ref[q]]))) {
        later = 1; if (tf[ref[q]] == "" || meet(tf[ref[p]], tf[ref[q]]) == 1) laterpart = 1
      }
      # held by: a running or fixing ticket, one just moved, and (for a queued one) an open ticket before it
      if (!(active(q) || moved[q] || (st[q] == "queued" && q < p && !fixes))) continue
      if (held(q) == "" && !(active(q) && (ref[q] in aopen))) { worst = 1; noseam = 1; continue }   # unknown files: it may share one
      m = meet(tf[ref[p]], held(q))
      if (m == 0) continue
      behind = behind (behind == "" ? "" : ", ") ref[q]
      if (m == 1) worst = 1; else if (worst == 0) worst = 2
      # a seam: a file the running ticket made and no longer has open, outside the files of the queued one
      g = ""
      if (st[q] == "running" && (ref[q] in made)) {
        c = split(made[ref[q]], fm, " ")
        for (i = 1; i <= c && g == ""; i++) {
          if (meet(fm[i], tf[ref[p]])) continue
          taken = 0
          for (k = 1; k <= n; k++) if (active(k) && repo(ref[k]) == repo(ref[p]) && (k != q || (ref[k] in aopen)) && meet(fm[i], held(k))) taken = 1
          if (!taken) g = fm[i]
        }
      }
      if (g == "") noseam = 1; else seam = seam (seam == "" ? "" : ", ") g " from " ref[q]
    }
    if (worst == 0) {
      if ((lane[p] in busy) && idle > 0 && !later) {
        say("hand-over", ref[p], (fixes ? "its review fixes wait" : "it waits") " in lane " lane[p] " behind " busy[lane[p]] " but shares no open file, give it to an idle worker" where(p), own(p), 1)
        idle--; moved[p] = 1
      }
    } else if (!fixes && worst == 2 && !laterpart) {
      say("own-checkout", ref[p], "it touches the same file as " behind " in a different part, start it in its own checkout, its change there small and separate", own(p), 1); moved[p] = 1
    } else if (!fixes && worst == 1 && !noseam && seam != "" && !laterpart) {
      say("split-seam", ref[p], "only shared files hold it behind " behind ", which has already made " seam ": fix a short contract, then start it in new files", own(p), 1); moved[p] = 1
    }
  }
  for (p = 1; p <= n; p++) {
    r = repo(ref[p]); if (r in rseen) continue
    rseen[r] = 1; run = 0; que = 0; com = 0; push = 0; unrev = 0; other = 0; cl = ""; sl = ""
    for (q = p; q <= n; q++) {
      if (repo(ref[q]) != r) continue
      if (st[q] == "running") run++
      else if (st[q] == "queued") que++
      else if (st[q] == "committed" || st[q] == "reviewing") {
        com++; cl = cl (cl == "" ? "" : ",") ref[q]
        if (!(r in noreview) && review[ref[q]] != "passed") unrev++
        if (!fixing(q) && (!(ref[q] in swept) || swept[ref[q]] != sha[q])) sl = sl (sl == "" ? "" : ",") ref[q]
      }
      else if (st[q] == "done" || st[q] == "rerun") push++
      else if (st[q] != "stuck") other++
    }
    pn = com > 0 && unrev == 0 && run + que > 0
    if (pn) say("push-now", r, cl " passed review and only wait for other tickets, " (sl == "" ? "" : "test them on a clean copy of HEAD and ") "push them now", 0, 1)
    if (sl != "" && !pn) say("early-sweep", sl, "committed in " r " and not covered by a full test run, run it now on a clean copy of HEAD", 0, 1)
    if (run > 0 && que == 0 && other == 0 && com + push > 0 && !(r in released)) say("prepare-release", r, "only running tickets are left, start its closing work (docs rows, version bump, a full test run) in an integration checkout", 0, 1)
    if (push > 0 && run + que + com + other == 0 && !(r in closed)) say("close-out", r, "all its tickets are pushed, run its end-of-run checks now", 0, 0)
  }
  if (moves + nheld == 0 && !any) print "speedup none: no queued or running ticket"
  else if (moves + nheld == 0) print "speedup none: no later-batch lane is free to start now, no lane spans build units, no lane at least 2x the next-longest splits into file-disjoint groups (or a move would not shorten the critical path), and no committed, queued or pushed work can move on now"
}' "$filled" "$rows" "$act"

# The state just checked, for progress.sh (written last, so a failed check never counts as one).
snap="$(mktemp "$state.speedup.XXXXXX")"
awk -F'\t' -v OFS='\t' '/^#/ || /^[ \t]*$/ { next } { n++; l = ($1 != "" || n == 1) ? $1 : l; print $2, $6, $10, l }' "$rows" >"$snap"
mv -f "$snap" "$state.speedup"; snap=""
