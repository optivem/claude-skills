#!/usr/bin/env bash
# Resolves the fixed parts of implement's worker brief (optivem/claude-skills#452).
# Usage: brief.sh commit-cmd -C <clone> --lanes <N> [--owner "<who>"]
#   Prints the commit instruction for the brief, from the clone's effective settings (config.sh):
#     commit: <command>   `commitCommand`, or `bash "<abs path of commit.sh>"`, plus
#                          --no-push   when reviewGate isn't `none`, or 2+ lanes share the clone (also with a custom command)
#                          --files-only   when 2+ lanes share the clone
#                          --repo <clone top>   always, as an absolute path (never `.`): `--paths` is repo-scoped, and a
#                          custom command has reported `0 committed` for a relative one (optivem/claude-skills#242)
#                          (a custom command whose `--help` doesn't list a needed flag is replaced by commit.sh)
#                          OPTIVEM_OWNER='<who>' in front with --owner (the run that owns the clone, claimed.sh --own),
#                          so the run's own lane workers never see the "this clone is owned by" note (#657)
#     note: <sentence>     only when a custom command's --help lacks a needed flag: commit.sh is used instead, and why
#     review: yes|no       `Review gate: yes` in the brief (reviewGate isn't `none`)
#     local: <sentence>    the line to copy into the brief: the commit stays local (--no-push) or not
#     lanes: <sentence>    only with 2+ lanes: tell the worker to list files, never a directory, in --paths, and to check
#                          git diff -- <file> before each commit for hunks it did not write (optivem/claude-skills#817)
#     gate: <sentence>     the localStackGate line: `ci` (default) skip local system-test stacks, `run` run the full gate
#     triggerWorkflows: false   only when that setting is false: a prod stage or release workflow run defers like a release
#                          (optivem/claude-skills#607; true, the default: no line, workflow runs are a default)
#     gate-units: yes      only when the gateUnits setting is non-empty: the brief's `Gate units: yes` line
#                          (optivem/claude-skills#580, #656; `[]`, the default: no line)
#     tests: <sentence>    the gateTests line (optivem/claude-skills#793, #831): `push` (default) a ticket gates on compile
#                          + lint + its own tests, the unit suite runs once per clone right before each push; `lane` the
#                          same, once per lane at its end; `ticket` the full gate per ticket
# Usage: brief.sh groups --workers <N>   (optivem/claude-skills#579)
#   Splits one clone's tickets into parallel worker groups. Stdin: one ticket per line in solve order,
#   `<ref><TAB><size><TAB><file> <file>...` (size small|medium|big, ~10/30/90 min, or minutes; the files it will edit,
#   without the small edits deferred to the final pass). Tickets that share a file stay in one group, in order; the
#   groups are packed onto at most N workers, the longest first onto the least loaded, so the longest worker is as short
#   as it can be. Prints `group <k> ~<min> min: <ref> <ref>...` per worker (refs in solve order), and first a
#   `fallback:` line when a ticket names no files: then every ticket is one group, run in order.
# Exit codes: 0 ok, 1 a setting couldn't be read, 2 bad arguments.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '3,4p;23,24p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
groups() { # brief.sh groups --workers <N>: stdin `<ref><TAB><size><TAB><file> <file>...`, one ticket per line, solve order
  local workers="" line
  while [ $# -gt 0 ]; do
    case "$1" in
      --workers) [ $# -ge 2 ] || usage; workers="$2"; shift 2 ;;
      *) usage ;;
    esac
  done
  [[ "$workers" =~ ^[1-9][0-9]*$ ]] || usage
  awk -F'\t' -v W="$workers" '
    function find(x) { while (p[x] != x) x = p[x]; return x }
    function est(s) { return s == "big" ? 90 : s == "medium" ? 30 : s ~ /^[0-9]+$/ ? s + 0 : 10 }
    { sub(/\r$/, "") }
    NF == 0 || $1 == "" { next }
    {
      n++; ref[n] = $1; e[n] = est($2); p[n] = n
      if ($3 ~ /^[ ]*$/) unknown = unknown (unknown == "" ? "" : " ") $1
      g3 = $3; gsub(/,/, " ", g3); m = split(g3, f, " ")
      for (i = 1; i <= m; i++) {
        if (f[i] == "") continue
        if (f[i] in owner) { a = find(owner[f[i]]); b = find(n); if (a != b) { if (a < b) p[b] = a; else p[a] = b } }
        else owner[f[i]] = n
      }
    }
    END {
      if (n == 0) exit
      if (unknown != "") {
        printf "fallback: no files known for %s; the lane runs as one group, in order\n", unknown
        for (i = 1; i <= n; i++) p[i] = 1
      }
      # components, in the solve order of their first ticket
      for (i = 1; i <= n; i++) { r = find(i); if (!(r in cid)) { cid[r] = ++c; ce[c] = 0 } k = cid[r]; ce[k] += e[i]; cm[k] = cm[k] (cm[k] == "" ? "" : " ") ref[i] }
      if (W > c) W = c
      # longest component first onto the lightest group (ties: the lower group number)
      for (k = 1; k <= c; k++) ord[k] = k
      for (i = 2; i <= c; i++) { v = ord[i]; j = i - 1; while (j >= 1 && (ce[ord[j]] < ce[v] || (ce[ord[j]] == ce[v] && ord[j] > v))) { ord[j + 1] = ord[j]; j-- } ord[j + 1] = v }
      for (g = 1; g <= W; g++) ge[g] = 0
      for (i = 1; i <= c; i++) {
        k = ord[i]; best = 1
        for (g = 2; g <= W; g++) if (ge[g] < ge[best]) best = g
        ge[best] += ce[k]; gm[best, ++gn[best]] = k
      }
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
# A custom command must list every flag the brief needs in its `--help` (10 s probe), else commit.sh takes its place
# (gh-optivem v1.7.1 rejected --no-push, optivem/claude-skills#573).
note=""
if [ -n "$custom" ]; then
  need=(); [ "$nopush" = no ] || need+=(--no-push); [ "$lanes" -lt 2 ] || need+=(--files-only)
  if [ ${#need[@]} -gt 0 ]; then
    tmo=""; command -v timeout >/dev/null 2>&1 && tmo=timeout
    help="$(${tmo:+$tmo 10} bash -c "$custom --help" 2>&1 </dev/null)" || true
    miss=(); for f in "${need[@]}"; do grep -q -- "$f" <<<"$help" || miss+=("$f"); done
    if [ ${#miss[@]} -gt 0 ]; then
      note="commitCommand \`$custom\` doesn't list ${miss[*]} in its --help, so the brief uses the plugin's commit.sh instead"
      custom=""
    fi
  fi
fi
if [ -n "$custom" ]; then cmd="$custom"; else cmd="bash \"$here/commit.sh\""; fi
[ "$lanes" -lt 2 ] || cmd="$cmd --files-only"
top="$(git -C "$clone" rev-parse --show-toplevel 2>/dev/null)" || top="$(cd "$clone" 2>/dev/null && pwd)" || top="$clone"
cmd="$cmd --repo $top"
# --no-push goes right after the base command, before --files-only
if [ "$nopush" = yes ]; then
  base="${custom:-bash \"$here/commit.sh\"}"; cmd="$base --no-push${cmd#"$base"}"
fi
[ -z "$owner" ] || cmd="OPTIVEM_OWNER='$owner' $cmd"
echo "commit: $cmd"
[ -z "$note" ] || echo "note: $note"
if [ "$review" = none ]; then echo "review: no"; else echo "review: yes"; fi
if [ "$nopush" = yes ]; then echo "local: the commit stays local (--no-push); the orchestrator pushes"; else echo "local: the commit is pushed by the commit command"; fi
[ "$lanes" -lt 2 ] || echo "lanes: list files, never a directory, in --paths; before each commit run git diff -- <file> for every file you list: a hunk you did not write is another lane's, so stop and report it, never commit it (optivem/claude-skills#817)"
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
