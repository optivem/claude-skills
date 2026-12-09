#!/usr/bin/env bash
# Tests for scripts/run-ticket.sh (optivem/claude-skills#597) with `gh` stubbed: open (label created when missing,
# body, repo choice), add, comment, tick, and close with a summary or left open when the run failed.
# Throwaway git clone, no network. Run: bash scripts/tests/run-ticket.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export HOME="$tmp/home"; mkdir -p "$HOME/.claude"
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH"
unset CLAUDE_SESSION_ID
# gh stub: logs each call; a created issue is number 77; a read of an issue prints $STUB_DIR/body; the label list
# prints $STUB_DIR/labels; a PATCH body is saved to $STUB_DIR/patched.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" | head -n1 >> "$STUB_DIR/calls"
filter="" path="" method=GET declare_f=()
while [ $# -gt 0 ]; do
  case "$1" in --jq) filter="$2"; shift 2 ;; -X) method="$2"; shift 2 ;; -f|-F) declare_f+=("$2"); shift 2 ;; api|--paginate) shift ;; *) path="$1"; shift ;; esac
done
for f in "${declare_f[@]}"; do
  case "$f" in
    body=*) printf '%s' "${f#body=}" > "$STUB_DIR/lastbody"; [ "$method" != PATCH ] || printf '%s' "${f#body=}" > "$STUB_DIR/patched" ;;
    labels\[\]=*|title=*|name=*|state=*|state_reason=*) printf '%s\n' "$f" >> "$STUB_DIR/fields" ;;
  esac
done
[ "$method" != GET ] || [ ${#declare_f[@]} -eq 0 ] || method=POST
case "$method $path" in
  "GET repos/"*/issues\?state=open*) jq -c "$filter" <<<"$(cat "$STUB_DIR/runs.json")" ;;
  "GET repos/"*/labels\?*) cat "$STUB_DIR/labels" ;;
  "POST repos/"*/labels) ;;
  "POST repos/"*/issues) echo 77 ;;
  "GET repos/"*/issues/*) jq -r "$filter" <<<"$(jq -n --rawfile b "$STUB_DIR/body" '{body: $b}')" ;;
  *) ;;
esac
SH
chmod +x "$tmp/bin/gh"
git init -q "$tmp/clone" && git -C "$tmp/clone" remote add origin https://github.com/o/r.git

ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi; }
run() { rm -f "$STUB_DIR/calls" "$STUB_DIR/fields" "$STUB_DIR/patched" "$STUB_DIR/lastbody"; out="$(bash "$scripts/run-ticket.sh" -C "$tmp/clone" "$@" 2>"$tmp/err")"; rc=$?; }
called() { grep -qF -- "$1" "$STUB_DIR/calls" 2>/dev/null; echo $?; }
field() { grep -qxF -- "$1" "$STUB_DIR/fields" 2>/dev/null; echo $?; }
bodyhas() { grep -qF -- "$1" "$STUB_DIR/$2" 2>/dev/null; echo $?; }

case="open: label missing, created"
printf 'bug\nP1\n' > "$STUB_DIR/labels"
run open refine --session s-1 --computer pc-1 --item "o/r#5 Export retry" --item "o/r#6 Import"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "prints the run ref in the clone's repo (got $out)" "$([ "$out" = "o/r#77" ]; echo $?)"
ok "label created" "$(called 'api -X POST repos/o/r/labels')"
ok "issue created" "$(called 'api repos/o/r/issues -f title=Refine run')"
ok "labelled run" "$(field 'labels[]=run')"
ok "body: kind" "$(bodyhas 'Run kind: refine' lastbody)"
ok "body: session" "$(bodyhas 'Session: s-1' lastbody)"
ok "body: computer" "$(bodyhas 'Computer: pc-1' lastbody)"
ok "body: start time" "$(bodyhas 'Started: 20' lastbody)"
ok "body: checklist item" "$(bodyhas '- [ ] o/r#5 Export retry' lastbody)"
ok "body: second item" "$(bodyhas '- [ ] o/r#6 Import' lastbody)"

case="open: label there, strategyRepo, no session"
printf 'Run\n' > "$STUB_DIR/labels"
printf '{"strategyRepo":"o/hq"}' > "$HOME/.claude/optivem.json"
run open implement
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "in the strategy repo (got $out)" "$([ "$out" = "o/hq#77" ]; echo $?)"
ok "label not created again (case-insensitive)" "$([ "$(called 'POST repos/o/hq/labels')" -ne 0 ]; echo $?)"
ok "session says not known" "$(bodyhas 'Session: not known' lastbody)"
ok "title" "$(called 'title=Implement run')"

case="open: strategyRepo none"
printf '{"strategyRepo":"none"}' > "$HOME/.claude/optivem.json"
run open unblock
ok "exit 3 (got $rc)" "$([ "$rc" -eq 3 ]; echo $?)"
ok "nothing created" "$([ "$(called 'issues')" -ne 0 ]; echo $?)"
rm -f "$HOME/.claude/optivem.json"

case="open: bad kind and bad item"
run open frob; ok "exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"
run open refine --item "nope title"; ok "exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"

case="comment"
run comment o/hq#77 o/r#5
ok "exit 0" "$rc"
ok "In run comment on the ticket" "$(called 'api repos/o/r/issues/5/comments -f body=In run o/hq#77')"

printf 'Run kind: refine\n\n## Tickets\n- [ ] o/r#5 Export retry\n- [ ] o/r#55 Other\n- [x] o/r#6 Import - done\n' > "$STUB_DIR/body"
case="tick"
run tick o/hq#77 o/r#5 "moved to ready"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "ticked with the outcome" "$(bodyhas '- [x] o/r#5 Export retry - moved to ready' patched)"
ok "o/r#55 untouched (prefix of #5 must not match)" "$(bodyhas '- [ ] o/r#55 Other' patched)"
ok "PATCH to the run" "$(called 'api -X PATCH repos/o/hq/issues/77')"

case="tick: already ticked, not listed"
run tick o/hq#77 o/r#6 x; ok "already ticked: exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
ok "says so" "$(grep -q 'already ticked' "$tmp/err"; echo $?)"
run tick o/hq#77 o/r#9 x; ok "not listed: exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
ok "says so" "$(grep -q 'not on the checklist' "$tmp/err"; echo $?)"
ok "no PATCH" "$([ ! -f "$STUB_DIR/patched" ]; echo $?)"

case="add"
run add o/hq#77 "o/r#9 New one"
ok "exit 0 (got $rc)" "$rc"
ok "appended" "$(bodyhas '- [ ] o/r#9 New one' patched)"

case="close with summary"
run close o/hq#77 --summary "3 of 4 done"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "summary comment" "$(called 'repos/o/hq/issues/77/comments -f body=Run finished: 3 of 4 done')"
ok "closed" "$(field 'state=closed')"

case="close failed run stays open"
run close o/hq#77 --failed "gate failed on o/r#5"
ok "exit 0 (got $rc)" "$rc"
ok "says what failed" "$(called 'body=Run failed or cut off, left open: gate failed on o/r#5')"
ok "not closed" "$([ "$(field 'state=closed')" -ne 0 ]; echo $?)"

case="bad arguments"
run close o/hq#77 --frob x; ok "exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"
run tick nope o/r#1 x; ok "exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"
run frob; ok "exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"

case="runs"
body1='Run kind: refine
Session: s
Computer: pc
Started: 2026-12-09T08:00:00Z

## Tickets
- [x] o/r#5 Export retry - moved to ready
- [ ] o/r#6 Import'
b2='Run kind: implement\n- [ ] o/r#1 One'
jq -n --arg b1 "$(printf '%b' "$body1")" --arg b2 "$(printf '%b' "$b2")" '[{number:70,title:"Refine run 2026-12-09",updated_at:"2026-12-09T09:00:00Z",body:$b1},{number:71,title:"Implement run 2026-12-08",updated_at:"2026-12-09T01:00:00Z",body:$b2},{number:72,title:"a PR",pull_request:{},updated_at:"2026-12-09T01:00:00Z",body:""}]' > "$STUB_DIR/runs.json"
export RUN_TICKET_NOW="$(date -u -d 2026-12-09T12:00:00Z +%s)"
run runs --json
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "one query for the list" "$([ "$(grep -c 'state=open&labels=run' "$STUB_DIR/calls")" -eq 1 ]; echo $?)"
ok "two runs, the PR dropped" "$([ "$(wc -l <<<"$out")" -eq 2 ]; echo $?)"
ok "fresh run (3h, default 6h): not stale, with its checklist" "$(jq -e -s '.[0] | .ref == "o/r#70" and .kind == "refine" and .session == "s" and .computer == "pc" and .age_hours == 3 and .stale == false and .ticked == 1 and .total == 2 and .items[0].outcome == "moved to ready" and .items[0].done == true and .items[1].done == false' <<<"$out" >/dev/null; echo $?)"
ok "run with no update for 11h: stale" "$(jq -e -s '.[1] | .ref == "o/r#71" and .stale == true and .age_hours == 11' <<<"$out" >/dev/null; echo $?)"
run runs --json --stale-hours 2
ok "--stale-hours 2: the 3h run is stale too" "$(jq -e -s 'all(.stale)' <<<"$out" >/dev/null; echo $?)"
printf '{"runStaleHours":24}' > "$HOME/.claude/optivem.json"
run runs --json
ok "runStaleHours setting 24: none stale" "$(jq -e -s 'all(.stale | not)' <<<"$out" >/dev/null; echo $?)"
rm -f "$HOME/.claude/optivem.json"
run runs
ok "text: run line" "$(grep -qP '^run	o/r#70	1/2	ok	refine	3h	Refine run' <<<"$out"; echo $?)"
ok "text: stale flag" "$(grep -qP '^run	o/r#71	0/1	stale	implement	11h' <<<"$out"; echo $?)"
ok "text: item lines" "$(grep -qP '^item	o/r#70	done	o/r#5	Export retry - moved to ready$' <<<"$out" && grep -qP '^item	o/r#70	open	o/r#6	Import$' <<<"$out"; echo $?)"
printf '' > "$STUB_DIR/runs.json"
run runs; ok "no open runs: empty, exit 0 (got $rc)" "$([ "$rc" -eq 0 ] && [ -z "$out" ]; echo $?)"
unset RUN_TICKET_NOW

echo "run-ticket: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
