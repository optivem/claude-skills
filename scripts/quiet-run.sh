#!/usr/bin/env bash
# Run a gate command and keep only what matters in the session (optivem/claude-skills#411): the full output goes to a
# log file, and only its exit code, the log's path, the first failure (with context) and the summary are printed,
# so hundreds of lines of build or test output are not re-sent with every later message.
# Usage: quiet-run.sh [--log <file>] [--context <N>] [--tail <N>] -- <command> [args...]
#   --log <file>    where the full output goes (default: a new file under ${TMPDIR:-/tmp}, named quiet-run-*.log)
#   --context <N>   lines kept before the first failure line (default 3); after it, 4 times as many (default 12)
#   --tail <N>      lines of the summary, the end of the output (default 5)
# Prints: `quiet-run: exit <rc>; full log: <file> (<lines> lines)`; on a failure (exit not 0) also
# `--- first failure (line <n>) ---` and that block, the first line matching FAIL, ERROR, error:, failed,
# Traceback, panic: or "not ok" (none matched: nothing); then `--- summary ---` and the last --tail lines.
# Exit code: the command's own.
set -uo pipefail
usage() { sed -n '5,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
log="" ctx=3 tailn=5
while [ $# -gt 0 ]; do
  case "$1" in
    --log) [ -n "${2:-}" ] || usage; log="$2"; shift 2 ;;
    --context) [[ "${2:-}" =~ ^[0-9]+$ ]] || usage; ctx="$2"; shift 2 ;;
    --tail) [[ "${2:-}" =~ ^[0-9]+$ ]] || usage; tailn="$2"; shift 2 ;;
    --) shift; break ;;
    *) usage ;;
  esac
done
[ $# -gt 0 ] || usage
if [ -z "$log" ]; then log="$(mktemp "${TMPDIR:-/tmp}/quiet-run-XXXXXX.log")" || exit 2; fi
mkdir -p "$(dirname "$log")" 2>/dev/null
rc=0
"$@" >"$log" 2>&1 || rc=$?
lines="$(wc -l <"$log" | tr -d ' ')"
echo "quiet-run: exit $rc; full log: $log ($lines lines)"
if [ "$rc" -ne 0 ]; then
  n="$(grep -n -m1 -E 'FAIL|ERROR|[Ee]rror:|[Ff]ailed|Traceback|panic:|^not ok' "$log" | cut -d: -f1)"
  if [ -n "$n" ]; then
    from=$(( n > ctx ? n - ctx : 1 )) to=$(( n + ctx * 4 ))
    echo "--- first failure (line $n) ---"
    sed -n "${from},${to}p" "$log"
  fi
fi
echo "--- summary ---"
tail -n "$tailn" "$log"
exit "$rc"
