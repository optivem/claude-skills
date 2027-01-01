#!/usr/bin/env bash
# Tests for scripts/blocker-kind.sh (optivem/claude-skills#811): one kind per open blocked-by link (needs-refining,
# needs-you, unknown, parked, queue-wait, live-check), a ticket's kind from its links, and the jq definitions callers embed. No network.
# Run: bash scripts/tests/blocker-kind.test.sh
set -uo pipefail
bk="$(cd "$(dirname "$0")/.." && pwd)/blocker-kind.sh"
pass=0; fail=0
eq() { if [ "$1" = "$2" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $3 (want '$2', got '$1')"; fi; }
link() { bash "$bk" link "$1" | tr -d '\r'; }
ticket() { bash "$bk" ticket "$1" | tr -d '\r'; }

# needs-refining: the blocker is in Backlog, has no status, or is outside the repos read.
eq "$(link '{"status":"Backlog","labels":[]}')" needs-refining "a Backlog blocker needs refining"
eq "$(link '{"status":null,"labels":[]}')" needs-refining "a blocker with no status needs refining"
eq "$(link '{"labels":[]}')" needs-refining "a blocker outside the repos read needs refining"
eq "$(link '{"status":"Todo","labels":[],"outside":true}')" needs-refining "a Ready blocker outside the run's scope needs refining"
eq "$(link '{"status":"In progress","labels":["spike"]}')" needs-refining "a spike blocker needs refining, whatever its status"
# needs-you: a human or decision blocker, or a stuck one, whatever its status.
eq "$(link '{"status":"Todo","labels":["human"]}')" needs-you "a human blocker needs you"
eq "$(link '{"status":"Backlog","labels":[{"name":"Decision"}]}')" needs-you "a decision blocker needs you ({name} labels, any case)"
eq "$(link '{"status":"Backlog","labels":[],"title":"Decide: storage"}')" needs-you "a Decide: blocker needs you"
eq "$(link '{"status":"Todo","labels":["stuck"]}')" needs-you "a stuck blocker needs you"
eq "$(link '{"status":"Todo","labels":[],"stuck":true}')" needs-you "a stuck flag needs you"
# queue-wait: the blocker is Ready or In progress: nobody acts.
eq "$(link '{"status":"Todo","labels":[]}')" queue-wait "a Ready (Todo) blocker is a queue wait"
eq "$(link '{"status":"Ready","labels":["p1"]}')" queue-wait "a Ready blocker is a queue wait"
eq "$(link '{"status":{"name":"In progress"},"labels":[]}')" queue-wait "an In progress blocker is a queue wait"
eq "$(link '{"status":"In review","labels":[]}')" outside-wait "an In review blocker waits outside the run: implement can't clear it (optivem/claude-skills#1103)"
eq "$(link '{"status":"In review","labels":["human"]}')" needs-you "a human blocker In review still needs you"
eq "$(ticket '[{"status":"Todo","labels":[]},{"status":"In review","labels":[]}]')" outside-wait "an outside wait over a queue wait"
# live-check: never blocks, even though a live check is a human ticket.
eq "$(link '{"status":"Backlog","labels":["human","live-check","deferred"]}')" live-check "a live-check blocker is a live check"
eq "$(link '{"status":"Backlog","labels":["live-check"],"state":"CLOSED"}')" closed "a closed link never counts"
eq "$(link '{"status":"In review","labels":["pending-verification"]}')" live-check "a ticket waiting for its reporter never blocks (optivem/claude-skills#960)"
# An array gives one line per link.
eq "$(link '[{"status":"Todo","labels":[]},{"status":"Backlog","labels":[]}]' | tr '\n' ' ')" "queue-wait needs-refining " "one kind per link"

# parked, unknown and the chain (optivem/claude-skills#885).
eq "$(link '{"status":"Backlog","labels":["deferred","human"]}')" parked "a deferred blocker is parked, even a human one"
eq "$(link '{"status":"Backlog","labels":["parked"]}')" parked "the old parked label is parked too"
eq "$(link '{"status":null,"labels":[],"unread":true}')" unknown "a blocker in a repo not read is unknown"
eq "$(link '{"status":"Backlog","labels":[],"inherited":"needs-you"}')" needs-you "a Backlog blocker held by a human ticket: needs you"
eq "$(link '{"status":"Backlog","labels":[],"inherited":"parked"}')" parked "a Backlog blocker held by deferred work: parked"
eq "$(link '{"status":"Backlog","labels":[],"inherited":"queue-wait"}')" needs-refining "a Backlog blocker that only waits on the queue still needs refining"
eq "$(link '{"status":"Todo","labels":[],"inherited":"needs-you"}')" queue-wait "a Ready blocker is a queue wait, whatever it inherits"
eq "$(ticket '[{"status":"Todo","labels":[]},{"labels":["deferred"]}]')" parked "parked over a queue wait"
eq "$(ticket '[{"labels":["deferred"]},{"labels":[],"unread":true}]')" unknown "unknown over parked"
eq "$(ticket '[{"labels":[],"unread":true},{"status":"Backlog","labels":[]}]')" needs-refining "needs-refining over unknown"

# A ticket's kind: needs-you over needs-refining over queue-wait over live-check; none without an open link.
eq "$(ticket '[{"status":"Todo","labels":[]},{"status":"Backlog","labels":["human"]},{"status":"Backlog","labels":[]}]')" needs-you "needs-you wins"
eq "$(ticket '[{"status":"Todo","labels":[]},{"status":"Backlog","labels":[]}]')" needs-refining "needs-refining over a queue wait"
eq "$(ticket '[{"status":"Todo","labels":[]},{"labels":["live-check"]}]')" queue-wait "a queue wait over a live check"
eq "$(ticket '[{"labels":["human","live-check"]}]')" live-check "only a live check: a live check, not blocked"
eq "$(ticket '[]')" none "no link: none"
eq "$(echo '[{"status":"Backlog","labels":[]}]' | bash "$bk" ticket | tr -d '\r')" needs-refining "reads stdin"

# The jq definitions: blocks_kind holds only needs-you and needs-refining.
defs="$(bash "$bk" jq)"
eq "$(jq -r -n "$defs"' ["needs-you","needs-refining","unknown","parked","outside-wait","queue-wait","live-check","none"] | map(blocks_kind) | map(tostring) | join(",")' | tr -d '\r')" \
  "true,true,true,true,true,false,false,false" "needs-you, needs-refining, unknown and parked block"
bash "$bk" link 'not json' >/dev/null 2>&1; eq "$?" 2 "bad JSON exits 2"
bash "$bk" >/dev/null 2>&1; eq "$?" 2 "no subcommand exits 2"

echo "blocker-kind: $pass passed, $fail failed"
[ "$fail" = 0 ]
