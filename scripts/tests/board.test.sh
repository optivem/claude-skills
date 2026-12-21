#!/usr/bin/env bash
# Tests for board.sh on native issue statuses (optivem/claude-skills#259) with `gh` stubbed: `list <status> --json`
# (one JSON object per line with labels, assignees, updated_at, priority, workable, not_before and status, by priority
# then oldest), the text output, `list intake` (Backlog plus no status), `move` (PATCH status with the API version
# header), `get`, roles and names mapping, `position` a no-op. No network. Run: bash scripts/tests/board.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
# Windows jq.exe ends its output lines with CRLF (optivem/claude-skills#274): strip the CR.
jq() { command jq "$@" | tr -d '\r'; }
export HOME="$tmp/home"; mkdir -p "$HOME" "$tmp/bin" "$tmp/clone"
export PATH="$tmp/bin:$PATH" STUB_LOG="$tmp/calls"
git -C "$tmp/clone" init -q && git -C "$tmp/clone" remote add origin https://github.com/o/r.git

# gh stub: the REST issue list (the caller's --jq applied), one issue read, a PATCH; every call logged.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_LOG"
filter="" path=""
while [ $# -gt 0 ]; do case "$1" in --jq) filter="$2"; shift 2 ;; repos/*) path="$1"; shift ;; *) shift ;; esac; done
case "$path" in
  repos/o/r/issues) ;;
  repos/o/r/issues/20/parent) echo '{"number":21,"state":"open","repository_url":"https://api.github.com/repos/o/r"}' | jq -r "${filter:-.}"; exit 0 ;;
  repos/o/r/issues/22/parent) echo '{"number":4,"state":"open","repository_url":"https://api.github.com/repos/o/r"}' | jq -r "${filter:-.}"; exit 0 ;;
  repos/o/r/issues/24/parent) echo '{"number":9,"state":"closed","repository_url":"https://api.github.com/repos/o/r"}' | jq -r "${filter:-.}"; exit 0 ;;
  repos/o/r/issues/23/parent) echo 'gh: Server Error (HTTP 500)' >&2; exit 1 ;;
  repos/o/r/issues/30/sub_issues) echo '[{"state":"open","status":{"name":"Todo"}},{"state":"open","status":{"name":"Todo"},"issue_dependencies_summary":{"blocked_by":1}},{"state":"open","status":{"name":"In progress"}},{"state":"closed","status":{"name":"Done"}}]' | jq -r "${filter:-.}"; exit 0 ;;
  repos/o/r/issues/*/sub_issues) echo '[]' | jq -r "${filter:-.}"; exit 0 ;;
  repos/o/r/issues/*/parent) echo 'gh: Not Found (HTTP 404)' >&2; exit 1 ;;
  repos/o/r/issues/21) echo '{"status":{"name":"Backlog"}}' | jq -r "${filter:-.}"; exit 0 ;;
  repos/o/r/issues/2[0234]) echo '{}' | jq -r "${filter:-.}"; exit 0 ;;
  repos/o/r/issues/4) echo '{"status":{"name":"In progress"}}' | jq -r "${filter:-.}"; exit 0 ;;
  repos/o/r/issues/1) echo '{}' | jq -r "${filter:-.}"; exit 0 ;;
  *) echo "gh stub: unexpected path: $path" >&2; exit 1 ;;
esac
cat <<'JSON' | jq -r "$filter"
[
 {"number":1,"title":"plain","author_association":"MEMBER","body":"Not before: v3.0.0","status":{"name":"Todo"},"labels":[],"assignees":[],"created_at":"2026-01-01T00:00:00Z","updated_at":"2026-11-01T00:00:00Z"},
 {"number":2,"title":"urgent","author_association":"MEMBER","status":{"name":"Todo"},"labels":[{"name":"P0"}],"assignees":[{"login":"someone"}],"created_at":"2026-03-01T00:00:00Z","updated_at":"2026-11-02T00:00:00Z"},
 {"number":3,"title":"a PR","author_association":"MEMBER","status":{"name":"Todo"},"labels":[],"assignees":[],"pull_request":{},"created_at":"2026-01-01T00:00:00Z","updated_at":"2026-11-03T00:00:00Z"},
 {"number":4,"title":"deferred","author_association":"MEMBER","status":{"name":"Todo"},"labels":[{"name":"Deferred"}],"assignees":[],"created_at":"2026-02-01T00:00:00Z","updated_at":"2026-11-04T00:00:00Z"},
 {"number":5,"title":"human","author_association":"MEMBER","status":{"name":"Todo"},"labels":[{"name":"human"}],"assignees":[],"created_at":"2026-04-01T00:00:00Z","updated_at":"2026-11-05T00:00:00Z"},
 {"number":6,"title":"decision","author_association":"MEMBER","status":{"name":"Todo"},"labels":[{"name":"Decision"}],"assignees":[],"created_at":"2026-05-01T00:00:00Z","updated_at":"2026-11-06T00:00:00Z"},
 {"number":7,"title":"stale label","author_association":"MEMBER","body":"## Decisions\n- No longer a decision","status":{"name":"Todo"},"labels":[{"name":"decision"}],"assignees":[],"created_at":"2026-06-01T00:00:00Z","updated_at":"2026-11-07T00:00:00Z"},
 {"number":8,"title":"Implement run","author_association":"MEMBER","status":{"name":"Todo"},"labels":[{"name":"run"}],"assignees":[],"created_at":"2026-06-02T00:00:00Z","updated_at":"2026-11-08T00:00:00Z"},
 {"number":9,"title":"in backlog","author_association":"MEMBER","status":{"name":"Backlog"},"labels":[],"assignees":[],"created_at":"2026-06-03T00:00:00Z","updated_at":"2026-11-09T00:00:00Z"},
 {"number":10,"title":"no status","author_association":"NONE","status":null,"labels":[],"assignees":[],"created_at":"2026-06-04T00:00:00Z","updated_at":"2026-11-10T00:00:00Z"},
 {"number":12,"title":"Pipeline red: supply-chain","author_association":"NONE","user":{"login":"github-actions[bot]"},"body":"<!-- pipeline-bug state=open -->\nrun","status":{"name":"Todo"},"labels":[],"assignees":[],"created_at":"2026-07-01T00:00:00Z","updated_at":"2026-11-12T00:00:00Z"},
 {"number":13,"title":"split parent","author_association":"MEMBER","status":{"name":"Todo"},"labels":[{"name":"P3"}],"assignees":[],"sub_issues_summary":{"total":3,"completed":1},"created_at":"2026-01-01T00:00:00Z","updated_at":"2026-11-13T00:00:00Z"},
 {"number":30,"title":"Epic with work","author_association":"MEMBER","status":{"name":"In review"},"labels":[{"name":"epic"},{"name":"P1"}],"assignees":[],"sub_issues_summary":{"total":4,"completed":1},"created_at":"2026-02-01T00:00:00Z","updated_at":"2026-11-30T00:00:00Z"},
 {"number":31,"title":"Epic not split","author_association":"MEMBER","status":{"name":"In review"},"labels":[{"name":"Epic"},{"name":"P0"}],"assignees":[],"created_at":"2026-03-01T00:00:00Z","updated_at":"2026-11-30T00:00:00Z"},
 {"number":11,"title":"working","author_association":"MEMBER","status":{"name":"In progress"},"labels":[],"assignees":[],"created_at":"2026-06-05T00:00:00Z","updated_at":"2026-11-11T00:00:00Z"}
]
JSON
SH
chmod +x "$tmp/bin/gh"
# expand-parent.sh stub (optivem/claude-skills#805): prints $tmp/expand.txt (the `parent <epic>: <refs>` lines);
# $tmp/expand-fail makes it fail.
cat > "$tmp/bin/expand-parent.sh" <<SH
#!/usr/bin/env bash
[ ! -f "$tmp/expand-fail" ] || exit 1
cat "$tmp/expand.txt" 2>/dev/null
exit 0
SH
export OPTIVEM_EXPAND_PARENT_SH="$tmp/bin/expand-parent.sh"

ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; fi; }
b() { bash "$scripts/board.sh" -C "$tmp/clone" "$@"; }

out="$(b list ready --json 2>"$tmp/err")"; rc=$?
ok "json: exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "json: only Todo, PR and run ticket dropped" "$(jq -e -s 'length == 8 and all(type == "object") and all(.status == "Todo")' <<<"$out" >/dev/null; echo $?)"
ok "json: order P0, then P2 oldest" "$([ "$(jq -r .number <<<"$out" | tr '\n' ' ')" = '2 1 4 5 6 7 12 13 ' ]; echo $?)"
ok "json: fields carried" "$(jq -e -s '.[0].priority == "P0" and .[0].assignees == ["someone"] and .[0].updated_at == "2026-11-02T00:00:00Z" and (.[0].labels | index("P0")) and .[0].ref == "o/r#2"' <<<"$out" >/dev/null; echo $?)"
ok "json: workable false when assigned, deferred, human or decision; true for a stale decision label (#7) and a bot-filed pipeline Bug (#12)" "$([ "$(jq -r 'select(.workable) | .number' <<<"$out" | tr '\n' ' ')" = '1 7 12 ' ]; echo $?)"
ok "json: not_before from the body, else null; no body carried" "$(jq -e -s 'map([.number, .not_before]) == [[2, null], [1, "3.0.0"], [4, null], [5, null], [6, null], [7, null], [12, null], [13, null]] and all(has("body") | not)' <<<"$out" >/dev/null; echo $?)"
ok "json: the status filter is not sent to the API (it is ignored there)" "$(! grep -q 'status=' "$STUB_LOG"; echo $?)"
ok "json: the API version header is sent" "$(grep -q 'X-GitHub-Api-Version: 2026-03-10' "$STUB_LOG"; echo $?)"
ok "json: a pipeline Bug filed by the Actions bot is not outside and is workable (#706)" "$(b list ready --json 2>/dev/null | jq -e -s '.[] | select(.number == 12) | .outside == false and .workable == true' >/dev/null; echo $?)"
ok "json: a parent with open sub-issues is not workable, marked parent (#708)" "$(b list ready --json 2>/dev/null | jq -e -s '(.[] | select(.number == 13) | .parent == true and .open_sub_issues == 2 and .workable == false) and (.[] | select(.number == 1) | .parent == false and .open_sub_issues == 0)' >/dev/null; echo $?)"
out="$(b list ready 2>&1)"
ok "text output" "$([ "$(head -1 <<<"$out")" = 'o/r#2 #2 urgent' ]; echo $?)"
out="$(b list Todo 2>&1)"
ok "a native name works as the status" "$([ "$(head -1 <<<"$out")" = 'o/r#2 #2 urgent' ]; echo $?)"
out="$(b list 'in progress' 2>&1)"
ok "names match in any case" "$([ "$out" = 'o/r#11 #11 working' ]; echo $?)"

out="$(b list intake --json 2>"$tmp/err")"; rc=$?
ok "intake: exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "intake: Backlog plus no status" "$([ "$(jq -r .number <<<"$out" | tr '\n' ' ')" = '9 10 ' ]; echo $?)"
ok "intake: an outside author is not workable" "$(jq -e -s '.[1].outside == true and .[1].workable == false and .[1].status == null' <<<"$out" >/dev/null; echo $?)"

: > "$STUB_LOG"
out="$(b move '#1' inProgress 2>"$tmp/err")"; rc=$?
ok "move: exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "move: prints the ref and status" "$([ "$out" = 'o/r#1 In progress' ]; echo $?)"
ok "move: PATCH status with the header" "$(grep -q -- '-H X-GitHub-Api-Version: 2026-03-10 -X PATCH repos/o/r/issues/1 -f status=In progress' "$STUB_LOG"; echo $?)"
ok "move: no parent (404) is no parent line" "$(grep -q 'repos/o/r/issues/1/parent' "$STUB_LOG" && [ "$(wc -l <<<"$out")" -eq 1 ]; echo $?)"
out="$(BOARD_DRY_RUN=1 b move o/r#1 ready 2>&1)"
ok "move dry run: prints, sends nothing" "$(grep -q 'dry run: .*status=Todo' <<<"$out" && [ "$(grep -c PATCH "$STUB_LOG")" -eq 1 ]; echo $?)"

# A parent follows its children (optivem/claude-skills#708).
: > "$STUB_LOG"
out="$(b move o/r#20 inProgress 2>"$tmp/err")"; rc=$?
ok "parent: exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "parent: a Backlog parent moves to In progress with its child" "$([ "$out" = $'o/r#20 In progress\nparent o/r#21 In progress' ] && grep -q 'PATCH repos/o/r/issues/21 -f status=In progress' "$STUB_LOG"; echo $?)"
: > "$STUB_LOG"
out="$(b move o/r#22 inProgress 2>&1)"
ok "parent: one already In progress is left as is" "$([ "$out" = 'o/r#22 In progress' ] && ! grep -q 'PATCH repos/o/r/issues/4 ' "$STUB_LOG"; echo $?)"
: > "$STUB_LOG"
out="$(b move o/r#24 inProgress 2>&1)"
ok "parent: a closed parent is left as is" "$([ "$out" = 'o/r#24 In progress' ] && [ "$(grep -c PATCH "$STUB_LOG")" -eq 1 ]; echo $?)"
: > "$STUB_LOG"
out="$(b move o/r#20 ready 2>&1)"
ok "parent: a move to another status never reads the parent" "$([ "$out" = 'o/r#20 Todo' ] && ! grep -q '/parent' "$STUB_LOG"; echo $?)"
out="$(b move o/r#23 inProgress 2>&1)"; rc=$?
ok "parent: an unreadable parent (HTTP 500) is an error, not a skip" "$([ "$rc" -eq 1 ] && grep -q 'could not read its parent' <<<"$out"; echo $?)"
b move 1 inQa >/dev/null 2>"$tmp/err"; rc=$?
ok "move: an old role is an error naming the statuses" "$([ "$rc" -eq 1 ] && grep -q 'Backlog, Todo, In progress, In review, Done' "$tmp/err"; echo $?)"
out="$(b get 4 2>&1)"
ok "get: the status name" "$([ "$out" = 'In progress' ]; echo $?)"
out="$(b get 1 2>&1)"
ok "get: none set is an empty line" "$([ -z "$out" ]; echo $?)"
b position 1 >/dev/null 2>&1; ok "position: a no-op, exit 0" "$?"
b move x ready --json >/dev/null 2>&1; ok "--json only for list" "$([ $? -eq 2 ]; echo $?)"
b find >/dev/null 2>&1; ok "find is gone (usage)" "$([ $? -eq 2 ]; echo $?)"

# epics (optivem/claude-skills#803, #804): an epic is never workable; board epics is the roadmap.
out="$(b list 'in review' --json 2>/dev/null)"
ok "epic: labelled epic (any case) is workable false" "$(jq -e -s 'length == 2 and all(.workable == false)' <<<"$out" >/dev/null; echo $?)"
out="$(b epics 2>"$tmp/err")"; rc=$?
ok "epics: exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "epics: by priority; an unsplit epic reads 0 / 0, not split yet" "$([ "$(head -1 <<<"$out")" = 'o/r#31 P0 Epic not split | 0 / 0, not split yet' ]; echo $?)"
ok "epics: progress, ready, in progress and blocked counts; the in-flight epic marked" "$([ "$(sed -n 2p <<<"$out")" = 'o/r#30 P1 Epic with work | 1 / 4 done | 1 ready | 1 in progress | 1 blocked | in flight' ] && [ "$(wc -l <<<"$out")" -eq 2 ]; echo $?)"
out="$(b epics o/r --json 2>&1)"
ok "epics --json: one object per epic with counts" "$(jq -e -s 'length == 2 and .[1].ref == "o/r#30" and .[1].ready == 1 and .[1].in_progress == 1 and .[1].blocked == 1 and .[1].total == 4 and .[0].total == 0' <<<"$out" >/dev/null; echo $?)"
ok "epics --json: in_flight only on the epic with a sub-issue in progress" "$(jq -e -s '.[1].in_flight == true and .[0].in_flight == false' <<<"$out" >/dev/null; echo $?)"

# The in-flight epic first (optivem/claude-skills#805). Ready by priority, then oldest: #2 P0, #1, #4, #5, #6, #7, #12, #13 P3.
# Epic #31 (P0) holds #4; epic #30 (P1) holds #12 and #11, which is In progress: #30 is in flight, so #12 takes the
# epic place of #4 and #4 takes #12's; the tickets outside any epic keep their priority places.
printf 'parent o/r#31: o/r#4\nparent o/r#30: o/r#12, o/r#11\n' > "$tmp/expand.txt"
out="$(b list ready 2>&1 | cut -d' ' -f2 | tr '\n' ' ')"
ok "in-flight epic: its sub-issue before another epic's, the others by priority (got: $out)" "$([ "$out" = '#2 #1 #12 #5 #6 #7 #4 #13 ' ]; echo $?)"
out="$(b list ready --json 2>&1)"
ok "in-flight epic --json: epic, in_flight and order" "$(jq -e -s 'map(select(.number == 12))[0] | .epic == "o/r#30" and .in_flight == true and .order == 3' <<<"$out" >/dev/null && jq -e -s 'map(select(.number == 4))[0] | .epic == "o/r#31" and .in_flight == false and .order == 7' <<<"$out" >/dev/null && jq -e -s 'map(select(.number == 2))[0] | .epic == null and .order == 1' <<<"$out" >/dev/null; echo $?)"
printf 'parent o/r#31: o/r#12\nparent o/r#30: o/r#4\n' > "$tmp/expand.txt"
out="$(b list ready 2>&1 | cut -d' ' -f2 | tr '\n' ' ')"
ok "no epic in flight: priority, then oldest (got: $out)" "$([ "$out" = '#2 #1 #4 #5 #6 #7 #12 #13 ' ]; echo $?)"
printf 'parent o/r#31: o/r#4\nparent o/r#30: o/r#12, o/r#11\n' > "$tmp/expand.txt"; touch "$tmp/expand-fail"
out="$(b list ready 2>&1 | cut -d' ' -f2 | tr '\n' ' ')"
ok "sub-issues unreadable: priority, then oldest (got: $out)" "$([ "$out" = '#2 #1 #4 #5 #6 #7 #12 #13 ' ]; echo $?)"
rm -f "$tmp/expand-fail" "$tmp/expand.txt"

# A busy repo (optivem/claude-skills#845): over 32k characters of epic members go to jq as a file, never as an argument,
# so Windows' command-line limit never drops the list ("Argument list too long").
{ printf 'parent o/r#31: o/r#4\nparent o/r#30: o/r#12, o/r#11\n'; for i in $(seq 2000 2999); do printf 'parent o/r#%s: o/r#%s, o/r#%s\n' "$i" "$((i + 5000))" "$((i + 6000))"; done; } > "$tmp/expand.txt"
ok "busy repo: the members are over 32k characters" "$([ "$(wc -c < "$tmp/expand.txt")" -gt 32768 ]; echo $?)"
out="$(b list ready 2>"$tmp/err" | cut -d' ' -f2 | tr '\n' ' ')"
ok "busy repo: the in-flight epic still orders its sub-issue first (got: $out)" "$([ "$out" = '#2 #1 #12 #5 #6 #7 #4 #13 ' ]; echo $?)"
ok "busy repo: no argument-list error" "$(! grep -q "Argument list too long" "$tmp/err"; echo $?)"
rm -f "$tmp/expand.txt"

# A stalled gh call (optivem/claude-skills#861): a gh that never answers ends at OPTIVEM_GH_TIMEOUT with a message
# that names the repo and the call, never a silent hang and never an empty list.
mkdir -p "$tmp/stall"; printf '#!/usr/bin/env bash\nexec sleep 30\n' > "$tmp/stall/gh"; chmod +x "$tmp/stall/gh"
t0="$(date +%s)"
out="$(PATH="$tmp/stall:$PATH" OPTIVEM_GH_TIMEOUT=2 timeout 20 bash "$scripts/board.sh" -C "$tmp/clone" list inProgress --json 2>"$tmp/err")"; rc=$?
took=$(( $(date +%s) - t0 ))
ok "stalled gh: fails within the limit, not after the outer 20 s (rc $rc, ${took}s)" "$([ "$rc" -ne 0 ] && [ "$took" -lt 15 ]; echo $?)"
ok "stalled gh: no list printed" "$([ -z "$out" ]; echo $?)"
ok "stalled gh: names the repo and the call (got: $(cat "$tmp/err"))" "$(grep -q 'gh timed out after 2s (o/r): gh api .*repos/o/r/issues' "$tmp/err"; echo $?)"

echo "board: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
