#!/usr/bin/env bash
# Tests for worker-cap.sh (optivem/claude-skills#944): the cap from free memory and CPU load on Windows, Linux and macOS
# (stubbed /proc files, uname, sleep, top, vm_stat, sysctl), its limits, and 4 with a reason when the load cannot be read.
# Run: bash scripts/tests/worker-cap.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; fi; }
bin="$tmp/bin"; proc="$tmp/proc"; mkdir -p "$bin" "$proc"
stub() { printf '#!/usr/bin/env bash\n%s\n' "$2" > "$bin/$1"; chmod +x "$bin/$1"; }
run() { out="$(PATH="$bin:$PATH" WORKER_CAP_PROC="$proc" bash "$scripts/worker-cap.sh" "$@" 2>&1)"; rc=$?; }
is() { ok "$1 ($rc $out)" "$([ "$rc" -eq 0 ] && grep -qE -- "$2" <<<"$out"; echo $?)"; }
# cpu <cores> <busy %>: two samples 100 ticks apart; the sleep between them puts the second in place
cpu() {
  local i; { echo 'cpu 1000 0 1000 5000'; for ((i = 0; i < $1; i++)); do echo "cpu$i 1 0 1 5"; done; } > "$proc/stat"
  sed "s/^cpu .*/cpu $((1000 + $2)) 0 1000 $((5000 + 100 - $2))/" "$proc/stat" > "$proc/stat2"
}
stub sleep "cp '$proc/stat2' '$proc/stat'"

# Windows (Git Bash): MemFree only.
stub uname 'echo MINGW64_NT-10.0-26300'
printf 'MemTotal: 33554432 kB\nMemFree: 18874368 kB\n' > "$proc/meminfo"
cpu 16 20; run; is "windows: 18 GB free, 20% busy: 8" '^workers 8: 0 running and room for 8 more \(18 GB memory free, CPU 20% busy on 16 cores\)$'
cpu 16 20; run --running 4; is "windows: never above 8" '^workers 8: 4 running and room for 8 more .*, at most 8$'
cpu 16 80; run --running 2; is "windows: the CPU limits it" '^workers 5: 2 running and room for 3 more '
cpu 16 100; run --running 3; is "windows: a full computer adds none" '^workers 3: 3 running and room for 0 more '
cpu 16 100; run; is "windows: at least 1" '^workers 1: .*, at least 1$'

# Linux: MemAvailable counts, not MemFree; iowait is idle.
stub uname 'echo Linux'
printf 'MemTotal: 16777216 kB\nMemFree: 1048576 kB\nMemAvailable: 8388608 kB\n' > "$proc/meminfo"
cpu 8 0; run; is "linux: MemAvailable, memory limits it" '^workers 3: 0 running and room for 3 more \(8 GB memory free, CPU 0% busy on 8 cores\)$'
cpu 8 0; echo 'cpu 1000 0 1000 5010 90 0 0 0' > "$proc/stat2"; run; is "linux: iowait is not busy" 'CPU 0% busy'
printf 'MemFree: 1048576 kB\n' > "$proc/meminfo"
cpu 8 0; run --running 2; is "linux: under the reserve adds none" '^workers 2: 2 running and room for 0 more '

# macOS: the last sample of top; free, inactive and speculative pages.
stub uname 'echo Darwin'
stub sysctl 'echo 10'
stub top 'echo "CPU usage: 90.0% user, 10.0% sys, 0.0% idle"; echo "CPU usage: 30.00% user, 10.00% sys, 60.00% idle"'
stub vm_stat 'printf "Mach Virtual Memory Statistics: (page size of 16384 bytes)\nPages free: 262144.\nPages active: 900000.\nPages inactive: 393216.\nPages speculative: 131072.\n"'
run; is "macos: 12 GB free, 40% busy" '^workers 5: 0 running and room for 5 more \(12 GB memory free, CPU 40% busy on 10 cores\)$'

# Unreadable: says so, uses 4.
stub vm_stat 'exit 1'; run; is "macos: no vm_stat" "^workers 4: the computer's load cannot be read \(no free memory\), so 4 is used$"
stub top 'exit 1'; run; is "macos: no top" '^workers 4: .*\(no CPU load\)'
stub uname 'echo Linux'
cpu 8 0; rm "$proc/meminfo"; run; is "linux: no meminfo" '^workers 4: .*\(no free memory\)'
printf 'MemFree: 9048576 kB\n' > "$proc/meminfo"; cpu 8 0; cp "$proc/stat" "$proc/stat2"; run; is "linux: counters that stand still" '^workers 4: .*\(no CPU load\)'
rm "$proc/stat" "$proc/stat2"; stub sleep ':'; run; is "linux: no stat" '^workers 4: .*\(no CPU count\)'
stub uname 'echo Plan9'; run; is "an unknown system" '^workers 4: .*\(unknown system Plan9\)'

# An all-day round (optivem/claude-skills#1085): no more workers than tickets, and the start-up token limit.
export HOME="$tmp/home"; mkdir -p "$HOME/.claude"
run --round 3 -C "$tmp"; is "a round: no more workers than tickets" '^workers 3: .*; a round of 3 tickets takes at most 3: .* within 10% of the round.s ~1950000$'
echo '{"tokenBudgets":{"subagent":150000}}' > "$HOME/.claude/optivem.json"
run --round 3 -C "$tmp"; is "a round: the start-up token limit lowers it" '^workers 2: .*; a round of 3 tickets takes at most 2: .*~150000 tokens'

# --sizes (optivem/claude-skills#1120): the expected tokens by ticket size (350k, 650k, 2600k), start-up 150000.
run --round 3 --sizes small,small,small -C "$tmp"; is "a small round" '^workers 1: .*; a round of 3 tickets takes at most 1: .*~1050000$'
run --round 3 --sizes big,big,big -C "$tmp"; is "a big round" '^workers 3: .*; a round of 3 tickets takes at most 3: .*~7800000$'
run --round 3 --sizes small,-,big -C "$tmp"; is "a mixed round, no size is medium" '^workers 3: .*takes at most 3: .*~3600000$'
run --round 3 --sizes small -C "$tmp"; is "a ticket past the list is medium" '^workers 2: .*~1650000$'
echo '{"tokenBudgets":{"subagent":150000,"implementSmall":800000}}' > "$HOME/.claude/optivem.json"
run --round 3 --sizes small,small,small -C "$tmp"; is "the sizes' settings are read" '^workers 2: .*~2400000$'
run --round 2 --sizes small,small,big; ok "more sizes than tickets: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"
run --round 2 --sizes large; ok "an unknown size: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"
run --sizes small; ok "--sizes without --round: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"

run --running x; ok "a bad --running: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"
printf 'worker-cap.test.sh: %d passed, %d failed\n' "$pass" "$fail"; [ "$fail" -eq 0 ]
