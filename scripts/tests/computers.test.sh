#!/usr/bin/env bash
# Tests for scripts/computers.sh (optivem/claude-skills#1082) with run-ticket.sh, ticket-lock.sh, the Ready list and
# `gh` stubbed: one computer, two (the accepted mockup), a quiet run, a narrow window, no live run, reads only.
# Throwaway git clone, no network. Run: bash scripts/tests/computers.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export HOME="$tmp/home"; mkdir -p "$HOME/.claude" "$tmp/bin"
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR"
export PATH="$tmp/bin:$PATH"
export OPTIVEM_RUN_TICKET_SH="$tmp/runs.sh" OPTIVEM_TICKET_LOCK_SH="$tmp/locks.sh" OPTIVEM_GHO_SH="$tmp/gho.sh"
export RUN_TICKET_NOW="$(date -u -d 2026-12-31T16:40:00Z +%s)"
export NOT_BEFORE_NOW="$RUN_TICKET_NOW"
now=2026-12-31T16:40:00Z
cat > "$tmp/runs.sh" <<'SH2'
echo "runs $*" >>"$STUB_DIR/calls"; cat "$STUB_DIR/runs.json"
SH2
cat > "$tmp/locks.sh" <<'SH2'
echo "locks $*" >>"$STUB_DIR/calls"; cat "$STUB_DIR/locks" 2>/dev/null; true
SH2
cat > "$tmp/gho.sh" <<'SH2'
echo "gho $*" >>"$STUB_DIR/calls"; cat "$STUB_DIR/ready" 2>/dev/null; true
SH2
# gh: only the GraphQL query is allowed; its --jq is applied to $STUB_DIR/issues (a JSON array of issue nodes).
cat > "$tmp/bin/gh" <<'SH2'
#!/usr/bin/env bash
echo "gh $1 $2" >>"$STUB_DIR/calls"
[ "$1 $2" = "api graphql" ] || { echo "unexpected gh call: $*" >&2; exit 1; }
case "$*" in *mutation*) echo "a write" >&2; exit 1 ;; esac
[ ! -f "$STUB_DIR/graphql-fail" ] || { echo "HTTP 502: bad gateway" >&2; exit 1; }
while [ $# -gt 0 ]; do [ "$1" != --jq ] || filter="$2"; shift; done
jq -c '{data: {repository: {issues: {nodes: .}}}}' "$STUB_DIR/issues" | jq -c "$filter"
SH2
chmod +x "$tmp/bin/gh"
git init -q "$tmp/clone" && git -C "$tmp/clone" remote add origin https://github.com/o/r.git

ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n%s\n' "$case" "$1" "$out"; fi; }
run() { rm -f "$STUB_DIR/calls"; out="$(bash "$scripts/computers.sh" -C "$tmp/clone" "$@" 2>"$tmp/err")"; rc=$?; }
has() { grep -qF -- "$1" <<<"$out"; echo $?; }
hasnt() { grep -qF -- "$1" <<<"$out"; [ $? = 1 ]; echo $?; }
reset() { rm -f "$STUB_DIR"/*; : >"$STUB_DIR/runs.json"; echo '[]' >"$STUB_DIR/issues"; }
# item <n> <done 0|1> <title>
item() { jq -nc --arg r "o/r#$1" --argjson d "$([ "$2" = 1 ] && echo true || echo false)" --arg t "$3" '{ref: $r, done: $d, title: $t}'; }
# mkrun <n> <computer> <kind> <stale true|false> <report json> <item>...
mkrun() {
  local n="$1" c="$2" k="$3" s="$4" rep="$5"; shift 5
  printf '%s\n' "$@" | jq -sc --arg r "o/home#$n" --arg c "$c" --arg k "$k" --argjson s "$s" --argjson rep "$rep" --arg u "$now" \
    '{ref: $r, computer: $c, kind: $k, started: $u, updated_at: $u, stale: $s, age_hours: (if $s then 3 else 0 end),
      ticked: (map(select(.done)) | length), total: length, items: ., report: $rep}' >>"$STUB_DIR/runs.json"
}
row() { jq -nc --arg r "o/r#$1" --arg s "$2" --arg e "$3" '{ref: $r, status: $s, elapsed: $e}'; }
ready() { jq -nc --argjson n "$1" --arg t "${2:-Ticket $1}" '{number: $n, title: $t, ref: "o/r#\($n)", labels: [], assignees: [], parent: false, not_before: null} + '"${3:-{\}}" >>"$STUB_DIR/ready"; }
issues() { printf '%s\n' "$@" | jq -s . >"$STUB_DIR/issues"; }
issue() { jq -nc --argjson n "$1" --arg b "$2" --argjson by "${3:-[]}" '{number: $n, body: $b, blockedBy: {nodes: $by}}'; }

desk() { mkrun 1 DESK implement false "[$(row 18 running 40m),$(row 21 'waiting (after #18)' '')]" \
  "$(item 12 1 'Export retry')" "$(item 15 1 'Export log')" "$(item 18 0 'Export format')" "$(item 21 0 'Export limits')" "$(item 22 0 'Export docs')"; }
laptop() { mkrun 2 LAPTOP implement false "[$(row 33 running 25m)]" \
  "$(item 31 1 'Login text')" "$(item 33 0 'Login error')" "$(item 36 0 'Password reset')" "$(item 40 0 'Session timeout')"; }

case="two computers: the accepted mockup"
reset; desk; laptop
for n in 18 44 47 50; do ready "$n"; done
issues "$(issue 18 'Touches: scripts/export.sh')" "$(issue 50 '**Touches**: scripts/export.sh')"
run --width 100
want='DESK · implement · 2 of 5 done             LAPTOP · implement · 1 of 4 done
──────────────────────────────             ────────────────────────────────
✔ #12 Export retry                         ✔ #31 Login text
✔ #15 Export log                           ▶ #33 Login error      at least 25 min
▶ #18 Export format    at least 40 min     · #36 Password reset
· #21 Export limits                        · #40 Session timeout
· #22 Export docs

Not given to a computer: #44, #47   Waiting: #50 (same files as #18)'
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "the layout" "$([ "$out" = "$want" ]; echo $?)"
ok "one lock list and one Ready list" "$([ "$(grep -c '^locks ' "$STUB_DIR/calls")$(grep -c '^gho ' "$STUB_DIR/calls")$(grep -c '^gh ' "$STUB_DIR/calls")" = 111 ]; echo $?)"

case="narrow window: columns below each other, titles cut by characters"
reset; desk
mkrun 2 LAPTOP implement false '[]' "$(item 31 0 "Ünïcödé títlé that is much too long for the window $(printf '\033[31m')end")"
run --width 34
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "LAPTOP below DESK" "$([ "$(grep -n '^LAPTOP ' <<<"$out" | cut -d: -f1)" -gt "$(grep -n '#22' <<<"$out" | cut -d: -f1)" ]; echo $?)"
ok "cut with an ellipsis at a character boundary" "$(has '· #31 Ünïcödé tí…')"
ok "no line wider than the window" "$([ "$(jq -Rs 'split("\n") | map(length) | max' <<<"$out" | tr -d '\r')" -le 34 ]; echo $?)"
ok "no control characters" "$(hasnt "$(printf '\033')")"

case="no progress report: locked tickets are not in work"
reset
mkrun 1 DESK implement false '[]' "$(item 18 0 'Export format')" "$(item 21 0 'Export limits')"
mkrun 3 desk refine false '[]' "$(item 60 0 'Refine me')" "$(item 61 0 'Later')"
mkrun 4 desk unblock false '[]' "$(item 62 0 'Ask me')"
for n in 18:1 21:1 60:3; do echo "o/r#${n%:*} 2026-12-31T16:28:00Z 2026-12-31T16:30:00Z me desk o/home#${n#*:}"; done >"$STUB_DIR/locks"
ready 70
echo 'o/r#70 2026-12-31T16:28:00Z 2026-12-31T16:30:00Z me PC9 o/home#9' >>"$STUB_DIR/locks"
run --width 100
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "one column: the other runs below the first" "$(grep -q '^desk · refine · 0 of 2 done$' <<<"$out"; echo $?)"
ok "locked tickets are still to do" "$([ "$(grep -cE '^· #(18|21|60|61|62) ' <<<"$out")" = 5 ]; echo $?)"
ok "nothing in work, no time" "$([ "$(hasnt '▶')$(hasnt ' min')" = 00 ]; echo $?)"
ok "each run says it has not written what is in work" "$([ "$(tr '\n' ' ' <<<"$out" | grep -o 'has not written which ticket it is working on yet' | wc -l)" -eq 3 ]; echo $?)"
ok "a lock of no open run is named" "$(has 'Locked, in no open run: #70 (PC9)')"

case="a tick does not shorten the time unsaid"
reset
mkrun 1 DESK implement false "[$(row 18 running 40m),$(row 21 running '')]" "$(item 18 0 'Export format')" "$(item 21 0 'Export limits')"
echo 'o/r#21 2026-12-31T10:00:00Z 2026-12-31T16:30:00Z me DESK o/home#1' >"$STUB_DIR/locks"
run --width 100
ok "a lower bound, said as one" "$(has '▶ #18 Export format  at least 40 min')"
ok "no elapsed in the report: no time, not the lock's" "$(grep -q '^▶ #21 Export limits$' <<<"$out"; echo $?)"

case="quiet run"
reset
mkrun 2 LAPTOP implement true "[$(row 33 running 25m)]" "$(item 31 1 'Login text')" "$(item 33 0 'Login error')"
run --width 80
ok "marked" "$(has 'LAPTOP · implement · 1 of 2 done · quiet 3h')"
ok "nothing shown as working" "$(hasnt '▶')"

case="a header is cut in the computer name only"
reset; desk
mkrun 2 A-VERY-LONG-COMPUTER-NAME-OF-A-LAPTOP implement true '[]' "$(item 31 1 'Login text')" "$(item 33 0 'Login error')"
run --width 100
ok "the name is cut, kind, count and quiet mark whole" "$(has '… · implement · 1 of 2 done · quiet 3h')"
run --width 80
ok "no room for a name beside them: a line of their own" "$(grep -q '^implement · 1 of 2 done · quiet 3h ' <<<"$out"; echo $?)"
run --width 34
ok "too narrow for one line: nothing lost" "$([ "$(tr '\n' ' ' <<<"$out" | grep -c 'implement · 1 of 2 done · quiet 3h')" = 1 ]; echo $?)"
ok "no line wider than the window (34)" "$([ "$(jq -Rs 'split("\n") | map(length) | max' <<<"$out" | tr -d '\r')" -le 34 ]; echo $?)"

case="waiting reasons"
reset; laptop
for n in 50 51 52; do ready "$n"; done
issues "$(issue 50 'x' '[{"number":7,"state":"OPEN","title":"b","repository":{"nameWithOwner":"o/r"},"labels":{"nodes":[]}}]')" \
  "$(issue 51 'x' '[{"number":8,"state":"CLOSED","title":"b","repository":{"nameWithOwner":"o/r"},"labels":{"nodes":[]}}]')" "$(issue 52 x)"
sed -i 's/"labels":\[\],\(.*"ref":"o\/r#52"\)/"labels":["stuck"],\1/' "$STUB_DIR/ready"
jq -c 'if .number == 52 then .labels = ["stuck"] else . end' "$STUB_DIR/ready" >"$STUB_DIR/r" && mv "$STUB_DIR/r" "$STUB_DIR/ready"
run --width 200
ok "blocked and labelled, a closed blocker ignored" "$(has 'Not given to a computer: #51   Waiting: #50 (blocked by #7), #52 (labelled stuck)')"

case="not before: released, waiting, can't be told"
reset; laptop
ready 80 T '{not_before: "2026-12-01"}'; ready 81 T '{not_before: "2027-02-01"}'; ready 82 T '{not_before: "2026-12-01 10:00 CET"}'
issues "$(issue 80 'Not before: 2026-12-01')" "$(issue 81 'Not before: 2027-02-01')" "$(issue 82 'Not before: 2026-12-01 10:00 CET')"
run --width 200
ok "a passed date is no wait, an unreadable one is said" "$(has 'Not given to a computer: #80   Waiting: #81 (not before 2027-02-01), #82 (not before 2026-12-01 10:00 CET, could not check)')"

case="not before: a release that cannot be read is said (optivem/claude-skills#1096)"
reset; laptop; ready 83 T '{not_before: "3.0.0"}'; issues "$(issue 83 'Not before: 3.0.0')"
run --width 200
ok "could not check, never not released" "$(has 'Waiting: #83 (not before 3.0.0, could not check)')"

case="an ignored path is no wait (optivem/claude-skills#1085)"
reset; laptop; ready 87; ready 88
issues "$(issue 87 'Touches: gen/list.md, own.sh')" "$(issue 88 'Touches: a.sh')" "$(issue 33 'Touches: gen/list.md, a.sh')"
run --width 200; ok "both wait" "$(has 'Waiting: #87 (same files as #33), #88 (same files as #33)')"
echo '{"implement": {"overlapIgnorePaths": ["gen/list.md"]}}' > "$HOME/.claude/optivem.json"
run --width 200; ok "only the other one waits" "$(has 'Not given to a computer: #87   Waiting: #88 (same files as #33)')"
rm "$HOME/.claude/optivem.json"

case="assigned to this account alone is free"
reset; laptop; ready 85 T '{assignees: ["me"], own_free: true}'; ready 86 T '{assignees: ["you"]}'
run --width 200
ok "own_free is no wait" "$(has 'Not given to a computer: #85   Waiting: #86 (assigned to you)')"

case="the labels of the claim rule"
reset; laptop
ready 90 T '{labels: ["discussion"]}'; ready 91 T '{labels: ["decision"]}'; ready 92 T '{labels: ["spike"]}'
issues "$(issue 90 x)" "$(issue 91 $'## Decisions\n\n- No longer a decision')" "$(issue 92 x)"
run --width 200
ok "discussion waits, a stale decision label does not" "$(has 'Not given to a computer: #91, #92   Waiting: #90 (labelled discussion)')"

case="a reason that can't be read"
reset; laptop; ready 50; : >"$STUB_DIR/graphql-fail"
run --width 100
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "the ticket is still listed" "$(has 'Not given to a computer: #50')"
ok "and the failure is said" "$(has 'Why tickets of o/r wait could not be read: ')"

case="no live run"
reset
mkrun 1 DESK implement false '[]' "$(item 12 1 'Export retry')"
run
ok "one line (got $rc)" "$([ "$rc" = 0 ] && [ "$out" = "No run is live on any computer." ]; echo $?)"
ok "no further calls" "$([ "$(grep -c . "$STUB_DIR/calls")" = 1 ]; echo $?)"

case="bad arguments"
run --width x
ok "exit 2 (got $rc)" "$([ "$rc" = 2 ]; echo $?)"

printf '%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
