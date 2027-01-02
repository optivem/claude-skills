#!/usr/bin/env bash
# Runs the script tests (scripts/tests/*.test.sh) in parallel and prints one line per test file with its time, the
# output of each failing file, and a summary; exit 1 when any file failed (optivem/claude-skills#445).
# A test file that exits 0 and prints a line `<name>: SKIP ...` (it checked nothing) is shown as `skip` with that line
# and counted apart in the summary; with CI set in the environment it counts as failed (optivem/claude-skills#1012).
#
#   run.sh [--jobs <N>]                       every test file (CI, or a full local run)
#   run.sh [--jobs <N>] --changed [<base>]    only the tests for the files changed against <base> (default HEAD),
#                                             untracked files included: the local gate of a ticket
#   run.sh [--jobs <N>] --for <path>...       only the tests for these repo-relative paths
#   --list (with any of the above)            print the selected test files and run nothing
#
# A test file is selected for a changed path when it is that test file (a new test runs too), when it is named after
# the changed script (scripts/x.sh -> scripts/tests/x.test.sh), when its text names the changed file (its file name;
# for a SKILL.md, `<skill>/SKILL.md`), or when a `# Covers: <prefix>...` header line names a prefix of the path (a
# test that scans a whole folder). Nothing selected prints `no tests for the changed files` and exits 0.
# --jobs defaults to 4 (the number of CPUs when fewer); in CI to the number of CPUs (at most 16). Outside CI all run.sh
# processes on the computer together run at most as many test jobs as there are CPUs: each job holds a slot file in
# <dir>/slots (<dir>: OPTIVEM_LOAD_DIR, default ~/.claude/optivem-load), and the slot of a dead process is taken over;
# an overloaded computer's lower job number (worker-cap.sh, <dir>/runs/<session>) also wins over --jobs
# (optivem/claude-skills#1139). Each test file makes its own temp dir, so they run side by side.
# Each test file runs with no stdin and is stopped after RUN_TEST_TIMEOUT seconds (default 900; 0: no limit), with a
# `timed out` line in its output (optivem/claude-skills#719).
set -uo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
tests_dir="$repo/scripts/tests"
jobs="" mode=all base=HEAD paths=() list=false
while [ $# -gt 0 ]; do
  case "$1" in
    --jobs) [ $# -ge 2 ] || { echo "run.sh: --jobs needs a number" >&2; exit 2; }; jobs="$2"; shift 2 ;;
    --changed) mode=changed; shift; if [ $# -gt 0 ] && [ "${1#--}" = "$1" ]; then base="$1"; shift; fi ;;
    --for) mode=for; shift; while [ $# -gt 0 ] && [ "${1#--}" = "$1" ]; do paths+=("$1"); shift; done ;;
    --list) list=true; shift ;;
    -h|--help) sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "run.sh: unknown argument: $1" >&2; exit 2 ;;
  esac
done
cpus="$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)"
ci=false; [ -z "${CI:-}${GITHUB_ACTIONS:-}" ] || ci=true
if [ -z "$jobs" ]; then
  jobs="$cpus"; most=4; ! $ci || most=16
  [ "$jobs" -le "$most" ] || jobs=$most
fi
limit="${RUN_TEST_TIMEOUT:-900}"; case "$limit" in ''|*[!0-9]*) echo "run.sh: RUN_TEST_TIMEOUT needs a whole number of seconds" >&2; exit 2 ;; esac
case "$jobs" in ''|*[!0-9]*) echo "run.sh: --jobs needs a positive number" >&2; exit 2 ;; esac
jobs=$((10#$jobs)); [ "$jobs" -gt 0 ] || { echo "run.sh: --jobs needs a positive number" >&2; exit 2; }
[ "$mode" != for ] || [ ${#paths[@]} -gt 0 ] || { echo "run.sh: --for needs at least one path" >&2; exit 2; }

all_tests() { local f; for f in "$tests_dir"/*.test.sh; do [ -f "$f" ] && echo "scripts/tests/${f##*/}"; done; }

# The tests for one repo-relative path, one per line; run from $repo. A process start costs tens of milliseconds on
# Windows and a change has tens of paths, so this starts one grep per path, never one per path and test file
# (optivem/claude-skills#942). $covers is every test's `# Covers:` prefixes, "<test><TAB><prefix>" lines, read once.
tests_for() {
  local p="$1" name pat="" i c t prefix
  name="${p##*/}"
  case "$p" in scripts/tests/*.test.sh) [ -f "$p" ] && echo "$p" ;; esac
  case "$p" in scripts/*.sh) t="scripts/tests/${name%.sh}.test.sh"; [ -f "$t" ] && echo "$t" ;; esac
  if [ "$name" = SKILL.md ]; then t="${p%/SKILL.md}"; name="${t##*/}/SKILL.md"; fi
  for ((i = 0; i < ${#name}; i++)); do
    c="${name:i:1}"
    case "$c" in '['|']'|'\'|.|'*'|^|'$') pat+="\\$c" ;; *) pat+="$c" ;; esac
  done
  grep -lE -- "(^|[^A-Za-z0-9_.-])$pat" scripts/tests/*.test.sh
  [ $? -le 1 ] || { echo "run.sh: grep failed while selecting the tests for $1" >&2; return 2; }
  while IFS=$'\t' read -r t prefix; do
    [ -n "$prefix" ] || continue
    case "$p" in "$prefix"*) echo "$t" ;; esac
  done <<<"$covers"
}
select_tests() {  # the tests for the given paths, sorted, each once
  cd "$repo" || return 2
  covers="$(awk '/^# Covers: / { sub(/\r$/, ""); for (i = 3; i <= NF; i++) print FILENAME "\t" $i }' scripts/tests/*.test.sh)" || return 2
  local p
  for p in "$@"; do tests_for "${p#./}" || return 2; done | sort -u
}

case "$mode" in
  all) selected="$(all_tests)" ;;
  changed)
    git -C "$repo" rev-parse --verify -q "$base" >/dev/null || { echo "run.sh: unknown base: $base" >&2; exit 2; }
    mapfile -t paths < <({ git -C "$repo" diff --name-only "$base" --; git -C "$repo" ls-files --others --exclude-standard; } | sort -u)
    selected="$(select_tests "${paths[@]}")" || exit 2 ;;
  for) selected="$(select_tests "${paths[@]}")" || exit 2 ;;
esac
if [ -z "$selected" ]; then
  [ "$mode" = all ] && { echo "run.sh: no test files in scripts/tests" >&2; exit 1; }
  echo "no tests for the changed files"; exit 0
fi
if $list; then echo "$selected"; exit 0; fi
# Largest files first: they are the slowest, so starting them first shortens the wall time.
selected="$(while read -r f; do echo "$(wc -c <"$repo/$f") $f"; done <<<"$selected" | sort -rn | cut -d' ' -f2-)"

# No test pushes to this clone's origin (optivem/claude-skills#818): a push to its URL, by a test or by any tool a test
# starts, is rewritten to a path that doesn't exist and fails, so held local commits never reach origin while the suite
# runs. Throwaway repos push to their own local remotes, which are not affected.
if push_url="$(git -C "$repo" remote get-url --push origin 2>/dev/null)" && [ -n "$push_url" ]; then
  n="${GIT_CONFIG_COUNT:-0}"
  export GIT_CONFIG_COUNT=$((n + 1)) "GIT_CONFIG_KEY_$n=url.$repo/.git/no-push-from-tests/.pushInsteadOf" "GIT_CONFIG_VALUE_$n=$push_url"
fi

# The computer's test slots; a run.sh started by a test (OPTIVEM_TEST_SLOT) already runs inside one and takes none.
load_dir="${OPTIVEM_LOAD_DIR:-${HOME:-/tmp}/.claude/optivem-load}"
slots=false; ! $ci && [ -z "${OPTIVEM_TEST_SLOT:-}" ] && slots=true
if $slots; then
  mkdir -p "$load_dir/slots" && [ -w "$load_dir/slots" ] || { echo "run.sh: cannot write $load_dir/slots (set OPTIVEM_LOAD_DIR)" >&2; exit 2; }
  run_line="$load_dir/runs/${CLAUDE_CODE_SESSION_ID:-${CLAUDE_SESSION_ID:-shell-$PPID}}"
  lower="" limited=""; [ ! -r "$run_line" ] || IFS=$'\t' read -r _ _ lower _ _ limited <"$run_line" || true
  if [ "$limited" = lowered ] && [[ "$lower" =~ ^[1-9][0-9]*$ ]] && [ "$lower" -lt "$jobs" ]; then
    echo "run.sh: $lower jobs instead of $jobs: the load check lowered this run's test jobs"; jobs=$lower
  fi
fi

# A slot whose process is gone, that was left empty for a minute, or that is older than any test file may run (its
# process id then belongs to another program) is removed, by one process at a time.
slot_age=$((limit / 60 + 5)); [ "$slot_age" -ge 60 ] || slot_age=60; [ "$limit" -gt 0 ] || slot_age=1440
slot_drop() {  # $1 slot file
  local p="" lock="$load_dir/slots/.drop"
  if ! mkdir "$lock" 2>/dev/null; then
    [ -z "$(find "$lock" -maxdepth 0 -mmin +1 2>/dev/null)" ] || rmdir "$lock" 2>/dev/null
    return 0
  fi
  { read -r p _ <"$1"; } 2>/dev/null
  if [ -n "$p" ]; then { kill -0 "$p" 2>/dev/null && [ -z "$(find "$1" -mmin "+$slot_age" 2>/dev/null)" ]; } || rm -f "$1"
  elif [ -n "$(find "$1" -mmin +1 2>/dev/null)" ]; then rm -f "$1"; fi
  rmdir "$lock"
}
slot_take() {  # $1 test file; sets $slot
  local n f p told=false tries=0
  while [ -d "$out" ]; do  # gone: this run.sh was stopped
    for ((n = 0; n < cpus; n++)); do
      f="$load_dir/slots/$n"
      set -C
      if { printf '%s\t%s\n' "$BASHPID" "$repo" >"$f"; } 2>/dev/null; then set +C; slot="$f"; return 0; fi
      set +C
      p=""; { read -r p _ <"$f"; } 2>/dev/null
      if [ -z "$p" ] || [ $((tries % 60)) -eq 0 ] || ! kill -0 "$p" 2>/dev/null; then slot_drop "$f"; fi
    done
    $told || echo "run.sh: $1 waits for a free test slot (all $cpus are in use on this computer)"
    told=true; tries=$((tries + 1)); sleep 1
  done
  exit 130
}

out="$(mktemp -d)"; trap 'rm -rf "$out"' EXIT
ms() { date +%s%3N; }
run_one() {  # $1 test file, $2 index
  local s e rc slot=""
  # the tests get their own load folder, never the computer's
  if $slots; then slot_take "$1"; export OPTIVEM_TEST_SLOT=1 OPTIVEM_LOAD_DIR="$out/load-$2"; fi
  s="$(ms)"
  # No stdin, and a time limit: a test that waits (e.g. its cleanup's rm refused by a guard that prompts) fails fast with
  # a message instead of hanging the gate (optivem/claude-skills#719).
  if [ "$limit" -gt 0 ] && command -v timeout >/dev/null 2>&1; then
    timeout -k 10 "$limit" bash "$repo/$1" >"$out/$2.log" 2>&1 </dev/null; rc=$?
    [ "$rc" -ne 124 ] && [ "$rc" -ne 137 ] || echo "run.sh: $1 timed out after ${limit}s and was stopped (a hung command or cleanup?)" >>"$out/$2.log"
  else bash "$repo/$1" >"$out/$2.log" 2>&1 </dev/null; rc=$?; fi
  e="$(ms)"
  [ -z "$slot" ] || rm -f "$slot"
  local st=pass note="" skip=""
  [ "$rc" -ne 0 ] || skip="$(LC_ALL=C grep -m1 -E '^[A-Za-z0-9_.-]+: SKIP( |$)' "$out/$2.log")"
  if [ -n "$skip" ] && [ -n "${CI:-}" ]; then
    rc=1; echo "run.sh: $1 checked nothing, which fails in CI: install what it names" >>"$out/$2.log"
  elif [ -n "$skip" ]; then
    st=skip note=": ${skip%$'\r'}"; : >"$out/$2.skip"
  fi
  echo "$rc $((e - s))" >"$out/$2.rc"
  [ "$rc" -eq 0 ] || st=FAIL
  LC_ALL=C printf '%s %6.1fs %s%s\n' "$st" "$(LC_ALL=C awk -v m=$((e - s)) 'BEGIN{print m/1000}')" "$1" "$note"
}

start="$(ms)"; i=0; files=()
while read -r f; do
  files+=("$f")
  while [ "$(jobs -rp | wc -l)" -ge "$jobs" ]; do wait -n 2>/dev/null || true; done
  run_one "$f" "$i" & i=$((i + 1))
done <<<"$selected"
wait

failed=0 skipped=0
for n in "${!files[@]}"; do
  rc=""; [ -s "$out/$n.rc" ] && read -r rc _ <"$out/$n.rc"; rc="${rc:-died}"  # no result file: the job died
  [ ! -e "$out/$n.skip" ] || skipped=$((skipped + 1))
  if [ "$rc" != 0 ]; then
    failed=$((failed + 1))
    if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::error file=${files[$n]}::${files[$n]} failed"; echo "::group::${files[$n]} (exit $rc)"; else echo "--- ${files[$n]} (exit $rc) ---"; fi
    cat "$out/$n.log" 2>/dev/null; [ -z "${GITHUB_ACTIONS:-}" ] || echo "::endgroup::"
  fi
done
total=${#files[@]}
note=""; [ "$skipped" -eq 0 ] || note=", $skipped skipped"
LC_ALL=C printf '%d of %d test files passed, %d failed%s, %.1fs wall time, %s jobs\n' "$((total - failed - skipped))" "$total" "$failed" "$note" \
  "$(LC_ALL=C awk -v m=$(( $(ms) - start )) 'BEGIN{print m/1000}')" "$jobs"
[ "$failed" -eq 0 ]
