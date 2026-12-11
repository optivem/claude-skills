#!/usr/bin/env bash
# Tests for scripts/status.sh with a stubbed `gh` (on PATH): the counts per native issue status (optivem/claude-skills#259), the waiting list, the post-close stability line and the last implement run. No network. Run: bash scripts/tests/status.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
tab=$'\t'

export HOME="$tmp/home"; mkdir -p "$HOME"   # no user settings
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH"
export OPTIVEM_RUN_TICKET_SH="$tmp/bin/run-ticket.sh"
# run-ticket.sh stub (its own tests: scripts/tests/run-ticket.test.sh): `runs` prints one stale run with one item.
cat > "$tmp/bin/run-ticket.sh" <<'SH'
#!/usr/bin/env bash
[ -z "${STUB_RUNS_FAIL:-}" ] || { echo "optivem: could not list the open run tickets of o/r" >&2; exit 1; }
printf 'run\to/r#50\t1/2\tstale\trefine\t9h\tRefine run\nitem\to/r#50\topen\to/r#6\tImport\n'
SH

# gh stub: answers `gh api [...] <path> [--jq <filter>]` from $STUB_DIR/issues.json and search.json.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
path="" filter=""
while [ $# -gt 0 ]; do
  case "$1" in
    --jq) filter="$2"; shift 2 ;;
    -X|-f|-F|-H) shift 2 ;;
    api|--paginate) shift ;;
    *) [ -n "$path" ] || path="$1"; shift ;;
  esac
done
echo "$path" >> "$STUB_DIR/calls.log"
case "$path" in
  graphql) f="$STUB_DIR/graphql.json" ;;
  repos/*/issues/events\?*) f="$STUB_DIR/events.json" ;;
  repos/*/issues/1/dependencies/blocked_by) f="$STUB_DIR/blockers.json" ;;
  repos/*/issues\?state=all*) f="$STUB_DIR/all.json" ;;
  repos/*/issues\?*) f="$STUB_DIR/issues.json" ;;
  search/issues*) f="$STUB_DIR/search.json" ;;
  *) echo "gh stub: unexpected path $path" >&2; exit 1 ;;
esac
[ -f "$f" ] || exit 1
if [ -n "$filter" ]; then jq -r "$filter" "$f"; else cat "$f"; fi
SH
chmod +x "$tmp/bin/gh"

# A clone of o/r with its own settings.
repo="$tmp/repo"
mkdir -p "$repo/.claude"
git -C "$repo" init -q
git -C "$repo" remote add origin https://github.com/o/r.git
cat > "$repo/.claude/optivem.json" <<'JSON'
{"actionsStatusCommand": "echo ok"}
JSON

# Open issues: #1 P1, #2 P0 assigned, #3 a decision (P2), #4 decision P3, #5 deferred (P2), #6 human P1; #11 decision and
# human (one line), #12 open questions but no decision label (none), #13 deferred, decision and human (deferred only); #7 is a PR; #10 is a run ticket (optivem/claude-skills#597): not counted.
cat > "$STUB_DIR/issues.json" <<'JSON'
[
 {"number": 1, "title": "Fix login", "body": "", "issue_dependencies_summary": {"blocked_by": 2}, "status": {"name": "Todo"}, "created_at": "2026-01-03T00:00:00Z", "labels": [{"name": "P1"}], "assignees": []},
 {"number": 2, "title": "Add export", "body": null, "status": {"name": "todo"}, "created_at": "2026-01-02T00:00:00Z", "labels": [{"name": "P0"}], "assignees": [{"login": "a"}]},
 {"number": 3, "title": "Decide: storage", "body": "", "status": {"name": "Backlog"}, "labels": [], "assignees": []},
 {"number": 4, "title": "Talk it over", "body": "", "status": {"name": "Todo"}, "created_at": "2026-01-01T00:00:00Z", "labels": [{"name": "decision"}, {"name": "p3"}], "assignees": []},
 {"number": 5, "title": "Later", "body": "", "status": {"name": "Backlog"}, "labels": [{"name": "deferred"}], "assignees": []},
 {"number": 6, "title": "Needs a person", "body": "", "status": {"name": "Todo"}, "created_at": "2026-01-05T00:00:00Z", "labels": [{"name": "human"}, {"name": "P1"}], "assignees": []},
 {"number": 8, "title": "Stale label LF", "body": "## Decisions (2026-12-07)\n- No longer a decision", "labels": [{"name": "Decision"}, {"name": "P3"}], "assignees": []},
 {"number": 9, "title": "Stale label CRLF", "status": {"name": "In review"}, "body": "## Decisions\r\n- No longer a decision\r\n", "labels": [{"name": "decision"}, {"name": "P3"}], "assignees": []},
 {"number": 11, "title": "Pick a queue", "body": "", "status": {"name": "Backlog"}, "labels": [{"name": "decision"}, {"name": "human"}], "assignees": []},
 {"number": 12, "title": "Open questions only", "body": "## Open questions\n- [ ] which?\n## Decisions\n- [ ] unticked", "status": {"name": "Backlog"}, "labels": [], "assignees": []},
 {"number": 13, "title": "Parked decision", "body": "", "status": {"name": "Backlog"}, "labels": [{"name": "Deferred"}, {"name": "decision"}, {"name": "human"}], "assignees": []},
 {"number": 10, "title": "Refine run 2026-12-09", "body": "", "labels": [{"name": "Run"}, {"name": "P0"}], "assignees": []},
 {"number": 7, "title": "A pull request", "body": "", "labels": [], "assignees": [], "pull_request": {}}
]
JSON
cat > "$STUB_DIR/blockers.json" <<'JSON'
[{"number": 3, "state": "open", "repository_url": "https://api.github.com/repos/o/r"},
 {"number": 9, "state": "open", "repository_url": "https://api.github.com/repos/o/other"},
 {"number": 4, "state": "closed", "repository_url": "https://api.github.com/repos/o/r"}]
JSON
# The same blockers from the batched GraphQL query (optivem/claude-skills#697).
cat > "$STUB_DIR/graphql.json" <<'JSON'
{"data": {"repository": {"i1": {"blockedBy": {"nodes": [
  {"number": 3, "state": "OPEN", "repository": {"nameWithOwner": "o/r"}},
  {"number": 9, "state": "OPEN", "repository": {"nameWithOwner": "o/other"}},
  {"number": 4, "state": "CLOSED", "repository": {"nameWithOwner": "o/r"}}]}}}}}
JSON
cat > "$STUB_DIR/search.json" <<'JSON'
{"items": [{"number": 40, "state": "open", "title": "Implement run 2026-12-01", "body": "- [x] a\n- [ ] b\n- [X] c"}]}
JSON
printf 'PVTI_1 #1 Fix login\nPVTI_3 #3 Decide: storage\n' > "$STUB_DIR/board-backlog.txt"
printf 'PVTI_2 #2 Add export\nPVTI_6 #6 Needs a person\n' > "$STUB_DIR/board-ready.txt"
printf 'PVTI_9 o/other#9 Other repo\n' > "$STUB_DIR/board-inReview.txt"

run() { out="$(bash "$scripts/status.sh" -C "$repo" 2>"$tmp/err")"; rc=$?; }
ok() {  # $1 description, $2 condition result
  if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; fi
}
has() { grep -qxF "o/r$tab$1" <<<"$out"; ok "[$case] has: $1" $?; }
lacks() { ! grep -qF "o/r$tab$1" <<<"$out"; ok "[$case] lacks: $1" $?; }
waiting() {
  has "waiting${tab}decision$tab#3${tab}Decide: storage"
  has "waiting${tab}decision$tab#4${tab}Talk it over"
  has "deferred$tab#5${tab}Later"
  lacks "waiting${tab}deferred"
  has "waiting${tab}decision$tab#11${tab}Pick a queue"
  lacks "waiting${tab}human$tab#11"
  lacks "waiting${tab}decision$tab#12"
  has "deferred$tab#13${tab}Parked decision"
  lacks "waiting${tab}decision$tab#13"
  lacks "waiting${tab}human$tab#13"
  lacks "waiting${tab}decision$tab#9"
  ok "[$case] one waiting line per ticket (optivem/claude-skills#669)" "$([ -z "$(awk -F'\t' '$1 == "o/r" && $2 == "waiting" { print $4 }' <<<"$out" | sort | uniq -d)" ]; echo $?)"
  has "waiting${tab}human$tab#6${tab}Needs a person"
  lacks "waiting${tab}decision$tab#8"
  lacks "waiting${tab}decision$tab#9"
  has "pipeline${tab}custom${tab}echo ok"
}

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
has "waiting${tab}review$tab#9${tab}Stale label CRLF"
has "status${tab}(intake)$tab-${tab}1"
has "blocked$tab#1${tab}Fix login${tab}o/r#3,o/other#9${tab}blocked${tab}unrefined"
lacks "blocked$tab#2"
ok "[$case] blockers read in one batched query, no per-issue call (optivem/claude-skills#697)" \
  "$([ "$(grep -c '^graphql$' "$STUB_DIR/calls.log")" -eq 1 ] && ! grep -q dependencies "$STUB_DIR/calls.log"; echo $?)"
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
case=native
has "last-run$tab#40${tab}open${tab}2/3${tab}Implement run 2026-12-01"
has "run${tab}o/r#50${tab}1/2${tab}stale${tab}refine${tab}9h${tab}Refine run"
has "run-item${tab}o/r#50${tab}open${tab}o/r#6${tab}Import"
STUB_RUNS_FAIL=1 run; has "run${tab}error${tab}optivem: could not list the open run tickets of o/r"
run
lacks "priority"
waiting

case="homeRepo none"
printf '{"actionsStatusCommand": "echo ok", "homeRepo": "none"}\n' \
  > "$repo/.claude/optivem.json"
run; ok "[$case] exit 0 (got $rc)" "$rc"
lacks "last-run"

case="repeated --repo"
repo2="$tmp/repo2"; mkdir -p "$repo2"; git -C "$repo2" init -q; git -C "$repo2" remote add origin https://github.com/o/r2.git
repo3="$tmp/repo3"; mkdir -p "$repo3"; git -C "$repo3" init -q; git -C "$repo3" remote add origin https://github.com/o/r3.git
out="$(bash "$scripts/status.sh" -C "$repo" --repo r --repo o/r2 2>"$tmp/err")"; rc=$?
ok "[$case] exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
grep -q "^o/r2${tab}source" <<<"$out"; ok "[$case] second repo is counted" $?
! grep -q "^o/r3${tab}" <<<"$out"; ok "[$case] a repo not named is left out" $?
bash "$scripts/status.sh" -C "$repo" --repo r --repo nope >/dev/null 2>"$tmp/err"; rc=$?
ok "[$case] an unknown repo fails (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
grep -q "no repo 'nope'" "$tmp/err"; ok "[$case] the error names it" $?

case="issues unreadable"
mv "$STUB_DIR/issues.json" "$STUB_DIR/issues.off"
run; ok "[$case] exit 0 (got $rc)" "$rc"
has "error${tab}could not list the open issues"


case="--scope"
export OPTIVEM_REPOS_FILE=testscope.json
bash "$scripts/status.sh" -C "$repo" --scope >/dev/null 2>"$tmp/err"; rc=$?
ok "[$case] no scope file fails (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
echo '{"repos": ["repo3", "repo2"]}' > "$repo2/$OPTIVEM_REPOS_FILE"
out="$(bash "$scripts/status.sh" -C "$repo" --scope 2>"$tmp/err")"; rc=$?
ok "[$case] exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "[$case] the file order is kept (r3 before r2)" "$([ "$(grep -n "^o/r3${tab}" <<<"$out" | head -1 | cut -d: -f1)" -lt "$(grep -n "^o/r2${tab}" <<<"$out" | head -1 | cut -d: -f1)" ]; echo $?)"
ok "[$case] each repo's lines stay together although the repos are read in parallel (optivem/home#51)" "$([ "$(grep -n "^o/r3${tab}" <<<"$out" | tail -1 | cut -d: -f1)" -lt "$(grep -n "^o/r2${tab}" <<<"$out" | head -1 | cut -d: -f1)" ]; echo $?)"
! grep -q "^o/r${tab}" <<<"$out"; ok "[$case] an unlisted repo is left out" $?
unset OPTIVEM_REPOS_FILE

# Post-close stability (optivem/claude-skills#504): tickets closed in the last 7 days, reopened since, and pipeline
# Bugs filed in those days naming one of them.
case="stability"
ago() { date -u -d "$1 days ago" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-"$1"d +%Y-%m-%dT%H:%M:%SZ; }
mv "$STUB_DIR/issues.off" "$STUB_DIR/issues.json"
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

echo "status: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
