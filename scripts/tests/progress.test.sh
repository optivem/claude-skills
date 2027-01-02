#!/usr/bin/env bash
# Tests for scripts/progress.sh (optivem/claude-skills#452, #428, #651): the Verdict line (done count, lane-aware time
# left: parallel lanes take the max, sequential batches add up, per-ticket starts, the committed status; pace or
# stalled), the Source line, Needs your attention, the Now block, the table (lane first, blank on follow-on rows,
# finished lanes collapsed above 15 tickets), the FYI line and no run in progress. No network.
# Run: bash scripts/tests/progress.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }
T=$'\t'
row() { local IFS="$T"; echo "$*"; }
# Drops the due line, which is there for every state file speedup.sh did not check (tested at the end).
nodue() { sed '/^speed-up check due: /d'; }

{ row "docs" o/r#1 "First" sonnet small done 1000 1600 5000 abc1234
  row "" o/r#2 "Second" sonnet medium running 1600 "" - ""
  row "" o/r#3 "Third" sonnet big queued "" "" - ""
  row "scripts" o/r#4 "Fourth" opus small queued "" "" - ""; } >"$tmp/s1"
# lane docs: #2 medium running 1m of 30m (28m 20s left) + #3 big 90m = 1h 58m; lane scripts: #4 small at the measured
# small mean (10m); one batch, so the longest lane, plus the default 15m tail = 2h 13m
out="$(bash "$scripts/progress.sh" "$tmp/s1" --now 1700 --source "this session (live)" --tracking o/h#9 --budget 40000)"
check "verdict: 1 of 4 (25%), pace-based time left, on pace" 'head -1 <<<"$out" | grep -qx "Progress · Verdict: running, 1 of 4 done (25%), ~2h 13m left, on pace"'
check "source line with the age of the newest update" 'grep -qx "Source: this session (live) · updated 1m ago" <<<"$out"'
check "nothing blocked: Needs your attention: nothing" 'grep -qx "Needs your attention: nothing" <<<"$out"'
check "Now block: the running ticket with lane, model, elapsed and estimate" 'grep -qx -- "- o/r#2 Second (lane: docs, sonnet), running 1m of ~30m" <<<"$out"'
check "table header: Estimate beside Elapsed, no Clone column with one clone" 'grep -qx "| Lane | Ticket | Title | Status | Estimate | Elapsed | Tokens | Commit |" <<<"$out"'
check "lane written on first row only" 'grep -q "^| docs | o/r#1 " <<<"$out" && grep -q "^|  | o/r#2 " <<<"$out" && grep -q "^| scripts | o/r#4 " <<<"$out"'
check "finished row: elapsed 10m, tokens in k, sha" 'grep -qx "| docs | o/r#1 | First | done | ~10m | 10m | 5k | abc1234 |" <<<"$out"'
check "running row: elapsed to now, no tokens yet" 'grep -qx "|  | o/r#2 | Second | running | ~30m | 1m |  |  |" <<<"$out"'
check "FYI: tokens, per ticket, budget and tracking ref" 'grep -qx "FYI: 5k tokens so far, ~5k per ticket (budget ~40k). Tracking: o/h#9" <<<"$out"'
out="$(bash "$scripts/progress.sh" "$tmp/s1" --now 1700 --summary | nodue)"
check "--summary: only the Verdict line (optivem/claude-skills#544)" '[ "$out" = "Progress · Verdict: running, 1 of 4 done (25%), ~2h 13m left, on pace" ]'

out="$(bash "$scripts/progress.sh" "$tmp/s1" --now 9000)"
check "stale: no update for over 2x the running estimate gives stalled" 'head -1 <<<"$out" | grep -q ", stalled$"'
check "stale: Needs your attention recommends /optivem:implement" 'grep -q "^- no update for 2h 3m.*/optivem:implement" <<<"$out"'
out="$(bash "$scripts/progress.sh" "$tmp/s1" --now 3500)"
check "running past its estimate: slower than estimated" 'head -1 <<<"$out" | grep -q ", slower than estimated$"'

{ row "a" o/r#1 "One" sonnet small queued "" "" - ""
  row "a" o/r#2 "Two" sonnet big queued "" "" - ""
  row "a" o/r#3 "Three" sonnet medium stuck "" "" - ""; } >"$tmp/s2"
out="$(bash "$scripts/progress.sh" "$tmp/s2" --now 5)"
check "nothing finished: estimates (10m + 90m + 15m tail = 1h 55m)" 'head -1 <<<"$out" | grep -qx "Progress · Verdict: running, 0 of 3 done (0%), ~1h 55m left, on pace"'
out2="$(bash "$scripts/progress.sh" "$tmp/s2" --now 5 --tail 0 --summary | nodue)"
check "--tail 0: no tail (1h 40m)" '[ "$out2" = "Progress · Verdict: running, 0 of 3 done (0%), ~1h 40m left, on pace" ]'

# Lane-aware time left (optivem/claude-skills#651): two lanes of one batch run in parallel (the longest counts);
# batches run one after another (they add up).
{ row "a" o/r#1 "One" sonnet small queued "" "" - "" 1
  row "" o/r#2 "Two" sonnet small queued "" "" - ""
  row "b" o/r#3 "Three" sonnet big queued "" "" - "" 1; } >"$tmp/par"
out="$(bash "$scripts/progress.sh" "$tmp/par" --now 5 --tail 0 --summary | nodue)"
check "parallel lanes: the longest lane (90m), not the sum" '[ "$out" = "Progress · Verdict: running, 0 of 3 done (0%), ~1h 30m left, on pace" ]'
sed 's/\t1$/\t2/' "$tmp/par" | awk -F'\t' -v OFS='\t' 'NR == 1 { $11 = 1 } 1' >"$tmp/seq"
out="$(bash "$scripts/progress.sh" "$tmp/seq" --now 5 --tail 0 --summary | nodue)"
check "sequential batches of one clone: lane times add up (20m + 90m)" '[ "$out" = "Progress · Verdict: running, 0 of 3 done (0%), ~1h 50m left, on pace" ]'

# Per-ticket start: a lane's start stamped on every ticket; each one's elapsed time starts when the one before ended.
{ row "a" o/r#1 "One" sonnet small done 1000 1420 - x1
  row "" o/r#2 "Two" sonnet small done 1000 1840 - x2
  row "" o/r#3 "Three" sonnet small queued "" "" - ""; } >"$tmp/per"
out="$(bash "$scripts/progress.sh" "$tmp/per" --now 1900 --tail 0)"
check "per-ticket start: the second ticket took 7m, not 14m" 'grep -qx "|  | o/r#2 | Two | done | ~10m | 7m |  | x2 |" <<<"$out"'
check "per-ticket start: the estimate is the measured small mean (7m)" 'head -1 <<<"$out" | grep -qx "Progress · Verdict: running, 2 of 3 done (66%), ~7m left, on pace"'

# committed: local commit passed its gate, waiting for the clone's push: finished for the time left, shown as such.
{ row "a" o/r#1 "One" sonnet small committed 1000 1600 2000 c1
  row "" o/r#2 "Two" sonnet small queued "" "" - ""; } >"$tmp/com"
out="$(bash "$scripts/progress.sh" "$tmp/com" --now 1700 --tail 0)"
check "committed: counts as finished (1 of 2 done, 10m left)" 'head -1 <<<"$out" | grep -qx "Progress · Verdict: running, 1 of 2 done (50%), ~10m left, on pace"'
check "committed: shown as committed in the table" 'grep -qx "| a | o/r#1 | One | committed | ~10m | 10m | 2k | c1 |" <<<"$out"'
sed 's/queued/committed/' "$tmp/com" >"$tmp/com2"
out="$(bash "$scripts/progress.sh" "$tmp/com2" --now 1700 --summary | nodue)"
check "all committed: finished verdict" '[ "$out" = "Progress · Verdict: finished, 2 of 2 done (100%)" ]'
out="$(bash "$scripts/progress.sh" "$tmp/s2" --now 5)"
check "stuck ticket listed under Needs your attention" 'grep -qx -- "- o/r#3 Three: stuck" <<<"$out"'
check "nothing running: Now says so" 'grep -qx "Now: nothing running" <<<"$out"'
check "no start or end yet: no updated age" 'grep -qx "Source: state file" <<<"$out"'

{ for i in $(seq 1 12); do row "docs" o/r#$i "T$i" sonnet small done 100 200 1000 s$i; done
  for i in $(seq 13 16); do row "code" o/r#$i "T$i" sonnet small queued "" "" - ""; done; } >"$tmp/s3"
out="$(bash "$scripts/progress.sh" "$tmp/s3" --now 300)"
check "above 15 tickets: a finished lane collapses to one row" 'grep -qx "| docs: 12 done |  |  |  | ~2h 0m | 1m |  |  |" <<<"$out" && ! grep -q "o/r#1 |" <<<"$out"'
check "above 15 tickets: an unfinished lane keeps its rows" 'grep -q "^| code | o/r#13 " <<<"$out"'

{ row "a" o/r#1 "One" sonnet small done 100 200 - x; } >"$tmp/s4"
out="$(bash "$scripts/progress.sh" "$tmp/s4" --summary --now 300 | nodue)"
check "all done: finished verdict" '[ "$out" = "Progress · Verdict: finished, 1 of 1 done (100%)" ]'
printf '# lane\tref\n' >"$tmp/empty"
out="$(bash "$scripts/progress.sh" "$tmp/empty")"
check "no tickets: no run in progress" '[ "$out" = "Progress · Verdict: no run in progress" ]'

printf 'a\tb\n' >"$tmp/bad"
bash "$scripts/progress.sh" "$tmp/bad" >/dev/null 2>"$tmp/err"
check "malformed row: exit 1" '[ $? -eq 1 ] && grep -q "expected 10 or 11" "$tmp/err"'
bash "$scripts/progress.sh" >/dev/null 2>&1
check "no file: exit 2" '[ $? -eq 2 ]'
bash "$scripts/progress.sh" "$tmp/s1" --budget lots >/dev/null 2>&1
check "bad --budget: exit 2" '[ $? -eq 2 ]'
bash "$scripts/progress.sh" "$tmp/s1" --tail soon >/dev/null 2>&1
check "bad --tail: exit 2" '[ $? -eq 2 ]'

# The table is shown in the message text, not left in a collapsed Bash result (optivem/claude-skills#502).
skills="$scripts/../skills/issues"
grep -q "Script output for the user goes in the message text" "$skills/shared-rules.md"
check "shared-rules.md Report format: script output for the user goes in the message text" '[ $? -eq 0 ]'

grep -q "verbatim as markdown into your own message" "$skills/implement/SKILL.md"
check "implement/SKILL.md Progress table: the output is copied into the message" '[ $? -eq 0 ]'

# --counts (optivem/claude-skills#728): the hand-back's status line from the state file and the run's lists; 0s left out.
{ row "a" o/r#1 "One" sonnet small done 1000 1600 - abc
  row "" o/r#2 "Two" sonnet small committed 1600 1700 - abd
  row "" o/r#3 "Three" sonnet small blocked 1700 1800 - ""
  row "b" o/r#4 "Four" sonnet small stuck "" "" - ""
  row "" o/r#5 "Five" sonnet small done 1000 1100 - ""
  row "" o/r#6 "Six" sonnet small queued "" "" - ""; } >"$tmp/c1"
out="$(bash "$scripts/progress.sh" "$tmp/c1" --counts --skipped "o/r#7, o/r#8" --already-done o/r#5 --split-closed 1 --queue-left 2)"
check "counts: every kind, an already-done ref in the state file counted once" '[ "$out" = "Status: 8 processed · 2 implemented and closed · 1 already done · 1 split-closed · 2 skipped · 1 blocked · 1 stuck · 3 left in the ready queue" ]'
out="$(bash "$scripts/progress.sh" "$tmp/c1" --counts)"
check "counts: zero counts left out" '[ "$out" = "Status: 5 processed · 3 implemented and closed · 1 blocked · 1 stuck · 1 left in the ready queue" ]'
: >"$tmp/c0"
out="$(bash "$scripts/progress.sh" "$tmp/c0" --counts)"
check "counts: nothing processed says so" '[ "$out" = "Status: nothing processed" ]'
out="$(bash "$scripts/progress.sh" "$tmp/c0" --counts --queue-left 4)"
check "counts: nothing processed, the queue left named" '[ "$out" = "Status: nothing processed · 4 left in the ready queue" ]'

# A start or end that is not a number (`-`, empty) is unset, never epoch 0 (optivem/claude-skills#758): the time left
# comes from the size estimates. #1 done with no start stays out of the measured mean; #2 running with no start: its
# full 10m; #3 queued: 10m; plus the 15m tail = 35m.
{ row "a" o/r#1 "One" sonnet small done - 1797000000 - abc
  row "" o/r#2 "Two" sonnet small running - "" - ""
  row "" o/r#3 "Three" sonnet small queued - - - ""; } >"$tmp/q1"
out="$(bash "$scripts/progress.sh" "$tmp/q1" --now 1797001000)"
check "no start (-): sane time left from the size estimates" 'head -1 <<<"$out" | grep -qx "Progress · Verdict: running, 1 of 3 done (33%), ~35m left, on pace"'
check "no start (-): no elapsed time shown" 'grep -qx "|  | o/r#2 | Two | running | ~10m |  |  |  |" <<<"$out" && grep -q -- "- o/r#2 Two (lane: a, sonnet), running 0m of ~10m" <<<"$out"'

# A re-run with no fix commit (status rerun) is finished but never counted as closed (optivem/claude-skills#758).
{ row "a" o/r#1 "One" sonnet small done 1000 1600 - abc
  row "" o/r#2 "Two" sonnet small rerun 1600 1700 - ""
  row "" o/r#3 "Three" sonnet small rerun 1700 1800 - ""; } >"$tmp/r1"
out="$(bash "$scripts/progress.sh" "$tmp/r1" --counts)"
check "counts: a rerun row is re-run and still open, not implemented and closed" '[ "$out" = "Status: 3 processed · 1 implemented and closed · 2 re-run, still open" ]'
out="$(bash "$scripts/progress.sh" "$tmp/r1" --now 2000 --summary | nodue)"
check "rerun rows are finished for the Verdict" '[ "$out" = "Progress · Verdict: finished, 3 of 3 done (100%)" ]'

# --workers (optivem/claude-skills#827): one row per worker (lane) with model, tickets, size, estimate, elapsed, status.
{ row "docs" o/r#1 "One" sonnet small done 1000 1600 5000 abc 1
  row "" o/r#2 "Two" sonnet medium running 1600 "" - ""
  row "code" o/r#3 "Three" opus big reviewing 1000 1500 - x 1
  row "later" o/r#4 "Four" sonnet small queued "" "" - "" 2
  row "later2" o/r#5 "Five" sonnet small queued "" "" - "" 2 "after o/r#3 review"
  row "st" o/r#6 "Six" sonnet small committed 1000 1100 - y 1
  row "" o/r#7 "Seven" sonnet small stuck "" "" - ""
  row "fin" o/r#8 "Eight" sonnet small done 1000 1300 - z 1; } >"$tmp/w1"
out="$(bash "$scripts/progress.sh" "$tmp/w1" --workers --now 1700 | nodue)"
check "workers: header" 'head -1 <<<"$out" | grep -qx "| Worker (lane) | Model | Tickets | Size | Estimate | Elapsed | Status |"'
check "workers: a running lane, sizes counted, estimate from the measured means" 'grep -qx "| docs | sonnet | o/r#1, o/r#2 | 1 small, 1 medium | ~11m | 11m | running |" <<<"$out"'
check "workers: a lane in review" 'grep -qx "| code | opus | o/r#3 | 1 big | ~8m | 8m | reviewing |" <<<"$out"'
check "workers: a later wave waits for the earlier batch open tickets" 'grep -qx "| later | sonnet | o/r#4 | 1 small | ~5m |  | waiting (after #2) |" <<<"$out"'
check "workers: the wait field names the blocker" 'grep -qx "| later2 | sonnet | o/r#5 | 1 small | ~5m |  | waiting (after o/r#3 review) |" <<<"$out"'
check "workers: committed N of M with the stuck count" 'grep -qx "| st | sonnet | o/r#6, o/r#7 | 2 small | ~11m | 1m | committed 1 of 2, 1 stuck |" <<<"$out"'
check "workers: a finished lane is done" 'grep -qx "| fin | sonnet | o/r#8 | 1 small | ~5m | 5m | done |" <<<"$out"'
check "workers: a reviewing ticket shows in the full table" 'bash "$scripts/progress.sh" "$tmp/w1" --now 1700 | grep -qx "| code | o/r#3 | Three | reviewing | ~1h 30m | 8m |  | x |"'
# A ticket in review is not done: counted apart (optivem/claude-skills#1038).
rv() { { row "a" o/r#1 "One" sonnet small done 1000 1100 - x; row "" o/r#2 "Two" sonnet small "$1" 1100 1200 - y; } >"$tmp/rv"
  rm -f "$tmp/rv.activity"; [ -z "${2:-}" ] || printf 'review\to/r#2\t%s\r\n' "$2" >"$tmp/rv.activity"
  bash "$scripts/progress.sh" "$tmp/rv" --now 1200 --tail 0 --summary | nodue; }
out="$(rv reviewing)"
check "--summary: a reviewing ticket is not done, shown apart" '[ "$out" = "Progress · Verdict: running, 1 of 2 done (50%), 1 in review, ~0m left, on pace" ]'
for v in started fixes fixing; do
  out="$(rv committed "$v")"
  check "--summary: a committed ticket with review $v is in review" '[[ "$out" == *"1 of 2 done (50%), 1 in review,"* ]]'
done
for s in reviewing committed; do
  out="$(rv "$s" passed)"
  check "--summary: a $s ticket that passed review is done" '[ "$out" = "Progress · Verdict: finished, 2 of 2 done (100%)" ]'
done
# --counts uses the same rule as the Verdict (optivem/claude-skills#1134): in review or being fixed is not done.
for c in "reviewing:" "reviewing:fixing" "committed:started" "committed:fixes" "committed:fixing"; do
  rv "${c%%:*}" "${c#*:}" >/dev/null; out="$(bash "$scripts/progress.sh" "$tmp/rv" --counts)"
  check "--counts: $c is in review, not closed" '[ "$out" = "Status: 2 processed · 1 implemented and closed · 1 in review" ]'
done
for c in "reviewing:passed" "committed:passed" "committed:"; do
  rv "${c%%:*}" "${c#*:}" >/dev/null; out="$(bash "$scripts/progress.sh" "$tmp/rv" --counts)"
  check "--counts: $c is implemented and closed" '[ "$out" = "Status: 2 processed · 2 implemented and closed" ]'
done
out="$(bash "$scripts/progress.sh" "$tmp/empty" --workers | nodue)"
check "workers: no tickets" '[ "$out" = "Progress · Workers: no run in progress" ]'
grep -qF 'progress.sh" <state file> --workers' "$skills/implement/SKILL.md" && grep -qF 'progress.sh" <state file> --workers' "$skills/implement/work.md"
check "implement SKILL.md and work.md name the workers table" '[ $? -eq 0 ]'

# --schedule (optivem/claude-skills#895): the table shown when workers start, one row per ticket in solve order with its
# estimate and status, ending in the Total row (wall time: the longest lane per batch, the batches summed, plus the tail).
{ row "docs" o/r#1 "One | first" sonnet small running 1000 "" - "" 1
  row "" o/r#2 "Two" sonnet medium queued "" "" - ""
  row "code" o/r#3 "Three" opus big running 1000 "" - "" 1
  row "" o/r#4 "Four" sonnet small stuck "" "" - ""
  row "later" o/r#5 "Five" sonnet small queued "" "" - "" 2
  row "later2" o/r#6 "Six" sonnet small queued "" "" - "" 2 "after o/r#3 review"; } >"$tmp/sch"
out="$(bash "$scripts/progress.sh" "$tmp/sch" --schedule --now 1000 | nodue)"
check "schedule: header" 'head -1 <<<"$out" | grep -qx "| # | Ticket | Title | Lane | Size | Estimate | Status |"'
check "schedule: a running ticket, a pipe in the title escaped" 'grep -qxF "| 1 | o/r#1 | One \| first | docs | small | ~10m | running |" <<<"$out"'
check "schedule: a ticket waits for the one before it in its lane" 'grep -qx "| 2 | o/r#2 | Two | docs | medium | ~30m | waiting (after #1) |" <<<"$out"'
check "schedule: a stuck ticket" 'grep -qx "| 4 | o/r#4 | Four | code | small | ~10m | stuck |" <<<"$out"'
check "schedule: a later batch waits for the earlier open tickets" 'grep -qx "| 5 | o/r#5 | Five | later | small | ~10m | waiting (after #1, #2, #3) |" <<<"$out"'
check "schedule: the wait field names the blocker" 'grep -qx "| 6 | o/r#6 | Six | later2 | small | ~10m | waiting (after o/r#3 review) |" <<<"$out"'
# Batch 1: the longest of docs (40m) and code (90m, the stuck one left out); batch 2: 10m; plus the 15m tail.
check "schedule: the Total row is last, parallel lanes counted once" '[ "$(tail -1 <<<"$out")" = "|  | **Total** |  |  |  | ~1h 55m |  |" ]'
check "schedule: one row per ticket plus header, rule and Total" '[ "$(wc -l <<<"$out")" -eq 9 ]'
out="$(bash "$scripts/progress.sh" "$tmp/sch" --schedule --now 1000 --tail 0 --estimates 5,15,45 | nodue)"
check "schedule: --estimates and --tail reach the rows and the Total" 'grep -q "| medium | ~15m |" <<<"$out" && [ "$(tail -1 <<<"$out")" = "|  | **Total** |  |  |  | ~50m |  |" ]'
# Pushes (optivem/claude-skills#961): the 13th field, inherited in its lane only; the column only with more than one push.
awk -F'\t' -v OFS='\t' '$2 == "o/r#3" { $12 = ""; $13 = 2 } { print }' "$tmp/sch" >"$tmp/sch2"
out="$(bash "$scripts/progress.sh" "$tmp/sch2" --schedule --now 1000 | nodue)"
check "schedule: a Push column when the run has more than one push" 'head -1 <<<"$out" | grep -qx "| # | Ticket | Title | Lane | Size | Estimate | Push | Status |"'
check "schedule: the big lane ships in push 2, its later tickets too" 'grep -qx "| 3 | o/r#3 | Three | code | big | ~1h 30m | 2 | running |" <<<"$out" && grep -qx "| 4 | o/r#4 | Four | code | small | ~10m | 2 | stuck |" <<<"$out"'
check "schedule: the other lanes ship in push 1" 'grep -qx "| 2 | o/r#2 | Two | docs | medium | ~30m | 1 | waiting (after #1) |" <<<"$out" && grep -q "| 5 | .* | 1 | waiting" <<<"$out"'
check "schedule: a push does not change the Total" '[ "$(tail -1 <<<"$out")" = "|  | **Total** |  |  |  | ~1h 55m |  |  |" ]'
out="$(bash "$scripts/progress.sh" "$tmp/empty" --schedule | nodue)"
check "schedule: no tickets" '[ "$out" = "Progress · Schedule: no run in progress" ]'
# The workers table ends with the same Total row (estimate, elapsed).
out="$(bash "$scripts/progress.sh" "$tmp/sch" --workers --now 1300 | nodue)"
check "workers: the Total row with estimate and elapsed" '[ "$(tail -1 <<<"$out")" = "| **Total** |  |  |  | ~1h 55m | 5m |  |" ]'

# Calibrated estimates (optivem/claude-skills#828): a size with no finished ticket of its own takes its estimate times
# the run's measured / estimated ratio (here 2m of 10m: 0.2), kept between 0.1 and 3; --estimates sets the sizes.
{ row "a" o/r#1 "One" sonnet small done 1000 1120 - x1
  row "b" o/r#2 "Two" sonnet big queued "" "" - ""
  row "c" o/r#3 "Three" sonnet medium running 1100 "" - ""; } >"$tmp/cal"
out="$(bash "$scripts/progress.sh" "$tmp/cal" --now 1160 --tail 0)"
check "calibration: a big ticket at 0.2 of 90m (18m), the longest lane" 'head -1 <<<"$out" | grep -qx "Progress · Verdict: running, 1 of 3 done (33%), ~18m left, on pace"'
check "calibration: the Now line shows the calibrated estimate (6m of 30m)" 'grep -qx -- "- o/r#3 Three (lane: c, sonnet), running 1m of ~6m" <<<"$out"'
sed 's/\t1120\t/\t1001\t/' "$tmp/cal" >"$tmp/cal2"
out="$(bash "$scripts/progress.sh" "$tmp/cal2" --now 1160 --tail 0 --summary | nodue)"
check "calibration: the ratio is kept at 0.1 or more (big: 9m)" '[ "$out" = "Progress · Verdict: running, 1 of 3 done (33%), ~9m left, on pace" ]'
out="$(bash "$scripts/progress.sh" "$tmp/s2" --now 5 --tail 0 --estimates 5,15,45 --summary | nodue)"
check "--estimates: the size estimates in minutes (5m + 45m)" '[ "$out" = "Progress · Verdict: running, 0 of 3 done (0%), ~50m left, on pace" ]'
bash "$scripts/progress.sh" "$tmp/s2" --estimates 5,15 >/dev/null 2>&1
check "bad --estimates: exit 2" '[ $? -eq 2 ]'
grep -q "Speed-up check" "$skills/implement/SKILL.md" && grep -q "a plain clone per lane" "$skills/implement/work.md"
check "implement names the speed-up check and the lane clones (optivem/claude-skills#828, #959)" '[ $? -eq 0 ]'

# Tokens per kind from the run log (optivem/claude-skills#924), printed as token-budget.sh --split words them.
export HOME="$tmp/home"; mkdir -p "$HOME" "$tmp/repo"; git -C "$tmp/repo" init -q; cd "$tmp/repo"
{ row "docs" o/r#1 "First" sonnet small done 1000 1600 5000 abc1234
  row "" o/r#2 "Second" sonnet small done 1600 2000 - def5678; } >"$tmp/s924"
out="$(bash "$scripts/progress.sh" "$tmp/s924" --now 2100 --tracking o/h#9)"
check "no run log, a finished ticket with no figure: said, no average" 'grep -qx "FYI: 5k tokens so far, no average per ticket: 1 of 2 finished ticket(s) have no figure. Tracking: o/h#9" <<<"$out"'
# A rerun ticket's own figure counts as a figure, and stays out of the average (review of optivem/claude-skills#924).
rerun() { { row "docs" o/r#1 "First" sonnet small done 1000 1600 5000 abc1234; row "" o/r#2 "Second" sonnet small rerun 1600 2000 "$1" ""; } >"$tmp/s924r"
  out="$(bash "$scripts/progress.sh" "$tmp/s924r" --now 2100)"; }
rerun 4000; check "a rerun ticket with a figure: the average stays, over the other finished tickets" 'grep -qx "FYI: 9k tokens so far, ~5k per ticket." <<<"$out"'
rerun -; check "a rerun ticket with no figure is counted as missing" 'grep -qx "FYI: 5k tokens so far, no average per ticket: 1 of 2 finished ticket(s) have no figure." <<<"$out"'
export OPTIVEM_TRANSCRIPTS="$tmp/transcripts"; mkdir -p "$OPTIVEM_TRANSCRIPTS/p/s/subagents"
# over budget: a run of 2 tickets within it is not judged on its review share (optivem/claude-skills#1125)
for a in w1 r1; do echo '{"type":"assistant","message":{"id":"m","usage":{"input_tokens":500000}}}' >"$OPTIVEM_TRANSCRIPTS/p/s/subagents/agent-$a.jsonl"; done
printf '1\tend\to/r#1\tworker\tdone\t50000\tw1\n1\tend\to/r#1\treview\tok\t50000\tr1\n1\tend\to/r#2\tworker\tdone\t\tw2\n' >"$tmp/log924"
out="$(bash "$scripts/progress.sh" "$tmp/s924" --now 2100 --tracking o/h#9 --run-log "$tmp/log924")"
check "--run-log: the tokens per kind with their share" 'grep -q "^- Tokens by kind: workers 500k (50%, 1 agent), reviews 500k (50%, 1 agent), pre-work 0 (0%, 0 agents); 1000k in all for 2 ticket(s)" <<<"$out"'
check "--run-log: the missing figure is named" 'grep -q "^- No figure for 1 step: worker o/r#2 (no transcript);" <<<"$out"'
check "--run-log: the main causes and the tracking ref" 'grep -q "^- Main causes: " <<<"$out" && grep -qx -- "- Tracking: o/h#9" <<<"$out"'
check "--run-log: the offer is under Needs your attention, once" '[ "$(sed -n "/^Needs your attention:/,/^Now/p" <<<"$out" | grep -c "^- Token usage is high: a ticket to investigate")" -eq 1 ] && [ "$(grep -c "a ticket to investigate" <<<"$out")" -eq 1 ]'
mkdir "$tmp/run924"; cp "$tmp/s924" "$tmp/run924/state"; cp "$tmp/log924" "$tmp/run924/run-log.tsv"
check "the run log beside the state file is found" 'bash "$scripts/progress.sh" "$tmp/run924/state" --now 2100 | grep -q "^- Tokens by kind: "'
check "the state file is passed on, so its tickets are counted (optivem/claude-skills#1020)" '! bash "$scripts/progress.sh" "$tmp/run924/state" --now 2100 | grep -q "Tickets: counted from the run log"'
echo "garbage" >"$tmp/bad924"; out="$(bash "$scripts/progress.sh" "$tmp/s924" --now 2100 --run-log "$tmp/bad924")"
check "a malformed run log is said in the report, with its line" 'grep -q "^- Tokens by kind: could not be read (.*bad924 line 1" <<<"$out"'
check "--summary stays one line with a run log" '[ "$(bash "$scripts/progress.sh" "$tmp/run924/state" --now 2100 --summary | nodue | wc -l)" -eq 1 ]'
bash "$scripts/progress.sh" "$tmp/s924" --run-log "$tmp/none" >/dev/null 2>&1; check "--run-log with no file: exit 2" '[ $? -eq 2 ]'

# The speed-up check due line (optivem/claude-skills#925): there until speedup.sh ran on the current state.
{ row "a" o/r#1 "First" sonnet small running 1000 "" - ""
  row "" o/r#2 "Second" sonnet small queued "" "" - ""; } >"$tmp/due"
printf 'o/r#1\ta.sh\t-\no/r#2\ta.sh\t-\no/r#3\tb.sh\t-\n' >"$tmp/due.tickets"
due() { bash "$scripts/progress.sh" "$tmp/due" --now 1100 "${1:---summary}" | sed -n 's/^speed-up check due: //p'; }
checked() { bash "$scripts/speedup.sh" "$tmp/due" --tickets "$tmp/due.tickets" --workers 4 >/dev/null; }
check "due: speedup.sh never ran" '[ "$(due)" = "speedup.sh has not run on this state file" ]'
checked; check "due: gone after speedup.sh ran on the state" '[ -z "$(due)$(due --workers)$(due --schedule)" ]'
sed -i 's/\trunning\t1000\t\t-\t/\tcommitted\t1000\t1050\t-\tabc1234/' "$tmp/due"
check "due: a changed status and commit are named" '[ "$(due)" = "o/r#1 running -> committed, o/r#1 commit none -> abc1234" ]'
check "due: --workers and --schedule print it too" '[ -n "$(due --workers)" ] && [ "$(due --workers)" = "$(due)" ] && [ "$(due --schedule)" = "$(due)" ]'
check "due: not in the full report" '! bash "$scripts/progress.sh" "$tmp/due" --now 1100 | grep -q "speed-up check due"'
printf 'o/r#1\ta.sh\t-\n' >"$tmp/due.short"; bash "$scripts/speedup.sh" "$tmp/due" --tickets "$tmp/due.short" --workers 4 >/dev/null 2>&1
check "due: a failed speedup.sh run does not clear it" '[ -n "$(due)" ]'
checked; check "due: gone again after the check" '[ -z "$(due)" ]'
sed -i 's/^\to\/r#2/b\to\/r#2/' "$tmp/due"; check "due: a changed lane" '[ "$(due)" = "o/r#2 lane a -> b" ]'
checked; row "" o/r#3 "Third" sonnet small queued "" "" - "" >>"$tmp/due"; check "due: a ticket that joined" '[ "$(due)" = "o/r#3 joined" ]'
checked; sed -i '/o\/r#3/d' "$tmp/due"; check "due: a ticket that left" '[ "$(due)" = "o/r#3 left" ]'
sed -i 's/\t\(queued\|committed\)\t/\tdone\t/' "$tmp/due"; check "due: nothing left to schedule, no line" '[ -z "$(due)" ]'

# The spread of the work and the clones (optivem/claude-skills#969): the Parallel line, the waiting rows' estimates, the
# Clone column (the 14th field, empty: main) and a folded lane's estimated and actual time.
{ row "a" o/r#1 "One" sonnet small running 1000 "" - "" 1
  row "" o/r#2 "Two" sonnet medium queued "" "" - ""
  row "b" o/r#3 "Three" sonnet big running 1000 "" - "" 1
  row "c" o/r#4 "Four" sonnet small queued "" "" - "" 1 "after #1, #3"
  row "d" o/r#5 "Five" sonnet small queued "" "" - "" 2; } >"$tmp/one"
out="$(bash "$scripts/progress.sh" "$tmp/one" --now 1060)"
check "one clone: the Parallel line, the waits of the waiting lanes named once" 'grep -qx "Parallel: 1 clone, 2 lanes running, 2 waiting (after #1, #3, #2, #4)" <<<"$out"'
check "one clone: the line is right above the table" 'grep -A2 "^Parallel: " <<<"$out" | tail -1 | grep -qx "| Lane | Ticket | Title | Status | Estimate | Elapsed | Tokens | Commit |"'
check "waiting: a ticket behind another in its lane, with its estimate" 'grep -qx "|  | o/r#2 | Two | waiting (after #1) | ~30m |  |  |  |" <<<"$out"'
check "waiting: a waiting lane, with its estimate and what it waits for" 'grep -qx "| c | o/r#4 | Four | waiting (after #1, #3) | ~10m |  |  |  |" <<<"$out"'
awk -F'\t' -v OFS='\t' '{ if ($2 == "o/r#1") $14 = "/tmp/x/r-1"; if ($2 == "o/r#3") $14 = "r-2"; print }' "$tmp/one" >"$tmp/two"
out="$(bash "$scripts/progress.sh" "$tmp/two" --now 1060)"
check "two clones: the Parallel line counts the running lanes' clones" 'grep -qx "Parallel: 2 clones, 2 lanes running, 2 waiting (after #1, #3, #2, #4)" <<<"$out"'
check "two clones: a Clone column" 'grep -qx "| Lane | Clone | Ticket | Title | Status | Estimate | Elapsed | Tokens | Commit |" <<<"$out"'
check "two clones: the lane row names its clone, a path only by its last part" 'grep -qx "| a | r-1 | o/r#1 | One | running | ~10m | 1m |  |  |" <<<"$out" && grep -qx "|  |  | o/r#2 | Two | waiting (after #1) | ~30m |  |  |  |" <<<"$out"'
check "two clones: an empty clone field is the main clone" 'grep -qx "| c | main | o/r#4 | Four | waiting (after #1, #3) | ~10m |  |  |  |" <<<"$out"'
{ row "a" o/r#1 "One" sonnet small done 100 400 - x
  row "" o/r#2 "Two" sonnet medium done 400 700 - y
  for i in $(seq 3 16); do row "b" o/r#$i "T$i" sonnet small queued "" "" - "" 1 "" "" r-2; done; } >"$tmp/fold"
out="$(bash "$scripts/progress.sh" "$tmp/fold" --now 800)"
check "folded lane: estimated (10m + 30m) and actual (10m) time, with its clone" 'grep -qx "| a: 2 done | main |  |  |  | ~40m | 10m |  |  |" <<<"$out"'
check "one waiting lane, nothing running" 'grep -qx "Parallel: 0 clones, 0 lanes running, 1 waiting" <<<"$out"'
sed 's/\tqueued\t/\tdone\t/' "$tmp/fold" >"$tmp/fold2"
out="$(bash "$scripts/progress.sh" "$tmp/fold2" --now 800)"
check "finished run: no Parallel line" '! grep -q "^Parallel: " <<<"$out"'
check "folded lane with no start: no actual time" 'grep -qx "| b: 14 done | r-2 |  |  |  | ~2h 20m |  |  |  |" <<<"$out"'
grep -qF "Copy the table as printed" "$skills/progress/SKILL.md"
check "progress SKILL.md: the table is copied as printed" '[ $? -eq 0 ]'

# The Speed-up line of the full report (optivem/claude-skills#972): no check yet, a saving, no saving, overdue.
{ row "a" o/r#1 "First" sonnet small queued "" "" - ""
  row "b" o/r#2 "Second" sonnet small queued "" "" - "" 2; } >"$tmp/sp"
printf 'o/r#1\ta.sh\t-\no/r#2\tb.sh\t-\n' >"$tmp/sp.tickets"
speed() { bash "$scripts/progress.sh" "$tmp/sp" --now "$1" | grep '^Speed-up: '; }
spcheck() { OPTIVEM_NOW="$1" bash "$scripts/speedup.sh" "$tmp/sp" --tickets "$tmp/sp.tickets" --workers 4 --start >/dev/null; }
check "speed-up line: no check yet" '[ "$(speed 1000)" = "Speed-up: no check yet" ]'
spcheck 1000
check "speed-up line: a result with a saving, and its age" '[ "$(speed 1300)" = "Speed-up: split lane b started now, saves ~10m (checked 5m ago)" ]'
sed -i 's/\tqueued\t\t\t-\t\t2$/\trunning\t1600\t\t-\t\t2/' "$tmp/sp"
check "speed-up line: overdue since the first change after the check" '[ "$(speed 2320)" = "Speed-up: WARNING, check overdue by 12m (o/r#2 queued -> running); last check 22m ago: split lane b started now, saves ~10m" ]'
sed -i 's/\trunning\t1600\t/\tblocked\t\t/' "$tmp/sp"; touch -d @2000 "$tmp/sp"
check "speed-up line: overdue with no start or end to date it" '[ "$(speed 2300 | sed "s/ (.*//")" = "Speed-up: WARNING, check overdue by at least 5m" ]'
rm "$tmp/sp.speedup" "$tmp/sp.speedup.result"; sed -i 's/\tblocked\t\t/\trunning\t1600\t/' "$tmp/sp"
check "speed-up line: never checked and started, overdue" '[ "$(speed 2200)" = "Speed-up: WARNING, no check yet, overdue by 10m" ]'
printf 'o/r#1\ta.sh\t-\no/r#2\ta.sh::x\t-\n' >"$tmp/sp.tickets"; sed -i 's/\trunning\t1600\t/\tqueued\t\t/; s/\t2$//' "$tmp/sp"
printf 'o/r#1\ta.sh::x\t-\no/r#2\ta.sh::x\t-\n' >"$tmp/sp.tickets"; spcheck 3000
check "speed-up line: no saving, with why" '[[ "$(speed 3060)" == "Speed-up: none, "*" (checked 1m ago)" ]]'
check "speed-up line: progress stays read-only" '[ "$(cut -f1 "$tmp/sp.speedup.result")" = 3000 ]'

# The full table starts the same processes for 3 tickets with 2 agent steps as for 40 tickets with 30
# (optivem/claude-skills#1005: a process start is slow on Windows). Counted with stubs on PATH, never timed.
mkdir -p "$tmp/stubs" "$tmp/home"
for c in awk basename bash cat cut date dirname find git grep head jq ls sed sort tail tr uniq wc; do
  real="$(command -v "$c")" || continue
  printf '#!%s\necho %s >>"$STARTED"\nexec "%s" "$@"\n' "$BASH" "$c" "$real" >"$tmp/stubs/$c"; chmod +x "$tmp/stubs/$c"
done
started() {  # <tickets> <agent steps>: the full table of such a run; its processes, one name per line, sorted
  local d="$tmp/n$1" i; mkdir -p "$d/logs/p/s/subagents"
  for ((i = 1; i <= $1; i++)); do row "a" "o/r#$i" "T$i" sonnet small done 100 400 - x; done >"$d/state.tsv"
  for ((i = 1; i <= $2; i++)); do
    printf '1\tend\to/r#%s\tworker\tok\t50\tw%s\n' "$i" "$i" >>"$d/run-log.tsv"
    echo '{"type":"assistant","message":{"id":"m","usage":{"input_tokens":1000}}}' >"$d/logs/p/s/subagents/agent-w$i.jsonl"
  done
  HOME="$tmp/home" OPTIVEM_TRANSCRIPTS="$d/logs" STARTED="$d/started" PATH="$tmp/stubs:$PATH" \
    "$BASH" "$scripts/progress.sh" "$d/state.tsv" --now 800 >"$d/out"
  sort "$d/started" | uniq -c
}
few="$(started 3 2)"; many="$(started 40 30)"
check "process count: every agent is read (30 agents of 1k)" 'grep -q "workers 30k (100%, 30 agents)" "$tmp/n40/out"'
check "process count: does not grow with rows or agent steps (few: $(echo $few); many: $(echo $many))" '[ -n "$few" ] && [ "$few" = "$many" ]'

echo "progress.test.sh: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
