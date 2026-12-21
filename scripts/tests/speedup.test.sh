#!/usr/bin/env bash
# Tests for speedup.sh (optivem/claude-skills#857) on fixture state files: each move (second-clone, split-units,
# split-long) with its saving, a blocked later lane left alone, and `speedup none` when nothing shortens the run.
# Run: bash scripts/tests/speedup.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export HOME="$tmp/home"; mkdir -p "$HOME"
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; fi; }
row() { printf '%s\t%s\tt\tsonnet\t%s\tqueued\t-\t-\t-\t\t%s\n' "$1" "$2" "$3" "$4"; }
run() { out="$(bash "$scripts/speedup.sh" "$tmp/state" --tickets "$tmp/tickets" "$@" 2>&1)"; rc=$?; }

# second-clone: lane b (batch 2) waits on nothing and shares no file with batch 1; lane c is blocked by o/r#1.
{ row a o/r#1 big 1; row b o/r#2 medium 2; row c o/r#3 small 2; } > "$tmp/state"
printf 'o/r#1\tscripts/a.sh\t-\no/r#2\tscripts/b.sh\t-\no/r#3\tscripts/c.sh\to/r#1\n' > "$tmp/tickets"
run
ok "critical path: batch 1 then batch 2, ~2h ($out)" "$(grep -qx 'critical-path ~2h 0m: a (batch 1, ~1h 30m) -> b (batch 2, ~30m)' <<<"$out"; echo $?)"
ok "second-clone: lane b starts now, saves ~20m ($out)" "$(grep -q '^speedup second-clone o/r#2: lane b (batch 2) .*saves ~20m$' <<<"$out"; echo $?)"
ok "second-clone: the blocked lane c is not moved" "$(! grep -q 'second-clone o/r#3' <<<"$out"; echo $?)"

# second-clone refused when the later lane shares a file with batch 1.
printf 'o/r#1\tscripts/a.sh\t-\no/r#2\tscripts/a.sh\t-\no/r#3\tscripts/c.sh\to/r#1\n' > "$tmp/tickets"
run; ok "second-clone: a shared file keeps it in its batch ($out)" "$(! grep -q 'second-clone' <<<"$out"; echo $?)"
printf 'o/r#1\tscripts/*.sh\t-\no/r#2\tscripts/b.sh\t-\no/r#3\tscripts/c.sh\to/r#1\n' > "$tmp/tickets"
run; ok "second-clone: a glob covering its file keeps it in its batch ($out)" "$(! grep -q 'second-clone' <<<"$out"; echo $?)"
printf 'o/r#1\tscripts\t-\no/r#2\tscripts/b.sh\t-\no/r#3\tscripts/c.sh\to/r#1\n' > "$tmp/tickets"
run; ok "second-clone: a directory covering its file keeps it in its batch ($out)" "$(! grep -q 'second-clone' <<<"$out"; echo $?)"
printf 'o/r#1\tscripts\t-\no/r#2\tscripts/*.sh\t-\no/r#3\tscripts/c.sh\to/r#1\n' > "$tmp/tickets"
run; ok "second-clone: its glob under an earlier directory keeps it in its batch ($out)" "$(! grep -q 'second-clone' <<<"$out"; echo $?)"
printf 'o/r#1\tscripts/*.sh\t-\no/r#2\tscripts\t-\no/r#3\tscripts/c.sh\to/r#1\n' > "$tmp/tickets"
run; ok "second-clone: its directory holding an earlier glob keeps it in its batch ($out)" "$(! grep -q 'second-clone' <<<"$out"; echo $?)"
printf 'o/r#1\tdocs\t-\no/r#2\tscripts/*.sh\t-\no/r#3\tscripts/c.sh\to/r#1\n' > "$tmp/tickets"
run; ok "second-clone: a glob outside the earlier directory still moves ($out)" "$(grep -q 'second-clone o/r#2' <<<"$out"; echo $?)"
printf 'o/r#1\tscripts/a.sh\t-\no/r#2\t-\t-\no/r#3\tscripts/c.sh\to/r#1\n' > "$tmp/tickets"
run; ok "second-clone: unknown files keep it in its batch ($out)" "$(! grep -q 'second-clone' <<<"$out"; echo $?)"
printf 'o/r#1\tscripts/a.sh\t-\no/r#3\tscripts/c.sh\to/r#1\n' > "$tmp/tickets"
run; ok "a ticket missing from --tickets fails ($rc $out)" "$([ "$rc" -eq 1 ] && grep -q 'o/r#2 .*no line in the tickets file' <<<"$out"; echo $?)"

# split-units: one lane over java, dotnet and ts (the unit column), two dependents of #10.
{ row s o/r#10 small 1; row '' o/r#11 small ''; row '' o/r#12 small ''; row '' o/r#13 small ''; } > "$tmp/state"
printf 'o/r#10\tjava/A.java\t-\tj\no/r#11\tdotnet/B.cs\to/r#10\td\no/r#12\tts/c.ts\to/r#10\tt\no/r#13\tjava/D.java\t-\tj\n' > "$tmp/tickets"
run
ok "split-units: 3 units, ~40m to ~20m ($out)" "$(grep -q '^speedup split-units o/r#10,o/r#11,o/r#12,o/r#13: lane s spans 3 build units.*saves ~20m$' <<<"$out"; echo $?)"
# the same lane with no unit column and no gateUnits: one build unit, no split-units
printf 'o/r#10\tjava/A.java\t-\no/r#11\tdotnet/B.cs\to/r#10\no/r#12\tts/c.ts\to/r#10\no/r#13\tjava/D.java\t-\n' > "$tmp/tickets"
mkdir -p "$tmp/clone"; git -C "$tmp/clone" init -q
run -C "$tmp/clone"; ok "no gateUnits: the repo is one unit, no split-units ($out)" "$(! grep -q 'split-units' <<<"$out"; echo $?)"
mkdir -p "$tmp/clone/.claude"
echo '{"gateUnits": [{"paths": ["java/**"], "command": "j"}, {"paths": ["dotnet/**"], "command": "d"}, {"paths": ["ts/**"], "command": "t"}]}' > "$tmp/clone/.claude/optivem.json"
run -C "$tmp/clone"; ok "gateUnits: units from gate.sh, split-units ($out)" "$(grep -q '^speedup split-units .*spans 3 build units' <<<"$out"; echo $?)"
echo '{"gateUnits": [{"paths": ["java/**"]}]}' > "$tmp/clone/.claude/optivem.json"
run -C "$tmp/clone"; ok "a gate.sh error fails loudly ($rc $out)" "$([ "$rc" -eq 1 ] && grep -q 'gate.sh units failed' <<<"$out"; echo $?)"

# split-long: lane l is 2x lane m and splits into {#20, #22} (x.sh) and {#21}: ~1h 10m to ~40m.
{ row l o/r#20 medium 1; row '' o/r#21 medium ''; row '' o/r#22 small ''; row m o/r#30 small ''; } > "$tmp/state"
printf 'o/r#20\tx.sh\t-\tu\no/r#21\ty.sh\t-\tu\no/r#22\tx.sh\t-\tu\no/r#30\tz.sh\t-\tu\n' > "$tmp/tickets"
run
ok "split-long: 2 groups, saves ~30m ($out)" "$(grep -q '^speedup split-long o/r#20,o/r#21,o/r#22: lane l is ~1h 10m, at least 2x .* 2 groups .*saves ~30m$' <<<"$out"; echo $?)"
# a full-gate ticket is not a unit of its own: two units plus one full-gate ticket count as 2
printf 'o/r#20\tx.sh\t-\ta\no/r#21\ty.sh\t-\tb\no/r#22\tw.sh\t-\tfull\no/r#30\tz.sh\t-\ta\n' > "$tmp/tickets"
run; ok "split-units: a full-gate ticket is no unit of its own ($out)" "$(! grep -q 'spans 3 build units' <<<"$out"; echo $?)"
# split-units saving nothing does not hide split-long: two units in a strict chain, file-disjoint
printf 'o/r#20\tx.sh\t-\ta\no/r#22\tv.sh\t-\ta\no/r#21\ty.sh\to/r#22\tb\no/r#30\tz.sh\t-\ta\n' > "$tmp/tickets"
{ row l o/r#20 medium 1; row '' o/r#22 medium ''; row '' o/r#21 medium ''; row m o/r#30 small ''; } > "$tmp/state"
run; ok "split-long still checked when split-units saves nothing ($out)" "$(! grep -q 'split-units' <<<"$out" && grep -q '^speedup split-long .*saves ~30m$' <<<"$out"; echo $?)"
{ row l o/r#20 medium 1; row '' o/r#21 medium ''; row '' o/r#22 small ''; row m o/r#30 small ''; } > "$tmp/state"
printf 'o/r#20\tsrc/x.sh\t-\tu\no/r#21\tsrc/**\t-\tu\no/r#22\tsrc/y.sh\t-\tu\no/r#30\tz.sh\t-\tu\n' > "$tmp/tickets"
run; ok "split-long: a glob covering the others keeps one group ($out)" "$(! grep -q 'split-long' <<<"$out"; echo $?)"

# none: one lane, one ticket; finished tickets do not count.
{ row a o/r#1 medium 1; printf 'b\to/r#2\tt\tsonnet\tbig\tdone\t1\t2\t-\tabc\t2\n'; } > "$tmp/state"
printf 'o/r#1\ta.sh\t-\no/r#2\tb.sh\t-\n' > "$tmp/tickets"
run
ok "none: nothing to gain ($out)" "$([ "$rc" -eq 0 ] && grep -q '^speedup none: ' <<<"$out" && [ "$(grep -c '^speedup' <<<"$out")" -eq 1 ]; echo $?)"
run --estimates 5,15,45
ok "--estimates: the critical path uses them ($out)" "$(grep -q '^critical-path ~15m: ' <<<"$out"; echo $?)"

out="$(bash "$scripts/speedup.sh" "$tmp/state" 2>&1)"; rc=$?
ok "no --tickets: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"
printf 'x\ty\n' > "$tmp/bad"
out="$(bash "$scripts/speedup.sh" "$tmp/bad" --tickets "$tmp/tickets" 2>&1)"; rc=$?
ok "a malformed state file: exit 1" "$([ "$rc" -eq 1 ]; echo $?)"

printf 'speedup.test.sh: %d passed, %d failed\n' "$pass" "$fail"; [ "$fail" -eq 0 ]
