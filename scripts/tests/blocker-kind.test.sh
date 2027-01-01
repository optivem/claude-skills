#!/usr/bin/env bash
# Tests for scripts/blocker-kind.sh (optivem/claude-skills#811): one kind per open blocked-by link (needs-refining,
# needs-you, unknown, parked, queue-wait, live-check), a ticket's kind from its links, the jq definitions callers embed, and the human-step listing. No network.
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

# human-step (optivem/claude-skills#1036): blockers only a human step keeps open, with the tickets they hold.
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
rec() { # <n> <status|""> <labels json> <blockers json> <shipped json> [<uncertain json>]
  jq -n -c --arg n "$1" --arg s "$2" --argjson l "$3" --argjson b "$4" --argjson c "$5" --argjson u "${6:-null}" \
    '{ref: "o/r#\($n)", status: (if $s == "" then null else $s end), labels: $l, blockers: ($b | map("o/r#\(.)")), shipped: $c, shipped_uncertain: $u}' >"$tmp/$1.json"
}
cat >"$tmp/prework.sh" <<'STUB'
#!/usr/bin/env bash
shift 2; d="$(dirname "$0")"
for r in "$@"; do cat "$d/${r#*#}.json" 2>/dev/null || echo "optivem: $r could not be read" >&2; done
STUB
export OPTIVEM_PREWORK_SH="$tmp/prework.sh"
rec 2 "In review" '[]' '[20]' '["aaa"]'          # waits only on a human ticket
rec 20 "Backlog" '["human"]' '[]' '[]'
rec 3 "In review" '[]' '[]' '["bbb"]'            # In review, nothing open: read what is left
rec 4 "In review" '[]' '[30]' '["ccc"]'          # waits on a code ticket too
rec 30 "Todo" '[]' '[]' '[]'
rec 5 "In review" '[]' '[]' '[]'                 # no commit names it
rec 6 "In progress" '[]' '[]' '["ddd"]'          # still being coded
rec 7 "In review" '[]' '[20]' null               # no clone
rec 8 "In review" '[]' '[]' '["eee"]' '["eee"]'  # only parking commits
rec 9 "Todo" '["human"]' '[]' '["fff"]'          # itself the human step
rec 10 "In review" '["live-check"]' '[]' '["ggg"]'
rec 12 "In review" '["decision"]' '[]' '["hhh"]'
rec 13 "" '[]' '[20]' '["iii"]'                  # no status
rec 14 "In review" '[]' '[99]' '["jjj"]'         # its own blocker is unreadable
links="$tmp/links"
{ for n in 2 3 4 5 6 7 8 9 10 11 12 13 14; do printf 'o/r#1\to/r#%s\topen\t-\n' "$n"; done
  printf 'o/r#15\to/r#2\topen\t-\no/r#16\to/r#17\tclosed\tcompleted\n'; } >"$links"
out="$(bash "$bk" human-step -C "$tmp" "$links" 2>/dev/null | tr -d '\r')"; eq "$?" 0 "human-step exits 0"
got() { jq -r --arg b "o/r#$1" "select(.blocker == \$b) | $2" <<<"$out" | tr -d '\r'; }
eq "$(jq -r '.blocker | sub(".*#"; "")' <<<"$out" | tr -d '\r' | sort -n | tr '\n' ' ')" "2 3 7 8 9 11 13 14 " "only blockers a human step holds, or that can't be read"
eq "$(got 2 '[.verdict, (.commits | join(",")), (.left | join(",")), (.holds | join(","))] | join(" ")')" "human-step aaa o/r#20 o/r#1,o/r#15" "a human ticket left: commits, the step and every held ticket"
eq "$(got 3 .verdict)" check "In review with no open blocker: read what is left"
eq "$(got 7 .verdict)" unproven "no clone: unproven, never assumed"
eq "$(got 8 .verdict)" unproven "only parking commits: unproven"
eq "$(got 9 '[.verdict, (.left | join(","))] | join(" ")')" "human-step o/r#9" "a human ticket with shipped code is itself the step"
eq "$(got 11 .why)" "the ticket could not be read" "an unreadable blocker is said"
eq "$(got 13 .verdict)" unproven "no status: not shown as coded"
eq "$(got 14 .verdict)" unproven "an unreadable ticket it waits on: unproven"
eq "$(printf 'o/r#16\to/r#17\tclosed\tcompleted\n' | bash "$bk" human-step | wc -l | tr -d ' ')" 0 "no open blocker: nothing listed"
printf 'nonsense\n' | bash "$bk" human-step >/dev/null 2>&1; eq "$?" 2 "not blockers output exits 2"
printf 'o/r#1\to/r#99\topen\t-\n' | bash "$bk" human-step >/dev/null 2>&1; eq "$?" 1 "no ticket read at all exits 1"

echo "blocker-kind: $pass passed, $fail failed"
[ "$fail" = 0 ]
