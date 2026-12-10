#!/usr/bin/env bash
# Run one per-repo command for every repo in scope at once, output kept in repo order (optivem/claude-skills#645).
# Workspace-wide steps used to loop over the repos one at a time (`for r in ...; do board.sh -C ...; done`), each
# waiting on its own `gh` call: 7 repos took ~12 s where the same reads side by side take ~3 s.
#
# Usage: each-repo.sh [-C <clone dir>] [<scope flags>...] [--dir <clone dir>]... [--jobs N] [--no-prefix] -- <command> [<arg>...]
#   The repos: every --dir given (named by the folder), else the repos `scope.sh -C <clone dir> <scope flags>` lists
#   (`--workspace`, `--repo <name>`...; nothing: scope.json or the current repo), in that order.
#   In the command and its args, {dir} is replaced by the repo's clone dir and {repo} by its owner/repo (the folder
#   name with --dir), e.g. each-repo.sh --workspace -- bash scripts/board.sh -C {dir} list ready
#   --jobs N     at most N repos at once (default and cap 7: one batch of 7 stays inside the gh rate limit)
#   --no-prefix  print each repo's output as it is; by default every line is `<repo><TAB><line>`
# Each repo's stdout and stderr are kept apart from the others' and printed in repo order once its batch is done.
# A repo whose command fails gets a stderr line `each-repo: <repo> exit <code>`; the others still run.
#
# Exit codes: 0 every repo's command passed, 1 at least one failed, 2 bad arguments, 3 the scope could not be resolved.
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
usage() { sed -n '6,13p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

clone="." jobs=7 prefix=true dirs=() scope_args=()
while [ $# -gt 0 ]; do
  case "$1" in
    --) shift; break ;;
    -C) [ $# -ge 2 ] || usage; clone="$2"; shift 2 ;;
    --dir) [ $# -ge 2 ] || usage; dirs+=("$2"); shift 2 ;;
    --jobs) [ $# -ge 2 ] || usage; jobs="$2"; shift 2 ;;
    --no-prefix) prefix=false; shift ;;
    -h|--help) usage ;;
    --repo) [ $# -ge 2 ] || usage; scope_args+=("$1" "$2"); shift 2 ;;
    *) scope_args+=("$1"); shift ;;
  esac
done
[ $# -gt 0 ] || { echo "each-repo: no command after --" >&2; usage; }
case "$jobs" in ''|*[!0-9]*|0) echo "each-repo: --jobs must be a positive number" >&2; exit 2 ;; esac
[ "$jobs" -le 7 ] || jobs=7

names=() paths=()
if [ ${#dirs[@]} -gt 0 ]; then
  for d in "${dirs[@]}"; do [ -d "$d" ] || { echo "each-repo: no such folder: $d" >&2; exit 2; }
    names+=("$(basename "$(cd "$d" && pwd)")"); paths+=("$d"); done
else
  out="$(bash "$here/scope.sh" -C "$clone" ${scope_args[@]+"${scope_args[@]}"})" || { echo "each-repo: could not resolve the scope" >&2; exit 3; }
  while read -r name path; do [ -n "$name" ] || continue; names+=("$name"); paths+=("$path"); done < <(tail -n +2 <<<"$out" | tr -d '\r')
  [ ${#names[@]} -gt 0 ] || { echo "each-repo: the scope has no repos" >&2; exit 3; }
fi

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
run_one() { # <index>
  local i="$1" a cmd=()
  shift
  for a in "$@"; do a="${a//\{dir\}/${paths[$i]}}"; a="${a//\{repo\}/${names[$i]}}"; cmd+=("$a"); done
  "${cmd[@]}" > "$tmp/$i.out" 2> "$tmp/$i.err" < /dev/null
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
    if [ "$r" != 0 ]; then echo "each-repo: ${names[$k]} exit $r" >&2; rc=1; fi
  done
done
exit "$rc"
