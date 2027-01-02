#!/usr/bin/env bash
# Finds the faster schedule for an implement run, before its first estimate and again on every change
# (optivem/claude-skills#857, #925): reads the progress state file (lanes, refs, sizes, batch) and each ticket's files and
# blocked-by links, and prints the critical path and every safe move, so the speed-up check is a script, not a judgment.
# Usage: speedup.sh <state-file> --tickets <file> [-C <clone>] [--estimates <small>,<medium>,<big>] [--test-run <minutes>] [--start | --workers <N>]
#   <state-file>  progress.sh's state file (its header has the fields); only queued and running tickets count, each at
#                 its size's estimate (--estimates minutes, default 10,30,90: pass progress-estimates.sh get's line)
#   --test-run    the length of one full test run, for push-now (default 5: a full run of the plugin repo takes about
#                 5 minutes, optivem/claude-skills#1031; pass the minutes of the repo's last full run when known)
#   --tickets     one tab-separated line per ticket: `<ref>  <files, space-separated>  <blocked-by refs, space-separated>
#                 [<build unit>]  [after <refs>]` (files: the ticket's Touches, repo-relative, globs allowed; `-` for none)
#                 (a glob or a directory covers the files under it; a ticket with no known files, `-`, is never moved
#                 to another lane). Every queued or running ticket of the state file needs a line: a missing one fails.
#                 A file may name the part the ticket changes, `<file>::<part>` (e.g. `scripts/x.sh::parse`). Every lane
#                 works in its own clone (lane-clone.sh, optivem/claude-skills#959), so a shared file alone holds nothing:
#                 two tickets may not run at the same time only when both name the same part of a file (or `after`), or
#                 share most of their code files with no parts named (optivem/claude-skills#983, as `brief.sh groups`):
#                 at least half of the code files of the later one (by state file order) are on the earlier one's line,
#                 a file not counting when both name a part of it, docs not counted (`docs/`, README, CONTRIBUTING, LAYOUT,
#                 CHANGELOG, LICENSE, CLAUDE.md). Below, this counts as the same part
#                 `after <refs>` (with or without the build unit column before it): tickets of the state file this one must
#                 follow by a decision, with no blocked-by link; it holds every move as a blocked-by link does. A ref not in
#                 the state file fails
#   -C <clone>    a ticket without a build unit column gets it from the clone's gateUnits setting (gate.sh units: the
#                 units its files belong to; a file outside every unit: the full gate). No gateUnits, or no -C: the
#                 whole repo is one build unit, so split-units only comes from the unit column
#   --start       no worker runs yet (the check before the first one starts): the tickets the state file already has
#                 `running` are not part of the measured load
#   --workers     the worker cap, instead of the one worker-cap.sh reads from the computer (free memory, CPU load, other sessions, at most 8)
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
#                   priority <ref> P0|P1|P2|P3          the ticket's priority label (no line: not a P0; only P0 changes a move)
#                   room no                             the computer is at its job limit: moves that add work are `held`
#                   release <owner/repo>                its closing work was started
#                   closeout <owner/repo>               its end-of-run checks were started
# A successful run stores the state it checked (each ticket's status, commit and lane) in <state-file>.speedup, which
# progress.sh compares to print `speed-up check due`, and its result in <state-file>.speedup.result
# (`<epoch><tab><result>`: what was split or could move and the minutes saved, or `none, <why>`;
# optivem/claude-skills#972), which progress.sh's `Speed-up:` line shows.
# Prints `critical-path ~<total>: <lane> (batch <b>, ~<min>) -> ...` (the longest lane of each batch, batches in order)
# and `workers <cap>: <why>` (worker-cap.sh's line, also when the load cannot be read and 2 is used), then one `speedup <move> <refs>: <why>[, saves ~<min>]` line per move (the first three only when they shorten the total;
# the others say `saves` when they do), `held <move> <refs>: <why>` for a move the computer has no room for now, or one
# `speedup none: <why>` line, and last, while a ticket is open, one result line (optivem/claude-skills#944):
#   split-result: split <what>; saves ~<min> (~<before> -> ~<after>); the critical path (or the worker cap) limits the gain: <its tickets>
#   split-result: nothing split: <every queued ticket is held (a link, an order, the same part of a file, unknown files; never a shared file alone) | the computer is full or has room for too few more | the critical path, its tickets>
# Below, "the same part" is the same named part of a file, or unknown files. The three split moves are printed only when they save at least 5 minutes, and never add workers above the
# cap, counted over all batches. Moves:
#   start-lane    a lane of a later batch none of whose tickets is blocked by a ticket outside it, changing no part of a
#                 file that the open lanes of the earlier batches change too: start it now, in its own clone
#   split-units   a lane whose open tickets span several build units: one lane per unit, a dependent starting when its
#                 blocker is committed
#   split-long    a lane at least 2x the next-longest lane of its batch that split-units does not shorten, whose tickets fall into
#                 groups sharing no part of a file and no blocked-by link: one worker per group
#   split-queued  queued tickets of any lane that share no part of a file and no blocked-by link with the open tickets ahead of them
#                 there, share none with any other lane, and wait for no unfinished ticket elsewhere, in any batch: a new worker takes them, with the later tickets that share
#                 a part only with them. Judged together over all lanes (four equal lanes only get shorter together), with
#                 the fewest new workers. `<ref> then waits for <refs>`: a ticket that stays shares a part or a link with a
#                 moved one, and starts only after that one's commit
#   later-push    a big lane (at least the big estimate, and at least 2x the longest of the lanes that ship before it) that no
#                 open ticket of another lane waits for: it works on beside them, but its commits ship in the push named
#                 (the state file's push field), so the small finished work does not wait for it (optivem/claude-skills#961).
#                 Only once this check splits nothing: a split can make the lane short enough. Never a lane with an open P0
#   review-now    a committed ticket with no review started, whatever its lane is still doing
#   hand-over     a queued ticket, or a committed one waiting for its review fixes, in a busy lane, sharing no part with a
#                 running ticket's open files nor with a later ticket of its lane, while a worker is idle: that worker takes it
#   split-seam    a queued ticket held only by the same parts, when each running ticket it shares one with has already made a
#                 separate file: start it in new files against a short fixed contract
#   push-now      a push of its own, only in two cases, since each costs a full test run (optivem/claude-skills#1031): a
#                 P0 (`priority` line) that passed review, at once, whatever else waits; or reviewed commits of the next push
#                 that the slowest lane of that push (its open tickets and review fixes) would hold longer than --test-run,
#                 or that are all of that push while a later one is still open. It names what goes: each ticket only with
#                 the tickets it needs (blocked-by or `after`); a need neither pushed nor going holds it
#   early-sweep   commits no full test run covers yet (not when push-now tests them): run it on a clean copy of HEAD, its
#                 independent checks side by side, as many as the worker cap leaves room for
#   prepare-release  a repo with only running tickets left next to its committed ones: start its closing work
#   close-out     a repo whose tickets are all pushed: run its end-of-run checks now
# A queued ticket is moved only when nothing blocks it (a blocker committed in this run no longer does), its files are
# known, and it shares no part of a file with a running or fixing ticket, a ticket before it in the state file, or one
# just moved (split-seam: only as described), and no later ticket of its lane, which that lane's worker would start next,
# shares one with it. A move that shares a file names it, `shares <file> with <refs>`: the change there stays small.
# Exit codes: 0 ok, 1 a malformed input, a ticket missing from --tickets or a gate.sh error, 2 bad arguments.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '5,5p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
state=""; tickets=""; dir=""; estimates="10,30,90"; start=false; workers=""; testrun=5
while [ $# -gt 0 ]; do
  case "$1" in
    --tickets) [ $# -ge 2 ] || usage; tickets="$2"; shift 2 ;;
    -C) [ $# -ge 2 ] || usage; dir="$2"; shift 2 ;;
    --estimates) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+,[0-9]+,[0-9]+$ ]] || usage; estimates="$2"; shift 2 ;;
    --test-run) [ $# -ge 2 ] && [[ "$2" =~ ^[1-9][0-9]{0,3}$ ]] || usage; testrun="$2"; shift 2 ;;
    --start) start=true; shift ;;
    --workers) [ $# -ge 2 ] && [[ "$2" =~ ^[1-9][0-9]{0,2}$ ]] || usage; workers="$2"; shift 2 ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) [ -z "$state" ] || usage; state="$1"; shift ;;
  esac
done
[ -n "$state" ] && [ -n "$tickets" ] || usage
[ -r "$state" ] || { echo "optivem: cannot read the state file $state" >&2; exit 1; }
[ -r "$tickets" ] || { echo "optivem: cannot read the tickets file $tickets" >&2; exit 1; }

# Fill in the build unit column: gateUnits (with -C), else one unit for the whole repo.
filled="$(mktemp)"; rows="$(mktemp)"; act="$(mktemp)"; snap=""; report="$(mktemp)"; trap 'rm -f "$filled" "$rows" "$act" "$report" ${snap:+"$snap"}' EXIT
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

# The worker cap: what runs now (a lane with a running ticket or a review fix being worked) plus the room the computer has.
if [ -n "$workers" ]; then capline="workers $workers: given with --workers"
else
  running=0
  if ! $start; then
    running="$(awk -F'\t' 'FILENAME == ARGV[1] { if ($1 == "review") fix[$2] = ($3 == "fixing"); next }
      /^#/ || /^[ \t]*$/ { next }
      { n++; l = ($1 != "" || n == 1) ? $1 : l; if (($6 == "running" || (($6 == "committed" || $6 == "reviewing") && fix[$2])) && !(l in seen)) { seen[l] = 1; c++ } }
      END { print c + 0 }' "$act" "$rows")"
  fi
  capline="$(bash "$here/worker-cap.sh" --running "$running" ${dir:+-C "$dir"})" || { echo "optivem: speedup.sh: worker-cap.sh failed (see above)" >&2; exit 1; }
  workers="${capline#workers }"; workers="${workers%%:*}"
  [[ "$workers" =~ ^[1-9][0-9]*$ ]] || { echo "optivem: speedup.sh: worker-cap.sh printed no cap: $capline" >&2; exit 1; }
fi

CAPLINE="$capline" awk -F'\t' -v cap="$workers" -v estimates="$estimates" -v testrun="$testrun" -v actname="$state.activity" '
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
# two file lists name the same part of a shared file: what two lanes, each in its own clone, may not both change
function meet(x, y,   fx, fy, nx, ny, a, b, px, py) {
  nx = split(x, fx, " "); ny = split(y, fy, " ")
  for (a = 1; a <= nx; a++) for (b = 1; b <= ny; b++) {
    px = index(fx[a], "::"); py = index(fy[b], "::")
    if (px && py && substr(fx[a], px) == substr(fy[b], py) && shares(fx[a], fy[b])) return 1
  }
  return 0
}
# at least half of the code files of list x (those of the later ticket) are on list y, not counting a file both name a part of
function isdoc(f) { return f ~ /(^|\/)docs\// || f ~ /(^|\/)(README|CONTRIBUTING|LAYOUT|CHANGELOG|LICENSE|CLAUDE)(\.md)?$/ }
function majority(x, y,   fx, fy, nx, ny, a, b, f, seen, hit, nc, cnt) {
  nx = split(x, fx, " "); ny = split(y, fy, " ")
  for (a = 1; a <= nx; a++) {
    f = fx[a]; sub(/::.*$/, "", f)
    if (f == "" || isdoc(f)) continue
    if (!(f in seen)) { seen[f] = 1; nc++ }
    for (b = 1; b <= ny; b++) if (!(f in hit) && !(index(fx[a], "::") && index(fy[b], "::")) && shares(fx[a], fy[b])) { hit[f] = 1; cnt++ }
  }
  return cnt > 0 && 2 * cnt >= nc
}
# ticket p and ticket q, q holding the files of list, share most code files: the later of the two is measured
function heavy(p, q, list) { return p > q ? majority(tf[ref[p]], list) : majority(list, tf[ref[p]]) }
# a file is one of a list, or covered by it, whatever the part
function cover(f, y,   fy, ny, b) { ny = split(y, fy, " "); for (b = 1; b <= ny; b++) if (shares(f, fy[b])) return 1; return 0 }
# `; shares <file> with <refs>` for the files that the tickets of refs share with open tickets that are not among them
function also(refs,   a, c, i, q, fx, fy, nx, ny, x, y, f, by, ord2, no, out) {
  c = split(refs, a, ","); no = 0; split("", by)
  for (i = 1; i <= c; i++) for (q = 1; q <= n; q++) {
    if (index("," refs ",", "," ref[q] ",") || !(open[q] || fixing(q)) || repo(ref[q]) != repo(a[i])) continue
    nx = split(tf[a[i]], fx, " "); ny = split(held(q), fy, " ")
    for (x = 1; x <= nx; x++) for (y = 1; y <= ny; y++) if (shares(fx[x], fy[y])) {
      f = fx[x]; sub(/::.*$/, "", f); if (!(f in by)) ord2[++no] = f
      if (index(" " by[f] ",", " " ref[q] ",") == 0) by[f] = by[f] (by[f] == "" ? "" : ", ") ref[q]
    }
  }
  out = ""; for (i = 1; i <= no; i++) out = out (out == "" ? "; shares " : ", ") ord2[i] " with " by[ord2[i]]
  return out
}
# a committed ticket whose review fix is being worked, and a ticket a worker is on now: it runs, or its fix is being worked
function fixing(p) { return (st[p] == "committed" || st[p] == "reviewing") && (ref[p] in review) && review[ref[p]] == "fixing" }
function active(p) { return st[p] == "running" || fixing(p) }
# the `open` files of ticket p: one without a part stands for the parts the tickets file names in it
function parts(p, list,   f, fx, nf, nx, i, k, hit, out) {
  nf = split(list, f, " "); nx = split(tf[ref[p]], fx, " "); out = ""
  for (i = 1; i <= nf; i++) {
    hit = 0
    if (index(f[i], "::") == 0) for (k = 1; k <= nx; k++) if (index(fx[k], "::") && shares(f[i], fx[k])) { hit = 1; out = out " " fx[k] }
    if (!hit) out = out " " f[i]
  }
  return substr(out, 2)
}
# the files a ticket holds: what an active one still has open when that is known, else all its files
function held(p) { return (active(p) && (ref[p] in aopen)) ? aopen[ref[p]] : tf[ref[p]] }
# ticket p changes the same part as a review fix being worked, or may (unknown files)
function onfix(p,   q) {
  for (q = 1; q <= n; q++) if (q != p && fixing(q) && repo(ref[q]) == repo(ref[p]) && (tf[ref[p]] == "" || (held(q) == "" && !(ref[q] in aopen)) || meet(tf[ref[p]], held(q)) || heavy(p, q, held(q)))) return 1
  return 0
}
# ticket p waits for a ticket outside its lane that is not finished, or for one of its lane nobody will work on (stuck)
function waits(p,   bl, q, c) {
  c = split(tb[ref[p]], bl, " ")
  for (q = 1; q <= c; q++) if (!(bl[q] in idx) || (!finished(idx[bl[q]]) && (lane[idx[bl[q]]] != lane[p] || !open[idx[bl[q]]]))) return 1
  return 0
}
# another lane has an open ticket that waits for one of lane l that is not finished; also true for a lane with an open
# P0, which never goes to a later push
function waitedfor(l,   p, q, c, bl) {
  for (p = 1; p <= n; p++) if (open[p] && lane[p] == l && (ref[p] in p0)) return 1
  for (p = 1; p <= n; p++) if (open[p] && lane[p] != l) { c = split(tb[ref[p]], bl, " "); for (q = 1; q <= c; q++) if ((bl[q] in idx) && open[idx[bl[q]]] && lane[idx[bl[q]]] == l) return 1 }
  return 0
}
# later-push for repo r: the lanes of its next push, shortest first, cut where the rest is big and 2x as long
function laterpush(r,   j, i, k, l, m, t, cur, nx, lo, x, refs, c, ti3) {
  cur = 0; nx = 0
  for (j = 1; j <= nl; j++) { l = order[j]; if (ll[l] > 0 && lrepo[l] == r && (!cur || psh[l] < cur)) cur = psh[l] }
  for (j = 1; j <= nl; j++) { l = order[j]; if (ll[l] > 0 && lrepo[l] == r && psh[l] == cur) x[++nx] = l }
  for (i = 2; i <= nx; i++) { t = x[i]; for (k = i - 1; k >= 1 && ll[x[k]] > ll[t]; k--) x[k + 1] = x[k]; x[k + 1] = t }
  for (i = nx - 1; i >= 1; i--) {
    lo = ll[x[i]]; m = 0
    for (k = i + 1; k <= nx; k++) if (waitedfor(x[k])) { if (ll[x[k]] > lo) lo = ll[x[k]] } else if (!m) m = ll[x[k]]
    if (!m || m < ev[3] || m < 2 * lo || m - lo < minsave) continue
    for (k = i + 1; k <= nx; k++) {
      l = x[k]; if (waitedfor(l)) continue
      c = split(lopen[l], ti3, " "); refs = ""; for (j = 1; j <= c; j++) refs = refs (j > 1 ? "," : "") ref[ti3[j]]
      say("later-push", refs, "lane " l " is big (~" fmt(ll[l]) ") and no other lane waits for it, ship it in push " (cur + 1) "; the rest of " r " then ships in ~" fmt(lo), 0, 0)
    }
    return
  }
}
# --- push-now (optivem/claude-skills#1031) ---
# drop from set[] each ticket that needs one which is neither pushed already nor in set[]
function needmet(set,   q, k, c, bl, o, changed) {
  do {
    changed = 0
    for (q = 1; q <= n; q++) {
      if (!(q in set)) continue
      c = split(tb[ref[q]], bl, " ")
      for (k = 1; k <= c; k++) { o = (bl[k] in idx) ? idx[bl[k]] : 0; if (!(o && (st[o] == "done" || st[o] == "rerun" || (o in set)))) { delete set[q]; changed = 1; break } }
    }
  } while (changed)
}
function pushnow(r,   q, k, c, bl, o, changed, cur, unpushed, ready, next_, go, h, l, hold, behind, later, refs, urgent, nset, sweep, why, how) {
  cur = 0; unpushed = 0
  for (q = 1; q <= n; q++) {
    if (repo(ref[q]) != r) continue
    if ((open[q] || st[q] == "committed" || st[q] == "reviewing") && (!cur || tpush[q] < cur)) cur = tpush[q]
    if (st[q] == "running" || st[q] == "queued" || st[q] == "committed" || st[q] == "reviewing") unpushed++
    # never a ticket in review or with fixes being made (optivem/claude-skills#1038): it passed, or needs no review
    if ((st[q] == "committed" || st[q] == "reviewing") && ((ref[q] in review) ? review[ref[q]] == "passed" : st[q] == "committed" && (r in noreview))) ready[q] = 1
  }
  # a reviewed P0 and what it needs, whatever push it was in
  copy(ready, next_); needmet(next_)
  for (q = 1; q <= n; q++) if ((q in next_) && (ref[q] in p0)) { go[q] = 1; urgent = urgent (urgent == "" ? "" : ", ") ref[q] }
  do {
    changed = 0
    for (q = 1; q <= n; q++) {
      if (!(q in go)) continue
      c = split(tb[ref[q]], bl, " ")
      for (k = 1; k <= c; k++) { o = (bl[k] in idx) ? idx[bl[k]] : 0; if (o && (o in next_) && !(o in go)) { go[o] = 1; changed = 1 } }
    }
  } while (changed)
  if (urgent != "") why = "passed review, " urgent " is a P0 and goes out at once"
  else {
    # else the reviewed work of the next push
    split("", next_); for (q in ready) if (tpush[q] == cur) next_[q] = 1
    needmet(next_); copy(next_, go)
    hold = 0; behind = 0; later = 0
    for (q = 1; q <= n; q++) {
      if (repo(ref[q]) != r || !(open[q] || st[q] == "committed" || st[q] == "reviewing") || (q in go)) continue
      if (tpush[q] != cur) { later = 1; continue }
      behind = 1; l = lane[q]
      if (open[q]) h[l] += est[q]; else if (review[ref[q]] == "fixes" || review[ref[q]] == "fixing") h[l] += ev[1]
      if (h[l] > hold) hold = h[l]
    }
    if (hold > testrun) why = "passed review and the slowest group would hold them ~" fmt(hold) ", longer than a test run (~" fmt(testrun) ")"
    else if (!behind && later) why = "passed review and only wait for a later push"
    else return 0
  }
  for (q = 1; q <= n; q++) if (q in go) {
    nset++; refs = refs (refs == "" ? "" : ",") ref[q]
    if (!(ref[q] in swept) || swept[ref[q]] != sha[q]) sweep = 1
  }
  if (!nset || unpushed <= nset) return 0
  for (q = 1; q <= n; q++) if (repo(ref[q]) == r && (st[q] == "committed" || st[q] == "reviewing") && !(q in go)) behind = 2
  if (behind == 2) how = "pick only their commits onto a clean copy of the pushed branch, test them there" sidebyside() ", and "
  else if (sweep) how = "test them on a clean copy of HEAD" sidebyside() ", and "
  say("push-now", r, refs " " why ", " how "push them now", 0, 1)
  return 1
}
# how many checks of a full test run fit beside the workers
function sidebyside(   k) { k = any ? room[first] : cap; if (k < 1) k = 1; return ", its independent checks side by side, at most " k " at once" }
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
function say(move, who, why, saves, adds) {
  if (adds && noroom) { printf "held %s %s: %s; the computer has no room for more jobs now\n", move, who, why; nheld++; return }
  printf "speedup %s %s: %s%s\n", move, who, why, (saves > 0 ? ", saves ~" fmt(saves) : ""); moves++
}
# --- split-queued (optivem/claude-skills#944) ---
# two tickets of one repo change the same part of a file, or may (unknown files)
function samepart(a, b) { return repo(ref[a]) == repo(ref[b]) && (tf[ref[a]] == "" || tf[ref[b]] == "" || meet(tf[ref[a]], tf[ref[b]]) || heavy(a, b, tf[ref[b]])) }
# ticket p changes the same part as an open ticket of another lane, whatever its batch: a new worker would start p beside it
function elsewhere(p,   q) { for (q = 1; q <= n; q++) if (open[q] && lane[q] != lane[p] && samepart(p, q)) return 1; return 0 }
# two tickets that may not run at the same time: a blocked-by or `after` link, or the same part of a file
function conflict(a, b) {
  if (index(" " tb[ref[a]] " ", " " ref[b] " ") || index(" " tb[ref[b]] " ", " " ref[a] " ")) return 1
  return samepart(a, b)
}
# ticket p stays in its lane whatever is ahead of it there: a new worker starts now, also on a ticket of a later batch
function stays(p) { return st[p] != "queued" || moved[p] || tf[ref[p]] == "" || onfix(p) || waits(p) || elsewhere(p) }
# the length of lane l with the tickets of on[] taken out; sets chain[l], the tickets that make it that long
function lanelen(l,   i, k, p, q, t, c) {
  if (l in fixlen) { chain[l] = fixchain[l]; return fixlen[l] }
  t = 0; c = ""
  for (i = 1; i <= sm[l]; i++) {
    p = seq[l, i]; if (grp[p] && on[grp[p]]) continue
    for (k = 1; k < i; k++) { q = seq[l, k]; if (grp[q] && on[grp[q]] && conflict(p, q) && fin[q] > t) { t = fin[q]; c = fchain[q] } }
    t += est[p]; c = c (c == "" ? "" : " -> ") ref[p]
  }
  chain[l] = c; return t
}
function put(g, w,   i, p) {
  on[g] = w
  for (i = 1; i <= gm[g]; i++) { p = gt[g, i]; load[w] += est[p]; wchain[w] = wchain[w] (wchain[w] == "" ? "" : " -> ") ref[p]; fin[p] = load[w]; fchain[p] = wchain[w] }
}
# the length of the batch: its longest lane or new worker; sets top (that lane, "" for a new worker) and topchain
function span(K,   i, w, m) {
  m = 0; top = ""; topchain = ""
  for (i = 1; i <= xl; i++) if (len[xn[i]] > m) { m = len[xn[i]]; top = xn[i]; topchain = chain[top] }
  for (w = 1; w <= K; w++) if (load[w] > m) { m = load[w]; top = ""; topchain = wchain[w] }
  return m
}
# hand groups to at most K new workers, always from the longest lane, while that makes the batch shorter
function pack(K,   i, g, w, m, best, keep, nm, mg, mw, tried, pick, got, l, old, oc) {
  split("", on); split("", load); split("", wchain); split("", fin); split("", fchain); split("", len)
  for (w = 1; w <= K; w++) load[w] = 0
  for (i = 1; i <= xl; i++) len[xn[i]] = lanelen(xn[i])
  best = span(K); nm = 0; keep = 0
  while (K > 0) {
    m = span(K); l = top; if (l == "" || (l in fixlen)) break
    split("", tried); got = 0
    while (!got) {
      pick = 0; for (g = 1; g <= ng3; g++) if (gl3[g] == l && !on[g] && !(g in tried) && gm[g] && (!pick || ge3[g] > ge3[pick])) pick = g
      if (!pick) break
      tried[pick] = 1
      w = 1; for (i = 2; i <= K; i++) if (load[i] < load[w]) w = i
      if (load[w] + ge3[pick] >= m) continue
      old = load[w]; oc = wchain[w]; put(pick, w); i = lanelen(l)
      if (i < m) { len[l] = i; got = 1; mg[++nm] = pick; mw[nm] = w }
      else { on[pick] = 0; load[w] = old; wchain[w] = oc; lanelen(l) }
    }
    if (!got) break
    i = span(K); if (i < best) { best = i; keep = nm }
  }
  # drop the hand-overs that made nothing shorter
  split("", on); split("", load); split("", wchain); split("", fin); split("", fchain)
  for (w = 1; w <= K; w++) load[w] = 0
  for (i = 1; i <= keep; i++) put(mg[i], mw[i])
  for (i = 1; i <= xl; i++) len[xn[i]] = lanelen(xn[i])
  return span(K)
}
# split-queued for batch b: prints its moves, returns the length of the batch after them
function splitbatch(b,   i, j, k, l, p, q, g, c, w, v, K, bestk, bv, ub, refs, lanes, wt, who, h, free) {
  xl = 0; ng3 = 0; split("", grp); split("", gm); split("", gt); split("", ge3); split("", gl3); split("", sm); split("", seq)
  for (j = 1; j <= nl; j++) { l = order[j]; if (ll[l] > 0 && nowb[l] == b) xn[++xl] = l }
  for (j = 1; j <= xl; j++) {
    l = xn[j]; c = split(lopen[l], ti2, " ")
    for (i = 1; i <= c; i++) if (st[ti2[i]] == "running") seq[l, ++sm[l]] = ti2[i]
    for (i = 1; i <= c; i++) if (st[ti2[i]] != "running") seq[l, ++sm[l]] = ti2[i]
    if (l in fixlen) continue
    for (i = 1; i <= sm[l]; i++) {
      p = seq[l, i]; grp[p] = 0
      if (i == 1 || stays(p)) continue
      # with a ticket that stays: it stays too; with several groups: they become one; with none: a group of its own
      g = 0; k = 0
      for (q = 1; q < i; q++) if (!grp[seq[l, q]] && conflict(p, seq[l, q])) k = 1
      if (k) continue
      for (q = 1; q < i; q++) {
        if (!conflict(p, seq[l, q])) continue
        h = grp[seq[l, q]]
        if (!g) g = h; else if (g != h) for (c = 1; c < i; c++) if (grp[seq[l, c]] == h) grp[seq[l, c]] = g
      }
      if (!g) { g = ++ng3; gl3[g] = l }
      grp[p] = g
    }
    for (i = 1; i <= sm[l]; i++) { p = seq[l, i]; if (g = grp[p]) { gt[g, ++gm[g]] = p; ge3[g] += est[p]; free3++ } }
  }
  bv = pack(0); bestk = 0; free = avail(b)
  for (K = 1; K <= ng3 && K <= free; K++) { v = pack(K); if (v <= bv - minsave) { bv = v; bestk = K } }
  ub = bv; for (; K <= ng3; K++) { v = pack(K); if (v <= ub - minsave) { ub = v; capped = 1; if (free > 0) tight = free } }
  bv = pack(bestk)
  for (j = 1; j <= xl; j++) if ((xn[j] in unitlen) && len[xn[j]] > unitlen[xn[j]]) { capped = 1; if (free > 0) tight = free }
  for (w = 1; w <= bestk; w++) {
    refs = ""; lanes = ""; wt = ""
    for (j = 1; j <= xl; j++) for (i = 1; i <= sm[xn[j]]; i++) {
      p = seq[xn[j], i]
      if (grp[p] && on[grp[p]] == w) {
        if (index(", " lanes ", ", ", " xn[j] ", ") == 0) lanes = lanes (lanes == "" ? "" : ", ") xn[j]
      } else if (!(grp[p] && on[grp[p]])) {
        who = ""; for (k = 1; k < i; k++) { q = seq[xn[j], k]; if (grp[q] && on[grp[q]] == w && conflict(p, q)) who = who (who == "" ? "" : ",") ref[q] }
        if (who != "") wt = wt "; " ref[p] " then waits for " who
      }
    }
    refs = wchain[w]; gsub(/ -> /, ",", refs)
    if (refs == "") continue
    say("split-queued", refs, "queued in lane " lanes " but sharing no part of a file and no blocked-by link with the tickets ahead, start a new worker on them in this order, in its own clone" also(refs) wt, 0, 0)
    did = did (did == "" ? "" : ", ") refs " to a new worker"; mark(refs); addworkers(b, 1)
  }
  crit = crit (crit == "" || topchain == "" ? "" : " -> ") topchain
  return bv
}
# the new workers of any batch start now, beside the lanes of the first one, so they all count against its room too
function addworkers(b, k) { room[b] -= k; if (b != first) room[first] -= k; newlanes += k }
function avail(b) { return room[b] < room[first] ? room[b] : room[first] }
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
  if (!(lane[n] in seen)) { seen[lane[n]] = 1; order[++nl] = lane[n]; lb[lane[n]] = bat[n]; psh[lane[n]] = 1; lrepo[lane[n]] = repo($2) }
  if ($13 ~ /^[1-9][0-9]*$/) psh[lane[n]] = $13 + 0
  tpush[n] = psh[lane[n]]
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
    else if (a != "review" && a != "open" && a != "made" && a != "swept" && a != "priority") e = "unknown kind " a
    else if (!(w in idx)) e = "ticket " w " is not in the state file"
    else if (v == "") e = a " " w " has no value"
    else if (a == "review") { if (v == "started" || v == "passed" || v == "fixes" || v == "fixing") review[w] = v; else e = "review is started, passed, fixes, fixing or (for a repo) none" }
    else if (a == "priority") { if (v !~ /^P[0-3]$/) e = "priority is P0, P1, P2 or P3"; else if (v == "P0") p0[w] = 1; else delete p0[w] }
    else if (a == "open") aopen[w] = (v == "-") ? "" : v
    else if (a == "made") made[w] = (v == "-") ? "" : v
    else swept[w] = v
    if (e != "") { printf "optivem: speedup.sh: %s line %d: %s\n", actname, al[i], e > "/dev/stderr"; exit 1 }
  }
  for (p = 1; p <= n; p++) if (fixing(p) && !(ref[p] in known)) { printf "optivem: speedup.sh: %s (its review fix is being worked) has no line in the tickets file\n", ref[p] > "/dev/stderr"; exit 1 }
  for (w in aopen) aopen[w] = parts(idx[w], aopen[w])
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
  print ENVIRON["CAPLINE"]
  first = bs[1]; minsave = 5; copy(lb, nowb)
  # the room for new workers per batch: the cap less its lanes at work or waiting to start
  for (l in ll) if (ll[l] > 0) used[lb[l]]++
  for (p = 1; p <= n; p++) if (active(p) && ll[lane[p]] > 0 && lb[lane[p]] != first && !(lane[p] in fixlane)) { fixlane[lane[p]] = 1; used[first]++ }
  for (p = 1; p <= n; p++) if (fixing(p) && !(ll[lane[p]] > 0) && !(lane[p] in fixlane)) { fixlane[lane[p]] = 1; used[first]++ }
  for (i = 1; i <= nb; i++) { room[bs[i]] = noroom ? 0 : cap - used[bs[i]]; if (room[bs[i]] < 0) room[bs[i]] = 0 }
  for (j = 1; j <= nl; j++) {
    l = order[j]; if (ll[l] <= 0) continue
    m = split(lopen[l], ti, " "); refs = ""; for (i = 1; i <= m; i++) refs = refs (i > 1 ? "," : "") ref[ti[i]]
    # a queued ticket on the files of a review fix being worked stays where it is, and so does its lane
    fixheld = 0; outside = 0; shared = 0
    for (i = 1; i <= m; i++) if (st[ti[i]] == "queued") { if (onfix(ti[i])) fixheld = 1; if (waits(ti[i])) outside = 1; if (elsewhere(ti[i])) shared = 1 }
    if (fixheld) continue
    # move 1: a later-batch lane with no blocker outside it and no shared part with the earlier open lanes
    if (lb[l] > first) {
      free = 1; why = ""
      for (i = 1; i <= m && free; i++) {
        nb2 = split(tb[ref[ti[i]]], bl, " ")
        for (q = 1; q <= nb2; q++) { o = bl[q]; if (!(o in idx) || (!finished(idx[o]) && (lane[idx[o]] != l || !open[idx[o]]))) { free = 0; why = ref[ti[i]] " is blocked by " o } }
      }
      for (i = 1; i <= m && free; i++) {
        if (tf[ref[ti[i]]] == "") { free = 0; break }   # unknown files: it may share a part
        for (p = 1; p <= n && free; p++) {
          if (!open[p] || lb[lane[p]] >= lb[l] || repo(ref[p]) != repo(ref[ti[i]])) continue
          if (samepart(ti[i], p)) free = 0
        }
      }
      if (free) {
        copy(lb, nlb); nlb[l] = first; s = base - total(nlb, ll)
        if (s > 0 && room[first] < 1) { printf "held start-lane %s: lane %s (batch %d) is free to start now; the computer has no room for more workers now\n", refs, l, lb[l]; nheld++; capped = 1 }
        else if (s > 0) { addworkers(first, 1); room[lb[l]]++; nowb[l] = first; did = did (did == "" ? "" : ", ") "lane " l " started now"; printf "speedup start-lane %s: lane %s (batch %d) waits on no blocked-by link and shares no part of a file with the earlier batches, start it now in its own clone%s, saves ~%s\n", refs, l, lb[l], also(refs), fmt(s); moves++; mark(refs) }
      }
    }
    # move 2: a lane spanning several build units; its longest chain is the same-unit order plus its blocked-by links
    split("", us); nu = 0
    for (i = 1; i <= m; i++) { u = tu[ref[ti[i]]]; if (u != "" && u != "full" && !(u in us)) { us[u] = 1; nu++ } }
    for (i = 2; i <= m; i++) for (k = 1; k < i; k++) if (tu[ref[ti[i]]] != tu[ref[ti[k]]] && heavy(ti[i], ti[k], tf[ref[ti[k]]])) shared = 1
    if (nu >= 2 && !shared) {   # shared: another open lane changes the same part, or two units share most code files
      split("", fin); split("", lastu); longest = 0; barrier = 0; split("", uc); ulong = ""
      for (i = 1; i <= m; i++) {
        # a ticket on the full gate (or with no unit) waits for the lane so far, and the rest wait for it
        p = ti[i]; u = tu[ref[p]]; s0 = (u == "" || u == "full") ? longest : (u in lastu) ? fin[lastu[u]] : 0
        c0 = (u == "" || u == "full") ? ulong : (u in lastu) ? uc[lastu[u]] : ""
        if (barrier > s0) { s0 = barrier; c0 = uc[bp] }
        nb2 = split(tb[ref[p]], bl, " ")
        for (q = 1; q <= nb2; q++) if ((bl[q] in idx) && (idx[bl[q]] in fin) && fin[idx[bl[q]]] > s0) { s0 = fin[idx[bl[q]]]; c0 = uc[idx[bl[q]]] }
        uc[p] = c0 (c0 == "" ? "" : " -> ") ref[p]
        fin[p] = s0 + est[p]; if (u == "" || u == "full") { barrier = fin[p]; bp = p } else lastu[u] = p; if (fin[p] > longest) { longest = fin[p]; ulong = uc[p] }
      }
      copy(ll, nll); nll[l] = longest; s = base - total(lb, nll)
      if (s >= minsave && nu - 1 > avail(lb[l])) unitlen[l] = longest   # no room: split-queued below may still help
      else if (s >= minsave) { addworkers(lb[l], nu - 1); fixlen[l] = longest; fixchain[l] = ulong; did = did (did == "" ? "" : ", ") "lane " l " into " nu " build units"; printf "speedup split-units %s: lane %s spans %d build units, one lane per unit, a dependent starting when its blocker is committed, saves ~%s\n", refs, l, nu, fmt(s); moves++; mark(refs); continue }
    }
    # move 3: a lane at least 2x the next-longest of its batch, split into groups sharing no part of a file and no blocked-by link
    # (not with a ticket that waits on another lane or shares a part with one: a group of its own would start it at once)
    next2 = 0; for (k in ll) if (k != l && lb[k] == lb[l] && ll[k] > next2) next2 = ll[k]
    if (m >= 2 && !outside && !shared && ll[l] >= 2 * next2) {
      split("", grp); for (i = 1; i <= m; i++) grp[i] = i
      do {
        changed = 0
        for (i = 1; i <= m; i++) for (k = i + 1; k <= m; k++) {
          if (grp[i] == grp[k]) continue
          link = 0; a = ref[ti[i]]; c = ref[ti[k]]
          if (index(" " tb[a] " ", " " c " ") || index(" " tb[c] " ", " " a " ")) link = 1
          if (!link && samepart(ti[i], ti[k])) link = 1   # also a ticket with no known files: it is kept with the others
          if (link) { g = grp[k]; for (r = 1; r <= m; r++) if (grp[r] == g) grp[r] = grp[i]; changed = 1 }
        }
      } while (changed)
      split("", gl); ng2 = 0; longest = 0
      for (i = 1; i <= m; i++) { if (!(grp[i] in gl)) ng2++; gl[grp[i]] += est[ti[i]]; if (gl[grp[i]] > longest) longest = gl[grp[i]] }
      if (ng2 >= 2) {
        copy(ll, nll); nll[l] = longest; s = base - total(lb, nll)
        # more groups than there is room for: split-queued below packs them onto fewer workers
        if (s >= minsave && ng2 - 1 <= avail(lb[l])) {
          fixchain[l] = ""; for (g in gl) if (gl[g] == longest) break
          for (i = 1; i <= m; i++) if (grp[i] == g) fixchain[l] = fixchain[l] (fixchain[l] == "" ? "" : " -> ") ref[ti[i]]
          addworkers(lb[l], ng2 - 1); fixlen[l] = longest; did = did (did == "" ? "" : ", ") "lane " l " into " ng2 " groups"
          printf "speedup split-long %s: lane %s is ~%s, at least 2x the next-longest of batch %d (~%s), and splits into %d groups sharing no part of a file, one worker per group, each in its own clone, saves ~%s\n", refs, l, fmt(ll[l]), lb[l], fmt(next2), ng2, fmt(s); moves++; mark(refs) }
      }
    }
  }
  after3 = 0; crit = ""; for (i = 1; i <= nb; i++) after3 += splitbatch(bs[i])
  if (did == "") for (j = 1; j <= nl; j++) if (ll[order[j]] > 0 && !(lrepo[order[j]] in pdone)) { pdone[lrepo[order[j]]] = 1; laterpush(lrepo[order[j]]) }
  }
  # Moves on committed work and on tickets held in a busy lane (optivem/claude-skills#925).
  for (p = 1; p <= n; p++) {
    if (st[p] == "running") busy[lane[p]] = ref[p]
    if (fixing(p) && !(lane[p] in busy)) busy[lane[p]] = ref[p]
    if (active(p) || st[p] == "queued") lact[lane[p]] = 1
    if (finished(p)) lfin[lane[p]] = 1
  }
  if (idle < 0) { idle = 0; for (l in lfin) if (!(l in lact)) idle++ }
  idle -= newlanes; if (idle < 0) idle = 0   # the new workers above are the idle ones first
  for (p = 1; p <= n; p++) if (st[p] == "committed" && !(ref[p] in review) && !(repo(ref[p]) in noreview))
    say("review-now", ref[p], "committed" ((lane[p] in busy) ? " while lane " lane[p] " is still on " busy[lane[p]] : "") " with no review started, start it now", 0, 0)
  for (p = 1; p <= n; p++) {
    fixes = (st[p] == "committed" || st[p] == "reviewing") && review[ref[p]] == "fixes"
    if (moved[p] || tf[ref[p]] == "" || !(st[p] == "queued" || fixes) || blocked(p)) continue
    same = 0; seam = ""; behind = ""; noseam = 0; later = 0
    for (q = 1; q <= n; q++) {
      if (q == p || repo(ref[q]) != repo(ref[p])) continue
      # a later ticket of the same lane on the same part: the busy worker would start it next
      if (st[q] == "queued" && (q > p || fixes) && lane[q] == lane[p] && samepart(p, q)) later = 1
      # held by: a running or fixing ticket, one just moved, and (for a queued one) an open ticket before it
      if (!(active(q) || moved[q] || (st[q] == "queued" && q < p && !fixes))) continue
      if (held(q) == "" && !(active(q) && (ref[q] in aopen))) { same = 1; noseam = 1; continue }   # unknown files: it may share a part
      most = heavy(p, q, held(q))
      if (!most && !meet(tf[ref[p]], held(q))) continue
      same = 1
      if (most) noseam = 1   # most code files shared: a new file does not free it
      behind = behind (behind == "" ? "" : ", ") ref[q]
      # a seam: a file the running ticket made and no longer has open, outside the files of the queued one
      g = ""
      if (st[q] == "running" && (ref[q] in made)) {
        c = split(made[ref[q]], fm, " ")
        for (i = 1; i <= c && g == ""; i++) {
          if (cover(fm[i], tf[ref[p]])) continue
          taken = 0
          for (k = 1; k <= n; k++) if (active(k) && repo(ref[k]) == repo(ref[p]) && (k != q || (ref[k] in aopen)) && cover(fm[i], held(k))) taken = 1
          if (!taken) g = fm[i]
        }
      }
      if (g == "") noseam = 1; else seam = seam (seam == "" ? "" : ", ") g " from " ref[q]
    }
    if (!same) {
      if ((lane[p] in busy) && idle > 0 && !later) {
        say("hand-over", ref[p], (fixes ? "its review fixes wait" : "it waits") " in lane " lane[p] " behind " busy[lane[p]] " but changes no part that is open, give it to an idle worker, in its own clone" also(ref[p]), own(p), 1)
        idle--; moved[p] = 1
      }
    } else if (!fixes && !noseam && seam != "" && !later) {
      say("split-seam", ref[p], "only the same part of a file holds it behind " behind ", which has already made " seam ": fix a short contract, then start it in new files", own(p), 1); moved[p] = 1
    }
  }
  for (p = 1; p <= n; p++) {
    r = repo(ref[p]); if (r in rseen) continue
    rseen[r] = 1; run = 0; que = 0; com = 0; push = 0; other = 0; sl = ""
    for (q = p; q <= n; q++) {
      if (repo(ref[q]) != r) continue
      if (st[q] == "running") run++
      else if (st[q] == "queued") que++
      else if (st[q] == "committed" || st[q] == "reviewing") {
        com++
        if (!fixing(q) && (!(ref[q] in swept) || swept[ref[q]] != sha[q])) sl = sl (sl == "" ? "" : ",") ref[q]
      }
      else if (st[q] == "done" || st[q] == "rerun") push++
      else if (st[q] != "stuck") other++
    }
    pn = pushnow(r)
    if (sl != "" && !pn) say("early-sweep", sl, "committed in " r " and not covered by a full test run, run it now on a clean copy of HEAD" sidebyside(), 0, 1)
    if (run > 0 && que == 0 && other == 0 && com + push > 0 && !(r in released)) say("prepare-release", r, "only running tickets are left, start its closing work (docs rows, version bump, a full test run) in an integration checkout", 0, 1)
    if (push > 0 && run + que + com + other == 0 && !(r in closed)) say("close-out", r, "all its tickets are pushed, run its end-of-run checks now", 0, 0)
  }
  if (moves + nheld == 0 && !any) print "speedup none: no queued or running ticket"
  else if (moves + nheld == 0) print "speedup none: no later-batch lane is free to start now, no lane spans build units, no queued ticket goes to a new worker (or a move would not shorten the critical path), no big lane needs a later push, and no committed, queued or pushed work can move on now"
  if (any) {
    if (did != "") print "split-result: split " did "; saves ~" fmt(base - after3) " (~" fmt(base) " -> ~" fmt(after3) "); " (capped ? "the worker cap limits the gain (" ENVIRON["CAPLINE"] "), the critical path is now " crit : "the critical path limits the gain: " crit)
    else if (capped && !tight) print "split-result: nothing split: the computer is full, no room for another worker (" (noroom ? "room no in the activity file" : ENVIRON["CAPLINE"]) ")"
    else if (tight) print "split-result: nothing split: the room for " tight " more would not save " minsave " minutes (" ENVIRON["CAPLINE"] "), the critical path is " crit
    else if (!free3) print "split-result: nothing split: every queued ticket is held by a blocked-by link, an order, the same part of a file, or unknown files"
    else print "split-result: nothing split: the critical path cannot get at least " minsave " minutes shorter: " crit " (~" fmt(after3) ")"
  }
}' "$filled" "$rows" "$act" >"$report" || { cat "$report"; exit 1; }
cat "$report"

# The result in one line, for progress.sh's `Speed-up:` line.
result="$(awk '
  function saved(l) { return match(l, /, saves ~([0-9]+h )?[0-9]+m/) ? substr(l, RSTART, RLENGTH) : "" }
  /^speedup none: / { why = substr($0, 15); next }
  /^speedup / { m = substr($0, 9); m = substr(m, 1, index(m, ": ") - 1); moves = moves (moves == "" ? "" : "; ") m saved($0) }
  /^split-result: nothing split: / { why = substr($0, 30) }
  /^split-result: split / { split_ = substr($0, 15); sub(/ \(~.*/, "", split_); sub(/; saves ~/, ", saves ~", split_) }
  END { print split_ != "" ? split_ : moves != "" ? moves : "none, " why }' "$report")"
snap="$(mktemp "$state.speedup.XXXXXX")"
printf '%s\t%s\n' "${OPTIVEM_NOW:-$(date +%s)}" "$result" >"$snap"
mv -f "$snap" "$state.speedup.result"; snap=""

# The state just checked, for progress.sh (written last, so a failed check never counts as one).
snap="$(mktemp "$state.speedup.XXXXXX")"
awk -F'\t' -v OFS='\t' '/^#/ || /^[ \t]*$/ { next } { n++; l = ($1 != "" || n == 1) ? $1 : l; print $2, $6, $10, l }' "$rows" >"$snap"
mv -f "$snap" "$state.speedup"; snap=""
