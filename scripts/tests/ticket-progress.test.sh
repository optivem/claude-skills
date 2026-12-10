#!/usr/bin/env bash
# Tests for scripts/ticket-progress.sh (optivem/claude-skills#649) with `gh` stubbed by path: state, status, priority,
# waiting labels, flow (ready, not refined, in a live run, shipped not verified, done), commits with CI, blockers,
# sub-issues, open questions, the Next line, an unreadable ref reported (exit 1, the others still shown), and no refs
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
filter="" path=""
shift
while [ $# -gt 0 ]; do
  case "$1" in --jq) filter="$2"; shift 2 ;; -H|-X|-f|-F) shift 2 ;; --paginate) shift ;; *) path="$1"; shift ;; esac
done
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
  put "repos/o/r/issues/$1/sub_issues" '[]'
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
put "repos/o/r/issues/9/sub_issues" '[{"number":11,"state":"open","repository_url":"https://api.github.com/repos/o/r"},{"number":12,"state":"closed","repository_url":"https://api.github.com/repos/o/r"}]'
issue 10 open "" Todo '[]' "$refined"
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
has "sub-issues: open of total" "  sub-issues: 1 open of 2: o/r#11" "$out"
has "blocked: next waits for it" "  Next: wait for o/r#3 (or /optivem:unblock)" "$out"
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

# no refs: the tickets in progress (board.sh list inProgress reads the open list)
put "repos/o/r/issues" "$(jq -n '[{number: 6, title: "Ticket 6", state: "open", labels: [{name:"P2"}], assignees: [], status: {name: "In progress"}, body: "x"}, {number: 5, title: "Ticket 5", state: "open", labels: [], assignees: [], status: {name: "Todo"}, body: "x"}]')"
out="$(bash "$scripts/ticket-progress.sh" -C "$tmp/clone" 2>&1 | tr -d '\r')"
has "no refs: the in-progress ticket" "o/r#6 Ticket 6" "$out"
hasnt "no refs: not the ready one" "o/r#5 Ticket 5" "$out"

echo "ticket-progress: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
