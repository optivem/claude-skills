#!/usr/bin/env bash
# Tests for `scripts/issue.sh ready` and prework.sh's `leftover_stuck` (optivem/claude-skills#1007), with `gh` stubbed
# and the real prework.sh reading the ticket. No network. Run: bash scripts/tests/issue-ready.test.sh
# Covers: scripts/issue.sh scripts/prework.sh skills/issues/refine/ skills/issues/implement/prework.md
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export STUB_DIR="$tmp/stub" HOME="$tmp/home"; mkdir -p "$STUB_DIR" "$HOME" "$tmp/bin" "$tmp/clone"
export PATH="$tmp/bin:$PATH"
git init -q "$tmp/clone" && git -C "$tmp/clone" remote add origin https://github.com/o/r.git || exit 1
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_DIR/calls"
all="$*"; q=""
while [ $# -gt 0 ]; do [ "$1" = --jq ] && q="$2"; shift; done
reply() { if [ -n "$q" ]; then jq -r "$q" "$1" | tr -d '\r'; else cat "$1"; fi; }
case "$all" in
  "optivem --version") echo "gh-optivem v1.19.0" ;;
  "optivem tickets "*) [ ! -f "$STUB_DIR/move-fails" ] || { echo "board down" >&2; exit 1; } ;;
  "api -X DELETE "*/labels/stuck*) [ ! -f "$STUB_DIR/delete-fails" ] || { echo "gh: HTTP 502" >&2; exit 1; } ;;
  "api user"*) echo me ;;
  "api graphql"*lastEditedAt*) cat "$STUB_DIR/edited" ;;
  *dependencies/blocked_by*) echo '[]' >"$STUB_DIR/none"; reply "$STUB_DIR/none" ;;
  *git/matching-refs/*) echo '[]' >"$STUB_DIR/none"; reply "$STUB_DIR/none" ;;
  *issues/1/events*) reply "$STUB_DIR/events.json" ;;
  *issues/1/comments*) reply "$STUB_DIR/comments.json" ;;
  *repos/o/r/issues/1*) reply "$STUB_DIR/issue.json" ;;
  *) echo "unexpected call: $all" >&2; exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"
case=""
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n%s\n' "$case" "$1" "${out:-}$(cat "$tmp/err" 2>/dev/null)"; fi; }
# ticket <body> [<labels json>] [<state>]: a refined Ready ticket marked stuck on the 1st, its body edited on the 3rd.
ticket() {
  rm -f "$STUB_DIR"/*
  jq -n --arg b "$1" --argjson l "${2:-[\"stuck\"]}" --arg s "${3:-open}" \
    '{title: "T", body: $b, state: $s, status: {name: "Ready"}, assignees: [], labels: [$l[] | {name: .}], comments: 1,
      author_association: "OWNER", user: {login: "me"}, created_at: "2026-12-01T00:00:00Z", type: {name: "Task"}}' >"$STUB_DIR/issue.json"
  echo '[{"event":"labeled","label":{"name":"stuck"},"created_at":"2026-12-01T00:00:00Z","actor":{"login":"me"}}]' >"$STUB_DIR/events.json"
  echo '[{"body":"Stuck: which one?","author_association":"OWNER","user":{"login":"me"},"created_at":"2026-12-02T00:00:00Z"}]' >"$STUB_DIR/comments.json"
  echo 2026-12-03T00:00:00Z >"$STUB_DIR/edited"
}
answered=$'## Done when\n- it works'
open=$'## Done when\n- it works\n\n## Open questions\n- [ ] Which one?'
run() { rm -f "$STUB_DIR/calls"; out="$(cd "$tmp/clone" && bash "$scripts/issue.sh" "$@" 2>"$tmp/err")"; rc=$?; }
pre() { rm -f "$STUB_DIR/calls"; out="$(cd "$tmp/clone" && bash "$scripts/prework.sh" o/r#1 2>"$tmp/err")"; rc=$?; }
called() { grep -qF -- "$1" "$STUB_DIR/calls"; echo $?; }
not_called() { ! grep -qF -- "$1" "$STUB_DIR/calls"; echo $?; }
line_of() { grep -nF -- "$1" "$STUB_DIR/calls" | head -n1 | cut -d: -f1; }
says() { grep -qF -- "$1" "$tmp/err"; echo $?; }
del='api -X DELETE repos/o/r/issues/1/labels/stuck'
move='optivem tickets move o/r#1 ready'

case="ready"; ticket "$answered"; run ready o/r#1; ok "rc0 (got $rc)" "$rc"; ok "label removed" "$(called "$del")"; ok "moved" "$(called "$move")"
ok "label first, then the move" "$([ "$(line_of "$del")" -lt "$(line_of "$move")" ]; echo $?)"
case="not stuck"; ticket "$answered" '[]'; run ready o/r#1; ok "rc0 (got $rc)" "$rc"; ok "no DELETE" "$(not_called DELETE)"; ok "moved" "$(called "$move")"
case="open question"; ticket "$open"; run ready o/r#1; ok "exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"; ok "says why" "$(says 'open question')"
ok "label kept" "$(not_called DELETE)"; ok "not moved" "$(not_called 'tickets')"
case="human ticket"; ticket "$answered" '["stuck","human"]'; run ready o/r#1; ok "exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"; ok "says why" "$(says 'waits for a person')"; ok "nothing changed" "$(not_called DELETE)"
case="another person's ticket"; ticket "$answered"; jq '.assignees = [{login: "me"}, {login: "sam"}]' "$STUB_DIR/issue.json" >"$tmp/i" && cp "$tmp/i" "$STUB_DIR/issue.json"; run ready o/r#1
ok "exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"; ok "says who" "$(says 'assigned to sam')"; ok "label kept" "$(not_called DELETE)"; ok "not moved" "$(not_called 'tickets')"
case="my own ticket"; ticket "$answered"; jq '.assignees = [{login: "Me"}]' "$STUB_DIR/issue.json" >"$tmp/i" && cp "$tmp/i" "$STUB_DIR/issue.json"; run ready o/r#1
ok "rc0 (got $rc)" "$rc"; ok "moved" "$(called "$move")"
case="marked stuck again"; ticket "$answered"; echo 2026-12-01T12:00:00Z >"$STUB_DIR/edited"; run ready o/r#1
ok "exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"; ok "says why" "$(says 'marked stuck again')"; ok "label kept" "$(not_called DELETE)"; ok "not moved" "$(not_called 'tickets')"
case="closed"; ticket "$answered" '["stuck"]' closed; run ready o/r#1; ok "exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"; ok "nothing changed" "$(not_called DELETE)"
case="delete fails"; ticket "$answered"; : >"$STUB_DIR/delete-fails"; run ready o/r#1
ok "exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"; ok "names the step" "$(says 'could not remove the stuck label')"; ok "retry command" "$(says 'issue.sh" ready o/r#1')"; ok "not moved" "$(not_called 'tickets')"
case="move fails"; ticket "$answered"; : >"$STUB_DIR/move-fails"; run ready o/r#1
ok "exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"; ok "names the step" "$(says 'could not move o/r#1 to Ready')"; ok "retry command" "$(says 'issue.sh" ready o/r#1')"; ok "label already off" "$(called "$del")"

case="prework leftover"; ticket "$answered"; pre
ok "rc0 (got $rc)" "$rc"; ok "command named" "$(jq -e '.leftover_stuck | test("issue.sh\" ready o/r#1")' <<<"$out" >/dev/null; echo $?)"; ok "read only" "$(not_called DELETE)"
case="prework open question"; ticket "$open"; pre; ok "no leftover" "$(jq -e '.leftover_stuck == null' <<<"$out" >/dev/null; echo $?)"
case="prework restuck"; ticket "$answered"; echo 2026-12-01T12:00:00Z >"$STUB_DIR/edited"; pre; ok "no leftover" "$(jq -e '.restuck and .leftover_stuck == null' <<<"$out" >/dev/null; echo $?)"
case="prework not stuck"; ticket "$answered" '[]'; pre; ok "no leftover" "$(jq -e '.leftover_stuck == null' <<<"$out" >/dev/null; echo $?)"

refine="$scripts/../skills/issues/refine"
case="refine text"; ok "step 6 uses issue.sh ready" "$(grep -qF 'bash "$S/issue.sh" ready <owner/repo>#<N>' "$refine/SKILL.md"; echo $?)"
ok "no bare tickets move to ready" "$(! grep -Eq 'tickets [^`]*move[^`]* ready`' "$refine/SKILL.md" "$refine/decisions.md"; echo $?)"
case="implement text"; ok "prework.md reports the leftover" "$(grep -qF 'leftover_stuck' "$scripts/../skills/issues/implement/prework.md"; echo $?)"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
