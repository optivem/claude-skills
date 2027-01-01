#!/usr/bin/env bash
# Tests for scripts/await-ready.sh (optivem/claude-skills#407) with gate.sh (OPTIVEM_GATE_SH) and sleep (OPTIVEM_SLEEP)
# stubbed: the three stops of a looping implement (no progress, budget, idle timeout), a ready ticket arriving while
# it waits, and a gate error never read as "no work". No network. Run: bash scripts/tests/await-ready.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export STUB_DIR="$tmp"
export OPTIVEM_GATE_SH="$tmp/gate.sh" OPTIVEM_SLEEP="$tmp/sleep.sh"
# The gate stub answers "no work" until call number STUB_WORK_AT (0: never), then "work"; STUB_GATE_RC forces an exit.
cat > "$OPTIVEM_GATE_SH" <<'SH'
#!/usr/bin/env bash
n=$(( $(cat "$STUB_DIR/calls" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$STUB_DIR/calls"
echo "$*" > "$STUB_DIR/gate.args"
[ -n "${STUB_GATE_RC:-}" ] && { echo "boom" >&2; exit "$STUB_GATE_RC"; }
# STUB_SKIP_ALL: every workable ticket of the queue is one the round skipped, so work only without --skip.
if [ -n "${STUB_SKIP_ALL:-}" ] && [[ "$*" == *" --skip "* ]]; then echo "no work: no workable ticket in the ready queue"; exit 1; fi
if [ "${STUB_WORK_AT:-0}" -gt 0 ] && [ "$n" -ge "$STUB_WORK_AT" ]; then echo "work: 1 workable tickets in the ready queue"; exit 0; fi
echo "no work: no workable ticket in the ready queue"; exit 1
SH
printf '#!/usr/bin/env bash\necho "$1" >> "$STUB_DIR/slept"\n' > "$OPTIVEM_SLEEP"
# The ready queue (optivem/claude-skills#616): gh optivem tickets (stubbed) lists STUB_QUEUE's refs (default o/r#1) as workable; prework.sh
# gives each ref in STUB_BLOCKED an open blocker and each in STUB_WAITING a `Not before:` release still waiting.
export OPTIVEM_GHO_SH="$tmp/gho.sh" OPTIVEM_PREWORK_SH="$tmp/prework.sh"
cat > "$OPTIVEM_GHO_SH" <<'SH'
#!/usr/bin/env bash
for r in ${STUB_QUEUE:-o/r#1}; do echo "{\"ref\":\"$r\",\"number\":${r##*#},\"workable\":true}"; done
SH
cat > "$OPTIVEM_PREWORK_SH" <<'SH'
#!/usr/bin/env bash
shift 2; echo "$*" > "$STUB_DIR/prework.args"
for r in "$@"; do
  b='[]'; v=none
  case " ${STUB_BLOCKED:-} " in *" $r "*) b='["o/r#99"]' ;; esac
  case " ${STUB_WAITING:-} " in *" $r "*) v=waiting ;; esac
  echo "{\"ref\":\"$r\",\"blockers\":$b,\"not_before\":{\"version\":null,\"repo\":null,\"verdict\":\"$v\"}}"
done
SH
chmod +x "$OPTIVEM_GATE_SH" "$OPTIVEM_SLEEP" "$OPTIVEM_GHO_SH" "$OPTIVEM_PREWORK_SH"

run() { rm -f "$tmp/calls" "$tmp/slept" "$tmp/gate.args" "$tmp/prework.args"; out="$(bash "$scripts/await-ready.sh" -C "$tmp" "$@" 2>"$tmp/err")"; rc=$?; }
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s (exit %s, out: %s, err: %s)\n' "$1" "$rc" "$out" "$(cat "$tmp/err")"; fi; }
calls() { cat "$tmp/calls" 2>/dev/null || echo 0; }

# Work at once: next round, no sleep.
STUB_WORK_AT=1 run
ok "ready ticket: exit 0, work line" "$([ "$rc" -eq 0 ] && [[ "$out" == work:* ]]; echo $?)"
ok "reads the implement queue of the clone" "$([ "$(cat "$tmp/gate.args")" = "implement -C $tmp" ]; echo $?)"
ok "no sleep when work is there" "$([ ! -f "$tmp/slept" ]; echo $?)"

# A ticket arrives while it waits: polls every interval until then.
STUB_WORK_AT=3 run --interval 7 --idle-seconds 1800
ok "picks up a ticket readied meanwhile" "$([ "$rc" -eq 0 ] && [ "$(calls)" -eq 3 ]; echo $?)"
ok "sleeps the interval between reads" "$([ "$(tr '\n' ' ' <"$tmp/slept")" = "7 7 " ]; echo $?)"

# Idle timeout.
STUB_WORK_AT=0 run --idle-seconds 0
ok "idle: stop idle, exit 1" "$([ "$rc" -eq 1 ] && [[ "$out" == "stop idle:"* ]]; echo $?)"
ok "idle: no sleep once the timeout is reached" "$([ ! -f "$tmp/slept" ] && [ "$(calls)" -eq 1 ]; echo $?)"
STUB_WORK_AT=0 run --idle-seconds 100 --interval 60
ok "idle: never sleeps past the timeout (100 s, 60 s interval: one sleep)" "$([ "$rc" -eq 1 ] && [ "$(calls)" -eq 2 ]; echo $?)"
ok "idle default is 30 minutes" "$(grep -q '^dir=. .* idle=1800 ' "$scripts/await-ready.sh"; echo $?)"

# Skipped tickets (optivem/claude-skills#601): a queue holding only tickets the round skipped waits, never spins.
STUB_WORK_AT=1 STUB_SKIP_ALL=1 run --skipped "o/r#1 o/r#2" --idle-seconds 0
ok "only skipped tickets: stop idle, exit 1" "$([ "$rc" -eq 1 ] && [[ "$out" == "stop idle:"* ]]; echo $?)"
ok "the skipped refs go to gate.sh" "$([ "$(cat "$tmp/gate.args")" = "implement -C $tmp --skip o/r#1 o/r#2" ]; echo $?)"
STUB_WORK_AT=1 STUB_SKIP_ALL=1 run
ok "no skipped refs: the queue counts as before" "$([ "$rc" -eq 0 ] && [[ "$out" == work:* ]]; echo $?)"

# Blocked or release-waiting tickets (optivem/claude-skills#616): never work; a queue of only them waits, then stops idle.
STUB_WORK_AT=1 STUB_SKIP_ALL=1 STUB_QUEUE="o/r#5 o/r#6" STUB_BLOCKED="o/r#5" STUB_WAITING="o/r#6" run --idle-seconds 100 --interval 60
ok "only blocked tickets: waits, then stop idle, exit 1" "$([ "$rc" -eq 1 ] && [[ "$out" == "stop idle:"* ]] && [ "$(calls)" -eq 2 ]; echo $?)"
ok "only blocked tickets: both checked through prework.sh" "$([ "$(cat "$tmp/prework.args")" = "o/r#5 o/r#6" ]; echo $?)"
ok "only blocked tickets: the held refs are skipped on the next read" "$([[ "$(cat "$tmp/gate.args")" == *"--skip"*"o/r#5"*"o/r#6"* ]]; echo $?)"
STUB_WORK_AT=1 STUB_QUEUE="o/r#5 o/r#7" STUB_BLOCKED="o/r#5" run
ok "one blocked, one free: work counts only the free one" "$([ "$rc" -eq 0 ] && [[ "$out" == "work: 1 workable tickets"*"held: o/r#5"* ]]; echo $?)"
STUB_WORK_AT=1 STUB_QUEUE="o/r#1 o/r#7" run --skipped "o/r#1"
ok "a ticket the round skipped is not checked again" "$([ "$rc" -eq 0 ] && [ "$(cat "$tmp/prework.args")" = "o/r#7" ]; echo $?)"

# No progress: a round that closed nothing while tickets were left stops before reading the queue.
STUB_WORK_AT=1 run --closed 0 --left 2
ok "no progress: stop no-progress, exit 1" "$([ "$rc" -eq 1 ] && [[ "$out" == "stop no-progress:"* ]]; echo $?)"
ok "no progress: the queue is not read" "$([ "$(calls)" -eq 0 ]; echo $?)"
STUB_WORK_AT=1 run --closed 0 --left 0
ok "nothing left over is not no-progress" "$([ "$rc" -eq 0 ]; echo $?)"
STUB_WORK_AT=1 run --closed 1 --left 3
ok "a round that closed one is progress" "$([ "$rc" -eq 0 ]; echo $?)"

# Budget: over the run's token budget (token-budget.sh implement, over 2x) stops.
STUB_WORK_AT=1 run --tokens 2800k --tickets 2
ok "budget used up: stop budget, exit 1" "$([ "$rc" -eq 1 ] && [[ "$out" == "stop budget:"* ]] && [ "$(calls)" -eq 0 ]; echo $?)"
STUB_WORK_AT=1 run --tokens 150k --tickets 2
ok "within budget: goes on" "$([ "$rc" -eq 0 ]; echo $?)"
# By ticket size, from the state file (optivem/claude-skills#1021): two big tickets allow what two medium ones don't.
printf 'a\to/r#1\tT\tsonnet\tbig\tdone\t-\t-\t-\t-\na\to/r#2\tT\tsonnet\tbig\tdone\t-\t-\t-\t-\n' > "$tmp/state.tsv"
STUB_WORK_AT=1 run --tokens 2800k --state "$tmp/state.tsv" --skipped "7"
ok "two big tickets: within budget, goes on" "$([ "$rc" -eq 0 ]; echo $?)"
STUB_WORK_AT=1 run --tokens 5300k --state "$tmp/state.tsv" --skipped o/r#2
ok "a skipped ticket leaves the budget: 5300k over 2x of one big, stop" "$([ "$rc" -eq 1 ] && [[ "$out" == "stop budget:"* ]]; echo $?)"
STUB_WORK_AT=1 run --tokens 11000k --state "$tmp/state.tsv"
ok "over 2x of two big tickets: stop budget" "$([ "$rc" -eq 1 ] && [[ "$out" == "stop budget:"* ]]; echo $?)"
STUB_WORK_AT=1 run --tokens 150k --tickets 2 --state "$tmp/state.tsv"; ok "--tickets with --state: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"
STUB_WORK_AT=1 run --closed 0 --left 1 --tokens 5000k --tickets 1
ok "no progress is checked before budget" "$([[ "$out" == "stop no-progress:"* ]]; echo $?)"

# Left-out tickets (optivem/claude-skills#1049): compared again at every read; a clear one is work.
export OPTIVEM_CLASH_SH="$tmp/clash.sh"
printf '#!/usr/bin/env bash\necho "$*" > "$STUB_DIR/clash.args"\n[ -z "${STUB_CLASH_RC:-}" ] || exit "$STUB_CLASH_RC"\nprintf "%%b" "${STUB_CLASH:-}"\n' > "$OPTIVEM_CLASH_SH"
STUB_WORK_AT=0 STUB_QUEUE="o/r#5 o/r#6" STUB_CLASH='held\to/r#9\to/h#8\ta.sh\nclear\to/r#5\nclash\to/r#6\to/r#9\ta.sh\n' run --left-out "o/r#5,o/r#6" --run o/h#7
ok "a left-out ticket that no longer clashes is work" "$([ "$rc" -eq 0 ] && [ "$out" = "work: no longer clashing with another run: o/r#5" ]; echo $?)"
ok "run-clash gets the clone, the run and the refs" "$([ "$(cat "$tmp/clash.args")" = "-C $tmp --run o/h#7 o/r#5 o/r#6" ]; echo $?)"
STUB_WORK_AT=0 STUB_QUEUE=o/r#6 STUB_CLASH='clash\to/r#6\to/r#9\ta.sh\n' run --left-out o/r#6 --idle-seconds 0
ok "still clashing: waits, then stops idle" "$([ "$rc" -eq 1 ] && [[ "$out" == "stop idle:"* ]]; echo $?)"
STUB_WORK_AT=0 STUB_QUEUE=o/r#6 STUB_CLASH_RC=1 run --left-out o/r#6
ok "a failed comparison: exit 3, never work or idle" "$([ "$rc" -eq 3 ] && [ -z "$out" ]; echo $?)"
rm -f "$tmp/clash.args"
STUB_WORK_AT=0 STUB_QUEUE=o/r#1 STUB_CLASH='clear\to/r#5\n' run --left-out o/r#5 --idle-seconds 0
ok "a left-out ticket no longer in Ready never counts" "$([ "$rc" -eq 1 ] && [[ "$out" == "stop idle:"* ]] && [ ! -f "$tmp/clash.args" ]; echo $?)"

# Left out by the repo's stricter rule: free once none of the tickets it was held back for is held.
STUB_WORK_AT=0 STUB_QUEUE=o/r#5 STUB_CLASH='clear\to/r#5\n' run --rule-left o/r#5=o/r#8,o/r#9
ok "a rule left-out whose held tickets are gone is work" "$([ "$rc" -eq 0 ] && [ "$out" = "work: no longer clashing with another run: o/r#5" ] && [ "$(cat "$tmp/clash.args")" = "-C $tmp o/r#5" ]; echo $?)"
STUB_WORK_AT=0 STUB_QUEUE=o/r#5 STUB_CLASH='held\to/r#9\to/h#8\ta.sh\nclear\to/r#5\n' run --rule-left o/r#5=o/r#8,o/r#9 --idle-seconds 0
ok "one of them still held: waits, though clear" "$([ "$rc" -eq 1 ] && [[ "$out" == "stop idle:"* ]]; echo $?)"
STUB_WORK_AT=0 STUB_QUEUE="o/r#5 o/r#6" STUB_CLASH='held\to/r#9\to/h#8\ta.sh\nclash\to/r#5\to/r#9\ta.sh\nclear\to/r#6\n' run --rule-left o/r#5=o/r#8 --left-out o/r#6
ok "one run-clash call for both kinds" "$([ "$rc" -eq 0 ] && [ "$out" = "work: no longer clashing with another run: o/r#6 o/r#5" ] && [ "$(cat "$tmp/clash.args")" = "-C $tmp o/r#6 o/r#5" ]; echo $?)"
rm -f "$tmp/clash.args"
STUB_WORK_AT=0 STUB_QUEUE=o/r#1 STUB_CLASH='' run --rule-left o/r#5=o/r#9 --idle-seconds 0
ok "a rule left-out no longer in Ready never counts" "$([ "$rc" -eq 1 ] && [ ! -f "$tmp/clash.args" ]; echo $?)"
STUB_WORK_AT=0 STUB_QUEUE=o/r#5 STUB_CLASH='clear\to/r#5\n' run --left-out o/r#5 --files o/r#5=a.sh,b.sh --files o/r#9=c.sh
ok "--files is passed on to run-clash" "$([ "$rc" -eq 0 ] && [ "$(cat "$tmp/clash.args")" = "-C $tmp --files o/r#5=a.sh,b.sh --files o/r#9=c.sh o/r#5" ]; echo $?)"
run --rule-left o/r#5
ok "--rule-left without held refs: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"

# Errors.
STUB_GATE_RC=3 run
ok "gate error: exit 3, never no work" "$([ "$rc" -eq 3 ] && [ -z "$out" ]; echo $?)"
run --closed 1
ok "--closed without --left: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"
run --tokens 5k
ok "--tokens without --tickets: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"
run --interval 0
ok "interval 0: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"
run --interval x
ok "bad number: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"

echo "await-ready: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
