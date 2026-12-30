#!/usr/bin/env bash
# Resolves the fixed parts of implement's worker brief (optivem/claude-skills#452).
# Usage: brief.sh commit-cmd -C <clone> --lanes <N> [--owner "<who>"]
#   Prints the commit instruction for the brief, from the clone's effective settings (config.sh):
#     commit: <command>   `commitCommand`, or `gh optivem commit` (gh-optivem.sh commit-cmd), always with --yes, plus
#                          --no-push   when reviewGate isn't `none`, 2+ lanes share the clone, or it is a lane's own
#                          clone (lane-clone.sh; `--lanes 1`; optivem/claude-skills#959); also with a custom command
#                          --files-only   when 2+ lanes share the clone
#                          --repo <clone top>   always, as an absolute path (never `.`): `--paths` is repo-scoped, and a
#                          custom command has reported `0 committed` for a relative one (optivem/claude-skills#242)
#                          (a custom command whose `--help` doesn't list a needed flag is replaced by `gh optivem commit`)
#                          OPTIVEM_OWNER='<who>' in front with --owner (the run that owns the clone, claimed.sh --own),
#                          so the run's own lane workers never see the "this clone is owned by" note (#657)
#     note: <sentence>     only when a custom command's --help lacks a needed flag: `gh optivem commit` is used instead, and why
#     review: yes|no       `Review gate: yes` in the brief (reviewGate isn't `none`)
#     local: <sentence>    the line to copy into the brief: the commit stays local (--no-push) or not
#     lanes: <sentence>    only with 2+ lanes: tell the worker to list files, never a directory, in --paths, and to check
#                          git diff -- <file> before each commit for hunks it did not write (optivem/claude-skills#817),
#                          and to keep its staged files out of another lane's commit (optivem/claude-skills#957)
#     gate: <sentence>     the localStackGate line: `ci` (default) skip local system-test stacks, `run` run the full gate
#     triggerWorkflows: false   only when that setting is false: a prod stage or release workflow run defers like a release
#                          (optivem/claude-skills#607; true, the default: no line, workflow runs are a default)
#     gate-units: yes      only when the gateUnits setting is non-empty: the brief's `Gate units: yes` line
#                          (optivem/claude-skills#580, #656; `[]`, the default: no line)
#     tests: <sentence>    the gateTests line (optivem/claude-skills#793, #831): `push` (default) a ticket gates on compile
#                          + lint + its own tests, the unit suite runs once per clone right before each push; `lane` the
#                          same, once per lane at its end; `ticket` the full gate per ticket
# Usage: brief.sh groups --workers <N>|auto [--used <N>]   (optivem/claude-skills#579)
#   Splits one repo's tickets into parallel worker groups, each for a clone of its own. Stdin: one ticket per line in solve order,
#   `<ref><TAB><size><TAB><file> <file>...` (size small|medium|big, ~10/30/90 min, or minutes; the files it will edit,
#   without the small edits deferred to the final pass). A shared file does not tie tickets together, since each group has
#   its own clone (optivem/claude-skills#959); the same named part of it does, `<file>::<part>` on both lines, and so
#   does any other common `::` entry, e.g. `::12` on a ticket and the one it is blocked by. So do two tickets that share
#   most of their code files with no parts named (optivem/claude-skills#983): at least half of the later ticket's code
#   files are also on one earlier ticket's line, a file not counting when both name a part of it. Code files are the
#   entries of a line without their `::<part>`, matched by name; docs (`docs/`, README, CONTRIBUTING, LAYOUT, CHANGELOG, LICENSE,
#   CLAUDE.md) and the other small edits, which are not on the lines, don't count. Such a pair prints a `shared:` line.
#   Tied tickets stay in one group, in order; the
#   groups are packed onto at most N workers, the longest first onto the least loaded, so the longest worker is as short
#   as it can be. Prints `group <k> ~<min> min: <ref> <ref>...` per worker (refs in solve order), and first a
#   `fallback:` line when a ticket names no files: then every ticket is one group, run in order.
#   `--workers auto` (optivem/claude-skills#944): N is what the computer can carry (worker-cap.sh, at most 8; its
#   `workers <N>: <why>` line is printed first) less the workers this run already has (`--used`, e.g. in other clones; at
#   least 1, the line then saying that this clone's lane waits for a free worker), and a larger number of workers is only used when it makes the longest one at least 5 minutes shorter.
# Usage: brief.sh workers -C <clone>   (optivem/claude-skills#1044)
#   Splits one lane's tickets into consecutive workers, in order: one worker starts after the previous one returned, in the
#   same clone. Stdin: the lane's tickets in order, `<ref><TAB><size>` (more columns are ignored; size small|medium|big, or
#   minutes, up to 10 being small). A small ticket counts 1, any other the whole limit, the `implement.workerTickets`
#   setting of the clone (default 2: one big or two small tickets per worker; null: no limit). Prints `worker <i>: <ref>...`.
# Exit codes: 0 ok, 1 a setting couldn't be read or gh-optivem is missing or too old, 2 bad arguments.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n 's/^# \(Usage: \)/\1/p' "${BASH_SOURCE[0]}" >&2; exit 2; }
workers_of_lane() { # brief.sh workers -C <clone>: stdin `<ref><TAB><size>`, one ticket of the lane per line, in order
  [ $# -eq 2 ] && [ "$1" = -C ] && [ -n "$2" ] || usage
  local limit
  limit="$(bash "$here/config.sh" --get implement.workerTickets "$2")" || { echo "optivem: brief.sh: implement.workerTickets could not be read (see above)" >&2; exit 1; }
  [[ -z "$limit" || "$limit" =~ ^[1-9][0-9]*$ ]] || { echo "optivem: brief.sh: implement.workerTickets is '$limit': set a whole number from 1, or null for no limit" >&2; exit 1; }
  awk -F'\t' -v L="${limit:-0}" '
    { sub(/\r$/, "") }
    NF == 0 || $1 == "" { next }
    {
      if ($2 !~ /^(small|medium|big|[0-9]+)$/) { printf "optivem: brief.sh: %s: size \"%s\" is not small, medium, big or minutes\n", $1, $2 > "/dev/stderr"; bad = 1; exit 2 }
      w = ($2 == "small" || ($2 ~ /^[0-9]+$/ && $2 + 0 <= 10)) ? 1 : L
      if (k == 0 || (L > 0 && load + w > L)) { k++; load = 0 }
      load += w; refs[k] = refs[k] " " $1
    }
    END { if (!bad) for (i = 1; i <= k; i++) printf "worker %d:%s\n", i, refs[i] }'
}
groups() { # brief.sh groups --workers <N>|auto [--used <N>]: stdin `<ref><TAB><size><TAB><file> <file>...`, one ticket per line, solve order
  local workers="" used=0 auto=0 line
  while [ $# -gt 0 ]; do
    case "$1" in
      --workers) [ $# -ge 2 ] || usage; workers="$2"; shift 2 ;;
      --used) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; used=$((10#$2)); shift 2 ;;
      *) usage ;;
    esac
  done
  if [ "$workers" = auto ]; then
    auto=1; line="$(bash "$here/worker-cap.sh" --running "$used")" || { echo "optivem: brief.sh: worker-cap.sh failed (see above)" >&2; exit 1; }
    workers="${line#workers }"; workers="${workers%%:*}"
    [[ "$workers" =~ ^[1-9][0-9]*$ ]] || { echo "optivem: brief.sh: worker-cap.sh printed no cap: $line" >&2; exit 1; }
    workers=$((workers - used))
    if [ "$workers" -lt 1 ]; then workers=1; line="$line; no worker is free: this clone's lane waits for one"; fi
    echo "$line"
  fi
  [[ "$workers" =~ ^[1-9][0-9]*$ ]] || usage
  awk -F'\t' -v W="$workers" -v auto="$auto" '
    function find(x) { while (p[x] != x) x = p[x]; return x }
    function join(i, j,   a, b) { a = find(i); b = find(j); if (a != b) { if (a < b) p[b] = a; else p[a] = b } }
    function isdoc(f) { return f ~ /(^|\/)docs\// || f ~ /(^|\/)(README|CONTRIBUTING|LAYOUT|CHANGELOG|LICENSE|CLAUDE)(\.md)?$/ }
    function est(s) { return s == "big" ? 90 : s == "medium" ? 30 : s ~ /^[0-9]+$/ ? s + 0 : 10 }
    # packs the components onto w workers (ge, gn, gm); returns the longest one
    function pack(w,   g, i, k, best, m) {
      split("", ge); split("", gn); split("", gm); m = 0
      for (g = 1; g <= w; g++) ge[g] = 0
      for (i = 1; i <= c; i++) {
        k = ord[i]; best = 1
        for (g = 2; g <= w; g++) if (ge[g] < ge[best]) best = g
        ge[best] += ce[k]; gm[best, ++gn[best]] = k
        if (ge[best] > m) m = ge[best]
      }
      return m
    }
    { sub(/\r$/, "") }
    NF == 0 || $1 == "" { next }
    {
      n++; ref[n] = $1; e[n] = est($2); p[n] = n
      if ($3 ~ /^[ ]*$/) unknown = unknown (unknown == "" ? "" : " ") $1
      g3 = $3; gsub(/,/, " ", g3); m = split(g3, f, " ")
      for (i = 1; i <= m; i++) {
        base = f[i]; sub(/::.*$/, "", base)
        if (base != "" && !isdoc(base)) {
          if (!((n, base) in has)) { has[n, base] = 1; code[n, ++nc[n]] = base }
          if (f[i] !~ /::/) bare[n, base] = 1
        }
        if (f[i] !~ /::/) continue
        if (f[i] in owner) join(owner[f[i]], n)
        else owner[f[i]] = n
      }
    }
    END {
      if (n == 0) exit
      if (unknown != "") {
        printf "fallback: no files known for %s; the lane runs as one group, in order\n", unknown
        for (i = 1; i <= n; i++) p[i] = 1
      }
      else for (i = 2; i <= n; i++) for (j = 1; j < i; j++) {
        cnt = 0; list = ""
        for (k = 1; k <= nc[i]; k++) {
          x = code[i, k]
          if ((j, x) in has && ((i, x) in bare || (j, x) in bare)) { cnt++; list = list (list == "" ? "" : ", ") x }
        }
        if (cnt && 2 * cnt >= nc[i]) {
          join(j, i)
          printf "shared: %s after %s: %d of %d code files shared, no parts named (%s)\n", ref[i], ref[j], cnt, nc[i], list
        }
      }
      # components, in the solve order of their first ticket
      for (i = 1; i <= n; i++) { r = find(i); if (!(r in cid)) { cid[r] = ++c; ce[c] = 0 } k = cid[r]; ce[k] += e[i]; cm[k] = cm[k] (cm[k] == "" ? "" : " ") ref[i] }
      if (W > c) W = c
      # longest component first onto the lightest group (ties: the lower group number)
      for (k = 1; k <= c; k++) ord[k] = k
      for (i = 2; i <= c; i++) { v = ord[i]; j = i - 1; while (j >= 1 && (ce[ord[j]] < ce[v] || (ce[ord[j]] == ce[v] && ord[j] > v))) { ord[j + 1] = ord[j]; j-- } ord[j + 1] = v }
      if (auto) {   # the fewest workers no larger number beats by 5 minutes
        top = pack(1); w1 = 1
        for (w = 2; w <= W; w++) { t = pack(w); if (t <= top - 5) { top = t; w1 = w } }
        W = w1
      }
      pack(W)
      # each group lists its components in solve order (component number order)
      for (g = 1; g <= W; g++) {
        for (i = 2; i <= gn[g]; i++) { v = gm[g, i]; j = i - 1; while (j >= 1 && gm[g, j] > v) { gm[g, j + 1] = gm[g, j]; j-- } gm[g, j + 1] = v }
        s = ""; for (i = 1; i <= gn[g]; i++) s = s " " cm[gm[g, i]]
        printf "group %d ~%d min:%s\n", g, ge[g], s
      }
    }'
}
case "${1:-}" in
  commit-cmd) shift ;;
  groups) shift; groups "$@"; exit 0 ;;
  workers) shift; workers_of_lane "$@"; exit 0 ;;
  *) usage ;;
esac
clone="" lanes="" owner=""
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] || usage; clone="$2"; shift 2 ;;
    --owner) [ -n "${2:-}" ] && [[ "$2" != *"'"* ]] || usage; owner="$2"; shift 2 ;;
    --lanes) [ $# -ge 2 ] || usage; lanes="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[ -n "$clone" ] && [[ "$lanes" =~ ^[1-9][0-9]*$ ]] || usage
cfg() { bash "$here/config.sh" --get "$1" "$clone"; }
custom="$(cfg commitCommand)" review="$(cfg reviewGate)" stack="$(cfg localStackGate)" wf="$(cfg triggerWorkflows)" tests="$(cfg gateTests | tr -d '\r')"
units="$(cfg gateUnits | tr -d '\r[:space:]')"
nopush=no; [ "$review" = none ] || nopush=yes
[ "$lanes" -lt 2 ] || nopush=yes
# A lane's own clone (lane-clone.sh, optivem/claude-skills#959) cannot push: its commits are picked into the main clone.
gd="$(git -C "$clone" rev-parse --absolute-git-dir)" || { echo "optivem: brief.sh: $clone is not a git clone" >&2; exit 1; }
own=no; [ ! -f "$gd/optivem-lane" ] || { own=yes; nopush=yes; }
# A custom command must list every flag the brief needs in its `--help` (10 s probe), else `gh optivem commit` takes its place
# (gh-optivem v1.7.1 rejected --no-push, optivem/claude-skills#573).
note="" flags=() default=()
[ "$nopush" = no ] || flags+=(--no-push)
[ "$lanes" -lt 2 ] || flags+=(--files-only)
if [ -n "$custom" ]; then
  if [ ${#flags[@]} -gt 0 ]; then
    tmo=""; command -v timeout >/dev/null 2>&1 && tmo=timeout
    help="$(${tmo:+$tmo 10} bash -c "$custom --help" 2>&1 </dev/null)" || true
    miss=(); for f in "${flags[@]}"; do grep -q -- "$f" <<<"$help" || miss+=("$f"); done
    if [ ${#miss[@]} -gt 0 ]; then
      note="commitCommand \`$custom\` doesn't list ${miss[*]} in its --help, so the brief uses gh optivem commit instead"
      default=(--default)
    fi
  fi
fi
cmd="$(bash "$here/gh-optivem.sh" commit-cmd ${default[@]+"${default[@]}"} ${flags[@]+"${flags[@]}"} "$clone")" || exit 1
[ -z "$owner" ] || cmd="OPTIVEM_OWNER='$owner' $cmd"
echo "commit: $cmd"
[ -z "$note" ] || echo "note: $note"
if [ "$review" = none ]; then echo "review: no"; else echo "review: yes"; fi
if [ "$own" = yes ]; then echo "local: this clone is the lane's own and cannot push: the commit stays local (--no-push), the orchestrator picks it into the main clone and pushes from there"
elif [ "$nopush" = yes ]; then echo "local: the commit stays local (--no-push); the orchestrator pushes"; else echo "local: the commit is pushed by the commit command"; fi
[ "$lanes" -lt 2 ] || echo "lanes: list files, never a directory, in --paths; before each commit run git diff -- <file> for every file you list: a hunk you did not write is another lane's, so stop and report it, never commit it (optivem/claude-skills#817); the index is shared too: stage a new or deleted file only in the same command line as its commit, and commit only while git diff --cached --name-only lists nobody else's files, else wait and check again (optivem/claude-skills#957)"
case "$stack" in
  run) echo "gate: run the full gate, including local system-test stacks" ;;
  *) echo "gate: skip every local system-test stack run (Docker, --sample): run the compile, lint and test parts only (the tests: line says which tests, when); CI acceptance is the check" ;;
esac
[ "$wf" != false ] || echo "triggerWorkflows: false"
case "$units" in ''|'[]'|null) ;; *) echo "gate-units: yes" ;; esac
case "$tests" in
  ticket) echo "tests: run the full gate, unit suite included, before each ticket's commit" ;;
  lane) echo "tests: per ticket, gate on compile + lint + the ticket's own new or changed tests only (when they are cheap); the unit suite and any other local test suite run once per lane, at its end (the orchestrator's lane sweep, alongside the review): name it in the result as \`unit suite: lane sweep\`, never as passed" ;;
  *) echo "tests: per ticket, gate on compile + lint + the ticket's own new or changed tests only (when they are cheap); the unit suite and any other local test suite run once per clone, right before its push (the orchestrator's push sweep, alongside the last reviews): name it in the result as \`unit suite: push sweep\`, never as passed" ;;
esac
