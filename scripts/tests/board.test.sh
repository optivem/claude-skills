#!/usr/bin/env bash
# Tests for `board.sh list <status> --json` (optivem/claude-skills#180) with `gh` stubbed, in label mode and board
# mode: one JSON object per line with labels, assignees, updated_at, priority, workable and not_before (the body's
# `Not before:` version, optivem/claude-skills#220); the default text output
# is unchanged. No network. Run: bash scripts/tests/board.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
# Windows jq.exe ends its output lines with CRLF, which breaks the string comparisons below (optivem/claude-skills#274): strip the CR
# (pipefail keeps `jq -e`'s exit status).
jq() { command jq "$@" | tr -d '\r'; }
export HOME="$tmp/home"; mkdir -p "$HOME" "$tmp/bin" "$tmp/clone"
export PATH="$tmp/bin:$PATH"
git -C "$tmp/clone" init -q && git -C "$tmp/clone" remote add origin https://github.com/o/r.git

# gh stub: REST issue list (the caller's --jq applied) and the two GraphQL reads of board mode.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
filter="" path="" graphql=0 all="$*"
while [ $# -gt 0 ]; do case "$1" in --jq) filter="$2"; shift 2 ;; graphql) graphql=1; shift ;; repos/*) path="$1"; shift ;; *) shift ;; esac; done
if [ "$graphql" -eq 1 ]; then
  case "$all" in
    *projectsV2*) echo '{"data":{"repository":{"projectsV2":{"nodes":[{"id":"P1","number":1,"title":"B","url":"u","closed":false,"owner":{"login":"o"},"field":{"id":"F1","options":[{"id":"O1","name":"Ready"},{"id":"O2","name":"Backlog"}]}}]}}}}' ;;
    *) cat <<'JSON'
{"data":{"node":{"items":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[
 {"id":"PVTI_a","fieldValueByName":{"name":"Ready"},"content":{"number":7,"title":"mine","authorAssociation":"MEMBER","body":"**Not before** 2.7.0","state":"OPEN","createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-02-01T00:00:00Z","repository":{"nameWithOwner":"o/r"},"labels":{"nodes":[{"name":"P1"}]},"assignees":{"nodes":[]}}},
 {"id":"PVTI_b","fieldValueByName":{"name":"Ready"},"content":{"number":3,"title":"other repo","authorAssociation":"MEMBER","state":"OPEN","createdAt":"2026-01-02T00:00:00Z","updatedAt":"2026-02-02T00:00:00Z","repository":{"nameWithOwner":"o/x"},"labels":{"nodes":[{"name":"deferred"}]},"assignees":{"nodes":[{"login":"someone"}]}}},
 {"id":"PVTI_h","fieldValueByName":{"name":"Ready"},"content":{"number":11,"title":"human","authorAssociation":"MEMBER","state":"OPEN","createdAt":"2026-01-04T00:00:00Z","updatedAt":"2026-02-04T00:00:00Z","repository":{"nameWithOwner":"o/r"},"labels":{"nodes":[{"name":"human"}]},"assignees":{"nodes":[]}}},
 {"id":"PVTI_d","fieldValueByName":{"name":"Ready"},"content":{"number":12,"title":"decision","authorAssociation":"MEMBER","state":"OPEN","createdAt":"2026-01-05T00:00:00Z","updatedAt":"2026-02-05T00:00:00Z","repository":{"nameWithOwner":"o/r"},"labels":{"nodes":[{"name":"decision"}]},"assignees":{"nodes":[]}}},
 {"id":"PVTI_r","fieldValueByName":{"name":"Ready"},"content":{"number":13,"title":"Refine run","authorAssociation":"MEMBER","state":"OPEN","createdAt":"2026-01-06T00:00:00Z","updatedAt":"2026-02-06T00:00:00Z","repository":{"nameWithOwner":"o/r"},"labels":{"nodes":[{"name":"Run"}]},"assignees":{"nodes":[]}}},
 {"id":"PVTI_c","fieldValueByName":{"name":"Backlog"},"content":{"number":9,"title":"not ready","authorAssociation":"MEMBER","state":"OPEN","createdAt":"2026-01-03T00:00:00Z","updatedAt":"2026-02-03T00:00:00Z","repository":{"nameWithOwner":"o/r"},"labels":{"nodes":[]},"assignees":{"nodes":[]}}}]}}}}
JSON
    ;;
  esac
  exit 0
fi
case "$path" in
  repos/o/r/labels*) printf '%s\n' "status: backlog" "status: ready" "status: in-progress"; exit 0 ;;
  repos/o/r/issues) ;;
  *) echo "gh stub: unexpected path: $path" >&2; exit 1 ;;
esac
cat <<'JSON' | jq -r "$filter"
[
 {"number":1,"title":"plain","author_association":"MEMBER","body":"Not before: v3.0.0","labels":[{"name":"status: ready"}],"assignees":[],"created_at":"2026-01-01T00:00:00Z","updated_at":"2026-11-01T00:00:00Z"},
 {"number":2,"title":"urgent","author_association":"MEMBER","labels":[{"name":"status: ready"},{"name":"P0"}],"assignees":[{"login":"someone"}],"created_at":"2026-03-01T00:00:00Z","updated_at":"2026-11-02T00:00:00Z"},
 {"number":3,"title":"a PR","author_association":"MEMBER","labels":[{"name":"status: ready"}],"assignees":[],"pull_request":{},"created_at":"2026-01-01T00:00:00Z","updated_at":"2026-11-03T00:00:00Z"},
 {"number":4,"title":"deferred","author_association":"MEMBER","labels":[{"name":"status: ready"},{"name":"Deferred"}],"assignees":[],"created_at":"2026-02-01T00:00:00Z","updated_at":"2026-11-04T00:00:00Z"},
 {"number":5,"title":"human","author_association":"MEMBER","labels":[{"name":"status: ready"},{"name":"human"}],"assignees":[],"created_at":"2026-04-01T00:00:00Z","updated_at":"2026-11-05T00:00:00Z"},
 {"number":6,"title":"decision","author_association":"MEMBER","labels":[{"name":"status: ready"},{"name":"Decision"}],"assignees":[],"created_at":"2026-05-01T00:00:00Z","updated_at":"2026-11-06T00:00:00Z"},
 {"number":7,"title":"stale label","author_association":"MEMBER","body":"## Decisions\n- No longer a decision","labels":[{"name":"status: ready"},{"name":"decision"}],"assignees":[],"created_at":"2026-06-01T00:00:00Z","updated_at":"2026-11-07T00:00:00Z"},
 {"number":8,"title":"Implement run","author_association":"MEMBER","labels":[{"name":"status: ready"},{"name":"run"}],"assignees":[],"created_at":"2026-06-02T00:00:00Z","updated_at":"2026-11-08T00:00:00Z"}
]
JSON
SH
chmod +x "$tmp/bin/gh"

ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; fi; }

# Label mode.
export OPTIVEM_STATUS_SOURCE=labels
out="$(bash "$scripts/board.sh" -C "$tmp/clone" list ready --json 2>"$tmp/err")"; rc=$?
ok "label json: exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "label json: every line an object, PR dropped" "$(jq -e -s 'length == 6 and all(type == "object")' <<<"$out" >/dev/null; echo $?)"
ok "label json: order P0, P2 oldest, then" "$([ "$(jq -r .number <<<"$out" | tr '\n' ' ')" = '2 1 4 5 6 7 ' ]; echo $?)"
ok "label json: fields carried" "$(jq -e -s '.[0].priority == "P0" and .[0].assignees == ["someone"] and .[0].updated_at == "2026-11-02T00:00:00Z" and (.[0].labels | index("P0")) and .[0].ref == "o/r#2"' <<<"$out" >/dev/null; echo $?)"
ok "label json: workable false when assigned, deferred, human or decision; true for a decision label whose ## Decisions say No longer a decision (#7)" "$([ "$(jq -r 'select(.workable) | .number' <<<"$out" | tr '\n' ' ')" = '1 7 ' ]; echo $?)"
ok "label json: human and decision explicitly workable false" "$([ "$(jq -r 'select(.number == 5 or .number == 6) | .workable' <<<"$out" | tr '\n' ' ')" = 'false false ' ]; echo $?)"
ok "label json: not_before from the body, else null; no body carried" "$(jq -e -s 'map([.number, .not_before]) == [[2, null], [1, "3.0.0"], [4, null], [5, null], [6, null], [7, null]] and all(has("body") | not)' <<<"$out" >/dev/null; echo $?)"
ok "label json: the run ticket (#8, optivem/claude-skills#597) is left out" "$([ -z "$(jq -r 'select(.number == 8) | .number' <<<"$out")" ]; echo $?)"
out="$(bash "$scripts/board.sh" -C "$tmp/clone" list ready 2>&1)"
ok "label text output unchanged" "$([ "$(head -1 <<<"$out")" = 'o/r#2 #2 urgent' ]; echo $?)"

# Board mode.
export OPTIVEM_STATUS_SOURCE=board
out="$(bash "$scripts/board.sh" -C "$tmp/clone" list ready --json 2>"$tmp/err")"; rc=$?
ok "board json: exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "board json: only the Ready items, in board order" "$([ "$(jq -r .item <<<"$out" | tr '\n' ' ')" = 'PVTI_a PVTI_b PVTI_h PVTI_d ' ]; echo $?)"
ok "board json: fields carried" "$(jq -e -s '.[0].priority == "P1" and .[0].ref == "o/r#7" and .[1].ref == "o/x#3" and .[1].assignees == ["someone"] and .[1].updated_at == "2026-02-02T00:00:00Z"' <<<"$out" >/dev/null; echo $?)"
ok "board json: workable false when assigned, deferred, human or decision" "$([ "$(jq -r 'select(.workable) | .number' <<<"$out" | tr '\n' ' ')" = '7 ' ]; echo $?)"
ok "board json: human and decision explicitly workable false" "$([ "$(jq -r 'select(.number == 11 or .number == 12) | .workable' <<<"$out" | tr '\n' ' ')" = 'false false ' ]; echo $?)"
ok "board json: not_before from the body, else null" "$(jq -e -s 'map(.not_before) == ["2.7.0", null, null, null]' <<<"$out" >/dev/null; echo $?)"
ok "board json: the run ticket (#13, optivem/claude-skills#597) is left out" "$([ -z "$(jq -r 'select(.number == 13) | .number' <<<"$out")" ]; echo $?)"
out="$(bash "$scripts/board.sh" -C "$tmp/clone" list ready 2>&1)"
ok "board text output unchanged" "$([ "$(head -1 <<<"$out")" = 'PVTI_a #7 mine' ] && [ "$(sed -n 2p <<<"$out")" = 'PVTI_b o/x#3 other repo' ]; echo $?)"
# list intake (optivem/claude-skills#306): Backlog (#9) plus the open issues not on the board (#1, 2, 4, 5, 6; #3 is a PR).
out="$(bash "$scripts/board.sh" -C "$tmp/clone" list intake --json 2>"$tmp/err")"; rc=$?
ok "board intake json: exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "board intake json: backlog item and the off-board issues, no PR, none already on the board" "$([ "$(jq -r .number <<<"$out" | tr '
' ' ')" = '9 1 2 4 5 6 ' ]; echo $?)"
ok "board intake json: the run ticket (#8, off the board) is left out" "$([ -z "$(jq -r 'select(.number == 8) | .number' <<<"$out")" ]; echo $?)"
ok "board intake json: off-board has item null, deferred/human/decision not workable" "$(jq -e -s 'map(select(.number == 4 or .number == 5 or .number == 6) | .workable) == [false, false, false] and (map(select(.number == 1) | .item) == [null])' <<<"$out" >/dev/null; echo $?)"
out="$(bash "$scripts/board.sh" -C "$tmp/clone" list intake 2>&1)"
ok "board intake text: off-board issue printed with - as item" "$(grep -qx -- '- #1 plain' <<<"$out"; echo $?)"
bash "$scripts/board.sh" -C "$tmp/clone" move x ready --json >/dev/null 2>&1; ok "--json only for list" "$([ $? -eq 2 ]; echo $?)"

# optivem/claude-skills#298: no board (opted out), one status label missing: exit 3, label mode off, the message names the label.
unset OPTIVEM_STATUS_SOURCE
mkdir -p "$tmp/clone/.claude"; echo '{"repoBoard":"none","statuses":{"backlog":"backlog","ready":"ready","inProgress":"in-progress","done":"done"}}' >"$tmp/clone/.claude/optivem.json"
bash "$scripts/board.sh" -C "$tmp/clone" list ready >"$tmp/o" 2>"$tmp/err"; rc=$?
ok "missing status label: label mode off (exit 3 passed through, got $rc)" "$([ "$rc" -ne 0 ]; echo $?)"
ok "missing status label: the message names it and priority.sh create" "$(grep -q 'lacks the status label(s) status: done, so label mode is off; priority.sh create' "$tmp/err"; echo $?)"
rm -rf "$tmp/clone/.claude"

echo "board: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
