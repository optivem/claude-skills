# Shared set-up of the status*.test.sh files of status.sh (not a test itself): the temporary folder, the stubs and the helpers.
# The cases are split over several files so they run side by side (optivem/claude-skills#1135). Source it first.
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
tab=$'\t'

export HOME="$tmp/home"; mkdir -p "$HOME"   # no user settings
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH"
export OPTIVEM_GH_SLEEP=true OPTIVEM_GH_WAIT_LOG="$tmp/waits.log"
unset OPTIVEM_GH_PACE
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
if [ "$1" = optivem ]; then
  [ "$2" != --version ] || { echo "gh-optivem ${STUB_GHO_VERSION:-v1.19.0}"; exit; }
  cat "$STUB_DIR/actions.json"; exit "$(jq '.repos[0].errors | if . == [] then 0 else 1 end' "$STUB_DIR/actions.json" | tr -d '\r')"
fi
case "$*" in "api rate_limit"*) echo "${LEFT:-5000} 0"; exit 0 ;; esac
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
  user) f="$STUB_DIR/user.json" ;;
  repos/*/pulls\?*) f="$STUB_DIR/pulls.json" ;;
  repos/*/pulls/*/reviews*) f="$STUB_DIR/reviews.$(sed -nE 's#.*/pulls/([0-9]+)/reviews.*#\1#p' <<<"$path").json" ;;
  repos/*/issues/events\?*) f="$STUB_DIR/events.json" ;;
  repos/*/issues/1/dependencies/blocked_by) f="$STUB_DIR/blockers.json" ;;
  repos/*/issues/*/comments*) f="$STUB_DIR/comments.$(sed -nE 's#.*/issues/([0-9]+)/comments.*#\1#p' <<<"$path").json" ;;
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

