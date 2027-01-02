#!/usr/bin/env bash
# Tests for scripts/status.sh with a stubbed `gh` (on PATH): the counts per native issue status (optivem/claude-skills#259), the waiting list, the post-close stability line and the last implement run. No network. Run: bash scripts/tests/status.test.sh
# More cases: status-inbox.test.sh, status-stages.test.sh; the shared set-up: status-lib.sh.
# Also named, so that run.sh selects this part for them: run-ticket.sh, run-ticket.test.sh.
set -uo pipefail
. "$(dirname "$0")/status-lib.sh"

case=native
: > "$STUB_DIR/calls.log"
run; ok "[$case] exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
has "source${tab}native"
has "status${tab}Backlog${tab}backlog${tab}5"
has "status${tab}Todo${tab}ready${tab}4"
has "ready$tab#2${tab}Add export"
has "ready$tab#6${tab}Needs a person"
has "ready$tab#1${tab}Fix login"
lacks "ready$tab#4"
has "status${tab}In progress${tab}inProgress${tab}0"
has "status${tab}In review${tab}inReview${tab}1"
has "in-review$tab#9${tab}Stale label CRLF"   # trunk-based: not waiting on you (optivem/claude-skills#1103)
has "status${tab}(intake)$tab-${tab}1"
has "blocked$tab#1${tab}Fix login${tab}o/r#3,o/other#9${tab}blocked${tab}unrefined"
lacks "blocked$tab#2"
ok "[$case] blockers read in one batched query, no per-issue call (optivem/claude-skills#697)" \
  "$([ "$(grep -c '^graphql$' "$STUB_DIR/calls.log")" -eq 1 ] && ! grep -q dependencies "$STUB_DIR/calls.log"; echo $?)"
case="--blocked (optivem/claude-skills#893)"
: > "$STUB_DIR/calls.log"
out="$(bash "$scripts/status.sh" -C "$repo" --blocked 2>"$tmp/err")"; rc=$?
ok "[$case] exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "[$case] only the blocked line (got: $out)" "$([ "$out" = "o/r${tab}blocked$tab#1${tab}Fix login${tab}o/r#3,o/other#9${tab}blocked${tab}unrefined" ]; echo $?)"
ok "[$case] no pipeline, pull request or stability call: the list and the blocker query only (got: $(cat "$STUB_DIR/calls.log"))" \
  "$([ "$(cat "$STUB_DIR/calls.log")" = "$(printf 'repos/o/r/issues?state=open&per_page=100\ngraphql')" ]; echo $?)"
mv "$STUB_DIR/issues.json" "$tmp/issues.keep"
out="$(bash "$scripts/status.sh" -C "$repo" --blocked 2>"$tmp/err")"
has "error${tab}could not list the open issues"
mv "$tmp/issues.keep" "$STUB_DIR/issues.json"
case="blocked clears"
cp "$STUB_DIR/graphql.json" "$tmp/graphql.keep"
sed 's/"OPEN"/"CLOSED"/g' "$tmp/graphql.keep" > "$STUB_DIR/graphql.json"
run; lacks "blocked$tab#1"
case="blocked: GraphQL refused, REST per issue"
rm -f "$STUB_DIR/graphql.json"
run; has "blocked$tab#1${tab}Fix login${tab}o/r#3,o/other#9${tab}blocked${tab}unrefined"
cp "$tmp/graphql.keep" "$STUB_DIR/graphql.json"
case="blocked: the chain rule and the Ready vs unrefined split (optivem/claude-skills#743)"
# Only o/r#2 (Todo) blocks: a chain, waiting on a Ready ticket.
cat > "$STUB_DIR/graphql.json" <<'JSON'
{"data": {"repository": {"i1": {"blockedBy": {"nodes": [{"number": 2, "state": "OPEN", "repository": {"nameWithOwner": "o/r"}, "labels": {"nodes": []}}]}}}}}
JSON
run; has "blocked$tab#1${tab}Fix login${tab}o/r#2${tab}chain${tab}ready"
# o/r#6 is Todo but a human ticket: blocked, though waiting on a Ready ticket.
cat > "$STUB_DIR/graphql.json" <<'JSON'
{"data": {"repository": {"i1": {"blockedBy": {"nodes": [{"number": 6, "state": "OPEN", "repository": {"nameWithOwner": "o/r"}, "labels": {"nodes": [{"name": "human"}]}}]}}}}}
JSON
run; has "blocked$tab#1${tab}Fix login${tab}o/r#6${tab}blocked${tab}ready"
# o/r#3 is in Backlog: blocked, waiting on an unrefined ticket.
cat > "$STUB_DIR/graphql.json" <<'JSON'
{"data": {"repository": {"i1": {"blockedBy": {"nodes": [{"number": 3, "state": "OPEN", "repository": {"nameWithOwner": "o/r"}, "labels": {"nodes": []}}]}}}}}
JSON
run; has "blocked$tab#1${tab}Fix login${tab}o/r#3${tab}blocked${tab}unrefined"
cp "$tmp/graphql.keep" "$STUB_DIR/graphql.json"
case="stuck chains and cycles (optivem/claude-skills#745)"
run; has "stuck-chain$tab#1${tab}Fix login${tab}o/r#3${tab}in Backlog"
cp "$STUB_DIR/issues.json" "$tmp/issues.keep"
# o/r#21 waits on o/r#22 (Todo, fresh), which waits on o/r#24 (Todo, no update since 2020): stuck, the root o/r#24.
# o/r#25 and o/r#26 wait on each other: a cycle. o/r#27 waits on o/r#28 (Todo, fresh): not stuck.
fresh="$(date -u -d '-1 day' +%Y-%m-%dT%H:%M:%SZ)"
cat > "$STUB_DIR/issues.json" <<JSON
[{"number": 21, "title": "Top", "body": "", "issue_dependencies_summary": {"blocked_by": 1}, "status": {"name": "Backlog"}, "updated_at": "$fresh", "labels": [], "assignees": []},
 {"number": 22, "title": "Middle", "body": "", "issue_dependencies_summary": {"blocked_by": 1}, "status": {"name": "Todo"}, "updated_at": "$fresh", "labels": [], "assignees": []},
 {"number": 24, "title": "Root", "body": "", "status": {"name": "Todo"}, "updated_at": "2020-01-01T00:00:00Z", "labels": [], "assignees": []},
 {"number": 25, "title": "A", "body": "", "issue_dependencies_summary": {"blocked_by": 1}, "status": {"name": "Backlog"}, "updated_at": "$fresh", "labels": [], "assignees": []},
 {"number": 26, "title": "B", "body": "", "issue_dependencies_summary": {"blocked_by": 1}, "status": {"name": "Todo"}, "updated_at": "$fresh", "labels": [], "assignees": []},
 {"number": 27, "title": "Fine", "body": "", "issue_dependencies_summary": {"blocked_by": 1}, "status": {"name": "Backlog"}, "updated_at": "$fresh", "labels": [], "assignees": []},
 {"number": 28, "title": "Moving", "body": "", "status": {"name": "In progress"}, "updated_at": "$fresh", "labels": [], "assignees": []}]
JSON
node() { printf '{"blockedBy": {"nodes": [{"number": %s, "state": "OPEN", "repository": {"nameWithOwner": "o/r"}, "labels": {"nodes": []}, "updatedAt": "%s"}]}}' "$1" "$2"; }
printf '{"data": {"repository": {"i21": %s, "i22": %s, "i25": %s, "i26": %s, "i27": %s}}}' "$(node 22 "$fresh")" "$(node 24 2020-01-01T00:00:00Z)" \
  "$(node 26 "$fresh")" "$(node 25 "$fresh")" "$(node 28 "$fresh")" > "$STUB_DIR/graphql.json"
run
ok "[$case] a quiet root two links down: stuck, the root named" "$(grep -qE "^o/r${tab}stuck-chain${tab}#21${tab}Top${tab}o/r#24${tab}no update for [0-9]+ days$" <<<"$out"; echo $?)"
ok "[$case] the middle ticket too" "$(grep -qE "^o/r${tab}stuck-chain${tab}#22${tab}Middle${tab}o/r#24${tab}no update for [0-9]+ days$" <<<"$out"; echo $?)"
has "cycle${tab}o/r#25 -> o/r#26 -> o/r#25"
ok "[$case] a cycle is reported once" "$([ "$(grep -c "${tab}cycle${tab}" <<<"$out")" = 1 ]; echo $?)"
lacks "stuck-chain$tab#27"
mkdir -p "$repo/.claude"; cp "$repo/.claude/optivem.json" "$tmp/settings.keep"
jq '. + {triage: {stuckChainDays: 1000000}}' "$tmp/settings.keep" > "$repo/.claude/optivem.json"
run; lacks "stuck-chain$tab#21"
cp "$tmp/settings.keep" "$repo/.claude/optivem.json"
cp "$tmp/issues.keep" "$STUB_DIR/issues.json"; cp "$tmp/graphql.keep" "$STUB_DIR/graphql.json"
case="stuck since (optivem/claude-skills#717)"
# o/r#31 stuck since its Stuck: comment 6 h ago (a later plain comment doesn't count): over the 4 h default. o/r#32 stuck, no
# comments readable: since its last update 2 h ago, ok. o/r#33 stuck but deferred: no line.
export STATUS_NOW="$(date -u -d 2026-12-10T12:00:00Z +%s)"
cat > "$STUB_DIR/issues.json" <<'JSON'
[{"number": 31, "title": "Old stuck", "body": "", "status": {"name": "Backlog"}, "updated_at": "2026-12-10T11:00:00Z", "labels": [{"name": "Stuck"}], "assignees": []},
 {"number": 32, "title": "New stuck", "body": "", "status": {"name": "Backlog"}, "updated_at": "2026-12-10T10:00:00Z", "labels": [{"name": "stuck"}], "assignees": []},
 {"number": 33, "title": "Deferred stuck", "body": "", "status": {"name": "Backlog"}, "updated_at": "2026-12-10T10:00:00Z", "labels": [{"name": "stuck"}, {"name": "deferred"}], "assignees": []}]
JSON
echo '[{"body": "Not refined: no Done when", "created_at": "2026-12-09T12:00:00Z"}, {"body": "Stuck: the gate failed twice", "created_at": "2026-12-10T06:00:00Z"}, {"body": "a note", "created_at": "2026-12-10T11:00:00Z"}]' > "$STUB_DIR/comments.31.json"
run
has "stuck$tab#31${tab}Old stuck${tab}6h${tab}over$tab/optivem:refine o/r#31"
has "stuck$tab#32${tab}New stuck${tab}2h${tab}ok$tab/optivem:refine o/r#32"
lacks "stuck$tab#33"
jq '. + {stuckFlagHours: 8}' "$tmp/settings.keep" > "$repo/.claude/optivem.json"
run; has "stuck$tab#31${tab}Old stuck${tab}6h${tab}ok$tab/optivem:refine o/r#31"
cp "$tmp/settings.keep" "$repo/.claude/optivem.json"
unset STATUS_NOW
cp "$tmp/issues.keep" "$STUB_DIR/issues.json"
case=native
has "last-run$tab#40${tab}open${tab}2/3${tab}Implement run 2026-12-01"
has "run${tab}o/r#50${tab}1/2${tab}stale${tab}refine${tab}9h${tab}Refine run"
has "run-item${tab}o/r#50${tab}open${tab}o/r#6${tab}Import"
STUB_RUNS_FAIL=1 run; has "run${tab}error${tab}optivem: could not list the open run tickets of o/r"
run
lacks "priority"
waiting

echo "status: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
