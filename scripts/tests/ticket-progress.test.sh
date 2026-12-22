#!/usr/bin/env bash
# Tests for scripts/ticket-progress.sh (optivem/claude-skills#649) with `gh` stubbed by path: state, status, priority,
# waiting labels, flow (ready, not refined, in a live run, shipped not verified, done), commits with CI, blockers,
# sub-issues (rollup, also of a closed parent), checklist, board warnings (and each failed read), open questions, the
# Next line, an unreadable ref reported (exit 1, the others still shown), and no refs
# (the tickets in progress). Throwaway git clone, no network. Run: bash scripts/tests/ticket-progress.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
has() { if grep -qF -- "$2" <<<"$3"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (lacks: $2)"; printf '%s\n' "$3" | sed 's/^/  | /'; fi; }
hasnt() { if grep -qF -- "$2" <<<"$3"; then fail=$((fail + 1)); echo "FAIL: $1 (has: $2)"; else pass=$((pass + 1)); fi; }
ok() { if [ "$2" = 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }
export HOME="$tmp/home"; mkdir -p "$HOME/.claude"
export STUB="$tmp/stub"; mkdir -p "$STUB" "$tmp/bin"
export PATH="$tmp/bin:$PATH" RUN_TICKET_NOW=1765360800
# gh stub: `api <path>` prints $STUB/<path with / ? & = turned into _>.json (through --jq when given, as gh does);
# no such file: HTTP 404 on stderr, exit 1. Every call is logged.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB/calls"
case "$1 ${2:-} ${3:-}" in
  "optivem --version ") echo "gh-optivem v1.15.2"; exit 0 ;;
  "optivem tickets list") cat "$STUB/tickets-list"; exit ;;
esac
filter="" path=""
shift
query=""
while [ $# -gt 0 ]; do
  case "$1" in --jq) filter="$2"; shift 2 ;; -f) query="$2"; shift 2 ;; -H|-X|-F) shift 2 ;; --paginate) shift ;; *) path="$1"; shift ;; esac
done
# The boards query: $STUB/board_<N>.err fails it with that stderr, board_<N>.json answers it, else no board.
case "$query" in *projectItems*)
  n="$(sed -E 's/.*issue\(number:([0-9]+)\).*/\1/' <<<"$query")"
  [ ! -f "$STUB/board_$n.err" ] || { cat "$STUB/board_$n.err" >&2; exit 1; }
  if [ -f "$STUB/board_$n.json" ]; then cat "$STUB/board_$n.json"
  else echo '{"data":{"repository":{"issue":{"projectItems":{"nodes":[]}}}}}'; fi
  exit 0 ;;
esac
f="$STUB/$(printf '%s' "$path" | tr '/?&=' '____').json"
[ -f "$f" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
if [ -n "$filter" ]; then jq -rc "$filter" "$f"; else cat "$f"; fi
SH
chmod +x "$tmp/bin/gh"
put() { printf '%s' "$2" > "$STUB/$(printf '%s' "$1" | tr '/?&=' '____').json"; }
issue() { # <n> <state> <reason> <status> <labels json> <body>
  put "repos/o/r/issues/$1" "$(jq -n --arg n "$1" --arg s "$2" --arg r "$3" --arg st "$4" --argjson l "$5" --arg b "$6" \
    '{number: ($n|tonumber), title: ("Ticket " + $n), state: $s, state_reason: (if $r == "" then null else $r end),
      closed_at: (if $s == "closed" then "2026-12-09T10:00:00Z" else null end), status: (if $st == "" then null else {name: $st} end),
      labels: [$l[] | {name: .}], assignees: [{login: "val"}], body: $b}')"
  put "repos/o/r/issues/$1/dependencies/blocked_by" '[]'
  put "repos/o/r/issues/$1/sub_issues?per_page=100" '[]'
}
board() { # <n> then pairs of <title> <status or "">
  local n="$1" nodes="[]"; shift
  while [ $# -ge 2 ]; do
    nodes="$(jq -c --arg t "$1" --arg s "$2" '. + [{project: {title: $t, closed: false}, fieldValueByName: (if $s == "" then null else {name: $s} end)}]' <<<"$nodes")"; shift 2
  done
  jq -n --argjson x "$nodes" '{data: {repository: {issue: {projectItems: {nodes: $x}}}}}' > "$STUB/board_$n.json"
}
git init -q "$tmp/clone" && git -C "$tmp/clone" remote add origin https://github.com/o/r.git
git -C "$tmp/clone" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "Add the export (o/r#6)"
git -C "$tmp/clone" update-ref refs/remotes/origin/main HEAD
git -C "$tmp/clone" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
sha="$(git -C "$tmp/clone" rev-parse HEAD)"; short="$(git -C "$tmp/clone" log -1 --format=%h)"

refined=$'## Why\nx\n\n## Done when\n- it works'
issue 5 open "" Todo '["P1"]' "$refined"
issue 6 open "" "In progress" '["P2"]' "$refined"
put "repos/o/r/actions/runs?head_sha=$sha&per_page=20" '{"workflow_runs":[{"conclusion":"success"},{"conclusion":"success"}]}'
issue 7 open "" Backlog '["decision"]' $'## Why\nx\n\n## Open questions\n- [ ] Cursor or offset paging?\n- [x] Which repo? — api\n\n## Decisions\n- [ ] not a question'
issue 8 closed completed Done '[]' "$refined"
issue 9 open "" Todo '["P0"]' "$refined"
put "repos/o/r/issues/9/dependencies/blocked_by" '[{"number":3,"state":"open","repository_url":"https://api.github.com/repos/o/r"},{"number":4,"state":"closed","repository_url":"https://api.github.com/repos/o/r"}]'
put "repos/o/r/issues/9/sub_issues?per_page=100" '[{"number":11,"state":"open","repository_url":"https://api.github.com/repos/o/r"},{"number":12,"state":"closed","repository_url":"https://api.github.com/repos/o/r"}]'
issue 10 open "" Todo '[]' "$refined"
# optivem/claude-skills#917: the blocker's kind picks the command: human, a decision, a stuck one, a Ready one.
issue 13 open "" Todo '[]' "$refined"
put "repos/o/r/issues/13/dependencies/blocked_by" '[{"number":20,"state":"open","repository_url":"https://api.github.com/repos/o/r","status":{"name":"Backlog"},"labels":[{"name":"human"}]},{"number":21,"state":"open","repository_url":"https://api.github.com/repos/o/r","status":{"name":"Backlog"},"labels":[{"name":"decision"}]},{"number":22,"state":"open","repository_url":"https://api.github.com/repos/o/r","status":{"name":"Backlog"},"labels":[{"name":"stuck"}]},{"number":23,"state":"open","repository_url":"https://api.github.com/repos/o/r","status":{"name":"Todo"},"labels":[]}]'
# an open implement run holds #10, unticked
put "repos/o/r/issues?state_open_labels_run_per_page_100" '[]'
put "repos/o/r/issues?state=open&labels=run&per_page=100" "$(jq -n '[{number: 90, title: "Implement run 2026-12-10", updated_at: "2026-12-10T09:00:00Z", labels: [{name: "run"}], body: "Kind: implement\n\n## Tickets\n- [ ] o/r#10 Ticket 10\n- [x] o/r#8 Ticket 8 - done abc"}]')"
# The run's last write: GraphQL is refused here (no stub), so run-ticket.sh reads its creation and comments over REST (#713).
put "repos/o/r/issues/90" '{"number":90,"created_at":"2026-12-10T08:00:00Z"}'
put "repos/o/r/issues/90/comments?per_page=100" '[{"created_at":"2026-12-10T09:00:00Z","updated_at":"2026-12-10T09:00:00Z"}]'

out="$(bash "$scripts/ticket-progress.sh" -C "$tmp/clone" '#5' o/r#6 7 o/r#8 o/r#9 o/r#10 2>&1 | tr -d '\r')"; rc=$?
ok "all read: exit 0 (got $rc)" "$rc"
has "ready: heading" "o/r#5 Ticket 5" "$out"
has "ready: state line" "  state: open · status: Todo · P1 · assignee: val" "$out"
has "ready: flow" $'o/r#5 Ticket 5\n  state: open · status: Todo · P1 · assignee: val\n  flow: ready\n  commits: none\n  blockers: none\n  sub-issues: none\n  open questions: none\n  Next: /optivem:implement o/r#5' "$out"
has "shipped: flow" "  flow: shipped, not verified ($short)" "$out"
has "shipped: commits with CI" "  commits: $short Add the export (o/r#6) (CI on $short: success)" "$out"
has "shipped: next" "  Next: /optivem:implement o/r#6 (verifies it and closes it)" "$out"
has "decision: waiting label, no priority" "  state: open · status: Backlog · no priority · assignee: val · waiting: decision" "$out"
has "decision: not refined" "  flow: not refined (no Done when)" "$out"
has "decision: one unanswered question" "  open questions: 1 unanswered: Cursor or offset paging?" "$out"
has "decision: next is refine" "  Next: /optivem:refine o/r#7" "$out"
has "closed: reason and date" "  state: closed completed 2026-12-09 · status: Done" "$out"
has "closed: done" "  flow: done" "$out"
has "closed: nothing next" "  Next: nothing, it is closed" "$out"
has "blocked: open blockers only" "  blockers: o/r#3" "$out"
hasnt "blocked: a closed blocker is left out" "o/r#3, o/r#4" "$out"
has "sub-issues: rollup with each state" $'  sub-issues: 1 / 2 done\n    o/r#11 open\n    o/r#12 closed\n  checklist: none' "$out"
hasnt "no board: no warning" "warning:" "$out"
hasnt "no board: nothing unread" "could not be read" "$out"
has "blocked: next waits for it" "  Next: wait for o/r#3 (or /optivem:refine o/r#3)" "$out"
kinds="$(bash "$scripts/ticket-progress.sh" -C "$tmp/clone" o/r#13 2>&1 | tr -d '\r')"
has "blocked: each kind names what can act on it (optivem/claude-skills#917)" "  Next: wait for o/r#20, o/r#21, o/r#22, o/r#23 (or /optivem:unblock o/r#20, /optivem:refine o/r#21 o/r#22, /optivem:implement o/r#23)" "$kinds"
has "live run: flow" "  flow: in progress in run o/r#90 (open)" "$out"
has "live run: next waits" "  Next: wait for run o/r#90 (/optivem:progress shows it)" "$out"
hasnt "no logs are read" "/logs" "$(cat "$STUB/calls")"

out="$(bash "$scripts/ticket-progress.sh" -C "$tmp/clone" o/r#404 o/r#5 x/y#1 2>&1 | tr -d '\r')"; rc=$?
ok "an unreadable ref: exit 1" "$([ "$rc" = 1 ] && echo 0 || echo 1)"
has "not found is reported" "o/r#404 cannot be read: HTTP 404" "$out"
has "the others are still shown" "o/r#5 Ticket 5" "$out"
has "another repo's commits are not read" "x/y#1 cannot be read" "$out"
out="$(bash "$scripts/ticket-progress.sh" -C "$tmp/clone" banana 2>&1)"; rc=$?
has "a bad ref is reported" "banana cannot be read: not a ticket ref" "$out"

# no refs: the tickets in progress (gh optivem tickets list inProgress)
echo "o/r#6 #6 Ticket 6" > "$STUB/tickets-list"
out="$(bash "$scripts/ticket-progress.sh" -C "$tmp/clone" 2>&1 | tr -d '\r')"
has "no refs: the in-progress ticket" "o/r#6 Ticket 6" "$out"
has "no refs: asks for this repo's tickets in progress" "optivem tickets list inProgress --repo o/r" "$(cat "$STUB/calls")"
rm "$STUB/tickets-list"; out="$(bash "$scripts/ticket-progress.sh" -C "$tmp/clone" 2>&1)"; rc=$?
ok "no refs, unreadable: exit 1" "$([ "$rc" = 1 ]; echo $?)"
has "no refs, unreadable: said, never none in progress" "could not read the tickets in progress" "$out"

# A closed parent: rollup, unticked checklist covered by its sub-issues, board warnings; open questions not counted.
steps=$'## Done when\n- it works\n\n## Steps\n- [ ] one\n- [x] two\n- [ ] three\n\n```\n- [ ] in a fence\n```\n\n## Open questions\n- [x] answered'
sub() { printf '{"number":%s,"state":"%s","state_reason":%s,"repository_url":"https://api.github.com/repos/o/r"}' "$@"; }
issue 20 closed completed Done '[]' "$steps"
put "repos/o/r/issues/20/sub_issues?per_page=100" "[$(sub 21 closed '"completed"'),$(sub 22 closed '"not_planned"')]"
board 20 Roadmap Todo Delivery Done Ideas ""
issue 23 closed completed Done '[]' "$steps"
issue 24 closed completed Done '[]' "$steps"
put "repos/o/r/issues/24/sub_issues?per_page=100" "[$(sub 25 open null),$(sub 21 closed '"completed"')]"
issue 26 open "" Todo '[]' "$refined"
board 26 Roadmap Done Delivery Todo
report() { bash "$scripts/ticket-progress.sh" -C "$tmp/clone" "$1" 2>&1 | tr -d '\r'; }
out="$(report o/r#20)"
has "closed parent: rollup" $'  sub-issues: 2 / 2 done\n    o/r#21 closed\n    o/r#22 closed not planned' "$out"
has "closed parent: checklist covered" "  checklist: 1 / 3 ticked (unticked, covered by the closed sub-issues)" "$out"
has "board: closed but Todo" "  warning: closed, but board Roadmap still says Todo" "$out"
has "board: closed with no status" "  warning: closed, but board Ideas has no status" "$out"
hasnt "board: a matching board is silent" "Delivery" "$out"
out="$(report o/r#23)"
has "closed, no sub-issues: counted" "  checklist: 1 / 3 ticked" "$out"
hasnt "closed, no sub-issues: no note" "covered" "$out"
hasnt "an open sub-issue: not covered" "covered" "$(report o/r#24)"
out="$(report o/r#26)"
has "board: open but Done" "  warning: open, but board Roadmap says Done" "$out"
hasnt "board: open and Todo is silent" "Delivery" "$out"

# Each failed read says so in the block.
echo "gh: Your token has not been granted the required scopes to execute this query. The 'projectItems' field requires one of the following scopes: ['read:project']" > "$STUB/board_20.err"
out="$(report o/r#20)"; rc=$?
ok "a failed board read keeps exit 0 (got $rc)" "$rc"
has "boards: missing scope is named" "  boards: could not be read: the token lacks the project scope (read:project" "$out"
hasnt "boards: missing scope, no warning" "warning:" "$out"
echo "gh: GraphQL is not available in this session (HTTP 403)" > "$STUB/board_20.err"
has "boards: GraphQL blocked" "  boards: could not be read: GitHub GraphQL is blocked in this session" "$(report o/r#20)"
echo "gh: HTTP 502" > "$STUB/board_20.err"
has "boards: another error" "  boards: could not be read: HTTP 502" "$(report o/r#20)"
rm "$STUB/board_20.err"
echo '{"data":{"repository":{"issue":{"projectItems":{"nodes":[{"project":null}]}}}}}' > "$STUB/board_20.json"
has "boards: a hidden board" "  boards: could not be read: GitHub did not return every board" "$(report o/r#20)"
rm "$STUB/repos_o_r_issues_20_sub_issues_per_page_100.json"
out="$(report o/r#20)"
has "sub-issues: a failed read is said" "  sub-issues: could not be read: HTTP 404" "$out"
hasnt "sub-issues: a failed read is not none" "sub-issues: none" "$out"
hasnt "sub-issues: a failed read, no covered note" "covered" "$out"

echo "ticket-progress: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
