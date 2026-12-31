#!/usr/bin/env bash
# Tests for scripts/new-ready.sh (optivem/claude-skills#945) with gh-optivem.sh (OPTIVEM_GHO_SH) and prework.sh
# (OPTIVEM_PREWORK_SH) stubbed: a ticket readied during the run is added, one skipped at the start is not, nothing new
# prints nothing, a run with refs keeps to them; what pre-work leaves out, a ticket that comes back, two repos, and a
# queue or ticket that can't be read. No network. Run: bash scripts/tests/new-ready.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0; out="" rc=0
export STUB="$tmp" OPTIVEM_GHO_SH="$tmp/gho.sh" OPTIVEM_PREWORK_SH="$tmp/prework.sh"
for r in a b; do git init -q "$tmp/$r" && git -C "$tmp/$r" remote add origin "https://github.com/o/$r.git"; done
# The ready queue of clone <x> is $STUB/ready-<x>; $STUB/down-<x>: the listing fails.
cat > "$tmp/gho.sh" <<'SH2'
#!/usr/bin/env bash
x="$(basename "$3")"; echo "$*" >> "$STUB/gho.calls"
[ ! -f "$STUB/down-$x" ] || { echo "HTTP 502" >&2; exit 1; }
cat "$STUB/ready-$x"
SH2
# A refined, unblocked ticket, with the fields of $STUB/pw-<N> (a JSON object) on top; $STUB/pwfail: no output, exit 5.
cat > "$tmp/prework.sh" <<'SH2'
#!/usr/bin/env bash
shift 2; echo "$*" >> "$STUB/prework.calls"
[ ! -f "$STUB/pwfail" ] || { echo "not attached" >&2; exit 5; }
for r in "$@"; do
  jq -c -n --arg r "$r" --argjson x "$(cat "$STUB/pw-${r##*#}" 2>/dev/null || echo '{}')" '{ref: $r, state: "open", done_when: true, open_questions: 0,
    decisions: false, blocker_kinds: [], blocked_kind: "none", not_before: {version: null, verdict: "none"}} + $x'
done
SH2
t() { jq -c -n --arg r "$1" --arg t "$2" --argjson x "${3:-{\}}" '{ref: $r, title: $t, workable: true, labels: [], assignees: []} + $x'; }
board() { jq -c -n --arg c "$1" --rawfile o "$2" --argjson rc "${3:-0}" '{clone: $c, step: "board", rc: $rc, out: $o}'; }
nr() { rm -f "$tmp/gho.calls" "$tmp/prework.calls"; out="$(bash "$scripts/new-ready.sh" "$@" 2>"$tmp/err")"; rc=$?; }
look() { nr look --seen "$tmp/seen" --state "$tmp/state"; }
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s (exit %s, out: %s, err: %s)\n' "$1" "$rc" "$out" "$(cat "$tmp/err")"; fi; }
is() { [ "$rc" -eq "$1" ] && [ "$out" = "$2" ]; echo $?; }
T=$'\t'

# The start: #1 is in the run, #2 was skipped by its pre-work and stays in Ready.
{ t o/a#1 One; t o/a#2 Two; } > "$tmp/ready-a"
{ echo '{"step":"start","lists":true}'; echo '{"clone":"x","step":"sync","rc":0,"out":"ok"}'; board "$tmp/a" "$tmp/ready-a"; echo '{"step":"end"}'; } > "$tmp/start.jsonl"
printf 'lane x\to/a#1\tOne\topus\tsmall\trunning\t1\t-\t-\t-\t1\n' > "$tmp/state"
nr start --seen "$tmp/seen" --from "$tmp/start.jsonl" "$tmp/a/."
ok "start remembers the queue, another spelling of the folder included" "$([ "$rc" -eq 0 ] && [ ! -s "$tmp/err" ]; echo $?)"

look
ok "nothing new, an earlier skipped ticket still in Ready: no output" "$(is 0 "")"
ok "nothing new: prework.sh is not run" "$([ ! -f "$tmp/prework.calls" ]; echo $?)"

{ t o/a#7 "New one"; t o/a#1 One; t o/a#2 Two; t o/a#8 "New two"; } > "$tmp/ready-a"
look
ok "tickets readied during the run are added, in queue order; the skipped one is not" "$(is 0 "add${T}o/a#7${T}New one"$'\n'"add${T}o/a#8${T}New two")"
ok "one prework.sh call for all of them, its lines kept" "$([ "$(cat "$tmp/prework.calls")" = "o/a#7 o/a#8" ] && [ "$(wc -l < "$tmp/seen.prework.jsonl")" -eq 2 ]; echo $?)"
look; ok "printed once" "$(is 0 "")"

# A skipped ticket that went back to refine and comes to Ready again is new.
{ t o/a#1 One; } > "$tmp/ready-a"; look
{ t o/a#1 One; t o/a#2 Two; } > "$tmp/ready-a"; look
ok "a ticket that left Ready and came back is added" "$(is 0 "add${T}o/a#2${T}Two")"

# What pre-work leaves out, with the reason.
{ t o/a#20 S '{"workable":false,"labels":["P1","stuck"]}'; t o/a#21 A '{"workable":false,"assignees":["ann"]}'; t o/a#22 Q; t o/a#23 B; t o/a#24 W
  t o/a#25 Out; t o/a#26 Chain; t o/a#27 Draft; t o/a#28 Screen
  t o/a#29 Mine '{"workable":false,"parent":true,"assignees":["me"],"own_free":true}'; } > "$tmp/ready-a"
echo '{"done_when":false}' > "$tmp/pw-22"
echo '{"blocked_kind":"needs-you","blocker_kinds":[{"ref":"o/a#90","kind":"needs-you"}]}' > "$tmp/pw-23"
echo '{"not_before":{"version":"2.0.0","verdict":"waiting"}}' > "$tmp/pw-24"
echo '{"blocked_kind":"queue-wait","blocker_kinds":[{"ref":"o/z#1","kind":"queue-wait"}]}' > "$tmp/pw-25"
echo '{"blocked_kind":"queue-wait","blocker_kinds":[{"ref":"o/a#1","kind":"queue-wait"}]}' > "$tmp/pw-26"
echo '{"design":"draft"}' > "$tmp/pw-27"
echo '{"mockup":"draft"}' > "$tmp/pw-28"
look
ok "left out with the reason, a chain inside the run is added" "$(is 0 "left${T}o/a#20${T}S${T}labelled stuck
left${T}o/a#21${T}A${T}assigned to ann
left${T}o/a#22${T}Q${T}not refined: no Done when
left${T}o/a#23${T}B${T}blocked by o/a#90 (needs-you)
left${T}o/a#24${T}W${T}waiting on release 2.0.0
left${T}o/a#25${T}Out${T}blocked by a ticket outside this run: o/z#1
add${T}o/a#26${T}Chain
left${T}o/a#27${T}Draft${T}not refined: its design note is a draft
left${T}o/a#28${T}Screen${T}not refined: it has no accepted mockup
left${T}o/a#29${T}Mine${T}a parent with open sub-issues")"

# The rest of prework.md's skip list (review of optivem/claude-skills#945): an unreadable wait and an archived repo are never
# added; a blocker the ticket's Decisions call stale does not hold it; an open other repo is a hint for the caller.
{ t o/a#50 U; t o/a#51 V; t o/a#52 Arch; t o/a#53 Stale; t o/a#54 Mixed; t o/a#55 Other; } > "$tmp/ready-a"
echo '{"not_before":{"version":null,"verdict":"unknown"}}' > "$tmp/pw-50"
echo '{"not_before":{"version":"3.1.0","verdict":"unknown"}}' > "$tmp/pw-51"
echo '{"other_repos":["o/old","o/z"],"archived_repos":["o/old"]}' > "$tmp/pw-52"
echo '{"blocked_kind":"needs-you","blocker_kinds":[{"ref":"o/a#90","kind":"needs-you"}],"stale_blockers":[{"blocker":"o/a#90","line":"no longer waits on #90"}]}' > "$tmp/pw-53"
echo '{"blocked_kind":"needs-you","blocker_kinds":[{"ref":"o/a#90","kind":"needs-you"},{"ref":"o/a#91","kind":"parked"}],"stale_blockers":[{"blocker":"o/a#90","line":"x"}]}' > "$tmp/pw-54"
echo '{"other_repos":["o/z"],"archived_repos":[]}' > "$tmp/pw-55"
look
ok "an unknown wait and an archived repo are left out with the reason; a stale blocker is no block" "$(is 0 "left${T}o/a#50${T}U${T}waits on a release that could not be read (its Not before line names no version)
left${T}o/a#51${T}V${T}waits on release 3.1.0, and whether it is out could not be read
left${T}o/a#52${T}Arch${T}its work is in an archived repo: o/old
add${T}o/a#53${T}Stale
left${T}o/a#54${T}Mixed${T}blocked by o/a#91 (parked)
add${T}o/a#55${T}Other")"

# The run's own tickets: queued is not new; one it marked stuck that comes back is named, not worked again.
printf 'l\to/a#30\tX\topus\tsmall\tqueued\n\to/a#31\tY\topus\tsmall\tstuck\n' >> "$tmp/state"
{ t o/a#30 X; t o/a#31 Y; } > "$tmp/ready-a"; look
ok "a ticket the run already has is not added" "$(is 0 "left${T}o/a#31${T}Y${T}this run already had it (stuck)")"

# A ticket or a queue that can't be read is said, and tried again at the next look.
{ t o/a#40 F; t o/a#41 G; } > "$tmp/ready-a"; echo '{"error":"HTTP 500"}' > "$tmp/pw-40"; look
ok "an unreadable ticket: failed, exit 1, the others hold" "$(is 1 "failed${T}o/a#40${T}F${T}HTTP 500"$'\n'"add${T}o/a#41${T}G")"
rm "$tmp/pw-40"; look; ok "it is tried again" "$(is 0 "add${T}o/a#40${T}F")"
t o/a#42 H >> "$tmp/ready-a"; touch "$tmp/pwfail"; look
ok "prework.sh failed as a whole: never an add" "$([ "$rc" -eq 1 ] && [[ "$out" == "failed${T}o/a#42${T}H${T}"*"exit 5: not attached"* ]]; echo $?)"
rm "$tmp/pwfail"

# Two repos, in the order given; a ticket the pre-work judged outside the start's lines (--also) stays out.
t o/a#1 One > "$tmp/ready-a"; t o/b#1 Bee > "$tmp/ready-b"
{ board "$tmp/a" "$tmp/ready-a"; board "$tmp/b" "$tmp/ready-b"; } > "$tmp/start.jsonl"
nr start --seen "$tmp/seen" --from "$tmp/start.jsonl" --also "o/b#5,o/a#5" "$tmp/b" "$tmp/a"
{ t o/a#1 One; t o/a#5 Five; t o/a#9 Nine; } > "$tmp/ready-a"; touch "$tmp/down-b"; look
ok "one queue down: said, the other repo's new ticket added" "$([ "$rc" -eq 1 ] && [[ "$out" == "failed${T}"*"/b${T}-${T}its ready queue could not be read (HTTP 502)"$'\n'"add${T}o/a#9${T}Nine" ]]; echo $?)"
rm "$tmp/down-b"; { t o/b#1 Bee; t o/b#5 Five; t o/b#6 Six; } > "$tmp/ready-b"; t o/a#10 Ten >> "$tmp/ready-a"; look
ok "repos in solve order; what was seen before the failure is still seen" "$(is 0 "add${T}o/b#6${T}Six"$'\n'"add${T}o/a#10${T}Ten")"

# A run started with refs or --label keeps to them.
nr start --seen "$tmp/seen" --fixed
look; ok "a run with refs: nothing, whatever is in Ready" "$(is 0 "")"
ok "a run with refs: the queue is not even read" "$([ ! -f "$tmp/gho.calls" ]; echo $?)"

# Errors.
board "$tmp/a" "$tmp/ready-a" 1 > "$tmp/start.jsonl"; rm -f "$tmp/seen"
nr start --seen "$tmp/seen" --from "$tmp/start.jsonl" "$tmp/a"
ok "start: a failed listing is an error, nothing remembered" "$([ "$rc" -eq 1 ] && [ ! -f "$tmp/seen" ]; echo $?)"
nr start --seen "$tmp/seen" --from "$tmp/start.jsonl" "$tmp/b"; ok "start: no board line of a clone" "$([ "$rc" -eq 1 ] && grep -q 'no board line' "$tmp/err"; echo $?)"
look; ok "look without a start: exit 1" "$([ "$rc" -eq 1 ]; echo $?)"
nr bogus; ok "unknown command: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"

# optivem/claude-skills#960: a ticket waiting for its reporter is named with that label, never added.
{ t o/a#1 One; t o/a#28 P '{"workable":false,"labels":["pending-verification"]}'; } > "$tmp/ready-a"
printf 'clone\t%s\nseen\t*\to/a#1\n' "$(cd "$tmp/a" && pwd)" > "$tmp/seen"; look
ok "a pending-verification ticket is left out with the reason" "$(is 0 "left${T}o/a#28${T}P${T}labelled pending-verification")"

printf 'new-ready.test.sh: %d passed, %d failed\n' "$pass" "$fail"; [ "$fail" -eq 0 ]
