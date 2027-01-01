#!/usr/bin/env bash
# Run one per-repo command for every repo in scope at once, output kept in repo order (optivem/claude-skills#645).
# Workspace-wide steps used to loop over the repos one at a time (`for r in ...; do gh-optivem.sh tickets -C ...; done`), each
# waiting on its own `gh` call: 7 repos took ~12 s where the same reads side by side take ~3 s.
#
# Usage: each-repo.sh [-C <clone dir>] [<scope flags>...] [--dir <clone dir>]... [--jobs N] [--timeout S] [--no-prefix] [--in-dir] -- <command> [<arg>...]
#   The repos: every --dir given (named by the folder), else the repos `scope.sh -C <clone dir> <scope flags>` lists
#   (`--workspace`, `--scope`, `--repo <name>`...; nothing: the current repo), in that order.
#   In the command and its args, {dir} is replaced by the repo's clone dir and {repo} by its owner/repo (the folder
#   name with --dir), {repos} by every repo of the run, comma-separated, e.g. each-repo.sh --workspace -- bash scripts/gh-optivem.sh tickets -C {dir} list ready
#   --jobs N     at most N repos at once (default and cap 7: one batch of 7 stays inside the gh rate limit)
#   --timeout S  stop a repo's command after S seconds (optivem/claude-skills#862): its stderr line is
#                `each-repo: <repo> timed out after S s` and it counts as failed; the others still run
#   --in-dir     run the command with the repo's clone dir as its working directory (a custom syncCommand runs inside its
#                clone this way, with no `cd <dir> && ...` for the agent to write, optivem/claude-skills#865)
#   --no-prefix  print each repo's output as it is; by default every line is `<repo><TAB><line>`
# Each repo's stdout and stderr are kept apart from the others' and printed in repo order once its batch is done.
# A repo whose command fails gets a stderr line `each-repo: <repo> exit <code>`; the others still run.
#
# Exit codes: 0 every repo's command passed, 1 at least one failed, 2 bad arguments, 3 the scope could not be resolved.
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
OPTIVEM_GH_LIB_ONLY=1 . "$here/lib.sh"
usage() { sed -n '6,17p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

clone="." jobs=7 prefix=true indir=false dirs=() scope_args=() secs=""
while [ $# -gt 0 ]; do
  case "$1" in
    --) shift; break ;;
    -C) [ $# -ge 2 ] || usage; clone="$2"; shift 2 ;;
    --dir) [ $# -ge 2 ] || usage; dirs+=("$2"); shift 2 ;;
    --jobs) [ $# -ge 2 ] || usage; jobs="$2"; shift 2 ;;
    --timeout) [ $# -ge 2 ] || usage; secs="$2"; shift 2 ;;
    --no-prefix) prefix=false; shift ;;
    --in-dir) indir=true; shift ;;
    -h|--help) usage ;;
    --repo) [ $# -ge 2 ] || usage; scope_args+=("$1" "$2"); shift 2 ;;
    *) scope_args+=("$1"); shift ;;
  esac
done
[ $# -gt 0 ] || { echo "each-repo: no command after --" >&2; usage; }
case "$jobs" in ''|*[!0-9]*|0) echo "each-repo: --jobs must be a positive number" >&2; exit 2 ;; esac
[ "$jobs" -le 7 ] || jobs=7
case "$secs" in '') ;; *[!0-9]*|0) echo "each-repo: --timeout must be a positive number of seconds" >&2; exit 2 ;; esac
tmo=(); if [ -n "$secs" ]; then
  command -v timeout >/dev/null 2>&1 || { echo "each-repo: --timeout needs the timeout command" >&2; exit 2; }
  tmo=(timeout -k 5 "$secs")
fi

names=() paths=()
if [ ${#dirs[@]} -gt 0 ]; then
  for d in "${dirs[@]}"; do [ -d "$d" ] || { echo "each-repo: no such folder: $d" >&2; exit 2; }
    names+=("$(basename "$(cd "$d" && pwd)")"); paths+=("$d"); done
else
  out="$(bash "$here/scope.sh" -C "$clone" ${scope_args[@]+"${scope_args[@]}"})" || { echo "each-repo: could not resolve the scope" >&2; exit 3; }
  while read -r name path; do [ -n "$name" ] || continue; names+=("$name"); paths+=("$path"); done < <(tail -n +2 <<<"$out" | tr -d '\r')
  [ ${#names[@]} -gt 0 ] || { echo "each-repo: the scope has no repos" >&2; exit 3; }
fi

# Several repos are a larger batch: with little of the GitHub allowance left they run one at a time, paced (#1106).
if [ ${#names[@]} -gt 1 ]; then gh_pace; [ -z "${OPTIVEM_GH_PACE:-}" ] || jobs=1; fi
all_repos="$(IFS=,; echo "${names[*]}")"
# Several repos are a larger batch: with little of the GitHub allowance left they run one at a time, paced (#1106).
if [ ${#names[@]} -gt 1 ]; then gh_pace; [ -z "${OPTIVEM_GH_PACE:-}" ] || jobs=1; fi
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
run_one() { # <index>
  local i="$1" a cmd=()
  shift
  for a in "$@"; do a="${a//\{repos\}/$all_repos}"; a="${a//\{dir\}/${paths[$i]}}"; a="${a//\{repo\}/${names[$i]}}"; cmd+=("$a"); done
  if $indir; then cd "${paths[$i]}" || { echo "each-repo: no such folder: ${paths[$i]}" > "$tmp/$i.err"; echo 1 > "$tmp/$i.rc"; return; }; fi
  ${tmo[@]+"${tmo[@]}"} "${cmd[@]}" > "$tmp/$i.out" 2> "$tmp/$i.err" < /dev/null
  echo $? > "$tmp/$i.rc"
}
show() { # <index> <file>
  if $prefix; then sed "s#^#${names[$1]//#/\\#}	#" "$2"; else cat "$2"; fi
}

rc=0 n=${#names[@]} i=0
while [ "$i" -lt "$n" ]; do
  first=$i
  while [ "$i" -lt "$n" ] && [ $((i - first)) -lt "$jobs" ]; do run_one "$i" "$@" & i=$((i + 1)); done
  wait
  for ((k = first; k < i; k++)); do
    show "$k" "$tmp/$k.out"
    show "$k" "$tmp/$k.err" >&2
    r="$(cat "$tmp/$k.rc" 2>/dev/null || echo 1)"
    if [ -n "$secs" ] && { [ "$r" = 124 ] || [ "$r" = 137 ]; }; then echo "each-repo: ${names[$k]} timed out after $secs s" >&2; rc=1
    elif [ "$r" != 0 ]; then echo "each-repo: ${names[$k]} exit $r" >&2; rc=1; fi
  done
done
exit "$rc"
