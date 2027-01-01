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

case="inbox (optivem/claude-skills#788)"
echo '{"login": "me"}' > "$STUB_DIR/user.json"
# #101 tests, #102 code, #103 code you reviewed at an older commit (back), #104 tests you reviewed at its head (the author's move),
# #105 a draft code PR, #106 no label, #107 you reviewed it (older commit) with no label (back).
cat > "$STUB_DIR/pulls.json" <<'JSON'
[{"number": 101, "head": {"sha": "a1"}, "html_url": "https://github.com/o/r/pull/101", "labels": [{"name": "Tests"}], "title": "Tests PR", "draft": false},
 {"number": 102, "head": {"sha": "b1"}, "html_url": "https://github.com/o/r/pull/102", "labels": [{"name": "code"}], "title": "Code PR", "draft": false},
 {"number": 103, "head": {"sha": "c2"}, "html_url": "https://github.com/o/r/pull/103", "labels": [{"name": "code"}], "title": "Fixed PR", "draft": false},
 {"number": 104, "head": {"sha": "d1"}, "html_url": "https://github.com/o/r/pull/104", "labels": [{"name": "tests"}], "title": "Reviewed PR", "draft": false},
 {"number": 105, "head": {"sha": "e1"}, "html_url": "https://github.com/o/r/pull/105", "labels": [{"name": "code"}], "title": "Draft PR", "draft": true},
 {"number": 106, "head": {"sha": "f1"}, "html_url": "https://github.com/o/r/pull/106", "labels": [], "title": "Plain PR", "draft": false},
 {"number": 107, "head": {"sha": "g2"}, "html_url": "https://github.com/o/r/pull/107", "labels": [], "title": "Back plain", "draft": false}]
JSON
echo '[{"user": {"login": "other"}, "state": "APPROVED", "commit_id": "zz"}, {"user": {"login": "me"}, "state": "CHANGES_REQUESTED", "commit_id": "c1"}]' > "$STUB_DIR/reviews.103.json"
echo '[{"user": {"login": "me"}, "state": "APPROVED", "commit_id": "d1"}]' > "$STUB_DIR/reviews.104.json"
echo '[{"user": {"login": "me"}, "state": "COMMENTED", "commit_id": "g1"}]' > "$STUB_DIR/reviews.107.json"
for n in 101 102 106; do echo '[]' > "$STUB_DIR/reviews.$n.json"; done
run
has "inbox${tab}1${tab}back${tab}https://github.com/o/r/pull/103${tab}Fixed PR${tab}fixes pushed after your review${tab}re-review it, then approve or request changes"
has "inbox${tab}1${tab}back${tab}https://github.com/o/r/pull/107${tab}Back plain${tab}fixes pushed after your review${tab}re-review it, then approve or request changes"
has "inbox${tab}2${tab}human$tab#6${tab}Needs a person${tab}needs a person$tab/optivem:unblock o/r#6"
lacks "inbox${tab}3${tab}tests${tab}https://github.com/o/r/pull"
lacks "inbox${tab}4"
lacks "inbox${tab}1${tab}back${tab}https://github.com/o/r/pull/102"
# Stories (optivem/claude-skills#815): two in Tests In Review (the older first), one in Tests Approved, one in Code In Progress.
export STATUS_NOW=1796000000   # 2026-11-30T23:33:20Z
jq '. + [{"number": 61, "title": "Newer review", "body": "", "labels": [{"name": "status:tests-in-review"}], "updated_at": "2026-11-29T00:00:00Z", "assignees": []},
         {"number": 62, "title": "Older review", "body": "", "labels": [{"name": "Status:Tests-In-Review"}], "updated_at": "2026-11-20T00:00:00Z", "assignees": []},
         {"number": 63, "title": "Approved long", "body": "", "labels": [{"name": "status:tests-approved"}], "updated_at": "2026-11-10T00:00:00Z", "assignees": []},
         {"number": 64, "title": "Coding", "body": "", "labels": [{"name": "status:code-in-progress"}], "updated_at": "2026-11-01T00:00:00Z", "assignees": []}]' "$STUB_DIR/issues.json" > "$tmp/issues.story"
cp "$STUB_DIR/issues.json" "$tmp/issues.keep3"; cp "$tmp/issues.story" "$STUB_DIR/issues.json"
run
has "inbox${tab}3${tab}tests${tab}o/r#62${tab}Older review${tab}story tests waiting for your review on trunk${tab}review its tests, then approve them (Tests Approved)"
has "inbox${tab}3${tab}tests${tab}o/r#61${tab}Newer review${tab}story tests waiting for your review on trunk${tab}review its tests, then approve them (Tests Approved)"
ok "[$case] stories oldest first" "$([ "$(grep -P "^o/r\tinbox\t3" <<<"$out" | cut -f5 | tr '\n' ' ')" = "o/r#62 o/r#61 " ]; echo $?)"
has "story${tab}Tests In Review${tab}2"
has "story${tab}Tests Approved${tab}1"
has "story${tab}Code In Progress${tab}1"
has "story${tab}Done${tab}0"
has "story-waiting$tab#62${tab}Older review${tab}Tests In Review${tab}10d"
has "story-waiting$tab#63${tab}Approved long${tab}Tests Approved${tab}20d"
lacks "story-waiting$tab#61"
lacks "story-waiting$tab#64"
cp "$repo/.claude/optivem.json" "$tmp/settings.keep3"; jq '. + {storyWaitDays: 15}' "$tmp/settings.keep3" > "$repo/.claude/optivem.json"
run; lacks "story-waiting$tab#62"; has "story-waiting$tab#63${tab}Approved long${tab}Tests Approved${tab}20d"
cp "$tmp/settings.keep3" "$repo/.claude/optivem.json"; cp "$tmp/issues.keep3" "$STUB_DIR/issues.json"; unset STATUS_NOW; run
lacks "inbox${tab}5"
lacks "inbox${tab}2${tab}human$tab#11"
ok "[$case] ranked order, one pass" "$([ "$(grep -P "^o/r\tinbox\t[0-9]" <<<"$out" | cut -f3 | tr '\n' ' ')" = "1 1 2 " ]; echo $?)"
jq '. + {inbox: {readyBuffer: 5}}' "$repo/.claude/optivem.json" > "$tmp/inbox.json"; cp "$repo/.claude/optivem.json" "$tmp/settings.keep2"; cp "$tmp/inbox.json" "$repo/.claude/optivem.json"
run; has "inbox${tab}5${tab}refine${tab}o/r${tab}refine more tickets${tab}only 4 of 5 refined (Todo) tickets ready${tab}/optivem:refine o/r"
cp "$tmp/settings.keep2" "$repo/.claude/optivem.json"
rm -f "$STUB_DIR/pulls.json"
run; has "inbox${tab}error${tab}could not list the open pull requests"
has "inbox${tab}2${tab}human$tab#6${tab}Needs a person${tab}needs a person$tab/optivem:unblock o/r#6"
rm -f "$STUB_DIR/user.json"

# The pipelines, read by gh optivem actions status (optivem/claude-skills#901); actionsStatusCommand is an override.
printf '{"homeRepo": "none"}\n' > "$repo/.claude/optivem.json"
actions() { printf '{"repos":[{"repo":"o/r","errors":[%s],"workflows":[%s]}]}' "$1" "$2" > "$STUB_DIR/actions.json"; }
wf() { printf '{"role":"pipeline","file":"%s","name":"%s","enabled":true,"state":"%s","conclusion":null,"url":"u-%s","at":%s,"waiting":%s%s}' "$1" "$1" "$2" "$1" "$3" "${4:-null}" "${5:-}"; }
case="pipelines pass"; actions "" "$(wf ci pass '"t"'),$(wf new none null)"; run; has "pipeline${tab}pass"
case="pipelines none"; actions "" ""; run; has "pipeline${tab}none"
case="pipelines red and waiting"
actions "" "$(wf ci fail '"t"' null ',"tracking":["o/r#3","o/x#4"]'),$(wf qa fail '"t"' null ',"tracking":[]'),$(wf odd fail '"t"' null ',"trackingError":"HTTP 403"'),$(wf rel waiting '"t"' '{"environment":"prod","hours":30,"url":"w"}')"
run; has "pipeline${tab}fail${tab}ci${tab}u-ci${tab}tracked${tab}o/r#3,o/x#4"; has "pipeline${tab}fail${tab}qa${tab}u-qa${tab}untracked"
has "pipeline${tab}fail${tab}odd${tab}u-odd${tab}tracking-unknown${tab}HTTP 403"; has "pipeline${tab}waiting${tab}rel${tab}w${tab}prod${tab}30h"; lacks "pipeline${tab}pass"
case="pipelines not read whole"; actions '"could not read the last run of qa: HTTP 500","could not list the runs waiting for approval: HTTP 403"' "$(wf ci pass '"t"')"
run; has "pipeline${tab}error${tab}could not read the last run of qa: HTTP 500"; has "pipeline${tab}error${tab}could not list the runs waiting for approval: HTTP 403"; lacks "pipeline${tab}pass"
case="gh-optivem too old"; export STUB_GHO_VERSION=v1.18.1; run; unset STUB_GHO_VERSION
ok "[$case] an error line with the upgrade command" "$(grep "^o/r${tab}pipeline${tab}error${tab}" <<<"$out" | grep -qF 'gh extension upgrade optivem'; echo $?)"; lacks "pipeline${tab}pass"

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
rm -f "$tmp/waits.log"; LEFT=100 bash "$scripts/status.sh" -C "$repo" --scope >/dev/null 2>&1
ok "[$case] a low allowance is checked before the repo loop (optivem/claude-skills#1106)" "$(grep -q 'allowance low (100 calls left)' "$tmp/waits.log"; echo $?)"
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

echo "status: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
