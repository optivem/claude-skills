#!/usr/bin/env bash
# Resolves the fixed parts of implement's worker brief (optivem/claude-skills#452).
# Usage: brief.sh commit-cmd -C <clone> --lanes <N>
#   Prints the commit instruction for the brief, from the clone's effective settings (config.sh):
#     commit: <command>   `commitCommand`, or `bash "<abs path of commit.sh>"`, plus
#                          --no-push   when reviewGate isn't `none`, or 2+ lanes share the clone (also with a custom command)
#                          --files-only and, for a custom command, --repo <clone>   when 2+ lanes share the clone
#                          (a custom command whose `--help` doesn't list a needed flag is replaced by commit.sh)
#     note: <sentence>     only when a custom command's --help lacks a needed flag: commit.sh is used instead, and why
#     review: yes|no       `Review gate: yes` in the brief (reviewGate isn't `none`)
#     local: <sentence>    the line to copy into the brief: the commit stays local (--no-push) or not
#     lanes: <sentence>    only with 2+ lanes: tell the worker to list files, never a directory, in --paths
#     gate: <sentence>     the localStackGate line: `ci` (default) skip local system-test stacks, `run` run the full gate
# Exit codes: 0 ok, 1 a setting couldn't be read, 2 bad arguments.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '3,4p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
[ "${1:-}" = commit-cmd ] || usage
shift
clone="" lanes=""
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] || usage; clone="$2"; shift 2 ;;
    --lanes) [ $# -ge 2 ] || usage; lanes="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[ -n "$clone" ] && [[ "$lanes" =~ ^[1-9][0-9]*$ ]] || usage
cfg() { bash "$here/config.sh" --get "$1" "$clone"; }
custom="$(cfg commitCommand)" review="$(cfg reviewGate)" stack="$(cfg localStackGate)"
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
[ "$lanes" -lt 2 ] || { [ -z "$custom" ] && cmd="$cmd --files-only" || cmd="$cmd --files-only --repo $clone"; }
# --no-push goes right after the base command, before --files-only
if [ "$nopush" = yes ]; then
  base="${custom:-bash \"$here/commit.sh\"}"; cmd="$base --no-push${cmd#"$base"}"
fi
echo "commit: $cmd"
[ -z "$note" ] || echo "note: $note"
if [ "$review" = none ]; then echo "review: no"; else echo "review: yes"; fi
if [ "$nopush" = yes ]; then echo "local: the commit stays local (--no-push); the orchestrator pushes"; else echo "local: the commit is pushed by the commit command"; fi
[ "$lanes" -lt 2 ] || echo "lanes: list files, never a directory, in --paths"
case "$stack" in
  run) echo "gate: run the full gate, including local system-test stacks" ;;
  *) echo "gate: skip every local system-test stack run (Docker, --sample): run the compile, unit and lint parts only; CI acceptance is the check" ;;
esac
