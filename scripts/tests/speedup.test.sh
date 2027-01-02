#!/usr/bin/env bash
# Tests for speedup.sh (optivem/claude-skills#857) on fixture state files: each move (start-lane, split-units,
# split-long) with its saving, a blocked later lane left alone, and `speedup none` when nothing shortens the run; the
# moves on committed work and busy lanes, and no move on overlapping files (optivem/claude-skills#925).
# Run: bash scripts/tests/speedup.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export HOME="$tmp/home"; mkdir -p "$HOME"
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; fi; }
row() { printf '%s\t%s\tt\tsonnet\t%s\tqueued\t-\t-\t-\t\t%s\n' "$1" "$2" "$3" "$4"; }
# Two lanes, each in its own clone, only hold each other on the same part of a file (optivem/claude-skills#959), so every
# file of the tickets file gets the part `p`, unless it names one or plain=1: "shares a file" below means that part.
part() { [ -z "${plain:-}" ] || return 0; awk -F'\t' -v OFS='\t' '$2 !~ /^[ -]*$/ { n = split($2, f, " "); $2 = ""; for (i = 1; i <= n; i++) $2 = $2 (i > 1 ? " " : "") f[i] (f[i] ~ /::/ ? "" : "::p") } { print }' "$tmp/tickets" > "$tmp/tickets.p"; mv "$tmp/tickets.p" "$tmp/tickets"; }
# --workers: never the load of this computer (cap: what the run may use)
run() { part; out="$(bash "$scripts/speedup.sh" "$tmp/state" --tickets "$tmp/tickets" --workers "${cap:-8}" "$@" 2>&1)"; rc=$?; }

# start-lane: lane b (batch 2) waits on nothing and shares no file with batch 1; lane c is blocked by o/r#1.
{ row a o/r#1 big 1; row b o/r#2 medium 2; row c o/r#3 small 2; } > "$tmp/state"
printf 'o/r#1\tscripts/a.sh\t-\no/r#2\tscripts/b.sh\t-\no/r#3\tscripts/c.sh\to/r#1\n' > "$tmp/tickets"
run
ok "critical path: batch 1 then batch 2, ~2h ($out)" "$(grep -qx 'critical-path ~2h 0m: a (batch 1, ~1h 30m) -> b (batch 2, ~30m)' <<<"$out"; echo $?)"
ok "start-lane: lane b starts now, saves ~20m ($out)" "$(grep -q '^speedup start-lane o/r#2: lane b (batch 2) .*saves ~20m$' <<<"$out"; echo $?)"
ok "start-lane: the blocked lane c is not moved" "$(! grep -q 'start-lane o/r#3' <<<"$out"; echo $?)"

# start-lane refused when the later lane shares a file with batch 1.
printf 'o/r#1\tscripts/a.sh\t-\no/r#2\tscripts/a.sh\t-\no/r#3\tscripts/c.sh\to/r#1\n' > "$tmp/tickets"
run; ok "start-lane: a shared file keeps it in its batch ($out)" "$(! grep -q 'start-lane' <<<"$out"; echo $?)"
printf 'o/r#1\tscripts/*.sh\t-\no/r#2\tscripts/b.sh\t-\no/r#3\tscripts/c.sh\to/r#1\n' > "$tmp/tickets"
run; ok "start-lane: a glob covering its file keeps it in its batch ($out)" "$(! grep -q 'start-lane' <<<"$out"; echo $?)"
printf 'o/r#1\tscripts\t-\no/r#2\tscripts/b.sh\t-\no/r#3\tscripts/c.sh\to/r#1\n' > "$tmp/tickets"
run; ok "start-lane: a directory covering its file keeps it in its batch ($out)" "$(! grep -q 'start-lane' <<<"$out"; echo $?)"
printf 'o/r#1\tscripts\t-\no/r#2\tscripts/*.sh\t-\no/r#3\tscripts/c.sh\to/r#1\n' > "$tmp/tickets"
run; ok "start-lane: its glob under an earlier directory keeps it in its batch ($out)" "$(! grep -q 'start-lane' <<<"$out"; echo $?)"
printf 'o/r#1\tscripts/*.sh\t-\no/r#2\tscripts\t-\no/r#3\tscripts/c.sh\to/r#1\n' > "$tmp/tickets"
run; ok "start-lane: its directory holding an earlier glob keeps it in its batch ($out)" "$(! grep -q 'start-lane' <<<"$out"; echo $?)"
printf 'o/r#1\tdocs\t-\no/r#2\tscripts/*.sh\t-\no/r#3\tscripts/c.sh\to/r#1\n' > "$tmp/tickets"
run; ok "start-lane: a glob outside the earlier directory still moves ($out)" "$(grep -q 'start-lane o/r#2' <<<"$out"; echo $?)"
printf 'o/r#1\tscripts/a.sh\t-\no/r#2\t-\t-\no/r#3\tscripts/c.sh\to/r#1\n' > "$tmp/tickets"
run; ok "start-lane: unknown files keep it in its batch ($out)" "$(! grep -q 'start-lane' <<<"$out"; echo $?)"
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

# --- the moves on committed work and busy lanes (optivem/claude-skills#925) ---
# st <lane> <ref> <status> [<sha>] [<batch>]: a state row; act <line>...: the activity file (`|` for a tab; none: removed)
st() { printf '%s\t%s\tt\tsonnet\t%s\t%s\t-\t-\t-\t%s\t%s\n' "$1" "$2" "${size:-medium}" "$3" "${4:-}" "${5:-}"; }
act() { rm -f "$tmp/state.activity"; [ $# -eq 0 ] || printf '%s\n' "$@" | tr '|' '\t' > "$tmp/state.activity"; }
files() { printf '%s\n' "$@" | tr '|' '\t' > "$tmp/tickets"; }
yes() { ok "$1 ($out)" "$(grep -qE -- "$2" <<<"$out"; echo $?)"; }
no() { ok "$1 ($rc $out)" "$([ "$rc" -eq 0 ] && ! grep -qE -- "$2" <<<"$out"; echo $?)"; }

# review-now: committed while its lane works on; a started review, a `reviewing` row and a repo without a gate: not.
{ st a o/r#1 committed abc; st '' o/r#2 running; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-'
act; run; yes "review-now: committed, its lane still busy" '^speedup review-now o/r#1: committed while lane a is still on o/r#2 '
act 'review|o/r#1|started'; run; no "review-now: not when its review started" 'review-now'
act 'review|o/r|none'; run; no "review-now: not in a repo with no review gate" 'review-now'
{ st a o/r#1 reviewing abc; st '' o/r#2 running; } > "$tmp/state"
act; run; no "review-now: not for a reviewing ticket" 'review-now'

# early-sweep: commits no full test run covers yet.
{ st a o/r#1 committed abc; st '' o/r#2 committed def; st '' o/r#3 running; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-' 'o/r#3|c.sh|-'
act 'review|o/r#1|started' 'review|o/r#2|started'; run
yes "early-sweep: both commits, on a clean copy" '^speedup early-sweep o/r#1,o/r#2: .*clean copy of HEAD'
act 'review|o/r#1|started' 'review|o/r#2|started' 'swept|o/r#1|abc' 'swept|o/r#2|old'; run
yes "early-sweep: only the commit made after the last sweep" '^speedup early-sweep o/r#2: '
act 'review|o/r#1|started' 'review|o/r#2|started' 'swept|o/r#1|abc' 'swept|o/r#2|def'; run
no "early-sweep: not when a sweep covers them all" 'early-sweep'

# push-now: every commit reviewed, others still open; one unreviewed commit holds the push.
act 'review|o/r#1|passed' 'review|o/r#2|passed'; run
yes "push-now: reviewed commits waiting for another ticket" '^speedup push-now o/r: o/r#1,o/r#2 passed review .*test them on a clean copy'
no "push-now covers the sweep" 'early-sweep'
act 'review|o/r#1|passed' 'review|o/r#2|started'; run; yes "push-now: an unreviewed commit stays behind" '^speedup push-now o/r: o/r#1 passed review .*pick only their commits'
act 'review|o/r#1|passed' 'review|o/r#2|fixes'; run; yes "push-now: open review fixes stay behind" '^speedup push-now o/r: o/r#1 passed review '
act 'review|o/r#1|started' 'review|o/r#2|started'; run; no "push-now: nothing reviewed" 'push-now'
# A ticket in review or with fixes being made is never pushed, also in a repo with no review gate (a large change is
# reviewed there too; optivem/claude-skills#1038).
for v in started fixes fixing; do
  act 'review|o/r|none' "review|o/r#1|$v" "review|o/r#2|$v"; run; no "push-now: no review gate, review $v" 'push-now'
done
{ st a o/r#1 reviewing abc; st '' o/r#2 reviewing def; st '' o/r#3 running; } > "$tmp/state"
act 'review|o/r|none'; run; no "push-now: no review gate, a reviewing row is not pushed" 'push-now'
act 'review|o/r#1|passed' 'review|o/r#2|fixing'; run; yes "push-now: a passed reviewing row goes, the one being fixed stays" '^speedup push-now o/r: o/r#1 passed review '
{ st a o/r#1 committed abc; st '' o/r#2 committed def; st '' o/r#3 running; } > "$tmp/state"
act 'review|o/r#1|passed' 'review|o/r#2|passed' 'room|no'; run
yes "no room: the push is held, and said" '^held push-now o/r: .*no room for more jobs'
no "no room: it is not printed as a move" '^speedup push-now'

# prepare-release: only running tickets left; not with a queued one, nor once started.
act 'review|o/r#1|started' 'review|o/r#2|started'; run; yes "prepare-release: only a running ticket left" '^speedup prepare-release o/r: '
act 'review|o/r#1|started' 'review|o/r#2|started' 'release|o/r'; run; no "prepare-release: not twice" 'prepare-release'
{ st a o/r#1 committed abc; st '' o/r#2 running; st '' o/r#3 queued; } > "$tmp/state"
act 'review|o/r#1|started'; run; no "prepare-release: not with a queued ticket" 'prepare-release'

# close-out: a pushed repo while another repo is worked on; not with an unpushed commit, nor twice.
{ st a o/r#1 done abc; st b o/s#1 running; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/s#1|b.sh|-'
act; run; yes "close-out: the pushed repo" '^speedup close-out o/r: '; no "close-out: not the repo still worked on" 'close-out o/s'
act 'closeout|o/r'; run; no "close-out: not twice" 'close-out'
{ st a o/r#1 done abc; st '' o/r#2 committed def; st b o/s#1 running; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/r#2|a.sh|-' 'o/s#1|b.sh|-'
act; run; no "close-out: not with an unpushed commit" 'close-out'
{ st a o/r#1 done abc; } > "$tmp/state"; act; run
yes "close-out: also when nothing is open any more" '^speedup close-out o/r: '; no "close-out: then not none too" '^speedup none'

# hand-over: queued work in a busy lane, no shared open file, an idle worker (lane b is finished). Lane d, a big ticket
# of another repo, keeps split-long from offering the same split.
{ st a o/r#1 running; st '' o/r#2 queued; st b o/r#3 done abc; size=big st d o/s#9 running; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-' 'o/r#3|c.sh|-' 'o/s#9|d.sh|-'
act; run; yes "hand-over: to the idle worker, in its own clone" '^speedup hand-over o/r#2: .*behind o/r#1 .*idle worker, in its own clone$'
act 'idle|0'; run; no "hand-over: not without an idle worker" 'hand-over'
files 'o/r#1|a.sh|-' 'o/r#2|a.sh|-' 'o/r#3|c.sh|-' 'o/s#9|d.sh|-'
act; run; no "hand-over: no move when the parts overlap" 'speedup (hand-over|split-seam)'
plain=1; files 'o/r#1|a.sh e.sh f.sh|-' 'o/r#2|a.sh g.sh h.sh|-' 'o/r#3|c.sh|-' 'o/s#9|d.sh|-'
run; yes "hand-over: a shared file alone does not hold it, and is named" '^speedup hand-over o/r#2: .*in its own clone; shares a.sh with o/r#1$'; plain=
files 'o/r#1|a.sh|-' 'o/r#2|a.sh|-' 'o/r#3|c.sh|-' 'o/s#9|d.sh|-'
act 'open|o/r#1|z.sh'; run; yes "hand-over: the running ticket no longer has the shared file open" '^speedup hand-over o/r#2: '
files 'o/r#1|a.sh|-' 'o/r#2|-|-' 'o/r#3|c.sh|-' 'o/s#9|d.sh|-'
act; run; no "hand-over: not with unknown files" 'hand-over'
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|o/r#1' 'o/r#3|c.sh|-' 'o/s#9|d.sh|-'
act; run; no "hand-over: not when its blocker is not committed" 'hand-over'
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|o/r#3' 'o/r#3|c.sh|-' 'o/s#9|d.sh|-'
act; run; yes "hand-over: a committed blocker no longer holds it" '^speedup hand-over o/r#2: '
{ st a o/r#1 running; st '' o/r#2 queued; st '' o/r#4 queued; st b o/r#3 done abc; size=big st d o/s#9 running; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-' 'o/r#4|b.sh|-' 'o/r#3|c.sh|-' 'o/s#9|d.sh|-'
act; run; no "hand-over: not when a later ticket of the lane shares its file" 'hand-over'
# review fixes of a committed ticket in a busy lane
{ st a o/r#1 committed abc; st '' o/r#2 running; st b o/r#3 done abc; size=big st d o/s#9 running; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-' 'o/r#3|c.sh|-' 'o/s#9|d.sh|-'
act 'review|o/r#1|fixes'; run; yes "hand-over: review fixes" '^speedup hand-over o/r#1: its review fixes wait '
files 'o/r#1|b.sh|-' 'o/r#2|b.sh|-' 'o/r#3|c.sh|-' 'o/s#9|d.sh|-'
run; no "hand-over: not review fixes in a file the running ticket has open" 'hand-over'

# Own clones (optivem/claude-skills#959): only the same named part of a file holds a ticket; a shared file never does alone.
{ st a o/r#1 running; st '' o/r#2 queued; } > "$tmp/state"; act
files 'o/r#1|x.sh::parse a.sh|-' 'o/r#2|x.sh::print|-'
run; yes "own clone: another part of the file is free" '^speedup split-long o/r#1,o/r#2: .*2 groups .*each in its own clone'
plain=1; files 'o/r#1|x.sh a.sh b.sh|-' 'o/r#2|x.sh c.sh d.sh|-'
run; yes "own clone: tickets that only share a file are split" '^split-result: split lane a into 2 groups; saves ~30m '
files 'o/r#1|scripts a.sh b.sh|-' 'o/r#2|scripts/*.sh c.sh d.sh|-'
run; yes "own clone: a shared directory or glob does not hold either" '^split-result: split lane a into 2 groups'
files 'o/r#1|x.sh a.sh b.sh|-' 'o/r#2|x.sh::print c.sh d.sh|-'
run; yes "own clone: a part one of them does not name is free" '^split-result: split lane a'
files 'o/r#1|x.sh::parse|-' 'o/r#2|x.sh::parse|-'
run; no "own clone: not with the same part" 'speedup (split|hand-over)'
files 'o/r#1|x.sh::parse|-' 'o/r#2|y.sh::parse|-'
run; yes "own clone: the same part name in another file is free" '^split-result: split lane a'
files 'o/r#1|x.sh|-' 'o/r#2|x.sh|o/r#1'
run; no "own clone: a blocked-by link still holds" 'speedup split'
files 'o/r#1|x.sh|-' 'o/r#2|-|-'
run; no "own clone: unknown files still hold" 'speedup split'
{ st a o/r#1 running '' 1; st b o/r#2 queued '' 2; } > "$tmp/state"
files 'o/r#1|x.sh a.sh b.sh|-' 'o/r#2|x.sh c.sh d.sh|-'
run; yes "own clone: a later lane on the same file starts now, the file named" '^speedup start-lane o/r#2: .*in its own clone; shares x.sh with o/r#1, saves ~30m$'
{ st a o/r#1 running; st '' o/r#2 queued; st b o/r#3 running; st '' o/r#4 queued; } > "$tmp/state"
files 'o/r#1|x.sh a.sh b.sh|-' 'o/r#2|x.sh c.sh d.sh|-' 'o/r#3|x.sh e.sh f.sh|-' 'o/r#4|x.sh g.sh h.sh|-'
run; yes "own clone: four tickets on one file, two new workers" '^split-result: split o/r#2 to a new worker, o/r#4 to a new worker; saves ~30m '
cap=2; run; no "own clone: the worker cap still holds" 'speedup (split|hand-over|start-lane)'
yes "own clone: and the result says so" '^split-result: nothing split: the computer is full'
cap=8

# optivem/claude-skills#983: at least half of the later ticket's code files shared, no parts named: held, as `brief.sh groups`.
{ st a o/r#1 running; st '' o/r#2 queued; } > "$tmp/state"; act
files 'o/r#1|x.sh y.sh|-' 'o/r#2|x.sh z.sh|-'
run; no "most shared: half of the code files holds the ticket" 'speedup (split|hand-over|split-seam)'
files 'o/r#1|x.sh::parse y.sh::a|-' 'o/r#2|x.sh::print y.sh::b|-'
run; yes "most shared: different named parts are free" '^split-result: split lane a'
files 'o/r#1|a.sh README.md docs/x.md|-' 'o/r#2|b.sh README.md docs/x.md|-'
run; yes "most shared: docs don't count" '^split-result: split lane a'
act 'made|o/r#1|lib.sh' 'open|o/r#1|x.sh::p y.sh'
files 'o/r#1|x.sh::p y.sh|-' 'o/r#2|x.sh::p y.sh|-'
run; no "most shared: a new file does not free the ticket" 'split-seam'
{ st a o/r#1 running; st '' o/r#2 queued; } > "$tmp/state"; act
printf 'o/r#1\tx.sh y.sh\t-\tu1\no/r#2\tx.sh y.sh\t-\tu2\n' > "$tmp/tickets"
run; no "most shared: not split into build units either" 'split-units'
plain=

# split-seam: the running ticket made the shared part in a file of its own.
{ st a o/r#1 running; st '' o/r#2 queued; } > "$tmp/state"
files 'o/r#1|x.sh|-' 'o/r#2|x.sh|-'
act 'made|o/r#1|lib.sh' 'open|o/r#1|x.sh'; run; yes "split-seam: a separate file is there" '^speedup split-seam o/r#2: .*behind o/r#1, .*made lib.sh from o/r#1: fix a short contract'
act 'made|o/r#1|lib.sh' 'open|o/r#1|x.sh lib.sh'; run; no "split-seam: not while that file is still open" 'split-seam'
act 'made|o/r#1|x.sh' 'open|o/r#1|x.sh'; run; no "split-seam: a shared file is no separate file" 'split-seam'
act; run; no "split-seam: not with nothing made" 'split-seam'

{ st a o/r#1 running; st '' o/r#2 queued; st '' o/r#3 queued; size=big st d o/s#9 running; } > "$tmp/state"
files 'o/r#1|x.sh|-' 'o/r#2|x.sh|-' 'o/r#3|x.sh|-' 'o/s#9|d.sh|-'
act 'made|o/r#1|lib.sh' 'open|o/r#1|x.sh'; run; no "split-seam: not when a later ticket of the lane shares its file" 'split-seam'
files 'o/r#1|x.sh|-' 'o/r#2|x.sh|-' 'o/r#3|z.sh|-' 'o/s#9|d.sh|-'
run; yes "split-seam: a later ticket on other files does not hold it" '^speedup split-seam o/r#2: '

# `after <refs>`: an order set by a Decision holds every move like a blocked-by link, until that ticket is committed.
{ st a o/r#1 running; st '' o/r#2 queued; st b o/r#3 done abc; size=big st d o/s#9 running; } > "$tmp/state"; act
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-|after o/r#1' 'o/r#3|c.sh|-' 'o/s#9|d.sh|-'; run; no "after: no hand-over" 'hand-over'
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-|after o/r#3' 'o/r#3|c.sh|-' 'o/s#9|d.sh|-'; run; yes "after: a committed ticket no longer holds it" '^speedup hand-over o/r#2: '
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-|u|after o/r#1' 'o/r#3|c.sh|-' 'o/s#9|d.sh|-'; run; no "after: also behind the build unit column" 'hand-over'
{ st a o/r#1 running; st '' o/r#2 queued; } > "$tmp/state"
files 'o/r#1|x.sh::parse|-' 'o/r#2|x.sh::print|-|after o/r#1'; run; no "after: also with another part" 'speedup .*o/r#2'
files 'o/r#1|x.sh|-' 'o/r#2|x.sh|-|after o/r#1'; act 'made|o/r#1|lib.sh' 'open|o/r#1|x.sh'; run; no "after: no split-seam" 'speedup .*o/r#2'
act
{ st a o/r#1 running '' 1; st b o/r#2 queued '' 2; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-'; run; yes "after: without it, start-lane" 'start-lane o/r#2'
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-|after o/r#1'; run; no "after: no start-lane" 'start-lane'
{ st a o/r#1 queued; st '' o/r#2 queued; } > "$tmp/state"
files 'o/r#1|a.sh|-|u' 'o/r#2|b.sh|-|v'; run; yes "after: without it, split-units" 'split-units o/r#1,o/r#2'
files 'o/r#1|a.sh|-|u' 'o/r#2|b.sh|-|v|after o/r#1'; run; no "after: no split-units" 'speedup split'
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-'; run; yes "after: without it, split-long" 'split-long o/r#1,o/r#2'
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-|after o/r#1'; run; no "after: no split-long" 'speedup split'
{ st a o/r#1 queued; st '' o/r#2 queued; size=small st b o/r#3 running; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-|after o/r#3' 'o/r#3|c.sh|-'; run; no "after: no split-long that starts a ticket waiting on another lane" 'speedup split'
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-|after o/r#99' 'o/r#3|c.sh|-'; run
ok "after: an unknown ref fails ($rc $out)" "$([ "$rc" -eq 1 ] && grep -q 'o/r#2 is after o/r#99, which is not in the state file' <<<"$out"; echo $?)"
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-|after' 'o/r#3|c.sh|-'; run
ok "after: with no ref it fails ($rc $out)" "$([ "$rc" -eq 1 ] && grep -q 'o/r#2: .*needs refs' <<<"$out"; echo $?)"

# review fixing: a fix being worked is never moved, and holds its files.
{ st a o/r#1 committed abc; st '' o/r#2 running; st '' o/r#4 queued; st b o/r#3 done abc; size=big st d o/s#9 running; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-' 'o/r#4|a.sh|-' 'o/r#3|c.sh|-' 'o/s#9|d.sh|-'
act 'review|o/r#1|passed'; run; yes "fixing: without it, the queued ticket on its file moves" '^speedup hand-over o/r#4: '
act 'review|o/r#1|fixing'; run; no "fixing: no move for it, nor for a queued ticket on its file" 'speedup .*o/r#(1|4)'
files 'o/r#1|x.sh::parse|-' 'o/r#2|b.sh|-' 'o/r#4|x.sh::print|-' 'o/r#3|c.sh|-' 'o/s#9|d.sh|-'
run; yes "fixing: another part of its file is free" '^speedup hand-over o/r#4: .*; shares x.sh with o/r#1$'
files 'o/r#2|b.sh|-' 'o/r#4|a.sh|-' 'o/r#3|c.sh|-' 'o/s#9|d.sh|-'; run
ok "fixing: a ticket with no line in --tickets fails ($rc $out)" "$([ "$rc" -eq 1 ] && grep -q 'o/r#1 .*no line in the tickets file' <<<"$out"; echo $?)"
{ st a o/r#1 committed abc; st b o/r#2 running; st '' o/r#4 queued; size=big st d o/s#9 running; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-' 'o/r#4|e.sh|-' 'o/s#9|d.sh|-'
act 'review|o/r#1|fixing'; run; no "fixing: its worker is not idle" 'hand-over'
{ st c o/r#1 committed abc 1; st a o/r#2 running '' 1; st b o/r#4 queued '' 2; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-' 'o/r#4|a.sh|-'
act 'review|o/r#1|passed'; run; yes "fixing: without it, start-lane" 'start-lane o/r#4'
act 'review|o/r#1|fixing'; run; no "fixing: no start-lane on its file" 'start-lane'
{ st c o/r#1 committed abc; st a o/r#2 queued; st '' o/r#4 queued; } > "$tmp/state"
act 'review|o/r#1|passed'; run; yes "fixing: without it, split-long" 'split-long o/r#2,o/r#4'
act 'review|o/r#1|fixing'; run; no "fixing: no split-long on its file" 'speedup split'
files 'o/r#1|a.sh|-|u' 'o/r#2|b.sh|-|u' 'o/r#4|a.sh|-|v'; run; no "fixing: no split-units on its file" 'speedup split'

# a files field of only spaces is unknown files, like `-`.
{ st a o/r#1 running; st '' o/r#2 queued; st b o/r#3 done abc; size=big st d o/s#9 running; } > "$tmp/state"; act
files 'o/r#1|a.sh|-' 'o/r#2|  |-' 'o/r#3|c.sh|-' 'o/s#9|d.sh|-'; run; no "blank files: no move" 'hand-over'

# the activity file is checked, and a successful check stores the state it saw.
act 'reveiw|o/r#1|started'; run; ok "an unknown activity kind fails ($rc $out)" "$([ "$rc" -eq 1 ] && grep -q 'line 1: unknown kind reveiw' <<<"$out"; echo $?)"
act 'review|o/r#9|started'; run; ok "an activity ref not in the state fails ($rc $out)" "$([ "$rc" -eq 1 ] && grep -q 'o/r#9 is not in the state file' <<<"$out"; echo $?)"
act; rm -f "$tmp/state.speedup"
{ st a o/r#1 running; st '' o/r#2 queued; } > "$tmp/state"
run; ok "the checked state is stored: ref, status, sha, lane" "$([ "$(cat "$tmp/state.speedup")" = "$(printf 'o/r#1\trunning\t\ta\no/r#2\tqueued\t\ta')" ]; echo $?)"
{ st a o/r#1 committed abc; st '' o/r#7 queued; } > "$tmp/state"
run; ok "a failed check stores nothing ($rc)" "$([ "$rc" -eq 1 ] && grep -q '^o/r#1.running' "$tmp/state.speedup"; echo $?)"

# --- split-queued and the worker cap (optivem/claude-skills#944) ---
# Four equal lanes of three small tickets, every ticket on a file of its own: none is 2x another, all four split.
four() { local l i; for l in 1 2 3 4; do size=small st "l$l" "o/r#${l}1" running; for i in 2 3; do size=small st '' "o/r#$l$i" queued; done; done; }
four > "$tmp/state"; act
for l in 1 2 3 4; do for i in 1 2 3; do printf 'o/r#%s%s\tf%s%s.sh\t-\n' "$l" "$i" "$l" "$i"; done; done > "$tmp/tickets"
cap=8; run
yes "four equal lanes: two new workers take one queued ticket of each" '^speedup split-queued o/r#12,o/r#32: queued in lane l1, l3 but sharing no part of a file and no blocked-by link with the tickets ahead, start a new worker .*in its own clone$'
ok "four equal lanes: no more workers than needed ($out)" "$([ "$(grep -c '^speedup split-queued' <<<"$out")" -eq 2 ]; echo $?)"
yes "the result: what was split and the saving" '^split-result: split o/r#12,o/r#32 to a new worker, o/r#22,o/r#42 to a new worker; saves ~10m \(~30m -> ~20m\); '
yes "the cap is printed" '^workers 8: '
cap=20; run; yes "room for all: down to the running tickets, which are the critical path" '^split-result: .*; saves ~20m \(~30m -> ~10m\); the critical path limits the gain: o/r#11$'
cap=4; run; no "no room under the cap: no split" 'speedup split'
yes "no room: the result says the computer is full" '^split-result: nothing split: the computer is full, no room for another worker \(workers 4: '
cap=5; run; no "1 more worker does not shorten 4 equal lanes: no split" 'speedup split'
yes "1 more worker is too few: the result says so" '^split-result: nothing split: the room for 1 more would not save 5 minutes \(workers 5: .*, the critical path is o/r#11 -> o/r#12 -> o/r#13$'
cap=8; act 'room|no'; run; yes "room no: no split, and why" '^split-result: nothing split: the computer is full, .*room no in the activity file'
act; run --estimates 2,30,90; no "a saving under 5 minutes: no split" 'speedup split'
yes "a saving under 5 minutes: the result names the critical path" '^split-result: nothing split: the critical path cannot get at least 5 minutes shorter: o/r#11 -> o/r#12 -> o/r#13 \(~6m\)$'
sed 's/^o\/r#\(.\).\tf[^\t]*/&/; s/\tf\(.\).\.sh/\tf\1.sh/' "$tmp/tickets" > "$tmp/t2"; mv "$tmp/t2" "$tmp/tickets"
run; no "each lane on one file: no split" 'speedup split'
yes "each lane on one file: the result says so" '^split-result: nothing split: every queued ticket is held by '

# Two lanes near each other: a chain of tickets sharing files moves whole; the fewest workers are used.
{ st a o/r#1 running; st '' o/r#2 queued; st '' o/r#3 queued; st b o/r#4 running; st '' o/r#5 queued; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-' 'o/r#3|b.sh|-' 'o/r#4|c.sh|-' 'o/r#5|c.sh|-'
run; yes "tickets sharing a file go together, in order" '^speedup split-queued o/r#2,o/r#3: '
yes "one new worker, another lane is now the longest" '^split-result: split o/r#2,o/r#3 to a new worker; saves ~30m \(~1h 30m -> ~1h 0m\); the critical path limits the gain: o/r#4 -> o/r#5$'
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|o/r#1' 'o/r#3|b.sh|-' 'o/r#4|c.sh|-' 'o/r#5|c.sh|-'
run; no "a blocked-by link to the ticket ahead: no split" 'speedup split'
files 'o/r#1|a.sh|-' 'o/r#2|c.sh|-' 'o/r#3|c.sh|-' 'o/r#4|c.sh|-' 'o/r#5|c.sh|-'
run; no "a file of another lane: no split" 'speedup split'
files 'o/r#1|a.sh|-' 'o/r#2|-|-' 'o/r#3|b.sh|-' 'o/r#4|c.sh|-' 'o/r#5|c.sh|-'
run; no "unknown files: no split" 'speedup split'
# #3 shares a file with the running ticket and with the moved one: it stays and waits for the moved one.
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-' 'o/r#3|a.sh b.sh|-' 'o/r#4|c.sh|-' 'o/r#5|c.sh|-'
run; yes "a ticket sharing files with both stays, and waits" '^speedup split-queued o/r#2: .*; o/r#3 then waits for o/r#2$'

# The cap comes from worker-cap.sh: running lanes plus the measured room, none running with --start; unreadable: 2.
mkdir -p "$tmp/bin" "$tmp/proc"
export OPTIVEM_LOAD_DIR="$tmp/load"
printf '#!/usr/bin/env bash\necho Linux\n' > "$tmp/bin/uname"; printf '#!/usr/bin/env bash\ncp "%s/stat2" "%s/stat"\n' "$tmp/proc" "$tmp/proc" > "$tmp/bin/sleep"; chmod +x "$tmp/bin/"*
probe() { printf 'cpu 0 0 0 0\ncpu0 1\ncpu1 1\ncpu2 1\ncpu3 1\n' > "$tmp/proc/stat"; printf 'cpu 50 0 0 50\ncpu0 1\ncpu1 1\ncpu2 1\ncpu3 1\n' > "$tmp/proc/stat2"
  out="$(PATH="$tmp/bin:$PATH" WORKER_CAP_PROC="$tmp/proc" bash "$scripts/speedup.sh" "$tmp/state" --tickets "$tmp/tickets" "$@" 2>&1)"; rc=$?; }
echo 'MemAvailable: 33554432 kB' > "$tmp/proc/meminfo"
probe; yes "the cap: 2 lanes at work plus room for 2" '^workers 3: 2 running and room for 1 more '
probe --start; yes "the cap with --start: nobody works yet" '^workers 1: 0 running and room for 1 more '
rm "$tmp/proc/meminfo"; probe; yes "an unreadable load is said, and 2 is used" "^workers 2: the computer's load cannot be read"
run --workers 0; ok "a bad --workers: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"

# A later batch: its new workers start now, so nothing unfinished anywhere may hold their tickets, and they count
# against the one cap (the review of e30d50a).
{ st a o/r#1 running '' 1; st b o/r#2 queued '' 2; st '' o/r#3 queued; } > "$tmp/state"; act; cap=8
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|o/r#1' 'o/r#3|c.sh|-'
run; yes "later batch: a ticket nothing holds moves" '^speedup split-queued o/r#3: '
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|o/r#1' 'o/r#3|c.sh|o/r#1'
run; no "later batch: not with a blocker running in an earlier batch" 'speedup split'
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|o/r#1' 'o/r#3|c.sh|-|after o/r#1'
run; no "later batch: not with an after ticket running in an earlier batch" 'speedup split'
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|o/r#1' 'o/r#3|a.sh|-'
run; no "later batch: not with a file of an earlier batch's running ticket" 'speedup split'
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-' 'o/r#3|a.sh|-'
run; no "later batch: no split-long either with such a file" 'speedup split'
files 'o/r#1|a.sh|-|u' 'o/r#2|b.sh|-|u' 'o/r#3|a.sh|-|v'
run; no "later batch: no split-units either with such a file" 'speedup split'
{ size=small st a o/r#1 running '' 1; size=small st '' o/r#2 queued; size=small st '' o/r#3 queued; size=small st b o/r#4 queued '' 2; size=small st '' o/r#5 queued; size=small st '' o/r#6 queued; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-' 'o/r#3|c.sh|-' 'o/r#4|d.sh|o/r#1' 'o/r#5|e.sh|-' 'o/r#6|f.sh|-'
cap=3; run; yes "one cap over all batches: the first batch uses the room" '^speedup split-long o/r#1,o/r#2,o/r#3: '
no "one cap over all batches: nothing left for the later batch" 'split-queued'
cap=5; run; yes "one cap over all batches: with room, the later batch too" '^speedup split-queued o/r#(5|6): '
{ st a o/r#1 running '' 1; st '' o/r#2 queued; st c o/r#7 running '' 2; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-' 'o/r#7|g.sh|-'
cap=2; run; no "a later-batch lane already at work counts as a worker" 'speedup split'
# A stuck blocker in the same lane is neither open nor finished: it holds its dependent.
{ st a o/r#1 running; st '' o/r#2 stuck; st '' o/r#3 queued; } > "$tmp/state"; cap=8
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-' 'o/r#3|c.sh|o/r#2'
run; no "a stuck blocker in the lane: no split-long" 'speedup split'
{ st a o/r#1 running; st '' o/r#2 stuck; st '' o/r#3 queued; st b o/r#4 running; size=small st '' o/r#5 queued; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-' 'o/r#3|c.sh|o/r#2' 'o/r#4|d.sh|-' 'o/r#5|d.sh|-'
run; no "a stuck blocker in the lane: no split-queued" 'speedup split'
{ st a o/r#1 running '' 1; st b o/r#2 stuck '' 2; st '' o/r#3 queued; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-' 'o/r#3|c.sh|o/r#2'
run; no "a stuck blocker in the lane: no start-lane" 'start-lane'
# A ticket others wait for may move: they wait for its commit wherever it is made.
{ st a o/r#1 running '' 1; st '' o/r#2 queued; st b o/r#3 queued '' 2; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-' 'o/r#3|c.sh|o/r#2'
cap=2; run; yes "a blocker of a later batch may move" '^speedup split-(queued|long) .*o/r#2'
# split-units held for too little room, with room for one: not a full computer.
{ row s o/r#10 small 1; row '' o/r#11 small ''; row '' o/r#12 small ''; row '' o/r#13 small ''; } > "$tmp/state"
files 'o/r#10|A.java|-|j' 'o/r#11|B.cs|o/r#10|d' 'o/r#12|c.ts|o/r#10|t' 'o/r#13|A.java|-|j'
cap=2; run; yes "split-units with too little room: the result names the room left" '^split-result: nothing split: the room for 1 more would not save 5 minutes'
cap=8

# later-push (optivem/claude-skills#961): a big lane nothing waits for ships after the small ones. lp <lane> <ref> <size> <push>
lp() { printf '%s\t%s\tt\tsonnet\t%s\t%s\t-\t-\t-\t%s\t\t\t%s\n' "$1" "$2" "$3" "${5:-queued}" "${6:-}" "$4"; }
{ lp a o/r#1 small ''; lp b o/r#2 small ''; lp '' o/r#3 small ''; lp c o/r#4 big ''; } > "$tmp/state"; act
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-' 'o/r#3|b.sh|-' 'o/r#4|c.sh|-'
run; yes "later-push: the big lane, the rest ships before it" '^speedup later-push o/r#4: lane c is big \(~1h 30m\) and no other lane waits for it, ship it in push 2; the rest of o/r then ships in ~20m$'
no "later-push: the small lanes stay in the first push" 'later-push o/r#(1|2|3)'
{ lp a o/r#1 small ''; lp b o/r#2 small ''; lp '' o/r#3 small ''; lp c o/r#4 big 2; } > "$tmp/state"
run; no "later-push: not again for a lane that is in a later push" 'later-push'
{ lp a o/r#1 small ''; lp b o/r#2 small ''; lp '' o/r#3 small ''; lp c o/r#4 big ''; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-' 'o/r#3|b.sh|o/r#4' 'o/r#4|c.sh|-'
run; no "later-push: not a lane another ticket waits for" 'later-push'
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-' 'o/r#3|b.sh|-|after o/r#4' 'o/r#4|c.sh|-'
run; no "later-push: nor one an order makes another wait for" 'later-push'
{ lp a o/r#1 small ''; lp c o/r#4 medium ''; } > "$tmp/state"; files 'o/r#1|a.sh|-' 'o/r#4|c.sh|-'
run; no "later-push: a medium lane is not big" 'later-push'
{ lp a o/r#1 big ''; lp c o/r#4 big ''; } > "$tmp/state"; run; no "later-push: not when every lane is big" 'later-push'
{ lp c o/r#4 big ''; } > "$tmp/state"; run; no "later-push: not the only lane" 'later-push'
{ lp a o/r#1 small ''; lp c o/s#4 big ''; } > "$tmp/state"; files 'o/r#1|a.sh|-' 'o/s#4|c.sh|-'
run; no "later-push: another repo pushes on its own" 'later-push'
{ lp a o/r#1 small ''; lp b o/r#2 big ''; lp c o/r#4 big ''; } > "$tmp/state"; files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-' 'o/r#4|c.sh|-'
run; ok "later-push: two big lanes both go later ($out)" "$([ "$(grep -c '^speedup later-push .* in push 2; ' <<<"$out")" -eq 2 ]; echo $?)"
{ lp a o/r#1 small ''; lp c o/r#4 medium ''; lp '' o/r#5 medium ''; lp '' o/r#6 medium ''; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/r#4|c.sh|-' 'o/r#5|d.sh|-' 'o/r#6|e.sh|-'
run; no "later-push: not while the lane can still be split" 'later-push'; yes "later-push: it is split instead" '^speedup split-long o/r#4,'
files 'o/r#1|a.sh|-' 'o/r#4|c.sh|-' 'o/r#5|c.sh|-' 'o/r#6|c.sh|-'
run; yes "later-push: a long lane of medium tickets is big too" '^speedup later-push o/r#4,o/r#5,o/r#6: '
# push-now looks at the next push only: a commit of a later push neither holds it nor goes with it.
{ lp a o/r#1 small '' committed abc; lp c o/r#4 medium 2 committed def; lp '' o/r#5 medium '' running; } > "$tmp/state"
files 'o/r#5|c.sh|-'; act 'review|o/r#1|passed' 'review|o/r#4|started'
run; yes "push-now: an unreviewed commit of a later push does not hold it" '^speedup push-now o/r: o/r#1 passed review '
{ lp a o/r#1 small '' running; lp c o/r#4 medium 2 committed def; lp '' o/r#5 medium '' running; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/r#5|c.sh|-'; act 'review|o/r#4|passed'
run; no "push-now: a later push never goes before the next one" 'push-now'
yes "early-sweep: also for a later push, its checks side by side within the cap" '^speedup early-sweep o/r#4: .*clean copy of HEAD, its independent checks side by side, at most 6 at once$'
cap=2; run; yes "early-sweep: one at a time when the workers fill the cap" 'side by side, at most 1 at once$'; cap=8

# push-now (optivem/claude-skills#1031): long-waiting work, a P0, and blocked-by links.
{ st a o/r#1 committed abc; size=small st '' o/r#2 running; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-'; act 'review|o/r#1|passed'
run; yes "push-now: the slowest group holds it longer than a test run" '^speedup push-now o/r: o/r#1 passed review and the slowest group would hold them ~10m, longer than a test run \(~5m\)'
run --test-run 10; no "push-now: not when it is held no longer than a test run" 'push-now'
{ st a o/r#1 committed abc; st '' o/r#2 committed def; } > "$tmp/state"
run; no "push-now: no push of its own while only a review is waited for" 'push-now'
{ st a o/r#1 committed abc; st '' o/r#2 committed def; size=small st '' o/r#3 running; } > "$tmp/state"
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-' 'o/r#3|c.sh|-'; act 'review|o/r#2|passed' 'priority|o/r#2|P0'
run --test-run 60; yes "push-now: a reviewed P0 at once, while another commit waits for review" '^speedup push-now o/r: o/r#2 passed review, o/r#2 is a P0 .*pick only their commits'
act 'review|o/r#1|passed' 'priority|o/r#2|P0'
run --test-run 60; no "push-now: not before the P0 is reviewed" 'push-now'
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|o/r#1' 'o/r#3|c.sh|-'; act 'review|o/r#1|passed' 'review|o/r#2|passed' 'priority|o/r#2|P0'
run --test-run 60; yes "push-now: a P0 takes the ticket it needs" '^speedup push-now o/r: o/r#1,o/r#2 passed review, o/r#2 is a P0 '
act 'review|o/r#2|passed' 'priority|o/r#2|P0'; run; no "push-now: a P0 waits for the review of what it needs" 'push-now'
files 'o/r#1|a.sh|-' 'o/r#2|b.sh|-' 'o/r#3|c.sh|-'; act 'review|o/r#1|passed' 'review|o/r#2|passed' 'priority|o/r#2|P0'
run --test-run 60; yes "push-now: a P0 goes without the unlinked reviewed work" '^speedup push-now o/r: o/r#2 passed review'
files 'o/r#1|a.sh|o/r#3' 'o/r#2|b.sh|-' 'o/r#3|c.sh|-'; act 'review|o/r#1|passed' 'review|o/r#2|passed'
run; yes "push-now: a ticket whose blocker is not ready stays behind" '^speedup push-now o/r: o/r#2 passed review '
act 'priority|o/r#2|high'; run; ok "priority: only P0 to P3 ($rc $out)" "$([ "$rc" -eq 1 ] && grep -q 'priority is P0' <<<"$out"; echo $?)"
# a P0 lane never goes to a later push
{ lp a o/r#1 small ''; lp c o/r#4 big ''; } > "$tmp/state"; files 'o/r#1|a.sh|-' 'o/r#4|c.sh|-'; act 'priority|o/r#4|P0'
run; no "later-push: not a P0 lane" 'later-push'
act

printf 'speedup.test.sh: %d passed, %d failed\n' "$pass" "$fail"; [ "$fail" -eq 0 ]
