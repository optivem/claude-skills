#!/usr/bin/env bash
# Tests for scripts/status.sh: post-close stability and --stages
# (the other cases: status.test.sh). Run: bash scripts/tests/status-stages.test.sh
# Also named, so that run.sh selects this part for them: run-ticket.sh, run-ticket.test.sh.
set -uo pipefail
. "$(dirname "$0")/status-lib.sh"

# Post-close stability (optivem/claude-skills#504): tickets closed in the last 7 days, reopened since, and pipeline
# Bugs filed in those days naming one of them.
case="stability"
ago() { date -u -d "$1 days ago" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-"$1"d +%Y-%m-%dT%H:%M:%SZ; }
cat > "$STUB_DIR/events.json" <<JSON
[
 {"event": "closed", "created_at": "$(ago 2)", "issue": {"number": 10}},
 {"event": "reopened", "created_at": "$(ago 1)", "issue": {"number": 10}},
 {"event": "closed", "created_at": "$(ago 3)", "issue": {"number": 11}},
 {"event": "closed", "created_at": "$(ago 10)", "issue": {"number": 12}},
 {"event": "reopened", "created_at": "$(ago 1)", "issue": {"number": 12}},
 {"event": "closed", "created_at": "$(ago 1)", "issue": {"number": 13, "pull_request": {}}},
 {"event": "labeled", "created_at": "$(ago 1)", "issue": {"number": 14}}
]
JSON
cat > "$STUB_DIR/all.json" <<JSON
[
 {"number": 20, "title": "Pipeline red: ci on main", "created_at": "$(ago 1)", "body": "Commit abc1234 (o/r#11)"},
 {"number": 21, "title": "Pipeline red: ci", "created_at": "$(ago 1)", "body": "Commit names #12"},
 {"number": 22, "title": "Pipeline red: lint", "created_at": "$(ago 1)", "body": "Commit names #110"},
 {"number": 23, "title": "Not a pipeline bug", "created_at": "$(ago 1)", "body": "names #11"},
 {"number": 24, "title": "Pipeline red: e2e", "created_at": "$(ago 1)", "body": "names o/other#11"}
]
JSON
run; ok "[$case] exit 0 (got $rc)" "$rc"
has "stability${tab}2${tab}1${tab}1${tab}#10,#20"
echo '[]' > "$STUB_DIR/events.json"; echo '[]' > "$STUB_DIR/all.json"
run; has "stability${tab}0${tab}0${tab}0${tab}"
rm -f "$STUB_DIR/events.json"
run; has "stability${tab}error${tab}could not read the issue events"

# A busy repo (optivem/claude-skills#830): over 32k characters of events go to jq as a file, never as an argument, so
# Windows' command-line limit never drops the block ("Argument list too long").
{ echo '['; for i in $(seq 1000 1799); do printf '{"event": "closed", "created_at": "%s", "issue": {"number": %s}},\n' "$(ago 2)" "$i"; done
  printf '{"event": "closed", "created_at": "%s", "issue": {"number": 11}}]\n' "$(ago 3)"; } > "$STUB_DIR/events.json"
ok "[$case] the events are over 32k characters" "$([ "$(jq -c '.[] | {e: .event, n: .issue.number, t: .created_at}' "$STUB_DIR/events.json" | wc -c)" -gt 32768 ]; echo $?)"
run; ok "[$case] busy repo: exit 0 (got $rc)" "$rc"
has "stability${tab}801${tab}0${tab}0${tab}"
ok "[$case] busy repo: no error" "$(! grep -q "Argument list too long" "$tmp/err" 2>/dev/null; echo $?)"
# A jq failure in the block stops the script, naming the step, never a silently partial report.
real_jq="$(command -v jq)"
printf '#!/usr/bin/env bash\ncase " $* " in *" --slurpfile ev "*) echo "jq: error: boom" >&2; exit 5 ;; esac\nexec "%s" "$@"\n' "$real_jq" > "$tmp/bin/jq"; chmod +x "$tmp/bin/jq"
out="$(bash "$scripts/status.sh" -C "$repo" 2>"$tmp/err")"; rc=$?
rm -f "$tmp/bin/jq"
ok "[$case] a jq failure: exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
ok "[$case] a jq failure: the step is named on stderr and in the report" "$(grep -q "the stability step failed for o/r (jq): jq: error: boom" "$tmp/err" && grep -q "stability${tab}error${tab}jq failed in the stability step" <<<"$out"; echo $?)"

# --stages (optivem/claude-skills#1035): every open ticket in one stage, and the tickets created and closed.
case="stages"
cp "$STUB_DIR/issues.json" "$STUB_DIR/issues.keep"
cat > "$STUB_DIR/issues.json" <<'JSON'
[
 {"number": 1, "title": "Refine me", "status": {"name": "Backlog"}, "labels": []},
 {"number": 2, "title": "No status", "labels": []},
 {"number": 3, "title": "Stuck one", "status": {"name": "In progress"}, "labels": [{"name": "stuck"}]},
 {"number": 4, "title": "Code me", "status": {"name": "Todo"}, "labels": []},
 {"number": 5, "title": "Being coded", "status": {"name": "In progress"}, "labels": []},
 {"number": 6, "title": "Pushed", "status": {"name": "In review"}, "labels": [{"name": "human"}]},
 {"number": 7, "title": "Blocked one", "status": {"name": "Todo"}, "labels": [], "issue_dependencies_summary": {"blocked_by": 1}},
 {"number": 8, "title": "Not yet", "status": {"name": "Todo"}, "labels": [], "body": "Not before: 2999-01-01"},
 {"number": 9, "title": "Person", "status": {"name": "Backlog"}, "labels": [{"name": "human"}]},
 {"number": 10, "title": "Decide: storage", "status": {"name": "Backlog"}, "labels": []},
 {"number": 11, "title": "Waits for the reporter", "status": {"name": "In progress"}, "labels": [{"name": "stuck"}, {"name": "pending-verification"}]},
 {"number": 12, "title": "Later", "status": {"name": "Todo"}, "labels": [{"name": "deferred"}, {"name": "human"}]},
 {"number": 13, "title": "Parent", "status": {"name": "Backlog"}, "labels": [], "sub_issues_summary": {"total": 2, "completed": 1}},
 {"number": 14, "title": "Subs all closed", "status": {"name": "Todo"}, "labels": [], "sub_issues_summary": {"total": 2, "completed": 2}},
 {"number": 15, "title": "Run", "labels": [{"name": "run"}]}
]
JSON
cat > "$STUB_DIR/all.json" <<'JSON'
[
 {"number": 1, "created_at": "2026-03-02T00:00:00Z", "closed_at": null, "labels": []},
 {"number": 30, "created_at": "2026-01-01T00:00:00Z", "closed_at": "2026-03-01T00:00:00Z", "labels": []},
 {"number": 31, "created_at": "2026-03-03T00:00:00Z", "closed_at": "2026-03-04T00:00:00Z", "labels": []},
 {"number": 32, "created_at": "2026-03-03T00:00:00Z", "closed_at": null, "labels": [], "pull_request": {}},
 {"number": 15, "created_at": "2026-03-03T00:00:00Z", "closed_at": null, "labels": [{"name": "run"}]}
]
JSON
out="$(bash "$scripts/status.sh" -C "$repo" --stages --since 2026-03-01 2>"$tmp/err")"; rc=$?
ok "[$case] exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
for want in 'can be refined 3' 'ready to code 2' 'in progress 1' 'in review 1' 'blocked 2' 'human 1' \
  'waiting on a decision or information 2' 'deferred 1' 'parent 1' 'total 14'; do
  grep -q "^| ${want% *} | ${want##* } |" <<<"$out"; ok "[$case] ${want% *}: ${want##* }" $?
done
grep -qxF 'Since 2026-03-01: 2 created, 2 closed (no change)' <<<"$out"; ok "[$case] created and closed" $?
ok "[$case] only the table" "$(! grep -q "^o/r$tab" <<<"$out"; echo $?)"
mv "$STUB_DIR/all.json" "$STUB_DIR/all.off"
out="$(bash "$scripts/status.sh" -C "$repo" --stages 2>"$tmp/err")"
ok "[$case] an unreadable list is named" "$(grep -qxF 'Incomplete, not fully counted: o/r' <<<"$out"; echo $?)"
bash "$scripts/status.sh" -C "$repo" --since 2026-03-01 >/dev/null 2>&1; ok "[$case] --since needs --stages" "$([ $? -eq 2 ]; echo $?)"
mv "$STUB_DIR/issues.keep" "$STUB_DIR/issues.json"

echo "status-stages: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
